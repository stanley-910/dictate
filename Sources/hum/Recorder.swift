import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

/// Captures an input device and accumulates mono float32 at 16 kHz, which is
/// what the Cohere model expects.
///
/// Uses an input AudioQueue rather than AVAudioEngine: the queue converts
/// whatever the hardware delivers to 16 kHz mono itself. AVAudioEngine keeps
/// a stale 48 kHz client format when pointed at a Bluetooth headset whose mic
/// runs in HFP at 16 or 24 kHz (AirPods), and its tap then throws an
/// uncatchable "format mismatch" exception.
final class Recorder {
    private var queue: AudioQueueRef?
    private let callbackQueue = DispatchQueue(label: "hum.recorder")
    // Guarded by `lock`.
    private var buffer: [Float] = []
    private var cutCount = 0
    private var _firstAudioAt: Date?
    private let lock = NSLock()
    private(set) var startedAt: Date?
    private var device: AudioInputDevice?
    private var reopens = 0
    /// Inputs this recording has used, by UID, so a fallback never goes back.
    private var tried: Set<String> = []
    // Touched only on `callbackQueue`.
    private var watch = DeadInput()
    private var issueOpen = false
    static let targetRate: Double = 16_000
    private static let bufferCount = 3
    private static let bufferFrames: UInt32 = 1_600  // 100 ms
    /// Linear RMS of each chunk and its length in frames, called on the audio thread.
    var onLevel: ((_ rms: Float, _ frames: Int) -> Void)?
    /// On main, when the input went silent and was reopened or switched:
    /// "silent", "switched to <name>" or "gone"; nil once sound flows again.
    var onInputIssue: ((String?) -> Void)?

    var isRecording: Bool { queue != nil }

    var duration: TimeInterval {
        startedAt.map { Date().timeIntervalSince($0) } ?? 0
    }

    /// When the first audio of the current recording arrived; nil until then.
    var firstAudioAt: Date? { lock.lock(); defer { lock.unlock() }; return _firstAudioAt }

    /// Samples recorded so far. Any thread.
    var count: Int { lock.lock(); defer { lock.unlock() }; return buffer.count }

    /// How many times this recording was cut back (`remove`). Any thread.
    var cuts: Int { lock.lock(); defer { lock.unlock() }; return cutCount }

    /// Samples `range` of the recording so far, clamped to what there is. Any thread.
    func samples(_ range: Range<Int>) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        return Array(buffer[range.clamped(to: 0..<buffer.count)])
    }

    /// The recording as it goes, for `Transcriber.begin` and checkpoints.
    var live: LiveAudio {
        LiveAudio(count: { [weak self] in self?.count ?? 0 }, read: { [weak self] in self?.samples($0) ?? [] },
                  cuts: { [weak self] in self?.cuts ?? 0 })
    }

    func start(device: AudioInputDevice? = nil) throws {
        teardown()
        lock.lock(); buffer.removeAll(keepingCapacity: true); _firstAudioAt = nil; _muted = false; lock.unlock()
        callbackQueue.sync { issueOpen = false }
        self.device = device
        reopens = 0
        tried = Set([device?.uid ?? AudioDevices.defaultInputDevice()?.uid].compactMap { $0 })
        try open()
        startedAt = Date()
    }

    private func open() throws {
        callbackQueue.sync { watch = DeadInput() }
        var format = AudioStreamBasicDescription(
            mSampleRate: Recorder.targetRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
            mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        var newQueue: AudioQueueRef?
        var status = AudioQueueNewInputWithDispatchQueue(&newQueue, &format, 0, callbackQueue) {
            [weak self] queue, buffer, _, _, _ in
            self?.consume(buffer)
            AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
        }
        guard status == noErr, let q = newQueue else { throw HumError.audio("cannot open input (\(status))") }

        if let device {
            var uid = device.uid as CFString
            status = AudioQueueSetProperty(
                q, kAudioQueueProperty_CurrentDevice, &uid, UInt32(MemoryLayout<CFString>.size))
            if status != noErr { log("could not select \(device.name) (\(status)); using default") }
        }
        for _ in 0..<Recorder.bufferCount {
            var buffer: AudioQueueBufferRef?
            if AudioQueueAllocateBuffer(q, Recorder.bufferFrames * format.mBytesPerFrame, &buffer) == noErr,
               let buffer {
                AudioQueueEnqueueBuffer(q, buffer, 0, nil)
            }
        }
        status = AudioQueueStart(q, nil)
        guard status == noErr else {
            AudioQueueDispose(q, true)
            throw HumError.audio("cannot start \(device?.name ?? "default input") (\(status))")
        }
        queue = q
    }

    /// After the input died: reopens it, or once that has failed
    /// `DeadInput.maxReopens` times (or it is gone), switches to the system
    /// default input, then the built-in mic, keeping what was recorded. On
    /// main, like `start` and `stop`.
    private func reopen() {
        guard queue != nil else { return }
        // Muted on purpose (a headset's mute gesture): not dead, and no other mic should take over.
        if AVAudioApplication.shared.isInputMuted { return }
        var present = device.map { d in AudioDevices.inputDevices().contains { $0.uid == d.uid } } ?? true
        while true {
            let name = device?.name ?? "default input"
            switch DeadInput.next(present: present, reopens: reopens, tried: tried,
                                  systemDefault: AudioDevices.defaultInputDevice(), builtIn: AudioDevices.builtInInput()) {
            case .same:
                reopens += 1
                log("input went silent; reopening \(name)")
                report(issue: "silent")
            case .switchTo(let next):
                log("\(name) \(present ? "stayed silent" : "is gone"); switching to \(next.name) for this recording")
                device = next
                tried.insert(next.uid)
                reopens = 0
                report(issue: "switched to \(next.name)")
            case .giveUp:
                log("input went silent; no other input to switch to")
                report(issue: present ? "silent" : "gone")
                return
            }
            teardown()
            do {
                try open()
                return
            } catch {
                log("\(error)")
                present = false
            }
        }
    }

    /// On main: tells `onInputIssue`, and watches for sound to come back.
    private func report(issue: String) {
        callbackQueue.sync { issueOpen = true }
        onInputIssue?(issue)
    }

    /// Stops capture and returns everything recorded so far.
    func stop() -> [Float] {
        teardown()
        startedAt = nil
        lock.lock(); defer { lock.unlock() }
        let out = buffer
        buffer = []
        return out
    }

    /// What has been recorded from sample `index` on, while recording goes on.
    func recorded(from index: Int) -> [Float] {
        lock.lock(); defer { lock.unlock() }
        guard index < buffer.count else { return [] }
        return Array(buffer[index...])
    }

    /// While true, what the mic hears is dropped and the take goes on. Coming
    /// back leaves a pause (`muteGap`) where the mute was, so the words on
    /// either side stay apart. Set on main.
    var muted: Bool {
        get { lock.withLock { _muted } }
        set {
            lock.withLock {
                guard newValue != _muted else { return }
                _muted = newValue
                if !newValue, !buffer.isEmpty { buffer.append(contentsOf: Recorder.muteGap) }
            }
            // Quiet by choice, not a dead mic: the watch starts over.
            if newValue { callbackQueue.async { [weak self] in self?.watch = DeadInput() } }
        }
    }
    private var _muted = false
    /// Half a second of quiet: a pause the model hears as one, short of a
    /// long one (`maxPauseSeconds` would shorten it to 0.6 s anyway).
    static let muteGap = [Float](repeating: 0, count: Int(targetRate / 2))

    /// Drops samples `range` of the recording; what came after moves up.
    func remove(_ range: Range<Int>) {
        lock.lock(); defer { lock.unlock() }
        let range = range.clamped(to: 0..<buffer.count)
        buffer.removeSubrange(range)
        cutCount += 1
    }

    private func teardown() {
        guard let q = queue else { return }
        queue = nil
        AudioQueueStop(q, true)
        AudioQueueDispose(q, true)
    }

    private func consume(_ buffer: AudioQueueBufferRef) {
        let count = Int(buffer.pointee.mAudioDataByteSize) / MemoryLayout<Float>.size
        guard count > 0 else { return }
        let chunk = Array(UnsafeBufferPointer(
            start: buffer.pointee.mAudioData.assumingMemoryBound(to: Float.self), count: count))
        lock.lock()
        if _muted {
            lock.unlock()
            return
        }
        self.buffer.append(contentsOf: chunk)
        if _firstAudioAt == nil { _firstAudioAt = Date() }
        lock.unlock()
        var sum: Float = 0
        for v in chunk { sum += v * v }
        let rms = sqrt(sum / Float(count))
        onLevel?(rms, count)
        if issueOpen, rms > DeadInput.silentRMS {
            issueOpen = false
            DispatchQueue.main.async { [weak self] in self?.onInputIssue?(nil) }
        }
        if watch.feed(rms: rms, frames: count) {
            DispatchQueue.main.async { [weak self] in self?.reopen() }
        }
    }
}

/// Tells a dead input from a quiet room: a live mic always has some noise,
/// a dropped stream reads as exact zeros.
struct DeadInput: Equatable {
    /// Far below any live mic's noise floor.
    static let silentRMS: Float = 1e-6
    /// Digital silence this long after real sound means the input died: a
    /// Bluetooth headset the Mac did not own when recording started can drop
    /// its mic stream when our start sound finishes, feeding zeros from then on.
    static let deadSeconds = 0.5
    /// Zeros from the very start for this long: the input never came up. Longer
    /// than a slow AirPods switch to its mic, which reads zeros for a second or two.
    static let neverSeconds = 3.0
    static let maxReopens = 3

    private var heardSound = false
    private var silentFrames = 0

    /// Feeds one buffer; true when the input reads as dead (then it counts afresh).
    mutating func feed(rms: Float, frames: Int, rate: Double = Recorder.targetRate) -> Bool {
        if rms > Self.silentRMS {
            heardSound = true
            silentFrames = 0
            return false
        }
        silentFrames += frames
        guard Double(silentFrames) >= (heardSound ? Self.deadSeconds : Self.neverSeconds) * rate else { return false }
        silentFrames = 0
        return true
    }

    enum Next: Equatable { case same, switchTo(AudioInputDevice), giveUp }

    /// What to open after the input died: the same device again, up to
    /// `maxReopens` times while it is still connected; then the system
    /// default input, then the built-in mic, skipping any `tried` already.
    static func next(present: Bool, reopens: Int, tried: Set<String>,
                     systemDefault: AudioInputDevice?, builtIn: AudioInputDevice?) -> Next {
        if present && reopens < maxReopens { return .same }
        for d in [systemDefault, builtIn].compactMap({ $0 }) where !tried.contains(d.uid) { return .switchTo(d) }
        return .giveUp
    }
}
