import Foundation

/// The mic-to-text path shared by the daemon and `hum listen`: the selected
/// microphone, speaker muting, the minimum length, chunked transcription, and
/// dictionary + replacements + casing. Fixes here land in both.
final class Dictation {
    let recorder = Recorder()
    let transcriber: Transcriber
    private let mute = OutputMute()
    /// The recording in progress (or just stopped), decoded as it comes in.
    private var live: LiveTranscript?
    /// Its files; nil when `keepRecordings` is 0.
    private var take: Recovery.Take?
    /// The input the latest recording used, for the log.
    private(set) var inputName = "default input"
    /// Whether the recording in progress holds the model (`Transcriber.hold`).
    private var holding = false

    /// Read at each use; a new model path drops the loaded one once the
    /// decodes in flight are done (`Transcriber.config`).
    var config: Config {
        didSet { transcriber.config = config }
    }

    init(config: Config) {
        self.config = config
        self.transcriber = Transcriber(config: config)
    }

    /// Opens the menu bar pick (or config `microphone`, else the system
    /// default), starts loading the model, and decodes full pieces as they
    /// arrive so the stop is fast.
    /// With `keepRecordings` above 0, the new audio is appended to a
    /// checkpoint every `checkpointSeconds` and the text so far is saved
    /// after each piece, so a crash or a forced quit keeps nearly all of it.
    /// The model is held from here until `stop`.
    func start() throws {
        live = nil
        let device = AudioDevices.resolve(configured: config.microphone, preferBuiltIn: config.preferBuiltInMic)
        // None resolved and none connected: nothing to record from.
        if device == nil, AudioDevices.inputDevices().isEmpty { throw HumError.noMicrophone }
        inputName = device?.name ?? "default input"
        try recorder.start(device: device)
        if !holding {
            holding = true
            transcriber.hold()
        }
        transcriber.preload()
        let take = config.keepRecordings > 0 ? Recovery.Take.new() : nil
        // `hum listen` too, not only the app's launch: the old last.wav is moved, never overwritten.
        if take != nil { Recovery.migrate() }
        if let take {
            Recovery.prune(keep: config.keepRecordings - 1)
            take.begin()
        }
        self.take = take
        let audio = recorder.live
        live = transcriber.begin(audio) { [transcriber] text in
            guard let take else { return }
            take.checkpoint(audio)
            // Never an empty text (all of it taken back, or taken out by the rules):
            // it would take the last transcript's place.
            let processed = transcriber.config.postProcess(text)
            if !processed.isEmpty { take.saveText(processed) }
        }
        checkpoints?.cancel()
        checkpoints = nil
        if let take {
            // Between pieces too: only the new samples are appended, so a
            // crash loses at most the last `checkpointSeconds`.
            let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            timer.schedule(deadline: .now() + Self.checkpointSeconds, repeating: Self.checkpointSeconds, leeway: .milliseconds(500))
            timer.setEventHandler { take.checkpoint(audio) }
            timer.resume()
            checkpoints = timer
        }
    }

    /// How often the audio so far is appended to the recording's checkpoint.
    static let checkpointSeconds = 2.0
    private var checkpoints: DispatchSourceTimer?

    /// Takes back samples `cut..<end` of the recording in progress, audio
    /// and decoded pieces both. `end` is where the take stood when the
    /// rewind began: anything said since is kept and follows on from `cut`.
    /// `kept`: the caption's words left dark (`WaveView.Edit.keptText`), the
    /// text kept before the cut; nil if there was no caption yet.
    func rewind(from cut: Int, to end: Int, keeping kept: [Rewind.Word]? = nil) {
        guard recorder.isRecording, cut < end else { return }
        recorder.remove(cut..<end)
        if let live {
            live.rewind(to: cut, keeping: kept) { take?.rewind(to: cut) }
        } else {
            take?.rewind(to: cut)
        }
    }

    /// What was said in the recording in progress up to sample `end`, with
    /// each word's estimated place (`Rewind.place`). Completion on main.
    /// `trustFrom`: where its words stand for all that was said (`LiveTranscript.preview`).
    func preview(upTo end: Int, completion: @escaping (_ words: [Rewind.Word], _ trustFrom: Int?) -> Void) {
        guard let live else { return completion([], nil) }
        let recorded = recorder.recorded(from: 0)
        live.preview(upTo: end) { spans, trustFrom in
            let words = Rewind.place(spans, in: recorded, rate: Int(Recorder.targetRate))
            DispatchQueue.main.async { completion(words, trustFrom) }
        }
    }

    /// Whether the recording in progress has speech in it yet.
    var heardSpeech: Bool {
        Silence.speechSeconds(recorder.recorded(from: 0), rate: Int(Recorder.targetRate)) >= Silence.minSpeechSeconds
    }

    /// Separate from `start` so the daemon's start sound is not muted.
    func muteSpeakersIfConfigured() {
        if config.muteSpeakersWhileRecording { mute.engage() }
    }

    /// Releases the mic and the speaker mute; returns the audio and how long it
    /// ran. The audio is saved first (`Recovery`), cancelled recordings too, so
    /// whatever happens next it can be transcribed again. `wait` holds until
    /// it is on disk, for quitting. A `discard`ed recording is not kept.
    /// Ends the recording's hold on the model: `text` takes its own.
    func stop(wait: Bool = false, discard: Bool = false) -> (pcm: [Float], seconds: TimeInterval) {
        let seconds = recorder.duration
        let wasRecording = recorder.isRecording
        live?.stop()
        checkpoints?.cancel()
        checkpoints = nil
        let pcm = recorder.stop()
        mute.release()
        if wasRecording, let take {
            if seconds >= config.minimumSeconds, !discard { take.saveAudio(pcm, done: true, wait: wait) } else { take.delete(wait: wait) }
        }
        if holding {
            holding = false
            transcriber.release()
        }
        return (pcm, seconds)
    }

    /// Recordings under `minimumSeconds` are dropped untranscribed.
    func isTooShort(_ seconds: TimeInterval) -> Bool {
        seconds < config.minimumSeconds
    }

    /// Transcribes in pieces cut at quiet points, then post-processes. With
    /// `recording`, `pcm` is the recording just stopped and it picks up from
    /// the pieces decoded while it ran; other audio (a saved file) is decoded
    /// whole, and a cancelled recording's pieces are dropped. Completion runs
    /// on the transcriber's queue; the model is held until it returns.
    /// `Transcript.cold` says whether the model had to load first.
    func text(from pcm: [Float], recording: Bool = false, completion: @escaping (Result<Transcript, Error>) -> Void) {
        if !recording { live = nil }
        let take = live != nil ? self.take : nil
        let input = live != nil ? inputName : nil
        let seconds = Double(pcm.count) / Recorder.targetRate
        // Asked now, before the decode: whether it has to wait for a load.
        let cold = !transcriber.isLoaded
        let done: (Result<String, Error>) -> Void = { [transcriber] result in
            let t0 = Date()
            let result = result.map {
                var t = transcriber.config.transcript($0)
                t.recording = take?.id
                t.seconds = seconds
                t.input = input
                t.cold = cold
                return t
            }
            let t1 = Date()
            if let take, case .success(let t) = result, !t.text.isEmpty { take.saveText(t.text, heard: t.raw) }
            let rules = Int(t1.timeIntervalSince(t0) * 1000), saved = Int(Date().timeIntervalSince(t1) * 1000)
            if rules + saved >= 50 { log("text rules took \(rules) ms, saving the text \(saved) ms") }
            completion(result)
        }
        if let live {
            self.live = nil
            live.finish(pcm) { result in
                if case .failure = result, let take {
                    log("recording kept at \(take.audioURL.path); hum transcribe it to retry")
                }
                done(result)
            }
        } else {
            transcriber.transcribe(pcm, completion: done)
        }
    }

    /// Whether a take the model found no words in had no sound over the
    /// room either: less than `Silence.minSpeechSeconds` of it rises the
    /// end-of-speech margin over its quiet blocks (and past a whisper). Sound
    /// that does, with no words, was speech too quiet to make out. Counting
    /// time, not a share of the take, keeps a second of speech in a long
    /// silence; a take too short to know its room is held to a whisper alone.
    static func isSilent(_ pcm: [Float]) -> Bool {
        let block = Int(Recorder.targetRate / 10)
        var levels: [Float] = []
        var i = 0
        while i + block <= pcm.count {
            var e: Float = 0
            for v in pcm[i..<(i + block)] { e += v * v }
            levels.append((e / Float(block)).squareRoot())
            i += block
        }
        let live = levels.dropFirst(EndOfSpeech.warmupBlocks).filter { $0 > EndOfSpeech.deadRMS }.sorted()
        guard !live.isEmpty else { return true }
        let floor = live[Int(Double(live.count - 1) * 0.1)]
        let over = live.count >= 5 ? max(EndOfSpeech.speechRMS, floor * EndOfSpeech.overFloor) : EndOfSpeech.speechRMS
        let loud = live.reversed().prefix { $0 >= over }.count
        return Double(loud) * 0.1 < Silence.minSpeechSeconds
    }

    /// Loudness of a recording, for the log when no speech was found in it:
    /// whether it was silence, a dead input or speech too quiet for the gate.
    static func levels(_ pcm: [Float]) -> String {
        let block = Int(Recorder.targetRate / 10)
        var levels: [Float] = []
        var i = 0
        while i + block <= pcm.count {
            var e: Float = 0
            for v in pcm[i..<(i + block)] { e += v * v }
            levels.append((e / Float(block)).squareRoot())
            i += block
        }
        guard !levels.isEmpty else { return "no audio" }
        let dead = levels.filter { $0 <= EndOfSpeech.deadRMS }.count
        let sorted = levels.sorted()
        func at(_ q: Double) -> String { String(format: "%.4f", sorted[Int(Double(sorted.count - 1) * q)]) }
        return "100 ms levels: loudest \(at(1)), 90th pct \(at(0.9)), median \(at(0.5)), 10th pct \(at(0.1)); "
            + "\(dead * 100 / levels.count)% dead"
    }

    /// Before exit: ggml's Metal teardown asserts if a model outlives exit().
    /// A recording still running is saved before the app goes.
    func shutdown() {
        _ = stop(wait: true)
        live = nil
        transcriber.unloadSync()
    }
}
