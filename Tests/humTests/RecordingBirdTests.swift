import AppKit
import Testing
@testable import hum

struct RecordingBirdTests {
    private let rest = BirdFlight.dots(phi: 0, amp: 0, screen: .fine)
    /// The bird as it is drawn: the coarse screen, with the menu bar's beak.
    private let drawn = BirdFlight.dots(phi: 0, amp: 0, screen: RecordingBird.screen)
        + BirdDots.fine.map { BirdFlight.Dot(x: $0.0, y: $0.1, r: $0.2, part: .beak) }

    /// The fine screen keeps the menu bar bird's outline: nothing where the coarse grid has
    /// no dot (the stub that showed off the back), and the beak is the art's own.
    @Test func fineScreenKeepsTheOutline() {
        var inked = Set<Int>()
        for (x, y, _) in BirdDots.coarse { inked.insert(Int(x) * 100 + Int(y)) }
        #expect(BirdArt.density.count == BirdArt.rows && BirdArt.density.allSatisfy { $0.count == BirdArt.cols * 2 })
        #expect(BirdArt.beak.count == BirdArt.rows && BirdArt.beak.allSatisfy { $0.count == BirdArt.cols })
        // At rest every body and wing dot sits under a coarse dot; only the beak is the art's own.
        let stray = rest.filter { $0.x < 27 && $0.r > 0.05 && !inked.contains(Int($0.x) * 100 + Int($0.y)) }
        #expect(stray.isEmpty, "the outline is the menu bar bird's")
        for key in 0..<BirdFlight.keys {
            let dots = BirdFlight.dots(phi: BirdFlight.phases[key], amp: 0.8, screen: .fine)
            let bob = CGFloat(BirdFlight.bob(phi: BirdFlight.phases[key], amp: 0.8))
            // Behind the shoulder, where the coarse grid leaves cell (13, 14) empty.
            let stub = dots.filter { $0.part == .body && Int($0.x) == 13 && Int($0.y - bob) == 14 && $0.r > 0.05 }
            #expect(stub.isEmpty, "key \(key): no body stub off the back")
        }
        let beak = rest.filter { $0.x > 29 }
        #expect(beak.count >= 6, "the art's beak is drawn")
        #expect(beak.map(\.x).max()! > 33, "out to its tip")
        #expect(rest.contains { $0.part == .near } && rest.contains { $0.part == .far })
    }

    /// The flush runs from the core out: the head before the wingtips.
    @Test(arguments: [true, false])
    func flushReachesTheHeadBeforeTheWingtips(_ asDrawn: Bool) {
        let rest = asDrawn ? drawn : self.rest
        func when(_ dots: [BirdFlight.Dot]) -> [Double] { dots.map { BirdMotion.arrival($0, bob: 0) } }
        let head = when(rest.filter { $0.part == .body && $0.x > 22 && $0.y < 10 && $0.x < 27 })
        // The near wing's tip: its dots furthest from the shoulder.
        let near = rest.filter { $0.part == .near }
        let reach = near.map { hypot($0.x - 16.4, $0.y - 10.6) }.max()!
        let tips = when(near.filter { hypot($0.x - 16.4, $0.y - 10.6) > reach - 1.5 })
        let heart = when(rest.filter { hypot($0.x - BirdDots.heart.x, $0.y - BirdDots.heart.y) < 1.5 })
        #expect(heart.max()! < head.min()!, "the heart lights first")
        #expect(head.max()! < tips.min()!, "the head before the wingtips")
    }

    /// A click: the flush is through the body in about a third of a second.
    @Test func wavesAreQuick() {
        let rest = drawn
        let latest = rest.map { BirdMotion.arrival($0, bob: 0) }.max()!
        #expect(latest * BirdMotion.flushPace < 0.4)
        let lit = { (age: Double) in rest.filter { BirdMotion.band(arrival: BirdMotion.arrival($0, bob: 0), wave: .init(age: age)) > 0 }.count }
        #expect(lit(0) > 0, "the heart lights at the stop")
        #expect(lit(BirdMotion.flushSeconds) == 0, "and the flush is gone by its end")
    }

    /// One flush as the take stops, none before.
    @Test(arguments: [(nil, []), (0.0, [0.0]), (0.2, [0.2]), (1.0, [])] as [(Double?, [Double])])
    func oneFlushAtTheStop(_ stop: Double?, _ ages: [Double]) {
        #expect(BirdMotion.waves(sinceStop: stop).map(\.age) == ages)
    }

    /// The heart grows in: none at first, then from its centre to full.
    /// The heart bursts out once the bird is in: nothing while it fades in, then from
    /// its centre to full in about a tenth of a second.
    @Test func heartGrowsIn() {
        #expect(BirdMotion.heartReveal(0.1) == 0, "not while the bird fades in")
        let first = BirdMotion.openBeat + BirdMotion.firstDot / 2
        #expect(BirdMotion.heartReveal(first) > 0 && BirdMotion.heartReveal(first) < 0.1, "its centre dot alone first")
        #expect(BirdMotion.heartReveal(BirdMotion.openBeat + BirdMotion.firstDot + 0.03) < 0.6)
        #expect(BirdMotion.heartReveal(0.4) == 1)
    }

    /// Its first beat is the strongest: it swells past its size as it bursts out and settles back.
    @Test func firstBeatIsStrong() {
        let peak = BirdMotion.heartGrow(BirdMotion.openBeat + 0.15, level: 0, phi: 1)
        #expect(peak > 1.25)
        #expect(BirdMotion.heartGrow(BirdMotion.openBeat + 0.4, level: 0, phi: 1) < 1.05, "and settles back")
        let later = (0..<100).map { BirdMotion.heartGrow(2, level: 0, phi: Double($0) / 100 * 2 * .pi) }.max()!
        #expect(later < peak, "stronger than the beats after it")
    }

    /// Always in the air: it flaps slowly when you say nothing, and faster as you talk.
    @Test func fliesAndFlapsFasterWithTheVoice() {
        func strokes(_ level: Double) -> Double {
            var d = BirdFlight.Driver(), turns = 0.0, last = 0.0
            for _ in 0..<Int(4 * BirdFlight.fps) {
                d.step(1 / BirdFlight.fps, level: level, mode: .flying)
                if d.phi < last { turns += 1 }
                last = d.phi
            }
            #expect(d.shownAmp > 0.4, "a full flap, quiet or not")
            return turns
        }
        let quiet = strokes(0), loud = strokes(0.8)
        #expect(quiet >= 2, "it flaps while you say nothing")
        #expect(loud > quiet, "and faster as you talk")
    }

    /// Once a wingbeat, while the near wing is off the heart: never under it.
    @Test func heartBeatsWhereItShows() {
        let t = 3.0
        func grow(_ u: Double) -> Double { BirdMotion.heartGrow(t, level: 0, phi: u * 2 * .pi) }
        #expect(grow(BirdMotion.lub) > 1.25, "a clear beat")
        #expect(grow(BirdMotion.dub) > 1.15, "and its echo")
        #expect(grow(0.5) < 1.01, "nothing while the wing is down over it")
        #expect(grow(0.5) == BirdMotion.heartGrow(t, level: 0, phi: 0.3 * 2 * .pi))
        #expect(BirdMotion.heartGrow(t, level: 1, phi: .pi) > grow(0.5), "bigger when you talk")
        // Where it beats, the near wing is not in front of the heart.
        for u in [BirdMotion.lub, BirdMotion.dub] {
            let key = BirdFlight.key(u * 2 * .pi)
            let dots = BirdFlight.dots(phi: BirdFlight.phases[key], amp: 0.6, screen: RecordingBird.screen)
            let near = dots.filter { $0.part == .near && hypot($0.x - BirdDots.heart.x, $0.y - BirdDots.heart.y) < BirdDots.heartRadius }
            #expect(near.isEmpty, "key \(key): the heart is in the open")
        }
    }

    private let home = CGPoint(x: 600, y: 80)
    private let box = RecordingBird.box

    /// Steps `seconds`, returning the furthest it got from home.
    @discardableResult
    private func hover(_ h: inout BirdMotion.Hover, seconds: Double, pointer: CGPoint?, onPill: Bool = false, frame: Double = 1 / 30) -> CGFloat {
        var far: CGFloat = 0, t = 0.0
        while t < seconds {
            h.step(frame, pointer: pointer, onPill: onPill, box: box)
            far = max(far, hypot(h.pos.x - h.home.x, h.pos.y - h.home.y))
            t += frame
        }
        return far
    }

    /// It stays in its spot: with the pointer away it does not move at all.
    @Test func staysInItsSpot() {
        var h = BirdMotion.Hover(home: home)
        #expect(hover(&h, seconds: 5, pointer: CGPoint(x: 0, y: 900)) < 0.01)
        #expect(hover(&h, seconds: 5, pointer: nil) < 0.01)
    }

    /// Near the pointer it leans toward it a little, like aim assist, and back when it goes:
    /// never away from it, never further than a few points, no jumps.
    @Test func leansALittleTowardThePointer() {
        var h = BirdMotion.Hover(home: home)
        let pointer = CGPoint(x: home.x + 70, y: home.y + 15)
        let far = hover(&h, seconds: 2, pointer: pointer)
        #expect(far <= BirdMotion.Hover.most + 0.5, "a few points at most (\(far))")
        #expect(h.pos.x > home.x + 5, "toward the pointer")
        #expect(abs(h.vel.dx) < 200, "no jump")
        hover(&h, seconds: 2, pointer: CGPoint(x: 0, y: 900))
        #expect(hypot(h.pos.x - home.x, h.pos.y - home.y) < 0.5, "and back when it goes")
    }

    /// The pointer moved onto it: it holds still, so it can be tapped or scrolled.
    @Test func holdsStillUnderThePointer() {
        var h = BirdMotion.Hover(home: home)
        hover(&h, seconds: 1 / 30, pointer: CGPoint(x: home.x + 1, y: home.y))
        hover(&h, seconds: 0.5, pointer: CGPoint(x: home.x + 2, y: home.y))
        let at = h.pos
        hover(&h, seconds: 2, pointer: CGPoint(x: home.x + 2, y: home.y))
        #expect(h.holding)
        #expect(hypot(h.pos.x - at.x, h.pos.y - at.y) < 0.5)
        // On the waveform above it counts too.
        hover(&h, seconds: 1, pointer: CGPoint(x: home.x, y: home.y + 200), onPill: true)
        #expect(h.holding)
    }

    /// A pointer already over the waveform as the bird appears does not hold it either.
    @Test func appearingUnderAStillPointerOnTheWaveformDoesNotHold() {
        let p = CGPoint(x: home.x, y: home.y + 60)
        var h = BirdMotion.Hover(home: home, pointer: p)
        hover(&h, seconds: 0.5, pointer: p, onPill: true)
        #expect(!h.holding)
    }

    /// Tapping the bird while still holding a lone push-to-talk modifier: that key is the
    /// hotkey's own, so it does not pick a send.
    @Test(arguments: [("right_control", CGEventFlags.maskControl), ("right_option", .maskAlternate), ("right_command", .maskCommand)])
    func tapStopKeepsTheHoldKeyOwn(_ spec: String, _ flag: CGEventFlags) throws {
        let key = try #require(Hotkey.parse(spec))
        #expect(key.ownFlags(tapped: true).contains(flag))
        #expect(!key.ownFlags(tapped: false).contains(flag), "a key stop is as before")
        let combo = try #require(Hotkey.parse("control+space"))
        #expect(combo.ownFlags(tapped: true) == .maskControl)
    }

    /// Popping up under a pointer that sits still does not hold it there.
    @Test func appearingUnderAStillPointerDoesNotHold() {
        var h = BirdMotion.Hover(home: home, pointer: home)
        hover(&h, seconds: 0.5, pointer: home)
        #expect(!h.holding)
    }

    /// It keeps the way it faces for the take, and tilts only a little.
    @Test func keepsItsFacingAndTiltsALittle() {
        var h = BirdMotion.Hover(home: home)
        h.face = -1
        hover(&h, seconds: 2, pointer: CGPoint(x: home.x + 60, y: home.y))
        #expect(h.face == -1)
        for t in stride(from: 0.0, to: 3, by: 0.1) { #expect(abs(h.tilt(t)) <= 6) }
    }

    /// A swipe moves the cut line along the widened rewind's track, even when it
    /// arrives while the pill is still the bird's short waveform.
    @Test func rewindStartsAtTheEnd() {
        var edit = WaveView.Edit([Float](repeating: 0.1, count: 16_000 * 30), stops: [0], bars: 80)
        edit.scrub(-20, width: Indicator.scrubTrack(resting: Indicator.bareWidth))
        #expect(edit.line > 16_000 * 27, "a small swipe stays near the last words")
        #expect(Indicator.scrubTrack(resting: Indicator.bareWidth) == Indicator.scrubTrack(resting: PillStyle.size.width))
    }

    /// The waveform over the bird spans it, wingtip to a little past the beak.
    @Test func waveformSpansTheBird() {
        let rest = BirdFlight.pose(key: 0, amp: 0)
        let left = rest.map { $0.0 - $0.2 }.min()!, right = rest.map { $0.0 + $0.2 }.max()!
        // From the far wingtip to a little past the beak.
        let start = RecordingBird.spanMid - RecordingBird.span / 2, end = RecordingBird.spanMid + RecordingBird.span / 2
        #expect(abs(start - left) < 0.3, "it starts at the wingtip")
        #expect(abs(end - (right + RecordingBird.pastBeak)) < 0.3, "and ends a little past the beak")
        #expect(abs(Indicator.bareWidth - 2 * PillStyle.rightInset - RecordingBird.span * RecordingBird.unit) < 0.01)
    }

    /// The screen holding most of a window is the one the bird opens on.
    @Test @MainActor func opensOnTheScreenHoldingTheWindow() throws {
        let main = try #require(NSScreen.screens.first)
        let top = main.frame.maxY, f = main.frame
        // A window in the middle of the main screen, in global display coordinates.
        let window = CGRect(x: f.midX - 200, y: top - f.midY - 150, width: 400, height: 300)
        #expect(RecordingBird.screen(holdingMostOf: window) == main)
        #expect(RecordingBird.screen(holdingMostOf: CGRect(x: -100_000, y: -100_000, width: 10, height: 10)) == nil)
    }

    /// Black or white: from the system unless it has looked, then from what is under
    /// it, with slack round the middle so a grey backdrop does not flick it about.
    @Test(arguments: [
        (nil, true, false, true), (nil, false, true, false),
        (0.95, true, true, false), (0.1, false, false, true),
        (0.5, true, true, true), (0.5, false, false, false), (0.55, true, true, true),
    ] as [(Double?, Bool, Bool, Bool)])
    func picksBlackOrWhite(_ luminance: Double?, _ dark: Bool, _ was: Bool, _ white: Bool) {
        #expect(BirdBackdrop.white(luminance: luminance, systemDark: dark, wasWhite: was) == white)
    }

    /// The mean luminance of what it looked at: dark, grey and light in order.
    @Test func readsTheBackdrop() throws {
        func patch(_ grey: Double) throws -> Double {
            let ctx = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.setFillColor(CGColor(red: grey, green: grey, blue: grey, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            let image = try #require(ctx.makeImage())
            return try #require(BirdBackdrop.mean(image))
        }
        let dark = try patch(0), grey = try patch(0.5), light = try patch(1)
        #expect(dark < 0.02 && light > 0.98)
        #expect(dark < grey && grey < light)
    }

    @Test(arguments: [
        (Indicator.Mode.recording, false, false, true),
        (.recording, true, false, true),
        (.recording, false, true, true),
        (.armed, false, false, true),
        (.micIssue, false, false, true),
        (.ending, false, false, true),
        (.transcribing, false, false, false),
        (.transcribing, true, false, true),
        (.sendArmed, false, false, true),
        (.nothing, false, false, true),
        (.silent, false, false, true),
        (.copied, false, false, true),
        (.pasted, true, false, false),
        (.sent, false, true, false),
    ])
    func pillShowsAboveTheBird(_ mode: Indicator.Mode, _ hovered: Bool, _ rewinding: Bool, _ shows: Bool) {
        #expect(Indicator.birdShowsPill(mode, hovered: hovered, rewinding: rewinding) == shows)
    }

    @Test(arguments: [(0.0, "0:00"), (9.6, "0:09"), (75, "1:15")])
    func clock(_ s: Double, _ text: String) { #expect(BirdMotion.clock(s) == text) }

    /// Renders the heart through one beat, to see it pulse: HUM_HEART_BEAT=/tmp/beat.png swift test --filter heartBeatStrip
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_HEART_BEAT"] != nil))
    @MainActor func heartBeatStrip() throws {
        let cell = BirdView.size, scale: CGFloat = 4, frames = 8
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(cell.width * scale) * frames, pixelsHigh: Int(cell.height * scale),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(white: 0.95, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: CGFloat(rep.pixelsWide), height: CGFloat(rep.pixelsHigh)).fill()
        let start = BirdMotion.openBeat + 0.45
        for f in 0..<frames {
            let v = BirdView(frame: NSRect(origin: .zero, size: cell))
            v.white = false
            v.show(phi: 0, amp: 0, face: 1, heart: BirdMotion.heartGrow(start, level: 0, phi: (0.78 + 0.2 * Double(f) / Double(frames)) * 2 * .pi), waves: [], clock: "")
            let img = NSImage(size: cell, flipped: true) { r in v.draw(r); return true }
            img.draw(in: NSRect(x: CGFloat(f) * cell.width * scale, y: 0, width: cell.width * scale, height: cell.height * scale))
        }
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["HUM_HEART_BEAT"]!))
    }

    /// Renders single birds for the design canvas: HUM_BIRD_STATES=/tmp/dir swift test --filter birdStates
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_BIRD_STATES"] != nil))
    @MainActor func birdStates() throws {
        let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HUM_BIRD_STATES"]!)
        let cell = BirdView.size, scale: CGFloat = 4
        let amber = NSColor(srgbRed: 1, green: 0.72, blue: 0.2, alpha: 1)
        let looks: [(String, Bool, Int, Double, NSColor?, Double?)] = [
            ("rest-black", false, 0, 0, PillStyle.coral, nil), ("rest-white", true, 0, 0, PillStyle.coral, nil),
            ("down-black", false, 3, 0.7, PillStyle.coral, nil), ("up-black", false, 5, 0.7, PillStyle.coral, nil),
            ("amber-black", false, 0, 0, amber, nil), ("grey-black", false, 0, 0, NSColor(white: 0.6, alpha: 1), nil),
            ("noheart-black", false, 0, 0, nil, nil), ("mint-black", false, 0, 0, PillStyle.mint, nil),
            ("flush-black", false, 2, 0.6, nil, 0.12), ("down-white", true, 3, 0.7, PillStyle.coral, nil),
            ("violet-black", false, 0, 0, PillStyle.violet, nil),
        ]
        for (name, white, key, amp, heart, flush) in looks {
            let v = BirdView(frame: NSRect(origin: .zero, size: cell))
            v.white = white
            if let heart { v.heartColour = heart }
            v.show(phi: BirdFlight.phases[key], amp: amp, face: 1, heart: heart == nil ? nil : 1.1,
                   waves: flush.map { [.init(age: $0)] } ?? [], clock: "")
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(cell.width * scale), pixelsHigh: Int(cell.height * scale),
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            let img = NSImage(size: cell, flipped: true) { r in v.draw(r); return true }
            img.draw(in: NSRect(x: 0, y: 0, width: cell.width * scale, height: cell.height * scale))
            NSGraphicsContext.restoreGraphicsState()
            try rep.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(name + ".png"))
        }
    }

    /// Renders the bird through a wingbeat and a stop, to look at: HUM_BIRD_SHEET=/tmp/bird.png swift test --filter birdSheet
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_BIRD_SHEET"] != nil))
    @MainActor func birdSheet() throws {
        let cols = BirdFlight.keys, cell = BirdView.size, scale: CGFloat = 3
        let w = Int(cell.width * scale) * cols, h = Int(cell.height * scale) * 2
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        // Light on the left, dark on the right: it has to read on both.
        NSColor(calibratedRed: 0.95, green: 0.95, blue: 0.96, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: w / 2, height: h).fill()
        NSColor(calibratedRed: 0.17, green: 0.18, blue: 0.19, alpha: 1).setFill()
        NSRect(x: w / 2, y: 0, width: w / 2, height: h).fill()
        for row in 0..<2 {
            for k in 0..<cols {
                let v = BirdView(frame: NSRect(origin: .zero, size: cell))
                v.appearance = NSAppearance(named: .aqua)
                v.white = k >= cols / 2
                v.showClock = true
                v.show(phi: BirdFlight.phases[k], amp: 0.7, face: k % 2 == 0 ? 1 : -1, tilt: CGFloat(k - 2) * 4, heart: row == 0 ? 1.1 : nil,
                       heartReveal: row == 0 ? Double(k + 1) / 6 : 1, waves: row == 0 ? [] : [.init(age: Double(k) * 0.06)], clock: "0:1\(k)")
                let img = NSImage(size: cell, flipped: true) { r in v.draw(r); return true }
                img.draw(in: NSRect(x: CGFloat(k) * cell.width * scale, y: CGFloat(1 - row) * cell.height * scale, width: cell.width * scale, height: cell.height * scale))
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["HUM_BIRD_SHEET"]!))
    }
}
