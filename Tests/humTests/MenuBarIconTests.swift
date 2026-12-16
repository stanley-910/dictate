import AppKit
import Testing
@testable import hum

/// The menu bar bird: a template image the system tints, with colour only
/// in a layer over it.
struct MenuBarIconTests {
    @Test func birdFitsTheMenuBar() {
        let size = MenuBarIcon.size
        #expect(size.height == 16 && size.width <= 22)
        #expect(MenuBarIcon.bird.isTemplate)
        #expect(BirdDots.dots.count > 150)
    }

    /// The heart is a small patch of the bird, not a stray dot or half of it.
    @Test func heartIsAFewDots() {
        let heart = BirdDots.dots.filter { MenuBarIcon.inHeart(CGPoint(x: $0.0, y: $0.1)) }
        #expect(heart.count >= 4 && heart.count <= 30)
    }

    @Test func overlayOnlyWhenThereIsColour() {
        #expect(MenuBarIcon.overlay(.idle, update: false) == nil)
        #expect(MenuBarIcon.overlay(.dim, update: false) == nil)
        #expect(MenuBarIcon.overlay(.recording, update: false) != nil)
        #expect(MenuBarIcon.overlay(.transcribing, update: false) != nil)
        #expect(MenuBarIcon.overlay(.idle, update: true) != nil)
    }

    /// Recording paints the heart coral over the bird.
    @Test @MainActor func recordingHeartIsCoral() throws {
        let image = try #require(MenuBarIcon.overlay(.recording, update: false))
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(MenuBarIcon.size.width * 4),
                                                pixelsHigh: Int(MenuBarIcon.size.height * 4), bitsPerSample: 8, samplesPerPixel: 4,
                                                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = MenuBarIcon.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: MenuBarIcon.size))
        NSGraphicsContext.restoreGraphicsState()
        let unit = 4 * MenuBarIcon.size.height / BirdDots.height
        let dot = try #require(BirdDots.dots.first { MenuBarIcon.inHeart(CGPoint(x: $0.0, y: $0.1)) })
        let c = try #require(rep.colorAt(x: Int(dot.0 * unit), y: Int(dot.1 * unit))?.usingColorSpace(.sRGB))
        #expect(c.redComponent > 0.8 && c.greenComponent < 0.5)
    }

    /// Opt-in: each state on a light and a dark menu bar, at 4x, to the PNG at `HUM_MENUBAR_SAMPLES`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_MENUBAR_SAMPLES"] != nil))
    @MainActor func sampleStrip() throws {
        let states: [(MenuBarIcon.State, Bool)] = [(.idle, false), (.dim, false), (.recording, false), (.transcribing, false), (.idle, true)]
        let cell = NSSize(width: 34, height: 24), scale: CGFloat = 4
        let size = NSSize(width: cell.width * CGFloat(states.count), height: cell.height * 2)
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        for (row, dark) in [false, true].enumerated() {
            let y = CGFloat(1 - row) * cell.height
            (dark ? PillStyle.srgb(0x1E1E22) : PillStyle.srgb(0xEDEDF0)).setFill()
            NSRect(x: 0, y: y, width: size.width, height: cell.height).fill()
            for (i, (state, update)) in states.enumerated() {
                let r = NSRect(x: CGFloat(i) * cell.width + (cell.width - MenuBarIcon.size.width) / 2,
                               y: y + (cell.height - MenuBarIcon.size.height) / 2, width: MenuBarIcon.size.width, height: MenuBarIcon.size.height)
                // The system tints a template: black or white, dimmed when disabled.
                let tinted = NSImage(size: MenuBarIcon.size, flipped: false) { rect in
                    MenuBarIcon.bird.draw(in: rect)
                    (dark ? NSColor.white : NSColor.black).withAlphaComponent(state == .dim ? 0.35 : 0.85).set()
                    rect.fill(using: .sourceAtop)
                    return true
                }
                tinted.draw(in: r)
                MenuBarIcon.overlay(state, update: update)?.draw(in: r)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        let path = try #require(ProcessInfo.processInfo.environment["HUM_MENUBAR_SAMPLES"])
        try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }

    /// Silence rests the heart; a full voice is the last step; one image per step is kept.
    @Test func heartPulsesInSteps() {
        #expect(MenuBarIcon.pulseStep(0) == 0)
        #expect(MenuBarIcon.pulseStep(1) == MenuBarIcon.pulseSteps)
        #expect(MenuBarIcon.pulseStep(2) == MenuBarIcon.pulseSteps)
        #expect(MenuBarIcon.pulseStep(0.5) == 2)
        let a = MenuBarIcon.overlay(.recording, update: false, pulse: 3)
        #expect(a != nil && a === MenuBarIcon.overlay(.recording, update: false, pulse: 3))
        #expect(a !== MenuBarIcon.overlay(.recording, update: false, pulse: 0))
    }

    /// The heart at each pulse step, 8x, to the PNG at `HUM_HEART_PULSE`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_HEART_PULSE"] != nil))
    func heartPulseSheet() throws {
        let size = MenuBarIcon.size, scale: CGFloat = 8, n = MenuBarIcon.pulseSteps + 1
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale) * n, pixelsHigh: Int(size.height * scale),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: CGFloat(rep.pixelsWide), height: CGFloat(rep.pixelsHigh)).fill()
        for i in 0..<n {
            let r = NSRect(x: CGFloat(i) * size.width * scale, y: 0, width: size.width * scale, height: size.height * scale)
            MenuBarIcon.bird.draw(in: r)
            MenuBarIcon.overlay(.recording, update: false, pulse: i)?.draw(in: r)
        }
        NSGraphicsContext.restoreGraphicsState()
        let path = try #require(ProcessInfo.processInfo.environment["HUM_HEART_PULSE"])
        try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }

    /// Many threads at once share one cache without corrupting it.
    @Test func overlayIsSafeFromManyThreads() {
        let states: [MenuBarIcon.State] = [.idle, .dim, .recording, .transcribing]
        DispatchQueue.concurrentPerform(iterations: 2000) { i in
            _ = MenuBarIcon.overlay(states[i % 4], update: i % 3 == 0, pulse: i % (MenuBarIcon.pulseSteps + 1))
        }
        #expect(MenuBarIcon.overlay(.recording, update: false) != nil)
    }

    // MARK: flight

    /// At rest the flying bird is the icon itself, dot for dot.
    @Test func restIsTheIcon() {
        #expect(MenuBarIcon.frame(phi: 0, amp: 0) == MenuBarIcon.Frame())
        #expect(BirdFlight.pose(key: 0, amp: 0).count == BirdDots.dots.count)
        #expect(MenuBarIcon.bird(MenuBarIcon.Frame()) === MenuBarIcon.bird)
    }

    /// Every pose stays inside the icon's box, and keeps most of the bird.
    @Test func posesStayInTheBox() {
        for key in 0..<BirdFlight.keys {
            for step in 1...MenuBarIcon.ampSteps {
                let dots = BirdFlight.pose(key: key, amp: Double(step) / Double(MenuBarIcon.ampSteps))
                #expect(dots.count > 130, "key \(key) step \(step): \(dots.count) dots")
                for (x, y, r) in dots {
                    #expect(x - r > -0.5 && x + r < BirdDots.width + 0.5 && y - r > -0.5 && y + r < BirdDots.height + 0.5,
                            "key \(key) step \(step) has a dot at \(x), \(y)")
                }
            }
        }
    }

    /// At the bottom of a full stroke the near wing reaches forward past the belly, where the resting bird has nothing.
    @Test func downstrokeEndsInFrontOfTheBelly() {
        let ahead = { (dots: [(CGFloat, CGFloat, CGFloat)]) in dots.filter { $0.0 > 22.5 && $0.1 > 14 && $0.1 < 22 }.count }
        #expect(ahead(BirdDots.dots) == 0)
        #expect(ahead(BirdFlight.pose(key: BirdFlight.bottomKey, amp: 1)) >= 3)
    }

    /// One image per frame is kept, and the heart rides with the body.
    @Test func framesAreCached() {
        let f = MenuBarIcon.Frame(key: 2, amp: 5)
        #expect(MenuBarIcon.bird(f) === MenuBarIcon.bird(f))
        #expect(MenuBarIcon.bird(f) !== MenuBarIcon.bird)
        #expect(MenuBarIcon.bird(f).isTemplate)
        #expect(MenuBarIcon.overlay(.recording, update: false, frame: f) !== MenuBarIcon.overlay(.recording, update: false))
    }

    private func run(_ d: inout BirdFlight.Driver, _ seconds: Double, level: (Double) -> Double, mode: BirdFlight.Driver.Mode) -> (strokes: Double, amp: Double) {
        let dt = 1 / BirdFlight.fps
        var turned = 0.0, last = d.phi, amp = 0.0, n = 0
        for i in 0..<Int(seconds / dt) {
            d.step(dt, level: level(Double(i) * dt), mode: mode)
            turned += d.phi >= last ? d.phi - last : d.phi + 2 * .pi - last
            last = d.phi
            amp += d.shownAmp; n += 1
        }
        return (turned / (2 * .pi), amp / Double(max(n, 1)))
    }

    /// Quiet hovers; talking beats wider and faster than that; a stop lands on the icon pose within a stroke.
    @Test func wingsFollowTheVoice() {
        var quiet = BirdFlight.Driver()
        _ = run(&quiet, 2, level: { _ in 0 }, mode: .listening) // past the hotkey's stroke
        let hover = run(&quiet, 4, level: { _ in 0 }, mode: .listening)
        var loud = BirdFlight.Driver()
        _ = run(&loud, 2, level: { _ in 0.8 }, mode: .listening)
        let talk = run(&loud, 4, level: { _ in 0.8 }, mode: .listening)
        #expect(hover.strokes > 1 && hover.amp < 0.3)
        #expect(talk.strokes > hover.strokes * 1.8 && talk.amp > hover.amp * 2.5)
        _ = run(&loud, 1.2, level: { _ in 0 }, mode: .idle)
        #expect(loud.resting && loud.phi == 0 && loud.shownAmp == 0)
        var still = BirdFlight.Driver()
        _ = run(&still, 1, level: { _ in 1 }, mode: .idle)
        #expect(still.resting)
    }

    /// Talking always beats the whole stroke, soft or loud; loudness only sets the pace.
    @Test func louderIsFasterNotWider() {
        var soft = BirdFlight.Driver(), loud = BirdFlight.Driver()
        _ = run(&soft, 2, level: { _ in 0.25 }, mode: .listening)
        _ = run(&loud, 2, level: { _ in 0.9 }, mode: .listening)
        let s = run(&soft, 6, level: { _ in 0.25 }, mode: .listening), l = run(&loud, 6, level: { _ in 0.9 }, mode: .listening)
        #expect(abs(s.amp - l.amp) < 0.02)
        #expect(l.strokes > s.strokes * 1.4)
        let bottom = MenuBarIcon.frame(phi: .pi, amp: soft.shownAmp)
        #expect(bottom == MenuBarIcon.frame(phi: .pi, amp: loud.shownAmp))
    }

    /// A stop mid-flap finishes that flap at its own size before landing: the
    /// wings keep going down and round, never jump back up from where they were.
    @Test func aStopFinishesTheFlap() {
        for mode in [BirdFlight.Driver.Mode.idle, .transcribing] {
            var d = BirdFlight.Driver()
            _ = run(&d, 2, level: { _ in 0.7 }, mode: .listening)
            while abs(d.phi - .pi / 2) > 0.3 { d.step(1 / BirdFlight.fps, level: 0.7, mode: .listening) }
            let size = d.shownAmp, start = d.phi
            var last = d.phi
            while d.phi >= last && !d.resting {
                #expect(d.shownAmp == size)
                last = d.phi
                d.step(1 / BirdFlight.fps, level: 0, mode: mode)
            }
            #expect(last > start && (d.resting || d.phi < 1))
        }
    }

    /// The beak runs coarse to fine along one straight line: each dot smaller and closer than the last, none off the line.
    @Test func beakRunsCoarseToFine() {
        let beak = BirdDots.fine
        #expect(beak.count > 8)
        #expect(beak.last!.0 > 34, "the beak reaches its tip")
        let first = beak[0], gap = BirdDots.coarse.map { hypot($0.0 - first.0, $0.1 - first.1) - $0.2 - first.2 }.min()!
        #expect(gap < 0.1, "the beak starts against the face, not out from it")
        let gaps = zip(beak, beak.dropFirst()).map { hypot($1.0 - $0.0, $1.1 - $0.1) }
        #expect(zip(beak, beak.dropFirst()).allSatisfy { $1.2 < $0.2 }, "each dot smaller")
        #expect(zip(gaps, gaps.dropFirst()).allSatisfy { $1 < $0 }, "and closer")
        let (x0, y0, _) = beak.first!, (x1, y1, _) = beak.last!
        for (x, y, _) in beak { #expect(abs((y - y0) - (x - x0) * (y1 - y0) / (x1 - x0)) < 0.02) }
    }

    /// The beak bobs with the head: where the body rises on the downstroke, the beak rises with it.
    @Test func beakBobsWithTheHead() {
        func centre(_ dots: [(CGFloat, CGFloat, CGFloat)]) -> CGFloat {
            let w = dots.map { $0.2 * $0.2 }
            return zip(dots, w).map { $0.1 * $1 }.reduce(0, +) / w.reduce(0, +)
        }
        let beak = Set(BirdDots.fine.map { "\($0.0)" })
        func parts(_ key: Int) -> (head: CGFloat, beak: CGFloat) {
            let d = BirdFlight.pose(key: key, amp: 0.8)
            let head = d.filter { $0.0 > 22 && $0.0 < 27 && $0.1 < 11 && !beak.contains("\($0.0)") }
            return (centre(head), centre(d.filter { beak.contains("\($0.0)") }))
        }
        let down = parts(1), up = parts(5)
        let head = up.head - down.head, bill = up.beak - down.beak
        #expect(abs(head) > 0.05, "the head bobs at all")
        #expect(head * bill > 0, "the beak moves the same way as the head")
    }

    /// The top and the bottom of the stroke are held: talking steadily, the wings spend
    /// longer near each than near the middle of the downstroke or the upstroke.
    @Test func topAndBottomAreHeld() {
        var d = BirdFlight.Driver()
        var near = [Double: Int]()
        let marks: [Double] = [0, 0.5 * .pi, .pi, 1.5 * .pi]
        for _ in 0..<Int(40 * 60) {
            d.step(1 / 60, level: 0.6, mode: .listening)
            for m in marks {
                let g = abs(remainder(d.phi - m, 2 * .pi))
                if g < 0.2 * .pi { near[m, default: 0] += 1 }
            }
        }
        let held = [0, Double.pi].map { near[$0] ?? 0 }, between = [0.5 * .pi, 1.5 * .pi].map { near[$0] ?? 0 }
        #expect(held.min()! > Int(Double(between.max()!) * 1.2), "\(near)")
    }

    /// Each pose at each stroke size, 6x, to the PNG at `HUM_FLIGHT_SHEET`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_FLIGHT_SHEET"] != nil))
    @MainActor func flightSheet() throws {
        let size = MenuBarIcon.size, scale: CGFloat = 6, cols = BirdFlight.keys, rows = 3
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale) * cols, pixelsHigh: Int(size.height * scale) * rows,
                                                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: CGFloat(rep.pixelsWide), height: CGFloat(rep.pixelsHigh)).fill()
        for (row, amp) in [MenuBarIcon.ampSteps, MenuBarIcon.ampSteps / 2, 1].enumerated() {
            for key in 0..<cols {
                let r = NSRect(x: CGFloat(key) * size.width * scale, y: CGFloat(rows - 1 - row) * size.height * scale,
                               width: size.width * scale, height: size.height * scale)
                let f = MenuBarIcon.Frame(key: key, amp: amp)
                MenuBarIcon.bird(f).draw(in: r)
                MenuBarIcon.overlay(.recording, update: false, frame: f)?.draw(in: r)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        let path = try #require(ProcessInfo.processInfo.environment["HUM_FLIGHT_SHEET"])
        try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }
}
