import AppKit

/// The small capsule by the pill: ⌃␣ transcribe, ⎋ cancel, from the hotkey.
final class KeyHints {
    struct Hint: Equatable {
        /// The key as macOS writes it ("⌃␣"), and as Config does ("control+space") for its caps.
        let key: String
        let action: String
        var spec: String = ""
        var caps: [Keycap.Key] { Keycap.keys(spec) }
    }

    static let gap: CGFloat = 6
    static let height: CGFloat = 24
    /// The pill's typeface, a touch smaller, as the hints were beside 11.5 pt words.
    static var font: NSFont { PillStyle.font(size: PillStyle.typeface.size * 10.5 / 11.5, weight: .medium) }
    /// Keycaps stay in the system font at that size: its ⌃ ⌥ ⌘ ⎋ and arrows
    /// are the ones people know, where another family draws its own or none.
    static var keyFont: NSFont { .systemFont(ofSize: PillStyle.typeface.size * 10.5 / 11.5, weight: .semibold) }

    /// The key that stops and transcribes, and the first cancel key. Held to record: letting go stops.
    /// `pushToTalk`: the take began on `holdHotkey`, so letting go of that is what stops it.
    static func hints(_ config: Config, pushToTalk: Bool = false) -> [Hint] {
        let stop = pushToTalk ? config.holdHotkey.map { Hint(key: keys($0), action: "let go", spec: $0) } : nil
        return [stop ?? Hint(key: keys(config.hotkey), action: config.mode == .hold ? "let go" : "transcribe", spec: config.hotkey)]
            + config.cancelKeys.prefix(1).map { Hint(key: keys($0), action: "cancel", spec: $0) }
    }

    /// "control+space" as "⌃␣", as macOS writes shortcuts.
    static func keys(_ spec: String) -> String {
        let symbols = ["control": "⌃", "ctrl": "⌃", "option": "⌥", "alt": "⌥", "command": "⌘", "cmd": "⌘",
                       "shift": "⇧", "space": "␣", "return": "↩", "tab": "⇥", "escape": "⎋", "esc": "⎋"]
        return spec.lowercased().split(separator: "+").map { part in
            let p = String(part)
            if let s = symbols[p] { return s }
            if let side = ["right_", "left_"].first(where: p.hasPrefix) {
                let key = String(p.dropFirst(side.count))
                return (side == "right_" ? "Right " : "Left ") + (symbols[key] ?? key)
            }
            return p.uppercased()
        }.joined()
    }

    let panel: NSPanel
    private let view = HintsView()

    var hints: [Hint] = [] {
        didSet { view.hints = hints; view.needsDisplay = true; watch.keys = hints.flatMap(\.caps) }
    }

    /// Lights each cap while its key is held; watched only while the hints show.
    var watching = false { didSet { if watching { watch.start() } else { watch.stop() } } }
    private lazy var watch = KeyWatch { [weak self] in self?.view.needsDisplay = true }

    /// The pill's corners, at the capsule's smaller height.
    var corners: PillLook.Corners = .capsule {
        didSet { view.corners = corners; view.needsDisplay = true }
    }

    /// The corner radius for `corners`, in proportion to the pill's.
    static func radius(_ corners: PillLook.Corners) -> CGFloat {
        corners.radius(PillStyle.size.height) * height / PillStyle.size.height
    }

    var size: NSSize { NSSize(width: ceil(view.width), height: KeyHints.height) }

    init() {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 160, height: KeyHints.height),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.alphaValue = 0
        p.contentView = view
        panel = p
    }

    final class HintsView: NSView {
        var hints: [Hint] = []
        var corners: PillLook.Corners = .capsule
        private static let pad: CGFloat = 10, spacing: CGFloat = 10, keyGap: CGFloat = 5
        static let capHeight: CGFloat = 17, capGap: CGFloat = 3
        /// The capsule's own colour, for a held cap's label.
        static let fill = NSColor(srgbRed: 26 / 255, green: 26 / 255, blue: 30 / 255, alpha: 0.78)

        private func word(_ s: String) -> NSAttributedString {
            NSAttributedString(string: s, attributes: [.font: KeyHints.font, .foregroundColor: PillStyle.secondaryText])
        }

        private func capsWidth(_ h: Hint) -> CGFloat { Keycap.width(h.caps, height: HintsView.capHeight, gap: HintsView.capGap) }

        var width: CGFloat {
            var w = HintsView.pad * 2
            for (i, h) in hints.enumerated() {
                w += capsWidth(h) + HintsView.keyGap + word(h.action).size().width
                if i > 0 { w += HintsView.spacing }
            }
            return w
        }

        override func draw(_ dirtyRect: NSRect) {
            let r = KeyHints.radius(corners)
            HintsView.fill.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
            var x = HintsView.pad
            let mid = bounds.midY, ch = HintsView.capHeight
            for (i, h) in hints.enumerated() {
                if i > 0 { x += HintsView.spacing }
                Keycap.draw(h.caps, at: NSPoint(x: x, y: (mid - ch / 2).rounded()), height: ch, gap: HintsView.capGap,
                            ink: .white, behind: HintsView.fill.withAlphaComponent(1))
                x += capsWidth(h) + HintsView.keyGap
                let w = word(h.action), font = KeyHints.font
                // On the caps' middle: the capitals' middle on it.
                w.draw(at: NSPoint(x: x, y: (mid - font.capHeight / 2 + font.descender).rounded()))
                x += w.size().width
            }
        }
    }
}
