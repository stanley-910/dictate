import AppKit
import Testing
@testable import hum

/// The menu bar icon, the font, the bird's clock and a waveform that runs from the start.
@MainActor struct AppearanceChoicesTests {
    /// Recording, the waveform scrolls from the first frame even in silence: it is listening.
    @Test(arguments: [Indicator.Mode.recording, .armed, .ending])
    func waveformRunsInSilence(_ mode: Indicator.Mode) {
        let wave = WaveView(frame: NSRect(x: 0, y: 0, width: 192, height: 36))
        wave.mode = mode
        wave.target = 0
        #expect(wave.moving)
        #expect(wave.tick())
        for _ in 0..<20 { wave.tick() }
        #expect(wave.tick())
    }

    /// No input stays still until a sound comes.
    @Test func noInputHoldsStill() {
        let wave = WaveView(frame: NSRect(x: 0, y: 0, width: 192, height: 36))
        wave.mode = .micIssue
        wave.target = 0
        #expect(!wave.moving)
        #expect(!wave.tick())
    }

    @Test func idleLevelIsFaint() {
        let levels = (0..<200).map(WaveView.idleLevel)
        #expect(levels.allSatisfy { $0 >= 0.03 && $0 <= 0.08 })
        #expect(Set(levels).count > 10)
    }

    /// A font file is loaded for Hum alone and drawn as the family it holds.
    @Test func fontFile() {
        let path = "/System/Library/Fonts/Geneva.ttf"
        #expect(PillStyle.isFontFile(path) && PillStyle.isFontFile("~/Fonts/x.otf") && !PillStyle.isFontFile("Menlo"))
        #expect(PillStyle.family(path) == "Geneva")
        #expect(PillStyle.family("/no/such/font.otf") == nil)
        #expect(PillStyle.family("Menlo") == "Menlo")
        let old = PillStyle.typeface
        defer { PillStyle.typeface = old }
        PillStyle.typeface = .init(family: path, size: 12)
        #expect(PillStyle.labelFont.familyName == "Geneva")
        PillStyle.typeface = .init(family: "/no/such/font.otf", size: 12)
        #expect(PillStyle.labelFont.familyName == NSFont.systemFont(ofSize: 12).familyName)
    }

    /// The font pop-up lists System, the families and Choose File…, shows a chosen
    /// file by name, and picking an item writes it.
    @Test func fontPopUpWrites() {
        var written: [String?] = []
        let menu = NSMenu()
        FontPopUp.fill(menu, value: "/System/Library/Fonts/Geneva.ttf")
        #expect(menu.items.first?.title == "System")
        #expect(menu.items.contains { $0.title == "Geneva.ttf" })
        #expect(menu.items.last?.title == "Choose Font File…")
        #expect(FontPopUp.index(in: menu, of: "/System/Library/Fonts/Geneva.ttf") > 0)
        let coordinator = FontPopUp.Coordinator()
        coordinator.parent = FontPopUp(value: nil) { written.append($0) }
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        FontPopUp.fill(button.menu!, value: nil)
        let family = SettingsModel.fontFamilies.first!
        button.selectItem(withTitle: family)
        coordinator.picked(button)
        button.selectItem(at: 0)
        coordinator.picked(button)
        // System is written as a word, so it is not taken for unset (Charter).
        #expect(written == [family, Config.systemFont])
    }

    /// The font menu shows each family in its own face, a symbol font in the menu's,
    /// and builds quickly enough to open without a pause.
    @Test func fontMenuShowsEachFace() {
        let menu = NSMenu()
        let start = Date()
        FontPopUp.fill(menu, value: nil)
        let took = Date().timeIntervalSince(start)
        #expect(took < 1.5)
        let menlo = menu.items.first { $0.title == "Menlo" }
        #expect((menlo?.attributedTitle?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.familyName == "Menlo")
        #expect(FontPopUp.sample("Menlo") != nil)
    }

    /// The words under the bird and in the rewind are set in the pill's font.
    @Test func birdWordsFollowTheFont() {
        let old = PillStyle.typeface
        defer { PillStyle.typeface = old }
        PillStyle.typeface = .init(family: "Menlo", size: 12)
        #expect(WaveView.captionFont.familyName == "Menlo")
        #expect(PillStyle.font(size: 9.5, weight: .medium).familyName == "Menlo")
        #expect(PillStyle.managerWeight(.regular) == 5 && PillStyle.managerWeight(.bold) == 9)
    }

    /// The classic dot says the state with its colour, as the old icon did.
    @Test(arguments: [
        (MenuBarIcon.State.idle, nil as Indicator.Mode?, MenuBarIcon.Dot.idle),
        (.dim, nil, .dim),
        (.recording, .recording, .recording),
        (.recording, .armed, .armed),
        (.recording, .ending, .ending),
        (.transcribing, .transcribing, .transcribing),
        (.idle, .pasted, .landed),
        (.idle, .sent, .landed),
        (.idle, .copied, .landed),
        (.idle, .silent, .idle),
    ])
    func dotFollowsTheState(_ state: MenuBarIcon.State, _ mode: Indicator.Mode?, _ dot: MenuBarIcon.Dot) {
        #expect(MenuBarIcon.dot(state, mode: mode) == dot)
        #expect((MenuBarIcon.color(dot) == nil) == (dot == .idle || dot == .dim))
    }

    @Test func newSettingsRead() throws {
        let c = try JSONDecoder().decode(Config.self, from: #"{"birdClock": "always", "menuBarIcon": "dot"}"#.data(using: .utf8)!)
        #expect(c.birdClock == .always && c.menuBarIcon == .dot)
        let bad = try JSONDecoder().decode(Config.self, from: #"{"birdClock": "never", "menuBarIcon": "moon"}"#.data(using: .utf8)!)
        #expect(bad.birdClock == .always && bad.menuBarIcon == .waveform)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("choices-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: (any Error).self) { try Setup.set("menuBarIcon", to: .string("moon"), in: url) }
        try Setup.set("menuBarIcon", to: .string("hidden"), in: url)
        try Setup.set("birdClock", to: .string("always"), in: url)
        let saved = try JSONDecoder().decode(Config.self, from: Data(contentsOf: url))
        #expect(saved.menuBarIcon == .hidden && saved.birdClock == .always)
    }

    /// Every waveform style has its own small picture for the menu.
    @Test func everyStyleHasAMenuIcon() {
        for wave in PillLook.Wave.allCases {
            let icon = WaveView.menuIcon(wave)
            #expect(icon.isTemplate && icon.size == NSSize(width: 26, height: 14))
        }
    }
}
