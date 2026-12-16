import AppKit
import Testing
@testable import hum

struct RecordingBirdTests {
    private let rest = BirdFlight.dots(phi: 0, amp: 0, screen: .fine)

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
    @Test func flushReachesTheHeadBeforeTheWingtips() {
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

    /// A click: the flush is through the body in about a third of a second, and a
    /// decode wave fits an ordinary 0.4-0.8 s decode.
    @Test func wavesAreQuick() {
        let latest = rest.map { BirdMotion.arrival($0, bob: 0) }.max()!
        #expect(latest * BirdMotion.flushPace < 0.4)
        #expect(latest * BirdMotion.decodePace + BirdMotion.decodeDelay < 0.65)
        let lit = { (age: Double) in rest.filter { BirdMotion.band(arrival: BirdMotion.arrival($0, bob: 0), wave: .init(kind: .flush, age: age)) > 0 }.count }
        #expect(lit(0) > 0, "the heart lights at the stop")
        #expect(lit(BirdMotion.flushSeconds) == 0, "and the flush is gone by its end")
    }

    @Test(arguments: [
        (0.0, true, [BirdMotion.Wave.Kind.flush]),
        (0.3, true, [.flush, .decode]),
        (1.0, true, [.decode]),
        (1.0, false, []),
    ])
    func wavesAfterTheStop(_ elapsed: Double, _ decoding: Bool, _ kinds: [BirdMotion.Wave.Kind]) {
        #expect(BirdMotion.waves(sinceStop: elapsed, decoding: decoding).map(\.kind) == kinds)
    }

    @Test func heartBeats() {
        #expect(BirdMotion.heartGrow(0, level: 0) > BirdMotion.heartGrow(0.5, level: 0), "a beat, then rest")
        #expect(BirdMotion.heartGrow(0.5, level: 1) > BirdMotion.heartGrow(0.5, level: 0), "bigger when you talk")
    }

    private let zone = CGRect(x: 400, y: 20, width: 352, height: 143)
    private let room = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let beak = CGVector(dx: 36, dy: 8)
    private let box = CGSize(width: 79, height: 62)
    private let footprint = CGSize(width: 79, height: 90)

    /// Flies `seconds`, checking it stays in its zone every frame.
    private func fly(_ h: inout BirdMotion.Hover, from: Double, seconds: Double, pointer: CGPoint?, onPill: Bool = false,
                     zone: CGRect? = nil, frame: Double = 1 / 30) {
        let z = zone ?? self.zone, inner = z.insetBy(dx: footprint.width / 2 - 0.5, dy: footprint.height / 2 - 0.5)
        var t = from
        while t < from + seconds {
            h.step(frame, t: t, zone: z, room: room, pointer: pointer, onPill: onPill, beak: beak, box: box, footprint: footprint)
            #expect(inner.contains(h.pos), "inside its zone at \(t)")
            t += frame
        }
    }

    /// With the pointer in its zone it swoops round to it, beak first, follows it a
    /// couple of seconds, then leaves it be, and does not settle under it.
    @Test func visitsThePointerThenLeavesItBe() {
        var h = BirdMotion.Hover(pos: CGPoint(x: zone.minX + 60, y: zone.midY))
        let pointer = CGPoint(x: zone.maxX - 40, y: zone.midY + 20)
        // On a curve: it strays off the straight line to the pointer on the way.
        let start = h.pos, line = CGVector(dx: pointer.x - start.x, dy: pointer.y - start.y), len = hypot(line.dx, line.dy)
        var off: CGFloat = 0, t = 0.0
        while t < 1.2 {
            fly(&h, from: t, seconds: 1 / 30, pointer: pointer)
            off = max(off, abs((h.pos.x - start.x) * line.dy - (h.pos.y - start.y) * line.dx) / len)
            t += 1 / 30
        }
        #expect(off > 8, "swoops round (\(off) pt off the line)")
        #expect(h.visiting)
        #expect(h.face == 1, "facing the pointer")
        let tip = CGPoint(x: h.pos.x + beak.dx * h.face, y: h.pos.y + beak.dy)
        #expect(hypot(tip.x - pointer.x, tip.y - pointer.y) < 12, "its beak by the pointer")
        // It follows a moving pointer.
        let moved = CGPoint(x: pointer.x - 120, y: pointer.y)
        fly(&h, from: 1.2, seconds: 0.8, pointer: moved)
        #expect(h.face == -1 || hypot(h.pos.x + beak.dx * h.face - moved.x, h.pos.y + beak.dy - moved.y) < 20, "it went after it")
        fly(&h, from: 2.0, seconds: 3.5, pointer: moved)
        #expect(!h.visiting, "it has had its fill")
        var held = 0.0
        t = 5.5
        while t < 7.5 {
            fly(&h, from: t, seconds: 0.1, pointer: moved)
            if h.holding { held += 0.1 }
            t += 0.1
        }
        #expect(held < 0.5, "and does not settle under a pointer sitting still (held \(held) s)")
    }

    /// Held under the pointer it keeps the way it was facing, even on the side with less room.
    @Test func keepsItsFacingWhileHeld() {
        let z = CGRect(x: 1000, y: 20, width: 352, height: 143)
        var h = BirdMotion.Hover(pos: CGPoint(x: z.midX, y: z.midY))
        h.face = 1
        fly(&h, from: 0, seconds: 1 / 30, pointer: CGPoint(x: h.pos.x + 1, y: h.pos.y), zone: z)
        fly(&h, from: 0.03, seconds: 2, pointer: CGPoint(x: h.pos.x + 1, y: h.pos.y), zone: z)
        #expect(h.holding)
        #expect(h.face == 1)
    }

    /// It leans into its flight.
    @Test func tiltsWithItsFlight() {
        var h = BirdMotion.Hover(pos: .zero)
        h.face = 1
        h.vel = CGVector(dx: 150, dy: 0)
        #expect(h.tilt > 5)
        h.vel = .zero
        #expect(h.tilt == 0)
    }

    /// The pointer moved onto it: it holds still, so it can be tapped or scrolled.
    @Test func holdsStillUnderThePointer() {
        var h = BirdMotion.Hover(pos: CGPoint(x: zone.midX, y: zone.midY))
        fly(&h, from: 0, seconds: 0.5, pointer: CGPoint(x: 0, y: 900))
        fly(&h, from: 0.5, seconds: 1 / 30, pointer: CGPoint(x: h.pos.x + 1, y: h.pos.y))
        let at = h.pos
        fly(&h, from: 0.53, seconds: 2, pointer: CGPoint(x: at.x, y: at.y))
        #expect(h.holding)
        #expect(hypot(h.pos.x - at.x, h.pos.y - at.y) < 3)
        // On the pill above it counts too.
        fly(&h, from: 2.6, seconds: 1, pointer: CGPoint(x: at.x, y: at.y + 200), onPill: true)
        #expect(h.holding)
    }

    /// Popping up under a pointer that sits still does not hold it there.
    @Test func appearingUnderAStillPointerDoesNotHold() {
        let at = CGPoint(x: zone.midX, y: zone.midY)
        var h = BirdMotion.Hover(pos: at, pointer: at)
        fly(&h, from: 0, seconds: 0.5, pointer: at)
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

    @Test func staysInItsZone() {
        var h = BirdMotion.Hover(pos: CGPoint(x: zone.midX, y: zone.midY))
        for (i, p) in [CGPoint(x: 0, y: 900), CGPoint(x: zone.maxX + 50, y: zone.midY), CGPoint(x: zone.minX + 5, y: zone.minY + 5), nil].enumerated() {
            fly(&h, from: Double(i) * 20, seconds: 20, pointer: p)
        }
        // A long frame (the Mac waking, a busy main thread) does not throw it out either.
        fly(&h, from: 100, seconds: 2, pointer: nil, frame: 0.5)
    }

    /// It faces the side of the screen with more room.
    @Test(arguments: [(200.0, 1.0), (1240.0, -1.0)])
    func facesTheOpenSide(_ x: Double, _ face: Double) {
        let z = CGRect(x: x - 176, y: 20, width: 352, height: 143)
        var h = BirdMotion.Hover(pos: CGPoint(x: z.midX, y: z.midY))
        fly(&h, from: 0, seconds: 1, pointer: nil, zone: z)
        #expect(h.face == CGFloat(face))
    }

    @Test(arguments: [
        (Indicator.Mode.recording, false, false, false),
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
                v.show(phi: BirdFlight.phases[k], amp: 0.7, face: k % 2 == 0 ? 1 : -1, tilt: CGFloat(k - 2) * 4, heart: row == 0 ? 1.1 : nil,
                       waves: row == 0 ? [] : [.init(kind: .flush, age: Double(k) * 0.06), .init(kind: .decode, age: Double(k) * 0.07)], clock: "0:1\(k)")
                let img = NSImage(size: cell, flipped: true) { r in v.draw(r); return true }
                img.draw(in: NSRect(x: CGFloat(k) * cell.width * scale, y: CGFloat(1 - row) * cell.height * scale, width: cell.width * scale, height: cell.height * scale))
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["HUM_BIRD_SHEET"]!))
    }
}
