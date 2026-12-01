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
