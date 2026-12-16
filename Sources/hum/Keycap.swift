import AppKit
import Carbon.HIToolbox

/// A key drawn as a keycap: one cap per key, a rounded square (wider for a word
/// like "space") with a rim, the way macOS draws keys in menus. A cap lights up
/// while its key is held, so the keys Hum names answer as you press them.
enum Keycap {
    struct Key: Equatable {
        /// What the cap shows: a symbol (⌃ ⌥ ⌘ ⇧ ↩) or a short word.
        let label: String
        /// The key codes that light it: either side for a plain modifier.
        let codes: [CGKeyCode]
        /// For a plain modifier (either side), the flag macOS sets while it is down.
        var flag: CGEventFlags? = nil
    }

    /// "control+space" as its caps: ⌃ and space.
    static func keys(_ spec: String) -> [Key] {
        spec.lowercased().split(separator: "+").map { part in
            let p = part.trimmingCharacters(in: .whitespaces)
            if let k = named[p] { return k }
            if let code = Hotkey.modifierKeyCodes[p], let side = ["right_", "left_"].first(where: p.hasPrefix),
               let k = named[String(p.dropFirst(side.count))] {
                return Key(label: (side == "right_" ? "right " : "left ") + k.label, codes: [code])
            }
            return Key(label: p.count == 1 ? p.uppercased() : p, codes: Hotkey.keyCodes[p].map { [$0] } ?? [])
        }
    }

    private static let named: [String: Key] = {
        func k(_ label: String, _ codes: Int...) -> Key { Key(label: label, codes: codes.map { CGKeyCode($0) }) }
        func m(_ label: String, _ flag: CGEventFlags, _ codes: Int...) -> Key { Key(label: label, codes: codes.map { CGKeyCode($0) }, flag: flag) }
        let control = m("⌃", .maskControl, kVK_Control, kVK_RightControl), option = m("⌥", .maskAlternate, kVK_Option, kVK_RightOption)
        let command = m("⌘", .maskCommand, kVK_Command, kVK_RightCommand), escape = k("esc", kVK_Escape)
        return ["control": control, "ctrl": control, "option": option, "alt": option, "command": command, "cmd": command,
                "shift": m("⇧", .maskShift, kVK_Shift, kVK_RightShift), "space": k("space", kVK_Space), "escape": escape, "esc": escape,
                "return": k("↩", kVK_Return, kVK_ANSI_KeypadEnter), "tab": k("⇥", kVK_Tab), "fn": m("fn", .maskSecondaryFn, kVK_Function)]
    }()

    /// SF Symbols for the symbol caps: crisper and better centred than the font's glyphs.
    private static let symbols = ["⌃": "control", "⌥": "option", "⌘": "command", "⇧": "shift", "↩": "return", "⇥": "arrow.right.to.line"]

    /// For renders and tests: the keys to draw as held, instead of the keyboard's.
    static var pretendHeld: Set<CGKeyCode>?

    /// Keys shown held a moment longer than they were: the hotkey is let go
    /// almost as it is pressed, too soon to see. By key code, until when.
    private static var latched: [CGKeyCode: Date] = [:]

    /// Shows `keys` held for `seconds`, whatever the keyboard says.
    static func latch(_ keys: [Key], for seconds: TimeInterval) {
        let until = Date().addingTimeInterval(seconds)
        for code in keys.flatMap(\.codes) { latched[code] = until }
    }

    static func isHeld(_ key: Key) -> Bool {
        if let pretend = pretendHeld { return key.codes.contains(where: pretend.contains) }
        let now = Date()
        latched = latched.filter { $0.value > now }
        if key.codes.contains(where: { latched[$0] != nil }) { return true }
        // A plain modifier by the flag macOS sets for it, after any remapping (System
        // Settings, Karabiner): what the hotkey itself answers to. A key's raw code can
        // belong to the key it was remapped from.
        if let flag = key.flag { return CGEventSource.flagsState(.combinedSessionState).contains(flag) }
        // The keyboard's own state too: Hum's hotkey tap swallows a key like the hotkey's
        // space before the session sees it go down.
        return key.codes.contains { CGEventSource.keyState(.hidSystemState, key: $0) || CGEventSource.keyState(.combinedSessionState, key: $0) }
    }

    /// The cap's size at `height`: square for a symbol or a letter, wider for a word.
    static func size(_ key: Key, height: CGFloat) -> NSSize {
        guard symbols[key.label] == nil, key.label.count > 1 else { return NSSize(width: height, height: height) }
        let w = NSAttributedString(string: key.label, attributes: [.font: font(height)]).size().width
        return NSSize(width: max(height, ceil(w + height * 0.6)), height: height)
    }

    private static func font(_ height: CGFloat) -> NSFont { .systemFont(ofSize: (height * 0.5).rounded(), weight: .medium) }

    /// Draws `key` in `rect` in `ink`: a faint face inside a rim. Held, the face fills
    /// with the ink and the label shows in `behind`, the colour behind the cap, as a
    /// key pressed in lights up; nil cuts it out to whatever is behind the window.
    static func draw(_ key: Key, in rect: NSRect, ink: NSColor, held: Bool, behind: NSColor? = nil) {
        let r = (rect.height * 0.26).rounded()
        let face = NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r)
        ink.withAlphaComponent(held ? 0.9 : 0.07).setFill()
        face.fill()
        if !held {
            ink.withAlphaComponent(0.42).setStroke()
            let rim = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: r - 0.5, yRadius: r - 0.5)
            rim.lineWidth = 1
            rim.stroke()
        }
        let cut = held && behind == nil
        let label = held ? behind ?? .black : ink.withAlphaComponent(0.92)
        let op: NSCompositingOperation = cut ? .destinationOut : .sourceOver
        if let name = symbols[key.label],
           let symbol = NSImage(systemSymbolName: name, accessibilityDescription: key.label)?
            .withSymbolConfiguration(.init(pointSize: (rect.height * 0.48).rounded(), weight: .medium)) {
            let tinted = NSImage(size: symbol.size, flipped: false) { b in
                symbol.draw(in: b)
                label.set()
                b.fill(using: .sourceAtop)
                return true
            }
            let s = symbol.size
            tinted.draw(in: NSRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2, width: s.width, height: s.height),
                        from: .zero, operation: op, fraction: 1)
        } else {
            let f = font(rect.height)
            let text = NSAttributedString(string: key.label, attributes: [.font: f, .foregroundColor: label])
            let w = text.size().width
            // Centred on the capitals' (or the x-height's) middle, not the line box.
            let mid = key.label == key.label.lowercased() && key.label.count > 1 ? f.xHeight : f.capHeight
            let at = NSPoint(x: rect.midX - w / 2, y: rect.midY - mid / 2 + f.descender)
            if cut {
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                text.draw(at: at)
                NSGraphicsContext.current?.compositingOperation = .sourceOver
            } else {
                text.draw(at: at)
            }
        }
    }

    /// Several caps side by side, `gap` apart: their total width.
    static func width(_ keys: [Key], height: CGFloat, gap: CGFloat) -> CGFloat {
        keys.map { size($0, height: height).width }.reduce(0, +) + gap * CGFloat(max(0, keys.count - 1))
    }

    /// Draws `keys` side by side from `origin` (bottom left), each lit while held.
    static func draw(_ keys: [Key], at origin: NSPoint, height: CGFloat, gap: CGFloat, ink: NSColor, behind: NSColor? = nil) {
        var x = origin.x
        for k in keys {
            let s = size(k, height: height)
            draw(k, in: NSRect(x: x, y: origin.y, width: s.width, height: s.height), ink: ink, held: isHeld(k), behind: behind)
            x += s.width + gap
        }
    }
}

/// Watches the keys a view shows and calls back when one is pressed or let go,
/// polling about 30 times a second while it runs.
final class KeyWatch {
    private var timer: Timer?
    private var last: [Bool] = []
    var keys: [Keycap.Key] = [] { didSet { if keys != oldValue { last = []; update() } } }
    private let changed: () -> Void

    init(changed: @escaping () -> Void) { self.changed = changed }
    deinit { timer?.invalidate() }

    func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.update() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() { timer?.invalidate(); timer = nil }

    private func update() {
        let now = keys.map(Keycap.isHeld)
        if now != last { last = now; changed() }
    }
}
