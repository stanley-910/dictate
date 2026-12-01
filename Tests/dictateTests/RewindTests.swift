import Foundation
import Testing
@testable import dictate

/// Where a rewind's cut may land, and what it keeps.
struct RewindTests {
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
}
