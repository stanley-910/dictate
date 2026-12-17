import Foundation
import Testing
@testable import hum
import TranscribeCpp

/// Signals made here rather than fixtures: the gate and the cuts depend only
/// on levels.
struct AudioTests {
    static let rate = 16_000

    /// A tone at `amplitude` for `seconds`.
    static func tone(_ seconds: Double, amplitude: Float, hz: Float = 220) -> [Float] {
        let step = 2 * Float.pi * hz / Float(rate)
        return (0..<Int(seconds * Double(rate))).map { (k: Int) -> Float in amplitude * sinf(step * Float(k)) }
    }

    static func noise(_ seconds: Double, amplitude: Float) -> [Float] {
        var g = SystemRandomNumberGenerator()
        return (0..<Int(seconds * Double(rate))).map { _ in Float.random(in: -amplitude...amplitude, using: &g) }
    }

    /// The quiet at the end runs from the last speech to the end of the clip.
    @Test func quietAtEndMeasuresFromTheLastSpeech() {
        let room = Self.noise(1, amplitude: 0.001)
        let speech = Self.tone(1, amplitude: 0.2)
        #expect(abs(Silence.quietAtEnd(room + speech + Self.noise(0.6, amplitude: 0.001), rate: Self.rate) - 0.6) <= 0.04)
        #expect(Silence.quietAtEnd(room + speech, rate: Self.rate) <= 0.02)
        // Nothing above the room: all of it is quiet.
        #expect(Silence.quietAtEnd([Float](repeating: 0, count: 2 * Self.rate), rate: Self.rate) == 2)
        #expect(Silence.quietAtEnd([], rate: Self.rate) == 0)
    }

    @Test func silenceHasNoSpeech() {
        #expect(Silence.speechSeconds([Float](repeating: 0, count: 3 * Self.rate), rate: Self.rate) == 0)
    }

    @Test func roomNoiseHasNoSpeech() {
        #expect(Silence.speechSeconds(Self.noise(3, amplitude: 0.004), rate: Self.rate) < Silence.minSpeechSeconds)
    }

    @Test func clicksAreNotSpeech() {
        var pcm = Self.noise(5, amplitude: 0.002)
        // Ten 20 ms clicks, each inside one 100 ms block.
        for k in 0..<10 {
            let at = k * Self.rate / 2 + 400
            for j in 0..<320 { pcm[at + j] = 0.5 }
        }
        #expect(Silence.speechSeconds(pcm, rate: Self.rate) < Silence.minSpeechSeconds)
    }

    /// A soft voice on the MacBook mic in a quiet room or at a low input
    /// volume: room 0.0007, speech 0.004-0.010 (2026-12-17), under the 0.01
    /// `hum listen` holds speech to. It counts; the room alone does not.
    @Test func softSpeechInAQuietRoomCounts() {
        let room = { (s: Double) in Self.noise(s, amplitude: 0.0012) }
        let soft = Self.tone(1.5, amplitude: 0.0085, hz: 300)
        #expect(Silence.speechSeconds(room(1) + soft + room(1), rate: Self.rate) >= 1)
        #expect(Silence.speechSeconds(room(3.5), rate: Self.rate) < Silence.minSpeechSeconds)
    }

    @Test func speechCounts() {
        let pcm = Self.noise(1, amplitude: 0.002) + Self.tone(1, amplitude: 0.1) + Self.noise(1, amplitude: 0.002)
        let s = Silence.speechSeconds(pcm, rate: Self.rate)
        #expect(s > 0.8 && s < 1.2)
    }

    /// A fan or a desk hum at ten times a quiet room, as the built-in mic
    /// recorded it under a voice no louder than the hum.
    static func rumble(_ seconds: Double) -> [Float] {
        zip(tone(seconds, amplitude: 0.028, hz: 60), noise(seconds, amplitude: 0.004)).map(+)
    }

    @Test func aVoiceUnderRumbleCounts() {
        var pcm = Self.rumble(6)
        for (i, v) in Self.tone(1, amplitude: 0.02, hz: 700).enumerated() { pcm[2 * Self.rate + i] += v }
        // Hidden from the plain rule: nothing is 2.5 times the room.
        #expect(Silence.speechSeconds(pcm, rate: Self.rate) >= 0.8)
    }

    @Test func rumbleAloneHasNoSpeech() {
        #expect(Silence.speechSeconds(Self.rumble(6), rate: Self.rate) < Silence.minSpeechSeconds)
    }

    @Test func aClickUnderRumbleIsNotSpeech() {
        var pcm = Self.rumble(6)
        for (i, v) in Self.tone(0.05, amplitude: 0.3, hz: 2000).enumerated() { pcm[2 * Self.rate + 800 + i] += v }
        #expect(Silence.speechSeconds(pcm, rate: Self.rate) < Silence.minSpeechSeconds)
    }

    @Test func speechFromEndToEndCounts() {
        // Talking the whole clip: the quietest tenth is speech, not room.
        #expect(Silence.speechSeconds(Self.tone(3, amplitude: 0.1), rate: Self.rate) > 2)
    }

    @Test func chunkerCutsInTheGap() {
        // 20 s loud, a quiet gap at 22-23 s, then loud: a 30 s limit cuts there.
        let pcm = Self.tone(22, amplitude: 0.1) + [Float](repeating: 0, count: Self.rate) + Self.tone(20, amplitude: 0.1)
        let pieces = Chunker(maxSeconds: 30, maxPause: 0, rate: Self.rate).split(pcm)
        #expect(pieces.count == 2)
        #expect(pieces.map(\.count).reduce(0, +) == pcm.count)
        let cut = Double(pieces[0].count) / Double(Self.rate)
        #expect(cut > 22 && cut < 23)
    }

    /// With an early cut, a piece ends at the first 0.3 s pause past 8 s:
    /// not at an earlier pause, not at a shorter gap.
    @Test func eagerCutEndsAtTheFirstPauseAfterItsStart() {
        let room = { (s: Double) in AudioTests.noise(s, amplitude: 0.002) }
        let pcm = Self.tone(5, amplitude: 0.1) + room(0.5) + Self.tone(4, amplitude: 0.1) + room(0.15)
            + Self.tone(1, amplitude: 0.1) + room(0.6) + Self.tone(6, amplitude: 0.1)
        let eager = Chunker(maxSeconds: 30, maxPause: 0.6, rate: Self.rate, eagerSeconds: 8)
        let pieces = eager.split(pcm)
        #expect(pieces.count == 2)
        #expect(pieces.map(\.count).reduce(0, +) == pcm.count)
        // In the 0.6 s pause from 10.65 s, at the middle of its first 0.3 s.
        let cut = Double(pieces[0].count) / Double(Self.rate)
        #expect(abs(cut - 10.8) < 0.03)
        // Off, the same audio is one piece.
        #expect(Chunker(maxSeconds: 30, maxPause: 0.6, rate: Self.rate).split(pcm).count == 1)
    }

    /// A voice only about four times the room's noise, as on a laptop mic,
    /// still has its pauses found.
    @Test func eagerCutFindsPausesOnANoisyMic() {
        var g = Seeded(5)
        let room = { (s: Double) in (0..<Int(s * Double(Self.rate))).map { _ in Float.random(in: -0.006...0.006, using: &g) } }
        let voice = { (s: Double) in Self.tone(s, amplitude: 0.02).map { $0 + Float.random(in: -0.006...0.006, using: &g) } }
        var pcm: [Float] = []
        for _ in 0..<5 { pcm += voice(1.4) + room(0.25) }  // 8.25 s, gaps too short to cut at
        pcm += voice(1.5) + room(0.5) + voice(6)
        let pieces = Chunker(maxSeconds: 30, maxPause: 0.6, rate: Self.rate, eagerSeconds: 8).split(pcm)
        #expect(pieces.count == 2)
        let cut = Double(pieces[0].count) / Double(Self.rate)
        #expect(abs(cut - 9.9) < 0.05)
    }

    /// Each cut says whether a pause made it; the longest pause past the
    /// start is measured by the same quiet.
    @Test func cutKindAndLongestPause() {
        let room = { (s: Double) in AudioTests.noise(s, amplitude: 0.002) }
        let pcm = Self.tone(9, amplitude: 0.1) + room(0.5) + Self.tone(6, amplitude: 0.1)
        let chunker = Chunker(maxSeconds: 30, maxPause: 0.6, rate: Self.rate, eagerSeconds: 8)
        #expect(chunker.firstCutKind(pcm[...])?.early == true)
        #expect(abs((chunker.longestEagerPause(pcm[...]) ?? 0) - 0.5) <= 0.04)
        #expect(chunker.longestEagerPause(Self.tone(5, amplitude: 0.1)[...]) == nil)
        let full = Self.speech(70, talk: 0.4...1.2, pause: 0.12...0.25, seed: 2)
        #expect(chunker.firstCutKind(full[...])?.early == false)
    }

    /// A pause too near the end makes no cut: the stop would leave two
    /// pieces and a probe to decode. Arriving, it waits until it can tell.
    @Test func eagerCutWaitsForAudioAfterIt() {
        let room = { (s: Double) in AudioTests.noise(s, amplitude: 0.002) }
        let head = Self.tone(9, amplitude: 0.1) + room(0.5)
        let chunker = Chunker(maxSeconds: 30, maxPause: 0.6, rate: Self.rate, eagerSeconds: 8)
        #expect(chunker.split(head + Self.tone(1, amplitude: 0.1)).count == 1)
        #expect(chunker.firstCut((head + Self.tone(1, amplitude: 0.1))[...]) == nil)
        #expect(chunker.eagerCut((head + Self.tone(1, amplitude: 0.1))[...]) == .waiting)
        #expect(chunker.split(head + Self.tone(2.5, amplitude: 0.1)).count == 2)
        // What is left at a stop is decoded whole: an early cut there saves nothing.
        #expect(chunker.splitAtStop(head + Self.tone(2.5, amplitude: 0.1)).count == 1)
        let long = Self.tone(45, amplitude: 0.1) + room(0.5) + Self.tone(45, amplitude: 0.1)
        #expect(chunker.splitAtStop(long) == Chunker(maxSeconds: 30, maxPause: 0.6, rate: Self.rate).split(long))
    }

    /// A pause just before the full cut settles cannot hold that cut up: the
    /// full cut is made as soon as it is settled, live and on the whole clip.
    @Test func aLatePauseDoesNotHoldUpTheFullCut() {
        let room = { (s: Double) in AudioTests.noise(s, amplitude: 0.002) }
        let pcm = Self.speech(29, talk: 0.4...1.2, pause: 0.12...0.25, seed: 2) + room(0.5)
            + Self.speech(15, talk: 0.4...1.2, pause: 0.12...0.25, seed: 4)
        let chunker = Chunker(maxSeconds: 30, maxPause: 0.6, rate: Self.rate, eagerSeconds: 8)
        let plain = Chunker(maxSeconds: 30, maxPause: 0.6, rate: Self.rate)
        #expect(chunker.firstCutKind(pcm[...])?.early == false)
        #expect(chunker.split(pcm) == plain.split(pcm))
        // As the audio arrives: the cut comes when the plain one does, never later.
        for s in stride(from: 29.0, through: 44.0, by: 0.25) {
            let n = min(pcm.count, Int(s * Double(Self.rate)))
            #expect(chunker.firstCut(pcm[..<n]) == plain.firstCut(pcm[..<n]))
        }
    }

    /// With no pause, the full cut still comes; with no limit, nothing cuts.
    @Test func eagerCutFallsBackToTheFullCut() {
        // Talk with only short gaps, none a 0.3 s pause: the same pieces as without.
        let pcm = Self.speech(70, talk: 0.4...1.2, pause: 0.12...0.25, seed: 2)
        let pieces = Chunker(maxSeconds: 30, maxPause: 0.6, rate: Self.rate, eagerSeconds: 8).split(pcm)
        #expect(pieces.count >= 2)
        #expect(Double(pieces[0].count) / Double(Self.rate) > 18)
        #expect(pieces == Chunker(maxSeconds: 30, maxPause: 0.6, rate: Self.rate).split(pcm))
        // A pure tone never reads as a pause, however steady.
        #expect(Chunker(maxSeconds: 30, maxPause: 0, rate: Self.rate, eagerSeconds: 8).eagerCut(Self.tone(20, amplitude: 0.1)[...]) == .none)
        #expect(Chunker(maxSeconds: 0, maxPause: 0.6, rate: Self.rate, eagerSeconds: 8).split(pcm).count == 1)
    }

    /// Speech with pauses: no piece but the last runs much past its start
    /// before a pause ends it, so the last piece, the wait after stop, is short.
    @Test func eagerPiecesStayShort() {
        let pcm = Self.speech(120, talk: 0.5...4, pause: 0.1...1.5, seed: 3)
        let chunker = Chunker(maxSeconds: 30, maxPause: 0.6, rate: Self.rate, eagerSeconds: 8)
        let pieces = chunker.split(pcm)
        #expect(pieces.count >= 8)
        for piece in pieces.dropLast() {
            let s = Double(piece.count) / Double(Self.rate)
            #expect(s >= 8 && s < 13)
        }
    }

    @Test func shortAudioIsOnePiece() {
        #expect(Chunker(maxSeconds: 30, maxPause: 0.6, rate: Self.rate).split(Self.tone(5, amplitude: 0.1)).count == 1)
    }

    /// Talk in bursts of `talk` seconds with `pause` seconds of room noise
    /// between, for `seconds` in all; a seeded generator, so runs repeat.
    static func speech(_ seconds: Double, talk: ClosedRange<Double>, pause: ClosedRange<Double>, seed: UInt64 = 1) -> [Float] {
        var g = Seeded(seed)
        var pcm: [Float] = []
        while Double(pcm.count) < seconds * Double(rate) {
            let n = Int(Double.random(in: talk, using: &g) * Double(rate))
            let hz = Float.random(in: 150...300, using: &g)
            let step = 2 * Float.pi * hz / Float(rate)
            pcm += (0..<n).map { 0.1 * sinf(step * Float($0)) + Float.random(in: -0.002...0.002, using: &g) }
            pcm += (0..<Int(Double.random(in: pause, using: &g) * Double(rate))).map { _ in Float.random(in: -0.002...0.002, using: &g) }
        }
        return Array(pcm.prefix(Int(seconds * Double(rate))))
    }

    @Test func piecesAreCappedAfterPausesAreShortened() {
        // 2 s pauses squeeze to 0.6 s: 50 s of recording feeds the model about
        // 26 s, one piece. Kept whole, the pauses make it two.
        let pcm = Self.speech(50, talk: 1...1, pause: 2...2)
        #expect(Chunker(maxSeconds: 30, maxPause: 0.6, rate: Self.rate).split(pcm).count == 1)
        #expect(Chunker(maxSeconds: 30, maxPause: 0, rate: Self.rate).split(pcm).count == 2)
    }

    @Test(arguments: [0, 0.3, 0.6])
    func squeezedPiecesFit(maxPause: Double) {
        let chunker = Chunker(maxSeconds: 30, maxPause: maxPause, rate: Self.rate)
        let pcm = Self.speech(200, talk: 0.5...4, pause: 0.1...3)
        let pieces = chunker.split(pcm)
        #expect(pieces.count > 4)
        #expect(pieces.map(\.count).reduce(0, +) == pcm.count)
        for piece in pieces.dropLast() {
            let fed = Double(chunker.squeeze(piece).count) / Double(Self.rate)
            #expect(fed <= 30 && fed >= 30 * Chunker.earliestCut - 0.1)
        }
    }

    @Test(arguments: [(0.0, 0.0), (0.6, 0), (0, 8), (0.6, 8)])
    func liveCutsMatchSplit(maxPause: Double, eager: Double) {
        // `LiveTranscript` cuts audio as it arrives, a second at a time, and
        // splits what is left at stop; that must give the same pieces.
        let chunker = Chunker(maxSeconds: 30, maxPause: maxPause, rate: Self.rate, eagerSeconds: eager)
        let pcm = Self.speech(200, talk: 0.5...4, pause: 0.1...3, seed: 7)
        var live: [Int] = []
        var start = 0
        for now in stride(from: Self.rate, through: pcm.count, by: Self.rate) {
            while let cut = chunker.firstCut(pcm[start..<now]) { live.append(cut); start = cut }
        }
        while let cut = chunker.firstCut(pcm[start...], final: true) { live.append(cut); start = cut }
        var offline: [Int] = []
        var at = 0
        for piece in chunker.split(pcm).dropLast() { at += piece.count; offline.append(at) }
        #expect(live == offline)
        #expect(offline.count > 4)
    }

    @Test(arguments: [0, 0.6])
    func probeReachIsTheSameLiveAndOffline(maxPause: Double) {
        // Live, the probe's far side is measured while audio still arrives; it
        // must land where it would on the whole recording.
        let chunker = Chunker(maxSeconds: 30, maxPause: maxPause, rate: Self.rate)
        for seed in 1...5 as ClosedRange<UInt64> {
            let side = Self.speech(20, talk: 0.3...2, pause: 0.1...2.5, seed: seed)
            let threshold = chunker.threshold(side[...])
            let whole = chunker.probeReach(side, threshold: threshold, complete: true)
            var live: Int?
            for now in stride(from: 0, through: side.count, by: Self.rate / 2) where live == nil {
                live = chunker.probeReach(Array(side[..<now]), threshold: threshold, complete: false)
            }
            #expect(live == whole)
            // 3-5 s of fed audio: the reach is at least 3 s of recording, at most the limit.
            let reach = Double(whole ?? 0) / Double(Self.rate)
            #expect(reach >= 3 && reach <= Chunker.probeLimit)
            // As a probe is fed: pauses capped by `probePause`, which with pauses kept whole is still capped.
            let fed = Double(Silence.squeeze(Array(side.prefix(whole ?? 0)), maxPause: chunker.probePause, rate: Self.rate,
                                             threshold: threshold).count) / Double(Self.rate)
            #expect(fed > 2.5 && fed < 5.5)
        }
    }

    @Test func probeReachTakesAllOfAShortEnd() {
        let chunker = Chunker(maxSeconds: 30, maxPause: 0.6, rate: Self.rate)
        let side = Self.speech(2, talk: 1...1, pause: 0.5...0.5)
        #expect(chunker.probeReach(side, threshold: 0.01, complete: false) == nil)
        #expect(chunker.probeReach(side, threshold: 0.01, complete: true) == side.count)
    }

    @Test func squeezeJoinsWithoutAClick() {
        // The room hums at one level before the cut and another after: butted
        // together that is a 0.003 step; blended over 15 ms it is a slope.
        let hum = { (seconds: Double, level: Float) in [Float](repeating: level, count: Int(seconds * Double(Self.rate))) }
        let pcm = Self.tone(1, amplitude: 0.1) + hum(3, 0.0015) + hum(3, -0.0015) + Self.tone(1, amplitude: 0.1)
        let out = Silence.squeeze(pcm, maxPause: 1, rate: Self.rate)
        #expect(abs(out.count - 3 * Self.rate) <= 320)
        let pause = out[(Self.rate + 10)..<(2 * Self.rate - 10)]
        let step = zip(pause, pause.dropFirst()).map { abs($1 - $0) }.max() ?? 1
        #expect(step < 0.0003)
    }

    @Test func squeezeShortensLongPauses() {
        let pcm = Self.tone(1, amplitude: 0.1) + [Float](repeating: 0, count: 5 * Self.rate) + Self.tone(1, amplitude: 0.1)
        let out = Silence.squeeze(pcm, maxPause: 1, rate: Self.rate)
        let seconds = Double(out.count) / Double(Self.rate)
        #expect(seconds > 2.9 && seconds < 3.1)
    }
}

/// SplitMix64, so generated audio is the same on every run.
struct Seeded: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

struct LoopTests {
    @Test func cutsARunawayRepeat() {
        let start = "So here is what it said"
        let loop = Array(repeating: "about the people who are talking", count: 12).joined(separator: " ")
        #expect(Loop.cut(start + " " + loop) == start + " about the people who are talking")
    }

    @Test(arguments: ["No no no, not that one.", "very very very good", "ha ha ha ha ha ha"])
    func keepsShortRepeats(_ text: String) {
        #expect(Loop.cut(text) == text)
    }

    /// Both ways a decode stops short are retried in halves; other errors are not.
    @Test func stoppedShortRunsKeepTheirText() {
        #expect(Loop.partial(TranscribeError.outputTruncated(message: "", partial: nil)) == "")
        #expect(Loop.partial(TranscribeError.outputRepetition(message: "", partial: nil)) == "")
        #expect(Loop.partial(TranscribeError.aborted(message: "", partial: nil)) == nil)
        #expect(Loop.partial(TranscribeError.inputTooLong("")) == nil)
        #expect(Loop.partial(HumError.notLoaded) == nil)
    }
}

/// `LiveTranscript` reads the recording in bounded ranges (`LiveCutter`,
/// `Chunker.probeClip`); it must cut the same pieces and probe the same clips
/// as when it copied everything past the last cut on every look.
struct LiveReadTests {
    static let rate = AudioTests.rate

    /// A recording arriving a batch at a time, cut back as `Recorder.remove` does.
    final class Arriving {
        let source: [Float]
        var buffer: [Float] = []
        var cuts = 0
        var copied = 0
        private var next = 0
        init(_ source: [Float]) { self.source = source }

        var exhausted: Bool { next >= source.count }

        func arrive(_ n: Int) {
            let end = min(source.count, next + n)
            buffer += source[next..<end]
            next = end
        }

        func remove(_ range: Range<Int>) {
            buffer.removeSubrange(range.clamped(to: 0..<buffer.count))
            cuts += 1
        }

        /// What `LiveTranscript` read before: everything from `index` on.
        func recorded(from index: Int) -> [Float] {
            index < buffer.count ? Array(buffer[index...]) : []
        }

        var audio: LiveAudio {
            LiveAudio(count: { self.buffer.count }, read: {
                let out = Array(self.buffer[$0.clamped(to: 0..<self.buffer.count)])
                self.copied += out.count
                return out
            }, cuts: { self.cuts })
        }
    }

    /// The old `advance`: copy all past `decoded`, cut what fits.
    struct Old {
        let chunker: Chunker
        var decoded = 0
        mutating func advance(_ recorded: (Int) -> [Float]) -> [(start: Int, samples: [Float])] {
            let pending = recorded(decoded)
            var out: [(start: Int, samples: [Float])] = []
            var start = 0
            while let cut = chunker.firstCut(pending[start...]) {
                out.append((decoded, Array(pending[start..<cut])))
                decoded += cut - start
                start = cut
            }
            return out
        }
    }

    /// `Pieces.rewind`: the pieces a cut keeps, and where decoding picks up.
    static func rewind(_ pieces: inout [(start: Int, samples: [Float])], to cut: Int) -> Int {
        let ends = pieces.map { $0.start + $0.samples.count }
        pieces.removeSubrange(Rewind.kept(ends, cut: cut)...)
        return ends.prefix(pieces.count).last ?? 0
    }

    static func same(_ a: [(start: Int, samples: [Float])], _ b: [(start: Int, samples: [Float])]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.start == $1.start && $0.samples == $1.samples }
    }

    @Test(arguments: [(0.0, 0.0), (0.6, 0), (0.6, 8)])
    func cutsTheSamePiecesCopyingEachSampleOnce(maxPause: Double, eager: Double) {
        let chunker = Chunker(maxSeconds: 30, maxPause: maxPause, rate: Self.rate, eagerSeconds: eager)
        let pcm = AudioTests.speech(200, talk: 0.5...4, pause: 0.1...3, seed: 11)
        let rec = Arriving(pcm)
        var old = Old(chunker: chunker), cutter = LiveCutter(chunker: chunker)
        var oldPieces: [(start: Int, samples: [Float])] = [], newPieces = oldPieces
        var rng = Seeded(3)
        while !rec.exhausted {
            // Irregular looks: a busy queue makes some polls late.
            rec.arrive(Int(Double.random(in: 0.1...2.5, using: &rng) * Double(Self.rate)))
            oldPieces += old.advance(rec.recorded)
            newPieces += cutter.next(rec.audio).map { ($0.start, $0.samples) }
        }
        #expect(Self.same(oldPieces, newPieces))
        #expect(cutter.decoded == old.decoded)
        // The same as cutting the whole clip.
        let offline = chunker.split(pcm).dropLast()
        #expect(newPieces.map(\.samples) == Array(offline))
        #expect(newPieces.count > 4)
        // Each sample was copied once, not once a look.
        #expect(rec.copied == pcm.count)
    }

    @Test(arguments: [(0.0, 0.0), (0.6, 0), (0.6, 8)])
    func cutsTheSamePiecesAcrossRewinds(maxPause: Double, eager: Double) {
        let chunker = Chunker(maxSeconds: 30, maxPause: maxPause, rate: Self.rate, eagerSeconds: eager)
        let pcm = AudioTests.speech(240, talk: 0.5...4, pause: 0.1...3, seed: 5)
        let rec = Arriving(pcm)
        var old = Old(chunker: chunker), cutter = LiveCutter(chunker: chunker)
        var oldPieces: [(start: Int, samples: [Float])] = [], newPieces = oldPieces
        var rng = Seeded(9)
        var step = 0, rewinds = 0
        while !rec.exhausted {
            step += 1
            rec.arrive(Self.rate)
            oldPieces += old.advance(rec.recorded)
            newPieces += cutter.next(rec.audio).map { ($0.start, $0.samples) }
            // Now and then take back the last few seconds, sometimes past a cut.
            if step % 37 == 0 {
                let end = rec.buffer.count
                let cut = max(0, end - Int(Double.random(in: 2...40, using: &rng) * Double(Self.rate)))
                rec.remove(cut..<end)
                old.decoded = Self.rewind(&oldPieces, to: cut)
                cutter.rewind(to: Self.rewind(&newPieces, to: cut))
                rewinds += 1
            }
            #expect(Self.same(oldPieces, newPieces))
        }
        #expect(rewinds >= 5)
        #expect(cutter.decoded == old.decoded)
        #expect(Self.same(oldPieces, newPieces))
    }

    /// A cut back between the count and the read: what was copied is dropped
    /// and read afresh, never mixed.
    @Test func aCutDuringTheReadIsReadAfresh() {
        let chunker = Chunker(maxSeconds: 30, maxPause: 0.6, rate: Self.rate)
        let pcm = AudioTests.speech(120, talk: 0.5...4, pause: 0.1...3, seed: 2)
        let rec = Arriving(pcm)
        var cutter = LiveCutter(chunker: chunker)
        rec.arrive(20 * Self.rate)
        #expect(cutter.next(rec.audio).isEmpty)
        rec.arrive(40 * Self.rate)
        var cutNow = true
        let racing = LiveAudio(count: { rec.buffer.count }, read: { range in
            if cutNow { cutNow = false; rec.remove(10 * Self.rate..<15 * Self.rate) }
            return Array(rec.buffer[range.clamped(to: 0..<rec.buffer.count)])
        }, cuts: { rec.cuts })
        #expect(cutter.next(racing).isEmpty)
        rec.arrive(pcm.count)
        var old = Old(chunker: chunker)
        #expect(Self.same(cutter.next(rec.audio).map { ($0.start, $0.samples) }, old.advance(rec.recorded)))
    }

    /// The probe as it was: both sides copied whole, then measured.
    static func oldClip(_ chunker: Chunker, end: Int, threshold: Float,
                        _ audio: (Int, Int) -> [Float], done: Bool) -> [Float]? {
        let limit = Int(Chunker.probeLimit * Double(chunker.rate))
        let before = audio(max(0, end - limit), end)
        let after = audio(end, end + limit)
        guard let ahead = chunker.probeReach(after, threshold: threshold, complete: done),
              let back = chunker.probeReach(before.reversed(), threshold: threshold, complete: true)
        else { return nil }
        return Array(before.suffix(back) + after.prefix(ahead))
    }

    @Test(arguments: [0, 0.6])
    func probesTheSameClips(maxPause: Double) {
        let chunker = Chunker(maxSeconds: 30, maxPause: maxPause, rate: Self.rate)
        let pcm = AudioTests.speech(150, talk: 0.3...3, pause: 0.1...2.5, seed: 4)
        let pieces = chunker.split(pcm)
        #expect(pieces.count > 3)
        var end = 0
        for piece in pieces.dropLast() {
            end += piece.count
            let threshold = chunker.threshold(piece[...])
            let offline = chunker.probeClip(at: end, threshold: threshold, LiveAudio(pcm).read, done: true)
            let offlineOld = Self.oldClip(chunker, end: end, threshold: threshold,
                                          { Array(pcm[min($0, pcm.count)..<min($1, pcm.count)]) }, done: true)
            #expect(offline != nil && offline == offlineOld)
            // Live: looked at each second as the audio arrives.
            let rec = Arriving(pcm)
            rec.arrive(end)
            var live: [Float]?
            while live == nil {
                rec.arrive(Self.rate)
                let done = rec.buffer.count == pcm.count
                live = chunker.probeClip(at: end, threshold: threshold, rec.audio.read, done: done)
                let old = Self.oldClip(chunker, end: end, threshold: threshold,
                                       { from, to in Array(rec.recorded(from: from).prefix(to - from)) }, done: done)
                #expect(live == old)
            }
            #expect(live == offline)
        }
    }

    @Test func aFinishedClipReadsClamped() {
        let audio = LiveAudio([1, 2, 3])
        #expect(audio.count() == 3)
        #expect(audio.read(1..<10) == [2, 3])
        #expect(audio.read(5..<9) == [])
        #expect(audio.cuts() == 0)
    }
}
