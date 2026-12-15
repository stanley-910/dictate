import AppKit

/// The small capsule by the pill: ⌃Space transcribe +⇧ copy +⌃ send
/// ⎋ cancel, from the hotkey and delivery modifiers in the config. Copy
/// and send are modifiers held with the stop, so they read as added to it.
final class KeyHints {
    struct Hint: Equatable {
        let key: String
        let action: String
    }

    static let gap: CGFloat = 6
    static let height: CGFloat = 24
    static let font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
    static let keyFont = NSFont.systemFont(ofSize: 10.5, weight: .semibold)

    /// The stop, then copy and send held with it, then cancel; a delivery
    /// no modifier gives is left out. Held to record: letting go stops.
    static func hints(_ config: Config) -> [Hint] {
        let symbols = ["control": "⌃", "option": "⌥", "command": "⌘", "shift": "⇧"]
        // "⌃ Space" as "⌃Space": a modifier sits against the key it goes with.
        let stop = ShortcutRecorder.display(config.hotkey).split(separator: " ").reduce("") { line, part in
            line.isEmpty || symbols.values.contains(String(line.suffix(1))) ? line + part : line + " " + part
        }
        var out = [Hint(key: stop, action: config.mode == .hold ? "let go" : "transcribe")]
        for delivery in [Config.Delivery.copy, .send] {
            if let name = SettingsModel.modifierNames.first(where: { config.modifiers[$0] == delivery }), let key = symbols[name] {
                out.append(Hint(key: "+" + key, action: delivery.rawValue))
            }
        }
        return out + [Hint(key: "⎋", action: "cancel")]
    }

    let panel: NSPanel
    private let view = HintsView()

    var hints: [Hint] = [] {
        didSet { view.hints = hints; view.needsDisplay = true }
    }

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
        private static let pad: CGFloat = 10, keyPad: CGFloat = 5, spacing: CGFloat = 8, keyGap: CGFloat = 4

        private func key(_ s: String) -> NSAttributedString {
            NSAttributedString(string: s, attributes: [.font: KeyHints.keyFont, .foregroundColor: NSColor.white])
        }

        private func word(_ s: String) -> NSAttributedString {
            NSAttributedString(string: s, attributes: [.font: KeyHints.font, .foregroundColor: PillStyle.secondaryText])
        }

        var width: CGFloat {
            var w = HintsView.pad * 2
            for (i, h) in hints.enumerated() {
                w += key(h.key).size().width + HintsView.keyPad * 2 + HintsView.keyGap + word(h.action).size().width
                if i > 0 { w += HintsView.spacing }
            }
            return w
        }

        override func draw(_ dirtyRect: NSRect) {
            let r = KeyHints.radius(corners)
            NSColor(srgbRed: 26 / 255, green: 26 / 255, blue: 30 / 255, alpha: 0.78).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
            var x = HintsView.pad
            let mid = bounds.midY
            for (i, h) in hints.enumerated() {
                if i > 0 { x += HintsView.spacing }
                let k = key(h.key), ks = k.size()
                let cap = NSRect(x: x, y: (mid - 8.5).rounded(), width: ks.width + HintsView.keyPad * 2, height: 17)
                NSColor(white: 1, alpha: 0.14).setFill()
                let k4 = min(4, r)
                NSBezierPath(roundedRect: cap, xRadius: k4, yRadius: k4).fill()
                k.draw(at: NSPoint(x: cap.minX + HintsView.keyPad, y: (mid - ks.height / 2).rounded()))
                x = cap.maxX + HintsView.keyGap
                let w = word(h.action), ws = w.size()
                w.draw(at: NSPoint(x: x, y: (mid - ws.height / 2).rounded()))
                x += ws.width
            }
        }
    }
}
