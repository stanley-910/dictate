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

    @Test func farFromAPauseTheCutGoesToTheQuietestFrameNearby() {
        var levels = [Float](repeating: 0.2, count: 100)
        levels[52] = 0.01  // 2 frames (40 ms) after the line
        levels[80] = 0.0   // quieter, but too far
        let cut = Rewind.snap(50 * Self.frame, stops: [0, 32_000], levels: levels, frame: Self.frame, rate: Self.rate)
        #expect(cut == 52 * Self.frame + Self.frame / 2)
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

    /// Scrubbing back, the line catches on a sentence end, holds while the fingers go a
    /// little further, then lets go; with no words yet it runs free.
    @Test func lineCatchesOnSentenceEnds() {
        let n = 16_000 * 10
        var e = WaveView.Edit([Float](repeating: 0.1, count: n), stops: [0], bars: 80)
        e.scrub(-50, width: 1000)
        #expect(abs(e.position - 0.95) < 0.0001)
        e.words = [Rewind.Word(text: "Hello", start: 0, end: n / 4), Rewind.Word(text: "there.", start: n / 4, end: n / 2),
                   Rewind.Word(text: "Again", start: n / 2, end: n * 3 / 4)]
        // Going back past the sentence end at half way: it stops there.
        let caught = e.scrub(-500, width: 1000)
        #expect(caught)
        #expect(e.position == 0.5)
        // Held until the fingers have gone a further `breakaway`.
        let again = e.scrub(-10, width: 1000)
        #expect(!again)
        #expect(e.position == 0.5)
        e = WaveView.Edit([Float](repeating: 0.1, count: n), stops: [0], bars: 80)
        e.words = [Rewind.Word(text: "there.", start: 0, end: n / 2)]
        e.scrub(-600, width: 1000)
        e.scrub(-10, width: 1000)
        #expect(e.position == 0.5)
        e.scrub(-10, width: 1000)
        #expect(e.position < 0.5 && e.caught == nil)
    }

    /// The words shown grey are the ones the cut takes: with the line just before a
    /// short word's middle, the cut snaps on to the pause after it and keeps it,
    /// so the word stays dark. Greying by the line showed it gone, then kept it.
    @Test func greyWordsFollowTheCutNotTheLine() {
        let rate = 16_000, n = rate * 10
        let pause = Int(4.2 * Double(rate))
        var e = WaveView.Edit([Float](repeating: 0.1, count: n), stops: [0, pause, n], bars: 80)
        e.words = [Rewind.Word(text: "lunch", start: 0, end: 4 * rate),
                   Rewind.Word(text: "on", start: 4 * rate, end: Int(4.1 * Double(rate))),
                   Rewind.Word(text: "Tuesday", start: Int(4.3 * Double(rate)), end: 6 * rate)]
        e.scrub(-600, width: 1000)
        #expect(e.line == 4 * rate)
        #expect(e.caption?.kept(line: e.line) == 1)
        #expect(e.cut == pause)
        #expect(e.keptWords == 2)
    }

    /// A time the model gives in squeezed audio maps back to the same moment in the take.
    @Test func squeezedTimesMapBackPastThePauses() {
        let pcm = Self.quiet(0.3) + Self.talk(1) + Self.quiet(1.5) + Self.talk(1)
        let gaps = Silence.squeezeGaps(pcm, maxPause: 0.3, rate: Self.rate)
        #expect(gaps.count == 1)
        let squeezed = Silence.squeeze(pcm, gaps: gaps, rate: Self.rate)
        #expect(squeezed == Silence.squeeze(pcm, maxPause: 0.3, rate: Self.rate))
        #expect(squeezed.count == pcm.count - gaps[0].count)
        // The second word starts 2.8 s into the take, 1.2 s sooner once squeezed.
        let second = Int(2.8 * Double(Self.rate))
        #expect(Silence.unsqueeze(second - gaps[0].count, gaps: gaps) == second)
        #expect(Silence.unsqueeze(Self.rate / 2, gaps: gaps) == Self.rate / 2)
        let back = second - gaps[0].count
        let heard: [(text: String, range: Range<Int>)] = [("lunch", Self.rate / 2..<Self.rate), ("Tuesday", back..<(back + Self.rate / 2))]
        let placed: [Rewind.Word] = Rewind.timed(heard, gaps: gaps, at: 1000)
        let starts: [Int] = placed.map { $0.start }
        #expect(starts == [1000 + Self.rate / 2, 1000 + second])
        #expect(placed.allSatisfy { $0.timed })
    }

    /// With timed words the cut lands between the last word kept and the first
    /// taken, however the snap fell: never inside a word, never past a grey one.
    @Test func theCutFallsBetweenTimedWords() {
        func w(_ t: String, _ a: Int, _ b: Int) -> Rewind.Word { Rewind.Word(text: t, start: a, end: b, timed: true) }
        let words = [w("lunch", 0, 100), w("on", 100, 140), w("Tuesday", 200, 300)]
        // Line before "on"'s middle: "on" is grey, so a snap into it is pulled back to its start.
        #expect(Rewind.between(words, line: 115, snapped: 130, end: 400) == 100)
        // Line past "on": the cut sits in the pause before "Tuesday", where it snapped.
        #expect(Rewind.between(words, line: 150, snapped: 170, end: 400) == 170)
        // A snap past "Tuesday"'s start is held at it.
        #expect(Rewind.between(words, line: 150, snapped: 230, end: 400) == 200)
        // Estimated words leave the snap alone.
        let guessed = words.map { Rewind.Word(text: $0.text, start: $0.start, end: $0.end) }
        #expect(Rewind.between(guessed, line: 115, snapped: 130, end: 400) == 130)
    }

    /// A piece the model timed keeps its words' places rather than an estimate.
    @Test func timedPiecesKeepTheirPlaces() {
        let pcm = Self.talk(2)
        let timed = [Rewind.Word(text: "a", start: 100, end: 200, timed: true), Rewind.Word(text: "b", start: 9000, end: 20_000, timed: true)]
        let words = Rewind.place([Rewind.Span(range: 0..<pcm.count, text: "a b", words: timed)], in: pcm, rate: Self.rate)
        #expect(words == timed)
    }

    /// Opening and letting go feel firmer than scrubbing, so the two can be told apart.
    @Test func openAndReleaseKnockHarderThanScrubbing() {
        #expect(Rewind.Feel.open.taps.count > Rewind.Feel.sentence.taps.count)
        #expect(Rewind.Feel.release.taps.count == Rewind.Feel.open.taps.count)
        #expect(Rewind.Feel.sentence.taps.map(\.pattern) == [.alignment])
        #expect(Rewind.Feel.open.taps.first?.pattern == .levelChange)
    }
}
