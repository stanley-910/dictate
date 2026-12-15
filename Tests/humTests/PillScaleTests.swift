import AppKit
import Testing
@testable import hum

@Suite struct PillScaleTests {
    @Test func dragScalesAboutTheMiddle() {
        // An end 96 pt from the middle dragged out to 144 pt: half as big again.
        #expect(PillScale.scale(from: 1, grabbedAt: 196, now: 244, center: 100) == 1.5)
        // The left end works the same way, and the scale is kept within range.
        #expect(PillScale.scale(from: 1, grabbedAt: 4, now: 52, center: 100) == 0.8)
        #expect(PillScale.scale(from: 1.2, grabbedAt: 196, now: 600, center: 100) == PillScale.range.upperBound)
        // A grab on the middle itself changes nothing.
        #expect(PillScale.scale(from: 1.2, grabbedAt: 100, now: 300, center: 100) == 1.2)
        #expect(PillScale.clamp(.nan) == 1)
        #expect(PillScale.size(NSSize(width: 192, height: 36), 1.25) == NSSize(width: 240, height: 45))
    }

    /// The surface is laid out at 1x whatever the window's size.
    @Test @MainActor func contentStaysAtOneX() {
        let container = PillContainer()
        let surface = NSView()
        container.surface = surface
        container.scale = 1.5
        container.frame = NSRect(origin: .zero, size: PillScale.size(PillStyle.size, 1.5))
        #expect(surface.frame.size == PillStyle.size)
        #expect(container.bounds.size == PillStyle.size)
    }

    /// The recording pill at 1x and 1.5x, to the PNG at `HUM_PILL_SCALE`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_PILL_SCALE"] != nil)) @MainActor
    func scaleSheet() throws {
        let render = PillRender()
        let scales: [CGFloat] = [1, 1.5]
        let sheet = NSSize(width: PillStyle.size.width * 1.5 + 40, height: PillStyle.size.height * 2.5 + 60)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(sheet.width * 2), pixelsHigh: Int(sheet.height * 2),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = sheet
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(white: 0.9, alpha: 1).setFill()
        NSRect(origin: .zero, size: sheet).fill()
        var y: CGFloat = 20
        for scale in scales {
            let wave = render.wave(.recording, levels: PillRender.speech(60), level: 0.7, look: PillLook())
            let surface = PillSurface(frame: NSRect(origin: .zero, size: PillStyle.size), wave: wave, standIn: true)
            surface.look = wave.look
            surface.appearance = NSAppearance(named: .darkAqua)
            let container = PillContainer()
            container.scale = scale
            container.surface = surface
            container.frame = NSRect(origin: .zero, size: PillScale.size(PillStyle.size, scale))
            let inner = try #require(container.bitmapImageRepForCachingDisplay(in: container.bounds))
            container.cacheDisplay(in: container.bounds, to: inner)
            inner.draw(in: NSRect(x: 20, y: y, width: container.frame.width, height: container.frame.height))
            y += container.frame.height + 20
        }
        NSGraphicsContext.restoreGraphicsState()
        let path = try #require(ProcessInfo.processInfo.environment["HUM_PILL_SCALE"])
        try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }
}
