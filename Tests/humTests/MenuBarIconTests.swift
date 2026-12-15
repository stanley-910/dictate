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
}
