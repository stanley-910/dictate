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

    @Test func keyHintsNameTheStopAndWhatToHoldWithIt() {
        func line(_ c: Config) -> [String] { KeyHints.hints(c).map { "\($0.key) \($0.action)" } }
        #expect(line(Config()) == ["⌃Space transcribe", "+⇧ copy", "+⌃ send", "⎋ cancel"])
        var c = Config()
        c.modifiers = ["option": .send]
        c.hotkey = "right_command"
        c.mode = .hold
        #expect(line(c) == ["Right ⌘ let go", "+⌥ send", "⎋ cancel"])
        #expect(Config().pillKeyHints)
    }

    /// The capsule's corners follow the pill's, in proportion.
    @Test func keyHintCornersFollowThePill() {
        #expect(KeyHints.radius(.capsule) == KeyHints.height / 2)
        #expect(KeyHints.radius(.rounded) < KeyHints.radius(.capsule))
        #expect(KeyHints.radius(.square) < KeyHints.radius(.rounded))
    }

    /// Checks sit at the right, not in a column of their own on the left.
    @Test @MainActor func checksAreOnTheRight() {
        let menu = NSMenu()
        let on = menu.addItem(withTitle: "Remove Fillers", action: nil, keyEquivalent: "")
        on.state = .on
        let off = menu.addItem(withTitle: "Mute Sounds", action: nil, keyEquivalent: "")
        let mixed = menu.addItem(withTitle: "Oxford Comma", action: nil, keyEquivalent: "")
        mixed.state = .mixed
        MenuChecks.apply(menu)
        #expect(!menu.showsStateColumn)
        #expect(on.attributedTitle?.string == "Remove Fillers\t✓")
        #expect(off.attributedTitle?.string == "Mute Sounds")
        #expect(mixed.attributedTitle?.string == "Oxford Comma\t–")
        #expect(MenuChecks.base(on.title) == "Remove Fillers")
        // Unchecked again, the mark goes when the menu is next updated.
        on.state = .off
        MenuChecks.apply(menu)
        #expect(on.title == "Remove Fillers")
        #expect(on.attributedTitle?.string != "Remove Fillers\t✓")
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

extension MenuTests {
    /// The key-hint capsule at 4x, to the PNG at `HUM_KEY_HINTS`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_KEY_HINTS"] != nil)) @MainActor
    func keyHintSheet() throws {
        let path = try #require(ProcessInfo.processInfo.environment["HUM_KEY_HINTS"])
        let k = KeyHints()
        k.hints = KeyHints.hints(Config())
        k.corners = .rounded
        let view = try #require(k.panel.contentView)
        view.frame = NSRect(origin: .zero, size: k.size)
        let image = NSImage(size: NSSize(width: k.size.width + 40, height: k.size.height + 40), flipped: false) { r in
            NSColor(srgbRed: 0.9, green: 0.886, blue: 0.86, alpha: 1).setFill()
            r.fill()
            NSGraphicsContext.current?.cgContext.translateBy(x: 20, y: 20)
            view.draw(view.bounds)
            return true
        }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(image.size.width * 4), pixelsHigh: Int(image.size.height * 4),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    }
}
