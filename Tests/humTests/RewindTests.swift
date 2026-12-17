import Foundation
import Testing
@testable import hum

/// Where a rewind's cut may land, and what it keeps.
struct RewindTests {
    /// Four words 20 points wide with 4 between, their middles at 100...400 of 500 samples.
    static let caption = Rewind.Caption((0..<4).map { Rewind.Word(text: "w", start: $0 * 100 + 50, end: $0 * 100 + 150) },
                                        widths: [20, 20, 20, 20], space: 4, end: 500)

    @Test func captionLayout() {
        let c = RewindTests.caption
        #expect(c.starts == [0, 24, 48, 72])
        #expect(c.width == 92)
        // A word is kept when its middle is left of the line.
        #expect([0, 100, 101, 250, 400, 401, 500].map(c.kept) == [0, 0, 1, 2, 3, 4, 4])
    }

    /// The line's place in the row has no steps: word middles map to word
    /// middles, evenly between, and the take's ends to the row's ends.
    @Test func captionPlaceIsContinuous() {
        let c = RewindTests.caption
        #expect(c.place(line: 0) == 0)
        #expect(c.place(line: 100) == 10)
        #expect(c.place(line: 150) == 22)
        #expect(c.place(line: 200) == 34)
        #expect(c.place(line: 400) == 82)
        #expect(c.place(line: 500) == 92)
        var last: CGFloat = -1
        for line in stride(from: 0, through: 500, by: 5) {
            let x = c.place(line: line)
            #expect(x >= last && x - last <= 1.3)
            last = x
        }
    }

    @Test func captionMovesOnlyPastItsEdge() {
        let c = RewindTests.caption
        // It fits: it ends at the right whatever the line does.
        for line in [0, 250, 500] { #expect(c.origin(line: line, left: 0, right: 200, lead: 30) == 108) }
        // Too long for a view 60 wide: at rest its end shows.
        #expect(c.origin(line: 500, left: 0, right: 60, lead: 30) == -32)
        // Still while the line's place is further than the lead from the left edge.
        #expect(c.origin(line: 350, left: 0, right: 60, lead: 30) == -32)
        // Then it slides, keeping the lead of kept words in view,
        #expect(c.origin(line: 200, left: 0, right: 60, lead: 30) == -4)
        // and stops once its start shows.
        #expect(c.origin(line: 100, left: 0, right: 60, lead: 30) == 0)
        #expect(c.origin(line: 0, left: 0, right: 60, lead: 30) == 0)
    }

    static let rate = AudioTests.rate
    static func quiet(_ seconds: Double) -> [Float] { AudioTests.noise(seconds, amplitude: 0.001) }
    static func talk(_ seconds: Double) -> [Float] { AudioTests.tone(seconds, amplitude: 0.2) }

    @Test func stopsAreStartPausesAndEnd() {
        // Lead-in, phrase, 0.6 s pause, phrase, 1 s pause, phrase.
        let pcm = Self.quiet(0.5) + Self.talk(1) + Self.quiet(0.6) + Self.talk(1) + Self.quiet(1) + Self.talk(1)
        let stops = Rewind.stops(pcm, rate: Self.rate)
        #expect(stops.count == 4)
        #expect(stops.first == 0)
        #expect(stops.last == pcm.count)
        // Each pause's stop sits just after the phrase before it ends.
        let tail = Int(Rewind.tailSeconds * Double(Self.rate))
        let firstPause = Int(1.5 * Double(Self.rate)), secondPause = Int(3.1 * Double(Self.rate))
        #expect(abs(stops[1] - (firstPause + tail)) <= 640)
        #expect(abs(stops[2] - (secondPause + tail)) <= 640)
    }

    @Test func gapsBetweenWordsAreNotStops() {
        let pcm = Self.talk(1) + Self.quiet(0.1) + Self.talk(1)
        #expect(Rewind.stops(pcm, rate: Self.rate) == [0, pcm.count])
    }

    @Test func shortPauseCutsInItsMiddle() {
        let pcm = Self.talk(1) + Self.quiet(0.26) + Self.talk(1)
        let stops = Rewind.stops(pcm, rate: Self.rate)
        #expect(stops.count == 3)
        let mid = Int(1.13 * Double(Self.rate))
        #expect(abs(stops[1] - mid) <= 640)
    }

    @Test func trailingSilenceIsTheEnd() {
        let pcm = Self.talk(1) + Self.quiet(2)
        #expect(Rewind.stops(pcm, rate: Self.rate) == [0, pcm.count])
    }

    @Test func nearestStop() {
        #expect(Rewind.nearest([0, 100, 500, 900], to: 320) == 500)
        #expect(Rewind.nearest([0, 100, 500, 900], to: 280) == 100)
        #expect(Rewind.nearest([0, 900], to: 900) == 900)
    }

    @Test func keptPiecesEndBeforeTheCut() {
        let ends = [100, 200, 300]
        #expect(Rewind.kept(ends, cut: 250) == 2)
        #expect(Rewind.kept(ends, cut: 200) == 2)
        #expect(Rewind.kept(ends, cut: 50) == 0)
        #expect(Rewind.kept(ends, cut: 400) == 3)
    }
}

extension RewindTests {
    static let frame = 320

    @Test func aNearbyPauseTakesTheCut() {
        let quarter = Int(0.2 * Double(Self.rate))
        #expect(Rewind.snap(10_000 + quarter, stops: [0, 10_000, 50_000], levels: [], frame: Self.frame, rate: Self.rate) == 10_000)
    }

    @Test func farFromAPauseTheCutGoesToTheQuietestFrameJustBefore() {
        var levels = [Float](repeating: 0.2, count: 100)
        levels[48] = 0.01  // 2 frames (40 ms) before the line
        levels[52] = 0.0   // quieter, but after the line
        levels[20] = 0.0   // quieter, but too far
        let cut = Rewind.snap(50 * Self.frame, stops: [0, 32_000], levels: levels, frame: Self.frame, rate: Self.rate)
        #expect(cut == 48 * Self.frame + Self.frame / 2)
    }

    /// Before the words are in, a pause just after the line does not take the
    /// cut: the line at the start of a short word followed by a pause snapped on
    /// to that pause and kept the word.
    @Test func theCutNeverSettlesAfterTheLine() {
        let line = 50 * Self.frame
        let after = line + Int(0.15 * Double(Self.rate))
        let levels = [Float](repeating: 0.2, count: 100)
        let cut = Rewind.snap(line, stops: [0, after, 32_000], levels: levels, frame: Self.frame, rate: Self.rate)
        #expect(cut <= line)
        #expect(line - cut <= Int(Rewind.nudgeSeconds * Double(Self.rate)))
        // A pause just before it still takes it.
        let before = line - Int(0.2 * Double(Self.rate))
        #expect(Rewind.snap(line, stops: [0, before, after, 32_000], levels: levels, frame: Self.frame, rate: Self.rate) == before)
    }

    @Test func theLineMovesSmoothlyAwayFromPauses() {
        // Talk throughout: each step of the line moves the cut, by no more than the nudge.
        let levels = (0..<500).map { Float(0.1 + 0.05 * sin(Double($0))) }
        let nudge = Int(Rewind.nudgeSeconds * Double(Self.rate))
        var cuts: [Int] = []
        for f in stride(from: 100, to: 400, by: 25) {
            let cut = Rewind.snap(f * Self.frame, stops: [0, 500 * Self.frame], levels: levels, frame: Self.frame, rate: Self.rate)
            #expect(abs(cut - f * Self.frame) <= nudge + Self.frame)
            cuts.append(cut)
        }
        #expect(cuts == cuts.sorted() && Set(cuts).count == cuts.count)
    }
}

extension RewindTests {
    @Test func wordsAreLaidAlongTheSpeechSkippingPauses() {
        let pcm = Self.quiet(0.5) + Self.talk(1) + Self.quiet(1) + Self.talk(1)
        let words = Rewind.place([(0..<pcm.count, "abcd efgh")], in: pcm, rate: Self.rate)
        #expect(words.map(\.text) == ["abcd", "efgh"])
        let second = Double(Self.rate)
        // The first word fills the first phrase, the second the second; neither sits in a pause.
        #expect(abs(Double(words[0].start) - 0.5 * second) < 0.05 * second)
        #expect(abs(Double(words[0].end) - 1.5 * second) < 0.05 * second)
        #expect(abs(Double(words[1].start) - 2.5 * second) < 0.05 * second)
        #expect(abs(Double(words[1].end) - 3.5 * second) < 0.05 * second)
    }

    @Test func longerWordsTakeLonger() {
        let pcm = Self.talk(2)
        let words = Rewind.place([(0..<pcm.count, "a extraordinary")], in: pcm, rate: Self.rate)
        #expect(words[0].end - words[0].start < (words[1].end - words[1].start) / 4)
        #expect(words[1].end == pcm.count)
    }

    @Test func piecesKeepTheirPlace() {
        let pcm = Self.talk(4)
        let half = pcm.count / 2
        let words = Rewind.place([(0..<half, "one"), (half..<pcm.count, "two")], in: pcm, rate: Self.rate)
        #expect(words[0].start == 0 && words[0].end == half)
        #expect(words[1].start == half && words[1].end == pcm.count)
    }

    /// A second rewind's caption uses what the first decoded: the pieces running on
    /// from the live ones, all but the last (cut where the take then ended).
    @Test func captionReusesEarlierDecodes() {
        let earlier: [(range: Range<Int>, text: String?)] = [(100..<200, "a"), (200..<300, nil), (300..<400, "b"), (400..<450, "c")]
        let r = LiveTranscript.reusable(earlier, from: 100, upTo: 1000)
        #expect(r.map(\.range) == [100..<200, 200..<300, 300..<400])
        // Live pieces since moved past some: the rest still runs on from there.
        #expect(LiveTranscript.reusable(earlier, from: 200, upTo: 1000).map(\.range) == [200..<300, 300..<400])
        // A gap (live pieces ending mid-piece) or a shorter take: none past it.
        #expect(LiveTranscript.reusable(earlier, from: 150, upTo: 1000).isEmpty)
        #expect(LiveTranscript.reusable(earlier, from: 100, upTo: 250).map(\.range) == [100..<200])
    }

    /// The line goes exactly where the fingers take it, sentence ends or not:
    /// passing one only reports it, for a tick. It never stops or holds there.
    @Test func sentenceEndsTickButNeverHoldTheLine() {
        let n = 16_000 * 10
        var e = WaveView.Edit([Float](repeating: 0.1, count: n), stops: [0], bars: 80)
        e.words = [Rewind.Word(text: "Hello", start: 0, end: n / 4), Rewind.Word(text: "there.", start: n / 4, end: n / 2),
                   Rewind.Word(text: "Again", start: n / 2, end: n * 3 / 4)]
        // Within the last sentence: no tick, and the line is where the fingers put it.
        let tick1 = e.scrub(-300, width: 1000)
        #expect(!tick1)
        #expect(abs(e.position - 0.7) < 0.0001)
        // Over the sentence end at half way: a tick, and the line carries on past it.
        let tick2 = e.scrub(-300, width: 1000)
        #expect(tick2)
        #expect(abs(e.position - 0.4) < 0.0001)
        // Small moves just past it go on freely; nothing holds the line.
        let tick3 = e.scrub(-10, width: 1000)
        #expect(!tick3)
        #expect(abs(e.position - 0.39) < 0.0001)
        // Back over it the other way ticks too.
        let tick4 = e.scrub(200, width: 1000)
        #expect(tick4)
        #expect(abs(e.position - 0.59) < 0.0001)
    }

    /// Words estimated at 1.0–1.5 s ("the"), 1.62–2.1 s ("editing") and 2.1–2.5 s ("of"),
    /// talk throughout but for a dip at 1.52 s, where "editing" really starts:
    /// estimates run late.
    static func editing() -> (levels: [Float], words: [Rewind.Word], n: Int) {
        let rate = 16_000, n = 3 * rate
        var levels = [Float](repeating: 0.2, count: n / 320)
        levels[76] = 0.01  // 1.52 s
        levels[60] = 0.0   // 1.2 s: quieter, but inside "the", before its middle
        let s = { (t: Double) in Int(t * Double(rate)) }
        return (levels, [Rewind.Word(text: "the", start: s(1.0), end: s(1.5)),
                         Rewind.Word(text: "editing", start: s(1.62), end: s(2.1)),
                         Rewind.Word(text: "of", start: s(2.1), end: s(2.5))], n)
    }

    static func cut(_ t: Double, _ words: [Rewind.Word], _ levels: [Float], threshold: Float = 0.05) -> (at: Int, kept: Int) {
        Rewind.cut(Int(t * 16_000), words: words, stops: [0], levels: levels, threshold: threshold, frame: Self.frame, rate: 16_000)
    }

    /// With the words in, the cut goes to the gap before the first word the line
    /// greys, never inside it: greyed by its middle, a word was taken back while
    /// the cut kept its first half, and the model heard "edi" and kept "editing".
    @Test func theCutGoesToTheGapBeforeTheFirstGreyWord() {
        let (levels, words, _) = Self.editing()
        // The line just left of "editing"'s middle (1.86 s): it greys, and the cut is in the dip.
        let c = Self.cut(1.85, words, levels)
        #expect(c.kept == 1)
        #expect(c.at == 76 * Self.frame + Self.frame / 2)
        #expect(c.at <= words[1].start)
        // It holds still while the line moves within the word kept before and the one greyed.
        for t in [1.5, 1.62, 1.7] { #expect(Self.cut(t, words, levels) == c) }
        // With no gap under the room level it takes the quietest frame, after the kept word's middle.
        let flat = levels.map { $0 == 0.01 ? Float(0.15) : $0 }
        let q = Self.cut(1.85, words, flat)
        #expect(q.at == 76 * Self.frame + Self.frame / 2)
        #expect(Self.cut(1.85, words, flat, threshold: 0).kept == 1)
    }

    /// A word's place is estimated, and can run 0.3 s late: the real gap before
    /// it, even before the middle of the word kept ahead of it, takes the cut,
    /// rather than the quiet inside the grey word.
    @Test func aLateEstimateStillCutsInTheRealGap() {
        // Quiet to 0.4 s, "keep" to 0.6 s, a gap to 0.7 s, "both" to 1.5 s.
        var levels = [Float](repeating: 0.001, count: 100)
        for f in 20..<30 { levels[f] = 0.2 }
        for f in 35..<75 { levels[f] = 0.2 }
        let s = { (t: Double) in Int(t * 16_000) }
        let words = [Rewind.Word(text: "keep", start: s(0.4), end: s(0.85)), Rewind.Word(text: "both", start: s(1.0), end: s(1.5))]
        let c = Self.cut(1.1, words, levels)
        #expect(c.kept == 1)
        #expect((s(0.6)..<s(0.7)).contains(c.at))
    }

    /// Scrubbed to the start takes the lot, lead-in too; none grey keeps the last word whole.
    @Test func scrubbedToTheStartTakesItAllNoneGreyKeepsTheLastWord() {
        let (levels, words, _) = Self.editing()
        #expect(Self.cut(0, words, levels) == (0, 0))
        let none = Self.cut(2.4, words, levels)
        #expect(none.kept == 3 && none.at >= words[2].end)
    }

    /// The words shown grey are exactly the ones the cut takes, and the text it keeps
    /// is the words left dark.
    @Test func greyWordsAreWhatTheCutTakes() {
        let (_, words, n) = Self.editing()
        let pcm = (0..<n).map { i in Float(0.1 * sin(Double(i) * 0.05)) * (i / 3200 % 3 == 0 ? 0.01 : 1) }
        var e = WaveView.Edit(pcm, stops: [0, n], bars: 80)
        #expect(e.keptWords == 0 && e.keptText == nil)
        e.words = words
        #expect(e.keptText == words)
        for target in stride(from: 1.0, through: 0, by: -0.01) {
            e.scrub((CGFloat(target) - e.position) * 1000, width: 1000)
            let kept = e.keptWords
            #expect(e.keptText == Array(words.prefix(kept)))
            // Grey by the line, as the caption shows it.
            #expect(e.caption?.kept(line: e.line) == kept || e.position >= 1)
            // No grey word starts before the cut; every kept word does.
            #expect(words.dropFirst(kept).allSatisfy { $0.start >= e.cut })
            #expect(words.prefix(kept).allSatisfy { $0.start < e.cut })
        }
    }

    /// What a rewind keeps of the pieces: those over before the cut, and with the
    /// caption's words, only those the caption took as they are; the rest is the
    /// caption's pieces with their dark words, the last ending at the cut.
    @Test func aRewindKeepsTheCaptionsWords() {
        // An unsure caption: pieces decoded since it go too (one may hold a word it showed grey).
        #expect(Rewind.keep([10, 20, 30], cut: 35, captionFrom: 20, kept: nil).pieces == 2)
        let w = { (t: String, s: Int) in Rewind.Word(text: t, start: s, end: s + 10) }
        let kept = [w("We", 10), w("could", 120), w("keep.", 210), w("Then", 330)]
        func keep(_ ends: [Int], _ cut: Int, _ from: Int?, _ captionEnds: [Int] = [], _ kept: [Rewind.Word]?) -> (Int, [String]?) {
            let k = Rewind.keep(ends, cut: cut, captionFrom: from, captionEnds: captionEnds, kept: kept)
            return (k.pieces, k.left.map { $0.map { "\($0.end):" + $0.words.map(\.text).joined(separator: " ") } })
        }
        // No caption: pieces over before the cut, the rest decoded again.
        #expect(keep([100, 200, 300], 250, nil, [], nil) == (2, nil))
        #expect(keep([100, 200, 300], 250, 200, [], nil) == (2, nil))
        // The caption took pieces up to 200 and decoded on from there in one piece.
        #expect(keep([100, 200], 350, 200, [400], kept) == (2, ["350:keep. Then"]))
        // A piece cut at 300 since the caption: dropped, its words come from the caption.
        #expect(keep([100, 200, 300], 350, 200, [400], kept) == (2, ["350:keep. Then"]))
        // The caption's own pieces stay apart, so the seam between them is still mended.
        #expect(keep([100], 350, 100, [300, 400], kept) == (1, ["300:could keep.", "350:Then"]))
        // A cut in quiet after a whole piece: nothing left to say there.
        #expect(keep([100, 200], 205, 200, [300], Array(kept.prefix(2))) == (2, ["205:"]))
        // Inside the first live piece.
        #expect(keep([100, 200], 50, 200, [300], Array(kept.prefix(1))) == (0, ["50:We"]))
        // A dark word placed past the cut is still kept.
        #expect(keep([100], 300, 100, [400], kept) == (1, ["300:could keep. Then"]))
        #expect(keep([100, 200], 200, 200, [300], kept) == (2, []))
    }

    /// A rewind probes again only the seams whose probe heard past the cut, and the
    /// last; one that stopped short keeps the word it put back.
    @Test func onlySeamsThatHeardPastTheCutAreProbedAgain() {
        #expect(Rewind.reprobed([13_000, nil, 19_000, 21_000, nil], cut: 20_000) == [3])
        #expect(Rewind.reprobed([13_000], cut: 20_000).isEmpty)
        #expect(Rewind.reprobed([], cut: 20_000).isEmpty)
    }

    /// A second rewind before its caption is in, cutting inside a piece the first
    /// made of a caption's words: it keeps that piece's words by the same rule,
    /// and never decodes its audio again, which may hold a word the first took.
    @Test func aSecondRewindKeepsTheWordsOfTheFirst() {
        let w = { (t: String, s: Int, e: Int) in Rewind.Word(text: t, start: s, end: e) }
        // The first rewind left "Keep" (its audio still says "Keep both") as a piece 0..<19_200.
        let first = [w("Keep", 4_800, 11_200)]
        // The second cuts at 13_000, inside it, past "Keep"'s middle.
        let kept = Rewind.kept(first, line: 13_000)
        #expect(kept == first)
        let plan = Rewind.keep([19_200], cut: 13_000, captionFrom: 0, kept: kept)
        #expect(plan.pieces == 0)
        #expect(plan.left?.map { $0.words.map(\.text) } == [["Keep"]])
        // Before "Keep"'s middle it goes too.
        #expect(Rewind.kept(first, line: 7_000).isEmpty)
    }

    /// Pieces after rewinds, without a model: what a rewind leaves is the words
    /// shown dark, and a later rewind cuts such a piece by its words, never by
    /// decoding its audio (which may hold the start of a word taken back).
    @Test func piecesKeepTheWordsShownDark() {
        let chunker = Chunker(maxSeconds: 30, maxPause: 0, rate: 16_000)
        let w = { (t: String, s: Int, e: Int) in Rewind.Word(text: t, start: s, end: e) }
        let room = { (_: Int) in Silence.minimumRMS }
        // A cut in quiet after a whole piece: it runs on to the cut, keeping its words.
        var p = Pieces(chunker: chunker)
        p.add("We should.", end: 16_000)
        let dark = [w("We", 1_000, 6_000), w("should.", 6_000, 14_000)]
        #expect(p.rewind(to: 18_000, keeping: dark, captionFrom: 16_000, captionEnds: [30_000], threshold: room) == 18_000)
        #expect(p.count == 1 && p.text == "We should.")
        // A second rewind with no caption, inside it: cut by those words, not decoded again.
        #expect(p.rewind(to: 12_000, keeping: nil, captionFrom: nil, captionEnds: [], threshold: room) == 12_000)
        #expect(p.text == "We should.")
        #expect(p.rewind(to: 8_000, keeping: nil, captionFrom: nil, captionEnds: [], threshold: room) == 8_000)
        #expect(p.text == "We")

        // A piece made of a caption's words; an unsure caption later shows "keep" grey: it goes.
        var q = Pieces(chunker: chunker)
        #expect(q.rewind(to: 19_200, keeping: [w("Keep", 4_800, 11_200)], captionFrom: 0, captionEnds: [], threshold: room) == 19_200)
        #expect(q.text == "Keep")
        #expect(q.rewind(to: 13_000, keeping: [], captionFrom: nil, captionEnds: [], threshold: room) == 13_000)
        #expect(q.text == "")
        // Grey all of a words piece, with no caption: the decoded piece before it is not
        // stamped with no words, so a later cut in it decodes it again, losing nothing.
        var l = Pieces(chunker: chunker)
        l.add("We should.", end: 16_000)
        _ = l.rewind(to: 30_000, keeping: [w("We", 1_000, 6_000), w("should.", 6_000, 14_000), w("not", 17_000, 22_000)],
                     captionFrom: 16_000, captionEnds: [], threshold: room)
        #expect(l.text == "We should. not")
        _ = l.rewind(to: 17_000, keeping: nil, captionFrom: nil, captionEnds: [], threshold: room)
        #expect(l.text == "We should.")
        #expect(l.rewind(to: 8_000, keeping: nil, captionFrom: nil, captionEnds: [], threshold: room) == 0)
        // An unsure caption: its words are not kept, and pieces since it go too.
        var u = Pieces(chunker: chunker)
        u.add("One.", end: 10_000)
        u.add("Two.", end: 20_000)
        #expect(u.rewind(to: 25_000, keeping: [w("One.", 0, 9_000), w("Two.", 10_000, 19_000), w("Three", 21_000, 24_000)],
                         trusted: false, captionFrom: 10_000, captionEnds: [], threshold: room) == 10_000)
        #expect(u.text == "One.")
        // A decoded piece the cut falls in, with no sure caption: decoded again from its start.
        var r = Pieces(chunker: chunker)
        r.add("One.", end: 10_000)
        r.add("Two three.", end: 20_000)
        #expect(r.rewind(to: 15_000, keeping: [w("One.", 0, 9_000), w("Two", 10_000, 14_000)], captionFrom: nil, captionEnds: [], threshold: room) == 10_000)
        #expect(r.text == "One.")
    }

    /// A seam whose probe heard only audio before the cut keeps what it put back.
    @Test func anEarlierSeamKeepsItsRepair() {
        let chunker = Chunker(maxSeconds: 30, maxPause: 0, rate: 16_000)
        let w = { (t: String, s: Int, e: Int) in Rewind.Word(text: t, start: s, end: e) }
        var p = Pieces(chunker: chunker)
        p.add("We should.", end: 128_000, probe: "we should not ship this today", probeEnd: 192_000)
        p.add("Ship this today. And more.", end: 320_000)
        let dark = [w("Ship", 130_000, 150_000), w("this", 150_000, 170_000), w("today.", 170_000, 200_000)]
        _ = p.rewind(to: 288_000, keeping: dark, captionFrom: 320_000, captionEnds: [], threshold: { _ in Silence.minimumRMS })
        #expect(p.text.lowercased().contains("should not ship this today"))
    }

    /// After a rewind, what is said next mends onto the words kept, through the pieces.
    @Test func whatIsSaidNextMendsOntoARewind() {
        let chunker = Chunker(maxSeconds: 30, maxPause: 0, rate: 16_000)
        let w = { (t: String, s: Int, e: Int) in Rewind.Word(text: t, start: s, end: e) }
        var p = Pieces(chunker: chunker)
        let dark = [w("The", 0, 4_000), w("report", 4_000, 9_000), w("needs", 9_000, 13_000), w("more", 13_000, 17_000)]
        _ = p.rewind(to: 18_000, keeping: dark, captionFrom: 0, captionEnds: [], threshold: { _ in Silence.minimumRMS })
        p.setProbe("the report needs more revising of it.")
        p.add("Revising of it.", end: 40_000)
        #expect(p.text == "The report needs more revising of it.")
    }

    /// A first cut before a kept word's estimated middle: stored squeezed before
    /// that cut, the word is still kept by a second rewind that takes only quiet.
    @Test func aWordKeptStaysKeptByALaterCut() {
        let chunker = Chunker(maxSeconds: 30, maxPause: 0, rate: 16_000)
        let room = { (_: Int) in Silence.minimumRMS }
        var p = Pieces(chunker: chunker)
        // "Keep" estimated at 400–1000 ms (middle 700), cut at 650 ms.
        #expect(p.rewind(to: 10_400, keeping: [Rewind.Word(text: "Keep", start: 6_400, end: 16_000)], captionFrom: 0,
                         captionEnds: [], threshold: room) == 10_400)
        #expect(p.rewind(to: 10_080, keeping: nil, captionFrom: nil, captionEnds: [], threshold: room) == 10_080)
        #expect(p.text == "Keep")
        let squeezed = Rewind.within([Rewind.Word(text: "a", start: 5, end: 50), Rewind.Word(text: "b", start: 60, end: 90)], 0..<40)
        #expect(squeezed.map(\.start) == [5, 39] && squeezed.map(\.end) == [40, 40])
    }

    /// A probe reads no further back than a rewind's cut, where the audio may hold
    /// the start of a word taken back.
    @Test func aProbeStopsAtARewindsCut() {
        let chunker = Chunker(maxSeconds: 30, maxPause: 0, rate: 16_000)
        let pcm = Self.talk(3) + Self.quiet(1) + Self.talk(1) + Self.quiet(1)
        let audio = LiveAudio(pcm).read
        let end = 4 * 16_000
        let whole = chunker.probeClipReach(at: end, threshold: 0.01, audio, done: true)
        let floored = chunker.probeClipReach(at: end, threshold: 0.01, audio, done: true, floor: 2 * 16_000)
        #expect(whole != nil && floored != nil)
        #expect(floored!.clip.count < whole!.clip.count)
        #expect(floored!.clip.count - floored!.ahead <= 2 * 16_000)
        #expect(chunker.probeClip(at: end, threshold: 0.01, audio, done: true) == whole!.clip)
    }

    /// After a rewind, the speaker paused 5 s in room noise louder than the
    /// kept second measured (2026-12-17: "I want", pause, "to die"). The probe
    /// skips that pause and a click in it, so it hears what is said next and
    /// the seam can take the capital down; without that it heard only "I want".
    @Test func aProbeAfterARewindSkipsThePauseToTheNextWords() {
        let chunker = Chunker(maxSeconds: 30, maxPause: 0, rate: 16_000)
        let room = { AudioTests.noise($0, amplitude: 0.0045) }
        let click = AudioTests.tone(0.15, amplitude: 0.02)
        let pcm = Self.talk(1) + click + room(5) + Self.talk(0.7) + room(0.5)
        let end = 16_000, talkAt = Int(6.15 * 16_000)
        let audio = LiveAudio(pcm).read
        let plain = chunker.probeClipReach(at: end, threshold: Silence.minimumRMS, audio, done: true)!
        let resumed = chunker.probeClipReach(at: end, threshold: Silence.minimumRMS, audio, done: true, resuming: true)!
        #expect(end + plain.ahead < talkAt)
        #expect(end + resumed.ahead > talkAt + Int(0.7 * 16_000))
        #expect(Silence.speechSeconds(Array(resumed.clip.suffix(resumed.ahead)), rate: 16_000) >= 0.6)
        // The pause kept is the probe's, not five seconds of it.
        #expect(resumed.clip.count < end + Int(2.5 * 16_000))
        // While the pause goes on, it waits for the words.
        #expect(chunker.probeClipReach(at: end, threshold: Silence.minimumRMS, { audio($0.clamped(to: 0..<(5 * 16_000))) },
                                       done: false, resuming: true) == nil)
        // Talk resumed at once: nothing to skip.
        let straight = Self.talk(1) + Self.talk(4)
        let a = chunker.probeClipReach(at: end, threshold: 0.01, LiveAudio(straight).read, done: true)!
        let b = chunker.probeClipReach(at: end, threshold: 0.01, LiveAudio(straight).read, done: true, resuming: true)!
        #expect(a.clip == b.clip && a.ahead == b.ahead)
    }

    /// Words estimated with the same start (one given no length) cannot be cut
    /// apart: the second stays with the first, and nothing traps.
    @Test func wordsWithTheSameStartStayTogether() {
        let levels = [Float](repeating: 0.2, count: 100)
        for at in [0, 3200] {
            let words = [Rewind.Word(text: "I", start: at, end: at + 320), Rewind.Word(text: "agree.", start: at, end: at + 1280)]
            let c = Rewind.cut(at + 320, words: words, stops: [0], levels: levels, threshold: 0.05, frame: Self.frame, rate: 16_000)
            #expect(c.kept == 2 && c.at >= at + 1280)
            // All grey still takes both.
            let all = Rewind.cut(at, words: words, stops: [0, at], levels: levels, threshold: 0.05, frame: Self.frame, rate: 16_000)
            #expect(all.kept == 0 && all.at <= at)
        }
    }

    /// An estimate running late across a pause: the line, put in the real gap
    /// before the word, is where the search starts, so the word does not survive.
    @Test func aLineInTheRealGapIsHeard() {
        var levels = [Float](repeating: 0.001, count: 150)
        for f in 15..<46 { levels[f] = 0.2 }   // "We could keep" 0.30–0.92 s
        for f in 51..<60 { levels[f] = 0.2 }   // "both" 1.02–1.20 s
        for f in 90..<130 { levels[f] = 0.2 }  // "of them" 1.80–2.60 s
        let s = { (t: Double) in Int(t * 16_000) }
        let words = [Rewind.Word(text: "keep", start: s(0.8), end: s(1.2)), Rewind.Word(text: "both", start: s(1.8), end: s(2.1)),
                     Rewind.Word(text: "of", start: s(2.1), end: s(2.3))]
        let c = Self.cut(1.01, words, levels)
        #expect(c.kept == 1 && c.at < s(1.02))
    }

    /// With part of the caption failed to decode, or a live piece failed past
    /// where the cut lands, the words are not all that was said: the cut goes
    /// by the line and grey follows it. A failure before the cut changes nothing.
    @Test func anUnsureCaptionCutsByTheLine() {
        let (_, words, n) = Self.editing()
        var before = WaveView.Edit([Float](repeating: 0.1, count: n), stops: [0, n], bars: 80)
        before.trustFrom = 100
        before.words = words
        before.scrub(-380, width: 1000)
        var sure = WaveView.Edit([Float](repeating: 0.1, count: n), stops: [0, n], bars: 80)
        sure.words = words
        sure.scrub(-380, width: 1000)
        #expect(before.cut == sure.cut && before.keptWords == sure.keptWords)
        var past = WaveView.Edit([Float](repeating: 0.1, count: n), stops: [0, n], bars: 80)
        past.trustFrom = n
        past.words = words
        past.scrub(-380, width: 1000)
        #expect(past.cut <= past.line && past.cut < n && past.keptWords == past.caption?.kept(line: past.cut))
        var e = WaveView.Edit([Float](repeating: 0.1, count: n), stops: [0, n], bars: 80)
        e.trustFrom = nil
        e.words = words
        e.scrub(-380, width: 1000)
        #expect(e.cut <= e.line && e.line - e.cut <= Int(Rewind.nudgeSeconds * 16_000) + Self.frame)
        #expect(e.keptWords == e.caption?.kept(line: e.cut))
        #expect(e.keptText == Array(words.prefix(e.keptWords)))
    }

    /// Speech whose caption failed shows no words: the cut does not leap over it
    /// to the gap before the next word shown, far past the line.
    @Test func theCutDoesNotLeapOverSpeechWithNoCaption() {
        let levels = [Float](repeating: 0.2, count: 1000)
        let s = { (t: Double) in Int(t * 16_000) }
        let words = [Rewind.Word(text: "Before.", start: s(7), end: s(8)), Rewind.Word(text: "After.", start: s(16.2), end: s(17))]
        let c = Self.cut(10, words, levels)
        #expect(c.kept == 1 && c.at <= s(10))
    }

    /// A stop inside the grey word (one quiet frame) does not beat the real gap before it.
    @Test func theGapBeatsAStopInsideAWord() {
        var levels = [Float](repeating: 0.001, count: 100)
        for f in 20..<30 { levels[f] = 0.2 }
        for f in 35..<75 { levels[f] = 0.2 }
        levels[43] = 0.001
        let s = { (t: Double) in Int(t * 16_000) }
        let words = [Rewind.Word(text: "keep", start: s(0.4), end: s(0.85)), Rewind.Word(text: "both", start: s(1.0), end: s(1.5))]
        let c = Self.cut(1.1, words, levels)
        #expect((s(0.6)..<s(0.7)).contains(c.at))
    }

    /// With every word grey, audio before the first word shown stays unless the line
    /// goes back over it: it may be speech whose caption failed to decode.
    @Test func allGreyKeepsWhatCameBeforeTheFirstWordShown() {
        var levels = [Float](repeating: 0.2, count: 150)
        for f in 95..<100 { levels[f] = 0.001 }
        let words = [Rewind.Word(text: "Actually,", start: 2 * 16_000, end: Int(2.5 * 16_000)),
                     Rewind.Word(text: "tomorrow.", start: Int(2.5 * 16_000), end: 3 * 16_000)]
        let c = Self.cut(2.1, words, levels)
        #expect(c.kept == 0 && (Int(1.9 * 16_000)..<(2 * 16_000)).contains(c.at))
        #expect(Self.cut(0, words, levels) == (0, 0))
    }

    /// Opening and recording taking over again feel firmer than scrubbing, so the two can be told apart.
    @Test func openAndResumeKnockHarderThanScrubbing() {
        #expect(Rewind.Feel.open.taps.count > Rewind.Feel.sentence.taps.count)
        #expect(Rewind.Feel.resume.taps.count == Rewind.Feel.open.taps.count)
        #expect(Rewind.Feel.sentence.taps.map(\.pattern) == [.alignment])
        #expect(Rewind.Feel.open.taps.first?.pattern == .levelChange)
    }

    /// The knock after a rewind comes only when recording really takes over again.
    @Test func resumeKnocksOnlyWhileTheSameTakeRecords() {
        func k(resuming: Bool = true, shown: Bool = true, recording: Bool = true, sameTake: Bool = true, rewinding: Bool = false) -> Bool {
            Rewind.knocksOnResume(resuming: resuming, shown: shown, recording: recording, sameTake: sameTake, rewinding: rewinding)
        }
        #expect(k())
        // Closed because the take stopped, was cancelled or the pill hid: no knock.
        #expect(!k(resuming: false))
        // Cancelled during the bird's zoom back: hidden by the time it would knock.
        #expect(!k(shown: false))
        // Stopped and transcribing by then.
        #expect(!k(recording: false))
        // A new take, or a new rewind, began in between.
        #expect(!k(sameTake: false))
        #expect(!k(rewinding: true))
        // Near the time limit or with cancel armed the take still records: it knocks.
        #expect(Indicator.takeModes.isSuperset(of: [.recording, .armed, .ending]))
        #expect(!Indicator.takeModes.contains(.transcribing))
        // A take whose mic hears nothing does not say talk again: its gate is passed recording false.
        #expect(Indicator.takeModes.contains(.micIssue))
    }
}
