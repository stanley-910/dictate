import AppKit
import Testing
@testable import hum

@Suite struct MenuTests {
    @Test func topLineSaysHowWarmTheModelIs() {
        #expect(MenuStatus.of(.idle, loaded: true) == .ready)
        #expect(MenuStatus.of(.idle, loaded: false) == .inactive)
        #expect(MenuStatus.of(.recording, loaded: false) == .recording)
        #expect(MenuStatus.of(.transcribing, loaded: true) == .transcribing)
    }

    @Test func iconPathsReadSVG() {
        // A half circle from (3.8, 7.8) to (12.2, 7.8) bulging down: the mic's cup.
        let cup = LineIcon.path("M3.8 7.8a4.2 4.2 0 0 0 8.4 0").boundingBoxOfPath
        #expect(abs(cup.minX - 3.8) < 0.01 && abs(cup.maxX - 12.2) < 0.01)
        #expect(abs(cup.maxY - 12) < 0.01 && abs(cup.minY - 7.8) < 0.01)
        let lines = LineIcon.path("M2.5 6h2.2L8 3.2v9.6L4.7 10H2.5z").boundingBoxOfPath
        for (got, want) in [(lines.minX, 2.5), (lines.minY, 3.2), (lines.maxX, 8), (lines.maxY, 12.8)] {
            #expect(abs(got - want) < 0.001)
        }
    }

    @Test func everyIconDraws() {
        for icon in LineIcon.allCases {
            #expect(icon.image.isTemplate)
            #expect(icon.image.cgImage(forProposedRect: nil, context: nil, hints: nil) != nil)
        }
    }
}

extension MenuTests {
    /// Every menu icon at 4x, to one PNG at the path in `HUM_MENU_ICONS`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_MENU_ICONS"] != nil))
    func iconSheet() throws {
        let path = try #require(ProcessInfo.processInfo.environment["HUM_MENU_ICONS"])
        let icons = LineIcon.allCases
        let cell = 64
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: cell * icons.count, pixelsHigh: cell, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: cell * icons.count, height: cell).fill()
        for (i, icon) in icons.enumerated() {
            icon.image.draw(in: NSRect(x: i * cell, y: 0, width: cell, height: cell))
        }
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    }
}
