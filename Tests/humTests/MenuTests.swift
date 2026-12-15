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

    @Test func keyHintsAreTheStopAndCancel() {
        func line(_ c: Config) -> [String] { KeyHints.hints(c).map { "\($0.key) \($0.action)" } }
        #expect(line(Config()) == ["⌃␣ transcribe", "⎋ cancel"])
        var c = Config()
        c.hotkey = "right_command"
        c.mode = .hold
        #expect(line(c) == ["Right ⌘ let go", "⎋ cancel"])
        // A take begun on the push-to-talk key names that key: letting go of it stops.
        var p = Config()
        p.holdHotkey = "right_option"
        #expect(KeyHints.hints(p, pushToTalk: true).map { "\($0.key) \($0.action)" } == ["Right ⌥ let go", "⎋ cancel"])
        #expect(KeyHints.keys("option+shift+d") == "⌥⇧D")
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
        #expect(on.badge?.stringValue == "✓")
        #expect(off.badge == nil)
        #expect(mixed.badge?.stringValue == "–")
        #expect(on.title == "Remove Fillers")
        // No mark is left for AppKit to draw on the left.
        #expect(menu.items.allSatisfy { $0.state == .off })
        // Unchecked again, the mark goes when the menu is next updated.
        MenuChecks.apply(menu)
        #expect(on.badge == nil)
    }

    @Test func miniWaveShowsTheState() {
        let rest = MiniWave.rest
        #expect(MiniWave.heights(.ready, phase: 3, level: 1, previous: rest) == rest)
        #expect(MiniWave.heights(.inactive, phase: 0, level: 1, previous: rest).allSatisfy { $0 < 0.3 })
        // A loud level enters on the right; the rest move left.
        let loud = MiniWave.heights(.recording, phase: 0, level: 1, previous: rest)
        #expect(Array(loud.prefix(4)) == Array(rest.dropFirst()))
        #expect(loud[4] > 0.8)
        let quiet = MiniWave.heights(.recording, phase: 0, level: 0, previous: rest)
        #expect(quiet[4] < 0.25)
        // A decode sweeps: the bars differ from one moment to the next.
        #expect(MiniWave.heights(.transcribing, phase: 0, level: 0, previous: rest)
            != MiniWave.heights(.transcribing, phase: 1, level: 0, previous: rest))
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

extension MenuTests {
    /// The mini wave in each state, 8x, to the PNG at `HUM_MINI_WAVE`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["HUM_MINI_WAVE"] != nil)) @MainActor
    func miniWaveSheet() throws {
        let path = try #require(ProcessInfo.processInfo.environment["HUM_MINI_WAVE"])
        let states: [MenuStatus] = [.ready, .inactive, .recording, .transcribing]
        let cell = NSSize(width: 50, height: 20)
        let image = NSImage(size: NSSize(width: cell.width * CGFloat(states.count), height: cell.height), flipped: false) { r in
            NSColor(white: 0.17, alpha: 1).setFill()
            r.fill()
            NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
                for (i, state) in states.enumerated() {
                    let wave = MiniWave(frame: NSRect(origin: .zero, size: NSSize(width: 34, height: 16)))
                    wave.status = { state }
                    var h = MiniWave.rest
                    for (n, l) in [0.9, 0.3, 0.7, 1, 0.5].enumerated() {
                        h = MiniWave.heights(state, phase: CGFloat(n), level: Float(l), previous: h)
                    }
                    wave.preview(h)
                    NSGraphicsContext.saveGraphicsState()
                    let t = NSAffineTransform()
                    t.translateX(by: CGFloat(i) * cell.width + 8, yBy: 2)
                    t.concat()
                    wave.draw(wave.bounds)
                    NSGraphicsContext.restoreGraphicsState()
                }
            }
            return true
        }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(image.size.width * 8), pixelsHigh: Int(image.size.height * 8),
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

