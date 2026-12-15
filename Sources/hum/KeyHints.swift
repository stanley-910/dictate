import AppKit

/// The small capsule by the pill: ⌃␣ transcribe, ⎋ cancel, from the hotkey.
final class KeyHints {
    struct Hint: Equatable {
        let key: String
        let action: String
    }

    static let gap: CGFloat = 6
    static let height: CGFloat = 24
    /// The pill's typeface, a touch smaller, as the hints were beside 11.5 pt words.
    static var font: NSFont { PillStyle.font(size: PillStyle.typeface.size * 10.5 / 11.5, weight: .medium) }
    /// Keycaps stay in the system font at that size: its ⌃ ⌥ ⌘ ⎋ and arrows
    /// are the ones people know, where another family draws its own or none.
    static var keyFont: NSFont { .systemFont(ofSize: PillStyle.typeface.size * 10.5 / 11.5, weight: .semibold) }

    /// The key that stops and transcribes, and Escape. Held to record: letting go stops.
    /// `pushToTalk`: the take began on `holdHotkey`, so letting go of that is what stops it.
    static func hints(_ config: Config, pushToTalk: Bool = false) -> [Hint] {
        let stop = pushToTalk ? config.holdHotkey.map { Hint(key: keys($0), action: "let go") } : nil
        return [stop ?? Hint(key: keys(config.hotkey), action: config.mode == .hold ? "let go" : "transcribe"),
                Hint(key: "⎋", action: "cancel")]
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
            NSAttributedString(string: s.replacingOccurrences(of: "␣", with: ""),
                               attributes: [.font: KeyHints.keyFont, .foregroundColor: NSColor.white])
        }

        /// The font's ␣ is a hairline beside ⌃: the space bar is drawn instead,
        /// at the stroke the other symbols have.
        private static let spaceWidth: CGFloat = 7, spaceGap: CGFloat = 1.5

        private func keyWidth(_ s: String) -> CGFloat {
            key(s).size().width + (s.contains("␣") ? HintsView.spaceGap + HintsView.spaceWidth : 0)
        }

        private func drawSpace(at x: CGFloat, mid: CGFloat) {
            let bar = NSBezierPath()
            let top = mid + 0.5, bottom = mid - 2.5
            bar.move(to: NSPoint(x: x, y: top))
            bar.line(to: NSPoint(x: x, y: bottom))
            bar.line(to: NSPoint(x: x + HintsView.spaceWidth, y: bottom))
            bar.line(to: NSPoint(x: x + HintsView.spaceWidth, y: top))
            bar.lineWidth = 1.2
            bar.lineCapStyle = .round
            bar.lineJoinStyle = .round
            NSColor.white.setStroke()
            bar.stroke()
        }

        private func word(_ s: String) -> NSAttributedString {
            NSAttributedString(string: s, attributes: [.font: KeyHints.font, .foregroundColor: PillStyle.secondaryText])
        }

        var width: CGFloat {
            var w = HintsView.pad * 2
            for (i, h) in hints.enumerated() {
                w += keyWidth(h.key) + HintsView.keyPad * 2 + HintsView.keyGap + word(h.action).size().width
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
                let cap = NSRect(x: x, y: (mid - 8.5).rounded(), width: keyWidth(h.key) + HintsView.keyPad * 2, height: 17)
                NSColor(white: 1, alpha: 0.14).setFill()
                let k4 = min(4, r)
                NSBezierPath(roundedRect: cap, xRadius: k4, yRadius: k4).fill()
                k.draw(at: NSPoint(x: cap.minX + HintsView.keyPad, y: (mid - ks.height / 2).rounded()))
                if h.key.contains("␣") {
                    drawSpace(at: cap.minX + HintsView.keyPad + ks.width + HintsView.spaceGap + 0.7, mid: cap.midY)
                }
                x = cap.maxX + HintsView.keyGap
                let w = word(h.action), ws = w.size()
                w.draw(at: NSPoint(x: x, y: (mid - ws.height / 2).rounded()))
                x += ws.width
            }
        }
    }
}
