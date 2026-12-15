import AppKit
import Testing
@testable import hum

@Suite struct PillWidthTests {
    @Test func dragWidensAboutTheMiddle() {
        // The right side pulled out 40 pt: 80 pt wider, the left mirroring it.
        #expect(PillWidth.width(from: 192, grabbedAt: 196, now: 236, center: 100) == 272)
        // The left side pulled in works the same way, kept within range.
        #expect(PillWidth.width(from: 192, grabbedAt: 4, now: 30, center: 100) == 150)
        #expect(PillWidth.width(from: 192, grabbedAt: 196, now: 900, center: 100) == PillWidth.range.upperBound)
        #expect(PillWidth.clamp(.nan) == PillStyle.size.width)
    }

    /// A wider pill is longer, never taller, and a label widens it only past its own width.
    @Test func widthLeavesTheRestAlone() {
        #expect(PillStyle.width(label: 0, resting: 300) == 300)
        #expect(PillStyle.width(label: 30, resting: 300) == 300)
        #expect(PillStyle.width(label: 200, resting: 192) > 192)
        #expect(PillStyle.maxBars > PillStyle.bars)
    }

    /// The surface fills the container, sides and all.
    @Test @MainActor func surfaceFillsTheContainer() {
        let container = PillContainer()
        let surface = NSView()
        container.surface = surface
        container.frame = NSRect(x: 0, y: 0, width: 300, height: PillStyle.size.height)
        #expect(surface.frame.size == NSSize(width: 300, height: PillStyle.size.height))
        #expect(container.bounds.size == container.frame.size)
    }

    /// The recording pill at its own width and wider, to the PNG at `HUM_PILL_WIDTH`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_PILL_WIDTH"] != nil)) @MainActor
    func scaleSheet() throws {
        let render = PillRender()
        let widths: [CGFloat] = [PillStyle.size.width, 320]
        let sheet = NSSize(width: 360, height: PillStyle.size.height * 2 + 60)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(sheet.width * 2), pixelsHigh: Int(sheet.height * 2),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = sheet
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(white: 0.9, alpha: 1).setFill()
        NSRect(origin: .zero, size: sheet).fill()
        var y: CGFloat = 20
        for width in widths {
            var look = PillLook()
            look.corners = .square
            let wave = render.wave(.recording, levels: PillRender.speech(PillStyle.maxBars), level: 0.7, look: look)
            let size = NSSize(width: width, height: PillStyle.size.height)
            let surface = PillSurface(frame: NSRect(origin: .zero, size: size), wave: wave, standIn: true)
            surface.look = wave.look
            surface.appearance = NSAppearance(named: .darkAqua)
            let container = PillContainer()
            container.surface = surface
            container.frame = NSRect(origin: .zero, size: size)
            let inner = try #require(container.bitmapImageRepForCachingDisplay(in: container.bounds))
            container.cacheDisplay(in: container.bounds, to: inner)
            inner.draw(in: NSRect(x: 20, y: y, width: container.frame.width, height: container.frame.height))
            y += container.frame.height + 20
        }
        NSGraphicsContext.restoreGraphicsState()
        let path = try #require(ProcessInfo.processInfo.environment["HUM_PILL_WIDTH"])
        try #require(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: path))
    }
}
