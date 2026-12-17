import Foundation
import TranscribeCpp

/// Owns the model. Loads lazily on first use and drops it after an idle period
/// so the process sits at a few MB when you are not dictating.
///
/// A recording in progress and every queued or running decode hold the model
/// (`hold` / `release`, `ModelLifecycle`); only once nothing does is the idle
/// unload scheduled. Loads and unloads happen only on `queue`.
final class Transcriber {
    private let lock = NSLock()
    // Guarded by `lock`: set from main, read on `queue`.
    private var _config: Config
    private var lifecycle = ModelLifecycle()
    private var loadedFlag = false
    // Touched only on `queue`.
    private var model: Model?
    private var session: Session?
    private var loadedPath: String?
    /// The `model` setting `loadedPath` came from. While it is the same, the
    /// loaded model stays, even when what it resolves to changes (the default
    /// falling back to the previous model until Transcribe 2 is downloaded),
    /// so a model never changes between the pieces of one recording.
    private var loadedFor: String?
    /// Whether the loaded model takes `transcriptStyle`. On `queue` only.
    private var takesStyle = false
    /// Whether the latest `decode` kept only the text before a loop, so
    /// missed some of what was said. On `queue` only.
    fileprivate private(set) var lastDecodeShort = false
    fileprivate let queue = DispatchQueue(label: "hum.transcriber")
    private var pressure: DispatchSourceMemoryPressure?

    init(config: Config) {
        _config = config
        Transcribe.setLogHandler { level, message in
            if level == .error || level == .warn { log("ggml: \(message)") }
        }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: queue)
        source.setEventHandler { [weak self] in self?.memoryPressure() }
        source.resume()
        pressure = source
    }

    deinit { pressure?.cancel() }

    /// Read at each use. A new `model` drops the loaded model on `queue`,
    /// after the work already queued, so the next load uses the new path.
    var config: Config {
        get { lock.lock(); defer { lock.unlock() }; return _config }
        set {
            lock.lock()
            let moved = newValue.model != _config.model
            _config = newValue
            lock.unlock()
            if moved { queue.async { self.unloadIfStale() } }
        }
    }

    /// Whether the model is resident now. Any thread.
    var isLoaded: Bool { lock.lock(); defer { lock.unlock() }; return loadedFlag }

    /// Loads on `queue` only. Safe to call repeatedly; a model from an old
    /// path is dropped first.
    fileprivate func load() throws {
        let config = self.config
        let path = config.modelURL.path
        // The same setting can name a new file: the default resolves to the
        // newest default once it is downloaded.
        if model != nil, !Transcriber.stale(loadedFor: loadedFor, loadedPath: loadedPath, setting: config.model, path: path) { return }
        unload()
        guard FileManager.default.fileExists(atPath: path) else {
            throw HumError.modelMissing(path)
        }
        let t0 = Date()
        let m = try Model(path: path, options: ModelOptions(backend: .auto))
        let s = try m.session()
        model = m
        session = s
        loadedPath = path
        loadedFor = config.model
        if path != (config.model as NSString).expandingTildeInPath {
            log("model: \(config.model) is not downloaded, so the previous default is used; run hum setup to get it")
        }
        takesStyle = m.supports(.transcriptStyle)
        if config.transcriptStyle != .default, !takesStyle {
            log("transcriptStyle \(config.transcriptStyle.rawValue) is ignored: \(m.arch) has no transcript styles")
        }
        lock.lock(); loadedFlag = true; lock.unlock()
        log("model loaded in \(Int(Date().timeIntervalSince(t0) * 1000)) ms on \(m.backend) (\((try? m.device.name) ?? "?"))")
    }

    /// Kick off a load in the background so the first stop is fast. Loaded
    /// with nothing holding it, it goes after the idle period.
    func preload() {
        queue.async {
            do { try self.load() } catch { log("preload failed: \(error)") }
            self.apply { $0.loaded() }
        }
    }

    /// On `queue` only.
    private func unload() {
        guard model != nil else { return }
        session = nil
        model = nil
        loadedPath = nil
        loadedFor = nil
        takesStyle = false
        lock.lock(); loadedFlag = false; lock.unlock()
        log("model unloaded")
    }

    private func unloadIfStale() {
        if model != nil, Transcriber.stale(loadedFor: loadedFor, loadedPath: loadedPath, setting: config.model, path: config.modelURL.path) {
            unload()
        }
    }

    /// Whether the resident model is not the one the config means now: another
    /// setting, or the same one resolving to another file.
    static func stale(loadedFor: String?, loadedPath: String?, setting: String, path: String) -> Bool {
        loadedFor != setting || loadedPath != path
    }

    /// Waits for the work queued so far, then drops the model, held or not.
    /// For quitting.
    func unloadSync() {
        queue.sync { self.unload() }
    }

    /// Keeps the model from an idle unload until the matching `release`. Any thread.
    func hold() { apply { $0.hold() } }

    /// Ends a `hold`; the last one schedules the idle unload. Any thread.
    func release() { apply { $0.release() } }

    /// On `queue`: memory is short, so an idle model goes now.
    private func memoryPressure() {
        lock.lock(); let idle = lifecycle.pressure(); lock.unlock()
        guard idle, model != nil else { return }
        log("memory pressure; unloading the idle model")
        unload()
    }

    /// Runs a lifecycle step under the lock and carries out what it asks.
    private func apply(_ step: (inout ModelLifecycle) -> ModelLifecycle.Action) {
        lock.lock()
        lifecycle.unloadAfter = _config.unloadAfterSeconds
        let action = step(&lifecycle)
        lock.unlock()
        guard case .schedule(let generation, let after) = action else { return }
        queue.asyncAfter(deadline: .now() + after) {
            self.lock.lock(); let fire = self.lifecycle.fire(generation); self.lock.unlock()
            if fire { self.unload() }
        }
    }

    /// pcm: mono float32 at 16 kHz. Holds the model until `completion` returns.
    func transcribe(_ pcm: [Float], completion: @escaping (Result<String, Error>) -> Void) {
        hold()
        queue.async {
            defer { self.release() }
            let t0 = Date()
            // Cohere Transcribe 1 decodes a whole clip in one pass and falls
            // apart past roughly half a minute (skips ahead, then loops the
            // last sentence). Transcribe 2 splits long audio itself (past
            // 35 s), but cutting here at quiet points is what lets pieces
            // decode while you talk and the seams be checked, for every model.
            let chunker = Chunker(config: self.config)
            var pieces = Pieces(chunker: chunker)
            // All the audio is here: an early cut would only add a seam.
            let chunks = chunker.splitAtStop(pcm)
            var at = 0
            for (i, chunk) in chunks.enumerated() {
                pieces.take(chunk, at: at, cut: i < chunks.count - 1, with: self)
                at += chunk.count
            }
            pieces.probe(LiveAudio(pcm).read, done: true, with: self)
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            log("transcribed \(seconds(pcm.count)) s of audio (\(seconds(pieces.fed)) s after pauses) in \(ms) ms (\(pieces.summary))")
            completion(pieces.result)
        }
    }

    /// Starts transcribing a recording while it is still being made from
    /// `audio`, read a bounded range at a time. `progress` gets the text so
    /// far after each piece, on the transcriber's queue.
    func begin(_ audio: LiveAudio, progress: @escaping (String) -> Void = { _ in }) -> LiveTranscript {
        LiveTranscript(transcriber: self, chunker: Chunker(config: config), audio: audio,
                       details: config.logsTimingDetails, progress: progress)
    }

    /// Audio as the model gets it, pauses already shortened. On `queue` only.
    fileprivate func decode(_ audio: [Float], halvings: Int = 2) throws -> String {
        lastDecodeShort = false
        try load()
        guard let session else { throw HumError.notLoaded }
        var options = RunOptions()
        options.language = config.language
        // Only the text is used; Transcribe 2 would otherwise align every word.
        options.timestamps = .none
        if takesStyle { options.transcriptStyle = config.transcriptStyle.option }
        return try run(audio, session: session, options: options, halvings: halvings)
    }

    /// Now and then the model gets stuck repeating a phrase until it hits its
    /// token cap ("the people who are talking about the people who are ...").
    /// Shorter audio usually decodes cleanly, so such a piece is decoded again
    /// as two halves cut at a quiet point, up to `halvings` deep; past that,
    /// its text is kept up to where the repeating starts.
    private func run(_ audio: [Float], session: Session, options: RunOptions, halvings: Int) throws -> String {
        do {
            return try session.run(audio, options: options).text.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            guard let partial = Loop.partial(error) else { throw error }
            let rate = Int(Recorder.targetRate)
            guard halvings > 0, audio.count >= 2 * rate else {
                log("piece of \(seconds(audio.count)) s looped; keeping its text up to the loop")
                lastDecodeShort = true
                return Loop.cut(partial).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            log("piece of \(seconds(audio.count)) s looped; decoding it in two halves")
            let mid = Chunker.middleCut(audio, rate: rate)
            let halves = try [Array(audio[..<mid]), Array(audio[mid...])].map {
                try run($0, session: session, options: options, halvings: halvings - 1)
            }
            // A half with speech that decodes to nothing: some of what was said is missing.
            if halves.contains(where: \.isEmpty) { lastDecodeShort = true }
            return halves.filter { !$0.isEmpty }.joined(separator: " ")
        }
    }
}

/// When the idle model may go. Everything that needs the model (a recording
/// in progress, each queued or running decode) holds it; when the last hold
/// ends, an unload is scheduled `unloadAfter` seconds out (0 = never) under a
/// new generation. A fire from an older generation, or while anything holds
/// the model, does nothing.
struct ModelLifecycle: Equatable {
    enum Action: Equatable {
        case none
        /// Call `fire(generation)` after `after` seconds.
        case schedule(generation: Int, after: Double)
    }

    var unloadAfter: Double = 0
    private(set) var holds = 0
    private(set) var generation = 0

    mutating func hold() -> Action {
        holds += 1
        generation += 1
        return .none
    }

    mutating func release() -> Action {
        holds = max(0, holds - 1)
        return idle()
    }

    /// The model just loaded: idle unless something holds it.
    mutating func loaded() -> Action { idle() }

    /// Whether a scheduled unload goes ahead.
    func fire(_ generation: Int) -> Bool {
        generation == self.generation && holds == 0
    }

    /// Memory is short: unload now only when nothing holds the model.
    func pressure() -> Bool { holds == 0 }

    private mutating func idle() -> Action {
        guard holds == 0 else { return .none }
        generation += 1
        return unloadAfter > 0 ? .schedule(generation: generation, after: unloadAfter) : .none
    }
}

extension Chunker {
    /// The audio a seam probe decodes across the cut at `end`, or nil until
    /// enough of it has arrived (`probeReach`). Reads at most `probeLimit`
    /// each side, and the side before only once the side after is in.
    func probeClip(at end: Int, threshold: Float, _ audio: (Range<Int>) -> [Float], done: Bool) -> [Float]? {
        probeClipReach(at: end, threshold: threshold, audio, done: done)?.clip
    }

    /// `probeClip`, and how far past `end` it reads. It reads nothing before
    /// `floor` (a rewind's cut: the audio before it may hold the start of a
    /// word taken back).
    /// `resuming`: `end` is where a rewind left off, and the speaker may pause
    /// there before going on, in a room the piece before (often a second,
    /// with the mic waking) measured as quieter than it is. The side after
    /// then starts `probePause` before talk starts again (`Silence.speechStart`),
    /// within `probeLimit` of the cut, so the probe hears what is said next;
    /// nil until that talk is in.
    func probeClipReach(at end: Int, threshold: Float, _ audio: (Range<Int>) -> [Float], done: Bool,
                        floor: Int = 0, resuming: Bool = false) -> (clip: [Float], ahead: Int)? {
        let limit = Int(Self.probeLimit * Double(rate))
        var lead = 0
        if resuming {
            let heard = audio(end..<(end + limit))
            if let start = Silence.speechStart(heard[...], rate: rate) {
                lead = max(0, start - Int(probePause * Double(rate)))
            } else if !done && heard.count < limit {
                return nil
            }
        }
        let after = audio((end + lead)..<(end + lead + limit))
        guard let ahead = probeReach(after, threshold: threshold, complete: done) else { return nil }
        let before = audio(min(end, max(floor, end - limit))..<end)
        // Never nil: the side before is complete.
        let back = probeReach(before.reversed(), threshold: threshold, complete: true) ?? before.count
        return (Array(before.suffix(back) + after.prefix(ahead)), lead + min(ahead, after.count))
    }
}

/// Audio that may still be arriving: how many samples there are so far and a
/// bounded, clamped read of a range of them. `cuts` counts the times the
/// recording was cut back (`Recorder.remove`), so a reader knows what it
/// already copied may have moved.
struct LiveAudio {
    var count: () -> Int
    var read: (Range<Int>) -> [Float]
    var cuts: () -> Int = { 0 }

    /// A finished clip.
    init(_ pcm: [Float]) {
        count = { pcm.count }
        read = { Array(pcm[$0.clamped(to: 0..<pcm.count)]) }
    }

    init(count: @escaping () -> Int, read: @escaping (Range<Int>) -> [Float], cuts: @escaping () -> Int = { 0 }) {
        self.count = count
        self.read = read
        self.cuts = cuts
    }
}

/// The decoded pieces of one recording. A piece that fails is logged and
/// marked "[…]" in the text instead of failing the whole recording, so one
/// bad stretch never costs everything around it. On the transcriber's queue.
struct Pieces {
    static let gap = "[…]"
    let chunker: Chunker
    private var parts: [Part] = []
    /// Samples fed to the model, after pauses were shortened.
    var fed: Int { parts.reduce(0) { $0 + $1.fed } }
    private var skipped = 0
    private var lastError: Error?
    private var probes = 0
    private var probeTime: TimeInterval = 0
    /// Whether the last seam was decoded with the tail (`takeLast`), for the log.
    private var spliced: Bool?

    private struct Part {
        /// Empty when it had no speech, `gap` when it failed.
        var text: String
        /// Where it ends in the recording. A rewind that cuts in the quiet
        /// after it moves it on to the cut.
        var end: Int
        /// Its room level, which the probe of the cut at its end uses too.
        let threshold: Float
        /// Whether another piece follows, and so a seam to probe.
        var cut: Bool
        /// Whether a pause ended it early (`Chunker.eagerSeconds`).
        var early = false
        /// Samples the model was fed for it.
        var fed = 0
        var probed = false
        /// What a decode across the cut heard.
        var probe: String?
        /// How far into the recording the audio for `probe` went.
        var probeEnd: Int?
        /// Whether its text stops at a loop, short of what was said, or is
        /// nothing though it had speech.
        var short = false
        /// Whether it ends at a rewind's cut.
        var atCut = false
        /// Whether it is the last piece a rewind kept, which meets what is
        /// said after a pause to think: its probe skips that pause.
        var resumes = false
        /// The words it was made of, with their places, when a rewind made it
        /// of a caption's words rather than a decode.
        var words: [Rewind.Word]?
        /// Whether a rewind's cut is at its end or within a probe's reach of it:
        /// its text may be words the user saw kept, and the audio after it may
        /// have lost a kept word or still hold the start of one taken back, so a
        /// decode across its end never puts a word back at the seam.
        var rewound = false

        var spoken: Bool { !text.isEmpty && text != Pieces.gap }
    }

    init(chunker: Chunker) { self.chunker = chunker }

    var count: Int { parts.count }
    /// Pieces kept that a pause ended early.
    var earlyCuts: Int { parts.filter(\.early).count }

    /// Decodes `chunk`, which starts `at` samples into the recording.
    mutating func take(_ chunk: [Float], at start: Int, cut: Bool, early: Bool = false, with transcriber: Transcriber) {
        let threshold = chunker.threshold(chunk[...])
        var part = Part(text: "", end: start + chunk.count, threshold: threshold, cut: cut, early: early)
        defer { parts.append(part) }
        if Silence.speechSeconds(chunk, rate: chunker.rate) < Silence.minSpeechSeconds {
            log("piece \(count + 1) of \(seconds(chunk.count)) s has no speech; skipped")
            return
        }
        do {
            let audio = Silence.squeeze(chunk, maxPause: chunker.maxPause, rate: chunker.rate, threshold: threshold)
            part.text = try transcriber.decode(audio)
            part.short = transcriber.lastDecodeShort || part.text.isEmpty
            part.fed = audio.count
        } catch {
            log("piece \(count + 1) of \(seconds(chunk.count)) s failed: \(error)")
            skipped += 1
            lastError = error
            part.text = Self.gap
        }
    }

    /// Decodes `chunk`, the end of the recording, together with the end of
    /// the piece before it when that seam has no probe yet: one decode in
    /// place of the tail's and then the probe's, and the words at the cut
    /// heard in context (`Seam.splice`). Otherwise, or when the two cannot be
    /// lined up, as `take`, the combined decode serving as the seam's probe.
    /// `audio(range)` is the recording in that range.
    mutating func takeLast(_ chunk: [Float], at start: Int, audio: (Range<Int>) -> [Float], with transcriber: Transcriber) {
        guard let i = parts.indices.last, parts[i].cut, parts[i].spoken, !parts[i].probed, !parts[i].rewound, chunker.maxSeconds > 0,
              Silence.speechSeconds(chunk, rate: chunker.rate) >= Silence.minSpeechSeconds else {
            return take(chunk, at: start, cut: false, with: transcriber)
        }
        let end = parts[i].end, threshold = parts[i].threshold
        // Its reach back stops at a rewind's cut, whose audio may hold the
        // start of a word taken back for the decode to line up against.
        let reach = Int(Chunker.probeLimit * Double(chunker.rate))
        let before = audio(min(end, max(cutBefore(i), end - reach))..<end)
        let back = chunker.probeReach(before.reversed(), threshold: threshold, complete: true) ?? before.count
        let window = Silence.squeeze(Array(before.suffix(back)) + chunk, maxPause: chunker.maxPause, rate: chunker.rate, threshold: threshold)
        guard window.count <= Int(chunker.maxSeconds * Double(chunker.rate)) else {
            return take(chunk, at: start, cut: false, with: transcriber)
        }
        let combined: String
        do { combined = try transcriber.decode(window) } catch {
            log("last seam with the tail failed: \(error)")
            return take(chunk, at: start, cut: false, with: transcriber)
        }
        parts[i].probed = true
        guard let joined = Seam.splice(parts[i].text, combined) else {
            spliced = false
            parts[i].probe = combined
            return take(chunk, at: start, cut: false, with: transcriber)
        }
        spliced = true
        parts[i].text = joined.left
        var part = Part(text: joined.rest, end: start + chunk.count, threshold: chunker.threshold(chunk[...]), cut: false)
        part.fed = window.count
        parts.append(part)
    }

    /// Decodes a short stretch across each cut whose audio is in, so the
    /// seam's punctuation comes from a decode that heard both sides (`Seam`).
    /// `audio(range)` is the recording in that range, as far as it goes;
    /// `done` when the recording is over.
    mutating func probe(_ audio: (Range<Int>) -> [Float], done: Bool, with transcriber: Transcriber) {
        for i in parts.indices where parts[i].cut && !parts[i].probed {
            let part = parts[i]
            guard part.spoken else { parts[i].probed = true; continue }
            guard let (clip, ahead) = chunker.probeClipReach(at: part.end, threshold: part.threshold, audio, done: done,
                                                             floor: cutBefore(i), resuming: part.resumes) else { continue }
            parts[i].probed = true
            parts[i].probeEnd = part.end + ahead
            guard Silence.speechSeconds(clip, rate: chunker.rate) >= Silence.minSpeechSeconds else { continue }
            let t0 = Date()
            do {
                let squeezed = Silence.squeeze(clip, maxPause: chunker.probePause, rate: chunker.rate, threshold: part.threshold)
                parts[i].probe = try transcriber.decode(squeezed, halvings: 0)
            } catch {
                log("seam probe after piece \(i + 1) failed: \(error)")
            }
            probes += 1
            probeTime += Date().timeIntervalSince(t0)
        }
    }

    /// Where the latest rewind's cut before piece `i`'s end is: a probe of a
    /// later seam reads no further back.
    private func cutBefore(_ i: Int) -> Int {
        parts[..<i].last(where: \.atCut)?.end ?? 0
    }

    /// Each piece with speech: where it sits in the recording and what the
    /// model heard, its seams not yet mended.
    var spans: [(range: Range<Int>, text: String)] {
        var start = 0
        return parts.compactMap { part in
            defer { start = part.end }
            return part.spoken ? (start..<part.end, part.text) : nil
        }
    }

    /// Forgets the pieces a cut at `cut` takes back (`Rewind.keep`) and
    /// returns where decoding picks up. The last kept piece's seam is probed
    /// again: its probe heard audio that is gone.
    ///
    /// With `shown`, the words the user saw left dark, of a sure caption that took
    /// the pieces up to `captionFrom` and decoded on in pieces ending at
    /// `captionEnds`: what is left before the cut becomes those pieces with
    /// those words, not decoded again, and decoding picks up at the cut. Its
    /// audio may still hold the start of a word taken back (word places are
    /// estimates); decoded again with what is said next, the model would hear
    /// that word and keep it. Quiet with no words at the end goes to the
    /// piece before, so its seam still meets what is said next.
    /// `threshold(start)` is the room level of the recording from `start` to the cut.
    mutating func rewind(to cut: Int, keeping shown: [Rewind.Word]?, trusted: Bool = true, captionFrom: Int?, captionEnds: [Int],
                         threshold: (Int) -> Float) -> Int {
        // Only a caption trusted up to the cut stands for all that was said.
        var kept = trusted && captionFrom != nil ? shown : nil, captionFrom = captionFrom, captionEnds = captionEnds
        // A piece an earlier rewind made of a caption's words is never decoded
        // again (its audio may hold the start of a word that rewind took).
        // Without a sure caption now, a cut in it keeps the words shown dark
        // in it (`shown`), or with none shown, its own words by the same rule.
        if kept == nil, let i = parts.firstIndex(where: { $0.end > cut }), let words = parts[i].words {
            let from = i > 0 ? parts[i - 1].end : 0
            kept = shown.map { $0.filter { $0.start >= from } } ?? Rewind.kept(words, line: cut)
            captionFrom = from
            captionEnds = []
        }
        let plan = Rewind.keep(parts.map(\.end), cut: cut, captionFrom: captionFrom, captionEnds: captionEnds, kept: kept)
        parts.removeSubrange(plan.pieces...)
        let protect = plan.left != nil
        // A probe that read past the cut heard audio that is gone: probed again.
        for i in Rewind.reprobed(parts.map { $0.probed ? $0.probeEnd ?? 0 : nil }, cut: cut) {
            parts[i].probed = false
            parts[i].probe = nil
            parts[i].probeEnd = nil
        }
        if let left = plan.left {
            for (i, piece) in left.enumerated() {
                let start = parts.last?.end ?? 0
                if piece.words.isEmpty, i == left.count - 1, let last = parts.indices.last {
                    // Its words go with it: its audio now runs on to the cut, so a
                    // later rewind in it must cut by them, never decode it again.
                    let from = last > 0 ? parts[last - 1].end : 0
                    // With none of them in it, a spoken piece is decoded again instead.
                    if parts[last].words == nil, let kept {
                        let words = kept.filter { $0.start >= from }
                        // Nor one that failed or stopped at a loop: it is decoded again too.
                        if !parts[last].short, parts[last].text != Self.gap, !words.isEmpty || !parts[last].spoken {
                            parts[last].words = Rewind.within(words, from..<piece.end)
                        }
                    }
                    parts[last].end = piece.end
                } else {
                    var part = Part(text: piece.words.map(\.text).joined(separator: " "), end: piece.end,
                                    threshold: threshold(start), cut: true, rewound: true)
                    part.words = Rewind.within(piece.words, start..<piece.end)
                    parts.append(part)
                }
            }
        }
        // A piece made of words may have lost the audio of one of them (the
        // cut errs toward taking more): a probe of the seam before it could
        // line what is said next up against it and put a word back, so that
        // seam never puts one back.
        // A probe that heard only audio before the cut stands: what it restores was said.
        for j in parts.indices.dropFirst() where parts[j].words != nil && !parts[j - 1].probed { parts[j - 1].rewound = true }
        // The last piece kept meets what is said next.
        if let last = parts.indices.last {
            parts[last].probed = false
            parts[last].probe = nil
            parts[last].probeEnd = nil
            parts[last].resumes = true
            if protect {
                parts[last].rewound = true
                parts[last].atCut = true
                parts[last].cut = true
            }
        }
        skipped = parts.filter { $0.text == Self.gap }.count
        return parts.last?.end ?? 0
    }

    /// The last piece's seam as a probe heard it, for tests.
    mutating func setProbe(_ probe: String) {
        guard let last = parts.indices.last else { return }
        (parts[last].probed, parts[last].probe, parts[last].probeEnd) = (true, probe, parts[last].end)
    }

    /// A piece as a decode would add it, for tests: `text` heard up to `end`,
    /// and what a probe of its seam heard up to `probeEnd`.
    mutating func add(_ text: String, end: Int, probe: String? = nil, probeEnd: Int? = nil) {
        var part = Part(text: text, end: end, threshold: Silence.minimumRMS, cut: true)
        if let probe { (part.probed, part.probe, part.probeEnd) = (true, probe, probeEnd ?? end) }
        parts.append(part)
    }

    /// Whether a piece failed to decode or stopped at a loop, so some of its
    /// words are missing from `spans`.
    /// Where its pieces can be trusted from: past the end of the last that
    /// failed, stopped at a loop or gave nothing for speech. A caption's
    /// words stand for what was said only after it.
    var trustFrom: Int { parts.last(where: { $0.short || $0.text == Self.gap })?.end ?? 0 }

    /// The text; a failure only when no piece decoded (a missing model, say).
    var result: Result<String, Error> {
        if let lastError, skipped == count { return .failure(lastError) }
        return .success(text)
    }

    var text: String { stitched.text }

    /// The pieces joined, each seam mended by its probe; also how many were.
    private var stitched: (text: String, joined: Int) {
        var texts = parts.map(\.text)
        var joined = 0
        for i in parts.indices.dropLast() where parts[i].spoken && parts[i + 1].spoken {
            guard let probe = parts[i].probe else { continue }
            let (left, right) = Seam.mend(texts[i], texts[i + 1], probe: probe, rewound: parts[i].rewound)
            if left != texts[i] || right != texts[i + 1] { joined += 1 }
            (texts[i], texts[i + 1]) = (left, right)
        }
        // Nothing said after a rewind's words: the sentence ends as the probe heard it.
        if let last = parts.lastIndex(where: \.spoken), parts[last].atCut, let probe = parts[last].probe {
            texts[last] = Seam.close(texts[last], probe: probe)
        }
        return (texts.filter { !$0.isEmpty }.joined(separator: " "), joined)
    }

    var summary: String {
        "\(count) chunk\(count == 1 ? "" : "s")" + (skipped > 0 ? ", \(skipped) failed" : "")
            + (probes > 0 ? ", \(probes) seam\(probes == 1 ? "" : "s") probed in \(Int(probeTime * 1000)) ms, \(stitched.joined) joined" : "")
            + (spliced == true ? ", last seam decoded with the tail" : spliced == false ? ", last seam not lined up with the tail" : "")
    }
}

/// Text the model produced before it started repeating itself.
enum Loop {
    /// The longest phrase checked for repeats, in words.
    static let maxPhrase = 20
    /// A loop runs on for hundreds of tokens; real speech repeats a short
    /// phrase a few times at most ("no no no"). So the copies must span at
    /// least this many words, and there must be three or more of them.
    static let minSpan = 24

    /// The text decoded before a run stopped short: at its token cap
    /// (`outputTruncated`), or because transcribe.cpp saw the output start
    /// repeating and stopped early, the repeats already dropped
    /// (`outputRepetition`). Nil for any other error.
    static func partial(_ error: Error) -> String? {
        guard let error = error as? TranscribeError, error.isTruncated else { return nil }
        return error.partial?.text ?? ""
    }

    /// `text` up to the end of the first copy of the first phrase repeated
    /// back to back across `minSpan` words; unchanged when there is none.
    static func cut(_ text: String) -> String {
        let words = text.split(separator: " ")
        let keys = words.map { $0.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "'" } }
        for start in keys.indices {
            for length in 1...maxPhrase {
                let copies = max(3, (minSpan + length - 1) / length)
                guard start + copies * length <= keys.count else { break }
                let phrase = keys[start..<(start + length)]
                let repeats = (1..<copies).allSatisfy {
                    keys[(start + $0 * length)..<(start + ($0 + 1) * length)].elementsEqual(phrase)
                }
                if repeats { return words[..<(start + length)].joined(separator: " ") }
            }
        }
        return text
    }
}

/// A recording transcribed while it is still being made. Once more than
/// `chunkSeconds` (after pauses are shortened) has arrived past the last cut,
/// the next piece is cut and decoded, the same cuts `Chunker.split` makes on
/// the whole clip, so the text matches. With `eagerCutSeconds`, a piece also
/// ends at a pause once it is that long, so what is left at the stop stays
/// short; that rest is decoded whole (`Chunker.splitAtStop`). Stopping leaves
/// only the last piece to decode, so the wait after stop no longer grows
/// with the length of the recording.
final class LiveTranscript {
    /// How often it checks for a full piece; a piece decodes in about 1 s.
    static let pollSeconds = 1.0

    private let transcriber: Transcriber
    private let chunker: Chunker
    private let audio: LiveAudio
    private let progress: (String) -> Void
    /// Log what was left at the stop and why (`logTimingDetails`).
    private let details: Bool
    private let timer: DispatchSourceTimer
    // Touched only on the transcriber's queue.
    private var cutter: LiveCutter
    private var decoded: Int { cutter.decoded }
    private var pieces: Pieces

    /// `chunker` is fixed at the start: a config reload mid-recording must
    /// not move cuts already made.
    fileprivate init(transcriber: Transcriber, chunker: Chunker, audio: LiveAudio, details: Bool = false,
                     progress: @escaping (String) -> Void) {
        self.details = details
        self.transcriber = transcriber
        self.chunker = chunker
        self.pieces = Pieces(chunker: chunker)
        self.cutter = LiveCutter(chunker: chunker)
        self.audio = audio
        self.progress = progress
        // On the model's queue: polls wait behind a decode instead of piling up.
        timer = DispatchSource.makeTimerSource(queue: transcriber.queue)
        timer.schedule(deadline: .now() + Self.pollSeconds, repeating: Self.pollSeconds, leeway: .milliseconds(250))
        timer.setEventHandler { [weak self] in self?.advance() }
        timer.resume()
    }

    deinit { timer.cancel() }

    /// Stops cutting pieces; a decode in flight still finishes.
    func stop() { timer.cancel() }

    /// Decodes what is left of `pcm` (the whole recording) and hands back the
    /// full text. Holds the model until `completion`, which runs on the
    /// transcriber's queue, returns.
    func finish(_ pcm: [Float], completion: @escaping (Result<String, Error>) -> Void) {
        stop()
        transcriber.hold()
        let asked = Date()
        transcriber.queue.async {
            defer { self.transcriber.release() }
            let t0 = Date()
            let waited = Int(t0.timeIntervalSince(asked) * 1000)
            if waited >= 50 { log("the last piece waited \(waited) ms for the model's queue") }
            let early = self.pieces.count
            var at = self.decoded
            let tail = at < pcm.count ? Array(pcm[at...]) : []
            let chunks = self.chunker.splitAtStop(tail).filter { !$0.isEmpty }
            if chunks.count == 1 {
                // The last seam, if not yet probed, is decoded along with the tail.
                self.pieces.takeLast(chunks[0], at: at, audio: LiveAudio(pcm).read, with: self.transcriber)
            } else {
                for (i, chunk) in chunks.enumerated() {
                    self.pieces.take(chunk, at: at, cut: i < chunks.count - 1, with: self.transcriber)
                    at += chunk.count
                }
            }
            self.pieces.probe(LiveAudio(pcm).read, done: true, with: self.transcriber)
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            log("transcribed \(seconds(pcm.count)) s of audio (\(seconds(self.pieces.fed)) s after pauses) in \(ms) ms after stop (\(self.pieces.summary), \(early) while recording)")
            completion(self.pieces.result)
            // After the text has gone: measuring never holds it up.
            if self.details {
                let left = self.decoded < pcm.count ? pcm[self.decoded...] : []
                let pause = self.chunker.longestEagerPause(left).map { "\(Int($0 * 1000)) ms" } ?? "none"
                log("at stop: \(seconds(left.count)) s left to decode, \(self.pieces.earlyCuts) early cut\(self.pieces.earlyCuts == 1 ? "" : "s") while recording, longest pause past \(Int(self.chunker.eagerSeconds)) s in what was left \(pause)")
            }
        }
    }

    /// After the recording was cut back to sample `cut` (`Recorder.remove`):
    /// drops the pieces past it and the caption pieces past it. With `kept`,
    /// the caption's words left dark, what the cut leaves of the piece it
    /// fell in becomes a piece of those words and decoding resumes at the
    /// cut; without, decoding resumes from the last piece kept.
    /// The text so far goes to `progress` again, so what was saved no longer
    /// holds the words taken back. `before` runs at once, once no text from
    /// before this rewind can reach `progress` any more: where the saved
    /// text is let go (`Recovery.Take.rewind`), so it is never saved again
    /// stale, and the text after the rewind always comes after it.
    func rewind(to cut: Int, keeping kept: [Rewind.Word]? = nil, before: () -> Void = {}) {
        // Read now: by the time the queue gets to it, the recording may have
        // stopped and let its samples go.
        let window = Int(2 * max(chunker.maxSeconds, 30) * Double(chunker.rate))
        let from = max(0, cut - window)
        let samples = audio.read(from..<cut)
        pending.lock(); rewinds += 1; pending.unlock()
        before()
        transcriber.queue.async {
            // A caption with a piece that failed to decode showed less than was said: decode it all again.
            // Pieces decoded since the caption go either way: one may hold a word it showed grey.
            let caption = self.caption
            let threshold = { (start: Int) in self.chunker.threshold(samples.suffix(max(0, cut - max(start, from)))) }
            self.cutter.rewind(to: self.pieces.rewind(to: cut, keeping: kept, trusted: caption?.trustFrom.map { cut >= $0 } ?? false, captionFrom: caption?.from,
                                                      captionEnds: self.previewed.map(\.range.upperBound), threshold: threshold))
            self.caption = nil
            self.previewed.removeAll { $0.range.upperBound > cut }
            // Only once the last rewind asked for is in: an earlier one's text may hold what a later one took back.
            self.pending.lock()
            self.rewinds -= 1
            // Nothing decoded yet: the earlier take's saved text stays the last one.
            if self.rewinds == 0, !self.pieces.text.isEmpty { self.progress(self.pieces.text) }
            self.pending.unlock()
            log("rewound to \(seconds(cut)) s; \(self.pieces.count) piece\(self.pieces.count == 1 ? "" : "s") kept")
        }
    }

    /// What earlier captions decoded past the live pieces, in order and without
    /// gaps (nil text: no speech there), so the next caption decodes only what is new.
    private var previewed: [(range: Range<Int>, text: String?)] = []
    /// Rewinds asked for and not yet applied to the pieces: until they are,
    /// the text is not given to `progress`, which saves it, as it may hold
    /// words taken back. Guarded by `pending`.
    private var rewinds = 0
    private let pending = NSLock()

    /// The latest caption: where its live pieces ended, and where its words
    /// can be trusted from (`preview`). Cleared by a rewind, which changes the pieces.
    private var caption: (from: Int, trustFrom: Int?)?

    /// The caption pieces that can be used again from `start` up to `end`: those
    /// running on from `start` without a gap. The last of the latest caption is
    /// left out: it was cut where the take then ended, perhaps mid-word.
    static func reusable(_ previewed: [(range: Range<Int>, text: String?)], from start: Int, upTo end: Int)
        -> [(range: Range<Int>, text: String?)] {
        var out: [(range: Range<Int>, text: String?)] = [], at = start
        for p in previewed.dropLast() {
            if p.range.upperBound <= at { continue }
            guard p.range.lowerBound == at, p.range.upperBound <= end else { break }
            out.append(p)
            at = p.range.upperBound
        }
        return out
    }

    /// What was said up to sample `end`, piece by piece, for a rewind's
    /// caption: the pieces decoded so far, what earlier captions decoded, then
    /// the rest decoded now (kept for the next caption, not as live pieces:
    /// those are cut where they always are). Completion runs on the transcriber's queue.
    /// `trustFrom`: where its words stand for all that was said, from past the
    /// last live piece that failed (`Pieces.trustFrom`); nil when a piece of
    /// it failed to decode.
    func preview(upTo end: Int, completion: @escaping (_ spans: [(range: Range<Int>, text: String)], _ trustFrom: Int?) -> Void) {
        let asked = Date()
        transcriber.queue.async {
            let began = Date()
            var spans = self.pieces.spans
            let reused = LiveTranscript.reusable(self.previewed, from: self.decoded, upTo: end)
            var at = reused.last?.range.upperBound ?? self.decoded
            var fresh: [(range: Range<Int>, text: String?)] = []
            // Pieces past one that failed are shown but not kept for the next caption.
            var failed: Int?
            let rest = self.audio.read(at..<max(at, end))
            for chunk in self.chunker.split(rest) where !chunk.isEmpty {
                defer { at += chunk.count }
                let range = at..<(at + chunk.count)
                guard Silence.speechSeconds(chunk, rate: self.chunker.rate) >= Silence.minSpeechSeconds else {
                    fresh.append((range, nil)); continue
                }
                do {
                    let text = try self.transcriber.decode(self.chunker.squeeze(chunk))
                    // Cut short at a loop, or nothing from speech: its words may not be all that was said.
                    if self.transcriber.lastDecodeShort || text.isEmpty, failed == nil { failed = fresh.count }
                    fresh.append((range, text.isEmpty ? nil : text))
                } catch {
                    log("rewind caption piece failed: \(error)")
                    if failed == nil { failed = fresh.count }
                    fresh.append((range, nil))
                }
            }
            self.previewed = reused + fresh.prefix(failed ?? fresh.count)
            self.caption = (self.decoded, failed == nil ? self.pieces.trustFrom : nil)
            spans += (reused + fresh).compactMap { p in p.text.map { (p.range, $0) } }
            // How long the words took to come in: waiting behind a piece decoding, then decoding.
            if self.details {
                log("rewind caption: \(reused.count) piece\(reused.count == 1 ? "" : "s") reused, \(seconds(rest.count)) s decoded"
                    + " in \(Self.ms(Date().timeIntervalSince(asked))) ms (\(Self.ms(began.timeIntervalSince(asked))) ms waiting)"
                    + (failed != nil ? ", a piece failed" : self.caption?.trustFrom.map { $0 > 0 ? ", trusted past \(seconds($0)) s" : "" } ?? ""))
            }
            completion(spans, self.caption?.trustFrom)
        }
    }

    private static func ms(_ t: TimeInterval) -> Int { Int((t * 1000).rounded()) }

    private func advance() {
        let cut = cutter.next(audio)
        for piece in cut {
            pieces.take(piece.samples, at: piece.start, cut: true, early: piece.early, with: transcriber)
        }
        // Seams are probed while recording goes on, so stopping rarely waits on one.
        pieces.probe(audio.read, done: false, with: transcriber)
        if !cut.isEmpty {
            // Held across the save, so a rewind asked for meanwhile lets the saved text go after it.
            pending.lock()
            // Never an empty text: it would take the last transcript's place.
            if rewinds == 0, !pieces.text.isEmpty { progress(pieces.text) }
            pending.unlock()
        }
    }
}

/// Cuts full pieces off a recording as it arrives, where `Chunker.split`
/// cuts the whole clip. Keeps the audio past the last cut, so each look
/// copies only the samples that are new; a cut-back recording (`LiveAudio.cuts`)
/// is read afresh from the last cut.
struct LiveCutter {
    let chunker: Chunker
    /// Where the next piece starts in the recording.
    private(set) var decoded = 0
    /// Samples `decoded..<decoded + pending.count`.
    private var pending: [Float] = []
    private var cuts = 0
    /// `pending.count` when `firstCut` last found nothing in it.
    private var looked = 0

    init(chunker: Chunker) { self.chunker = chunker }

    /// The pieces that can be cut from what has arrived, each with where it
    /// starts in the recording, in order.
    mutating func next(_ audio: LiveAudio) -> [(start: Int, samples: [Float], early: Bool)] {
        let cutsBefore = audio.cuts()
        if cutsBefore != cuts { forget(cuts: cutsBefore) }
        let count = audio.count()
        if count < decoded + pending.count { forget(cuts: cutsBefore) }
        let have = decoded + pending.count
        if count > have { pending += audio.read(have..<count) }
        // Cut back while reading: what was copied may have moved; read afresh next time.
        guard audio.cuts() == cutsBefore else { forget(cuts: -1); return [] }
        // Nothing new since the last look: no cut can have appeared.
        guard pending.count > looked else { return [] }
        var out: [(start: Int, samples: [Float], early: Bool)] = []
        var start = 0
        while let (cut, early) = chunker.firstCutKind(pending[start...], final: false) {
            out.append((decoded + start, Array(pending[start..<cut]), early))
            start = cut
        }
        pending.removeFirst(start)
        decoded += start
        looked = pending.count
        return out
    }

    /// Decoding picks up at `start` (`Pieces.rewind`).
    mutating func rewind(to start: Int) {
        decoded = start
        forget(cuts: cuts)
    }

    private mutating func forget(cuts: Int) {
        pending = []
        looked = 0
        self.cuts = cuts
    }
}

/// Samples at 16 kHz as seconds, for the log.
private func seconds(_ samples: Int) -> String {
    String(format: "%.1f", Double(samples) / Recorder.targetRate)
}

enum HumError: Error, CustomStringConvertible {
    case modelMissing(String)
    case notLoaded
    case audio(String)
    /// No input device is connected.
    case noMicrophone

    var description: String {
        switch self {
        case .modelMissing(let p): return "model not found at \(p); run: hum setup"
        case .notLoaded: return "model not loaded"
        case .audio(let m): return "audio: \(m)"
        case .noMicrophone: return "no microphone connected"
        }
    }
}
