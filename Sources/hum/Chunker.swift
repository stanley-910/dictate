import Foundation

/// Splits long audio into pieces the model can decode in one pass, cutting
/// where the signal is quietest so a word is not sliced in half.
///
/// The limit is on what the model is fed, after `Silence.squeeze` shortens
/// the pauses: a piece with long pauses in it may span more than `maxSeconds`
/// of recording. Each cut is the user's pause, and every cut is a place the
/// model may end a sentence, so the fewer the better.
///
/// With `eagerSeconds` set, a piece also ends at the first real pause
/// (`eagerPause` of quiet) once it is that long, so a live recording keeps
/// decoding as it goes and what is left at the stop stays short.
struct Chunker {
    /// Frame length used to measure loudness (20 ms at 16 kHz).
    static let frameSeconds = Silence.frameSeconds
    /// Cuts land no earlier than this fraction of `maxSeconds` into a piece.
    static let earliestCut = 0.6

    /// Longest a piece may be once squeezed; 0 = never split.
    let maxSeconds: Double
    /// `Silence.squeeze`'s pause cap; 0 = pauses kept whole.
    let maxPause: Double
    let rate: Int
    /// Seconds of recording into a piece after which a pause ends it; 0 =
    /// only the `maxSeconds` cut.
    var eagerSeconds: Double = 0
    /// How much quiet counts as a pause for an early cut: longer than the
    /// gaps inside and between words.
    static let eagerPause = 0.3
    /// The pause that ends a piece early here: `eagerPause`, or a long one in Writing Mode.
    var pause = Chunker.eagerPause
    /// Writing Mode's: a pause to think, not the short gap between phrases. At 0.6 s
    /// a long take of prose still gets early cuts, so it is not all decoded at the stop.
    static let writingPause = 0.6
    /// The pause cap for a seam probe's audio and reach: `maxPause`, or with pauses
    /// kept whole (Writing Mode) the usual cap, so a probe across a long pause still
    /// reaches the words on its far side. It decides only the seam's punctuation.
    var probePause: Double { maxPause > 0 ? maxPause : Chunker.probePauseCap }
    static let probePauseCap = 0.6
    /// And at most this fraction of the loud frames' level (-6 dB), only so
    /// a start with hardly a quiet frame, whose room estimate is the voice
    /// itself, cannot call speech a pause. Lower would miss real pauses on a
    /// mic whose voice is only a few times the room's noise.
    static let eagerQuiet: Float = 0.5
    /// An early cut is made only once this much recording follows it, so a
    /// stop right after a pause decodes the rest whole instead of waiting on
    /// the piece just cut. A seam not yet probed at the stop is decoded along
    /// with the tail, in one pass (`Pieces.takeLast`).
    static let eagerAfter = 2.0

    var frame: Int { max(1, Int(Self.frameSeconds * Double(rate))) }
    private var maxFrames: Int { Int(maxSeconds * Double(rate)) / frame }
    private var minFrames: Int { Int(Double(maxFrames) * Self.earliestCut) }

    /// Frames at the start of a piece that set its room level. Never more
    /// than the earliest cut, so the level is known before the cut is made
    /// and is the same whether the piece is cut live or from the whole clip.
    var roomFrames: Int { maxSeconds > 0 ? minFrames : .max }

    func split(_ pcm: [Float]) -> [[Float]] {
        var pieces: [[Float]] = []
        var start = 0
        while let cut = firstCut(pcm[start...], final: true) {
            pieces.append(Array(pcm[start..<cut]))
            start = cut
        }
        pieces.append(Array(pcm[start...]))
        return pieces
    }

    /// Quiet for an early cut, from the piece's first `from` frames: by the
    /// room, and in any case under the voice: with hardly a quiet frame in
    /// the start, the room's estimate is the voice itself.
    private func eagerThreshold(_ pcm: ArraySlice<Float>, from: Int) -> Float {
        let start = Silence.levels(pcm, frame: frame, limit: from)
        guard !start.isEmpty else { return Silence.minimumRMS }
        let loud = start.sorted()[Int(Double(start.count - 1) * 0.9)]
        return min(Silence.threshold(start[...]), loud * Self.eagerQuiet)
    }

    /// The audio left when a live recording stops, in pieces: only the
    /// `maxSeconds` cuts. An early cut there would only add a piece and a
    /// probe to decode after the stop, one after another, so the rest is
    /// decoded whole. (Live, an early cut confirmed in the last moment before
    /// the stop is the one place live and whole-clip cuts can differ.)
    func splitAtStop(_ pcm: [Float]) -> [[Float]] {
        var whole = self
        whole.eagerSeconds = 0
        return whole.split(pcm)
    }

    /// The speech threshold `squeeze` uses for a piece.
    func threshold(_ piece: ArraySlice<Float>) -> Float {
        Silence.threshold(Silence.levels(piece, frame: frame, limit: roomFrames)[...])
    }

    /// The piece as the model gets it.
    func squeeze(_ piece: [Float]) -> [Float] {
        Silence.squeeze(piece, gaps: squeezeGaps(piece), rate: rate)
    }

    /// What `squeeze` takes out of the piece.
    func squeezeGaps(_ piece: [Float]) -> [Range<Int>] {
        Silence.squeezeGaps(piece, maxPause: maxPause, rate: rate, threshold: threshold(piece[...]))
    }

    /// Where the first piece of `pcm` ends (an index into its base array), or
    /// nil while it still fits in one piece. `final`: no more audio is coming.
    /// Audio still arriving gets the same cuts as the whole clip: an answer
    /// given before the end never changes as more comes.
    func firstCut(_ pcm: ArraySlice<Float>, final: Bool = false) -> Int? {
        firstCutKind(pcm, final: final)?.at
    }

    /// `firstCut`, and whether a pause made it (`eagerSeconds`).
    func firstCutKind(_ pcm: ArraySlice<Float>, final: Bool = false) -> (at: Int, early: Bool)? {
        guard maxSeconds > 0 else { return nil }
        let full = fullCut(pcm)
        // A pause ends the piece there instead once `eagerAfter` follows it,
        // but only if that came before the full cut was settled: once settled,
        // the full cut stands and decodes at once. Until either, wait.
        switch eagerCut(pcm, before: full?.settled) {
        case .cut(let at): return (at, true)
        case .waiting: return nil
        case .none: return full.map { ($0.cut, false) }
        }
    }

    /// The longest pause in `pcm` past `eagerSeconds`, by the quiet an early
    /// cut looks for, in seconds; nil when there is no such stretch to look
    /// at. For the log: why a piece was or was not cut early.
    func longestEagerPause(_ pcm: ArraySlice<Float>) -> Double? {
        guard eagerSeconds > 0 else { return nil }
        let from = Int(eagerSeconds * Double(rate)) / frame
        let end = pcm.count / frame
        guard end > from else { return nil }
        let threshold = eagerThreshold(pcm, from: from)
        var run = 0, longest = 0
        for f in from..<end {
            let at = pcm.startIndex + f * frame
            run = Silence.level(pcm[at..<(at + frame)]) <= threshold ? run + 1 : 0
            longest = max(longest, run)
        }
        return Double(longest) * Self.frameSeconds
    }

    enum Early: Equatable {
        case none
        /// A pause was found, but less than `eagerAfter` follows it so far.
        case waiting
        case cut(Int)
    }

    /// Where a pause ends the first piece of `pcm` early: the middle of the
    /// first `eagerPause` of quiet that starts at least `eagerSeconds` in,
    /// confirmed by `eagerAfter` of audio after it, all before frame `before`
    /// (where the full cut was settled). Quiet is set by the room in the
    /// piece's first `eagerSeconds`, so it is known before any such cut.
    func eagerCut(_ pcm: ArraySlice<Float>, before: Int? = nil) -> Early {
        guard eagerSeconds > 0 else { return .none }
        let from = Int(eagerSeconds * Double(rate)) / frame
        let need = max(1, Int((pause / Self.frameSeconds).rounded()))
        let end = min(pcm.count / frame, before ?? .max)
        // What a cut can be confirmed by: the audio so far, or up to where the full cut settled.
        let heard = before.map { min(pcm.endIndex, pcm.startIndex + $0 * frame) } ?? pcm.endIndex
        guard end >= from + need else { return .none }
        let threshold = eagerThreshold(pcm, from: from)
        var run = 0
        for f in from..<end {
            let at = pcm.startIndex + f * frame
            run = Silence.level(pcm[at..<(at + frame)]) <= threshold ? run + 1 : 0
            if run == need {
                let at = pcm.startIndex + (f + 1 - need) * frame + need * frame / 2
                guard heard - at >= Int(Self.eagerAfter * Double(rate)) else { return before == nil ? .waiting : .none }
                return .cut(at)
            }
        }
        return .none
    }

    /// The `maxSeconds` cut, and the frame whose arrival settled it (an
    /// early cut must be found before then); nil while it is not settled.
    private func fullCut(_ pcm: ArraySlice<Float>) -> (cut: Int, settled: Int)? {
        let maxFrames = self.maxFrames
        // Squeezing only shortens, so nothing under the limit raw needs a cut.
        guard pcm.count > maxFrames * frame else { return nil }
        let room = Silence.levels(pcm, frame: frame, limit: roomFrames)
        guard room.count == roomFrames else { return nil }
        var kept = Silence.Kept(threshold: Silence.threshold(room[...]), maxPause: maxPause)
        // Frames are measured from the piece's start, as `squeeze` measures them.
        var levels: [Float] = []
        var keptBefore: [Int] = []  // frames fed before frame f
        var f = 0
        while kept.frames <= maxFrames {
            let at = pcm.startIndex + f * frame
            guard at + frame <= pcm.endIndex else { return nil }  // not past the limit yet
            let level = f < room.count ? room[f] : Silence.level(pcm[at..<(at + frame)])
            keptBefore.append(kept.frames)
            levels.append(level)
            kept.add(level)
            f += 1
        }
        // A cut in frame f feeds keptBefore[f] frames and half of f.
        let candidates = levels.indices.filter { keptBefore[$0] >= minFrames && keptBefore[$0] < maxFrames }
        guard let best = Self.quietest(candidates, levels: levels) else { return nil }
        return (pcm.startIndex + best * frame + frame / 2, f)
    }

    /// A seam probe takes this much fed audio from each side of a cut, ending
    /// at the quietest point in the range.
    static let probeSide = 3.0...5.0
    /// And never reaches more than this much recording from the cut.
    static let probeLimit = 15.0

    /// How far a probe reaches from a cut into `side`, the audio leading away
    /// from it (reversed for the audio before the cut), in samples. Quiet is
    /// by `threshold`, the room of the piece before the cut. nil until
    /// enough has arrived to tell; `complete` when no more is coming. Never
    /// depends on audio past the point it returns.
    func probeReach(_ side: [Float], threshold: Float, complete: Bool) -> Int? {
        let limit = Int(Self.probeLimit * Double(rate))
        let side = side.prefix(limit)
        let complete = complete || side.count == limit
        let fps = 1 / Self.frameSeconds
        let least = Int(Self.probeSide.lowerBound * fps), most = Int(Self.probeSide.upperBound * fps)
        var kept = Silence.Kept(threshold: threshold, maxPause: probePause)
        var levels: [Float] = []
        var keptBefore: [Int] = []
        while kept.frames <= most {
            let at = levels.count * frame
            guard at + frame <= side.count else {
                guard complete else { return nil }
                break
            }
            keptBefore.append(kept.frames)
            levels.append(Silence.level(side[at..<(at + frame)]))
            kept.add(levels[levels.count - 1])
        }
        let candidates = levels.indices.filter { keptBefore[$0] >= least && keptBefore[$0] < most }
        guard let best = Self.quietest(candidates, levels: levels) else { return side.count }
        return best * frame + frame / 2
    }

    /// Where to halve a piece the model could not decode: the quietest point in
    /// its middle third, so neither half is much shorter than the other.
    static func middleCut(_ pcm: [Float], rate: Int) -> Int {
        let frame = max(1, Int(frameSeconds * Double(rate)))
        var best = pcm.count * 2 / 3
        var bestEnergy = Float.greatestFiniteMagnitude
        var i = pcm.count / 3
        while i + frame <= pcm.count * 2 / 3 {
            var e: Float = 0
            for v in pcm[i..<(i + frame)] { e += v * v }
            if e <= bestEnergy { bestEnergy = e; best = i + frame / 2 }
            i += frame
        }
        return best
    }

    /// The lowest-energy frame among `frames`. Ties go to the later frame so
    /// pieces stay as long as they can.
    static func quietest(_ frames: [Int], levels: [Float]) -> Int? {
        var best: Int?
        var bestLevel = Float.greatestFiniteMagnitude
        for f in frames where levels[f] <= bestLevel {
            best = f
            bestLevel = levels[f]
        }
        return best
    }
}

extension Chunker {
    init(config: Config) {
        // Writing Mode: pauses kept whole, and a piece ends early only at a long pause.
        self.init(maxSeconds: config.chunkSeconds, maxPause: config.writingMode ? 0 : config.maxPauseSeconds,
                  rate: Int(Recorder.targetRate), eagerSeconds: config.eagerCutSeconds)
        if config.writingMode { pause = Chunker.writingPause }
    }
}
