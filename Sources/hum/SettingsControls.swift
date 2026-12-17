import AppKit
import Carbon.HIToolbox
import SwiftUI

// MARK: Pill preview

/// The real pill views, drawn over a small stand-in desktop so the
/// transparency shows. Hovering plays it: the waveform follows a voice made
/// up on the spot, a decode sweeps, a send washes mint. Each state shows only
/// as much waveform as its label leaves room for, as the pill does.
struct PillPreview: NSViewRepresentable {
    /// Every state with a colour of its own, in the order a take goes through them.
    enum State: String, CaseIterable, Identifiable {
        case recording, cancel, transcribing, send, pasted, sent, copied
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var mode: Indicator.Mode {
            switch self {
            case .recording: .recording
            case .cancel: .armed
            case .transcribing: .transcribing
            case .send: .sendArmed
            case .pasted: .pasted
            case .sent: .sent
            case .copied: .copied
            }
        }
        /// Sweeping, or listening: these keep moving while hovered.
        var sweeps: Bool { self == .transcribing || self == .send }
        var listens: Bool { self == .recording || self == .cancel }
    }

    var look: PillLook
    var state: State
    /// The font as set now: the preview shows it as soon as it is picked.
    var typeface = PillStyle.typeface

    func makeNSView(context: Context) -> PillPreviewView { PillPreviewView() }

    func updateNSView(_ view: PillPreviewView, context: Context) {
        // Settings runs in Hum itself: the font it shows is the one the pill draws with.
        if PillStyle.typeface != typeface { PillStyle.typeface = typeface; view.typefaceChanged() }
        view.show(look: look, state: state)
    }
}

final class PillPreviewView: NSView {
    private let wave = WaveView()
    private lazy var surface = PillSurface(frame: NSRect(origin: .zero, size: PillStyle.size), wave: wave, standIn: true)
    private var timer: Timer?
    private var tracking: NSTrackingArea?
    private var state: PillPreview.State = .recording
    private var frameCount = 0
    private var started = Date()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        addSubview(surface)
        rest()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 96) }

    func show(look: PillLook, state: PillPreview.State) {
        let changed = state != self.state
        surface.look = look
        self.state = state
        if changed { rest() }
        layoutPill()
        needsDisplay = true
    }

    /// The font changed: labels are measured and drawn again.
    func typefaceChanged() {
        wave.needsDisplay = true
        layoutPill()
        needsDisplay = true
    }

    /// A still frame: a take mid-sentence.
    private func rest() {
        wave.mode = state.mode
        wave.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // A decode a moment in; a paste or send already landed.
        started = Date().addingTimeInterval(state == .transcribing ? -0.42 : state == .pasted || state == .sent ? -1 : 0)
        wave.since = started
        // What a quick decode holds on Pasted and Sent.
        wave.decodedIn = state == .pasted ? 0.38 : state == .sent ? 0.52 : nil
        wave.reset()
        wave.preview(levels: PillPreviewView.voice(PillStyle.bars, from: 0), level: 0.6,
                     sweep: state.sweeps ? 0.45 : nil)
        frameCount = PillStyle.bars
        layoutPill()
    }

    /// Made-up speech: syllables, words and a breath now and then.
    static func voice(_ count: Int, from start: Int) -> [Float] {
        (start..<start + count).map { i in
            let x = Float(i)
            let syllable = abs(sin(x * 0.55)) * (0.6 + 0.4 * sin(x * 0.13 + 1.1))
            let breath: Float = (i % 46) > 38 ? 0.05 : 1
            return min(1, 0.05 + 0.9 * syllable * breath)
        }
    }

    private func layoutPill() {
        let width = PillStyle.width(label: wave.labelWidth(at: Date()))
        surface.frame = NSRect(x: ((bounds.width - width) / 2).rounded(), y: ((bounds.height - PillStyle.size.height) / 2).rounded(),
                               width: width, height: PillStyle.size.height)
    }

    override func layout() {
        super.layout()
        layoutPill()
    }

    // MARK: Hover plays it

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    override func mouseEntered(with event: NSEvent) {
        guard timer == nil else { return }
        wave.startSweep()
        // A landing plays again from the start: the fill, or the border coming up.
        if state == .pasted || state == .sent { wave.since = Date() }
        let t = Timer(timeInterval: PillClock.frame, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    override func mouseExited(with event: NSEvent) {
        timer?.invalidate()
        timer = nil
        rest()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { timer?.invalidate(); timer = nil }
    }

    private func step() {
        frameCount += 1
        if state.listens {
            // As loud as the made-up voice is now, in the RMS the recorder would report.
            let level = PillPreviewView.voice(1, from: frameCount)[0]
            wave.target = level <= 0.06 ? 0 : pow(10, (level * 40 - 50) / 20)
        }
        if wave.tick() { wave.needsDisplay = true }
    }

    deinit { timer?.invalidate() }
}

// MARK: Keycap menu

/// A label (a keycap, "None", "Off") that opens an AppKit menu below itself
/// when clicked anywhere on it. SwiftUI's `Menu` with a plain button style
/// drew its label greyed and could stop opening after the first pick.
struct KeycapMenu<Label: View>: View {
    /// Titles and what each does; a nil entry is a separator.
    let items: [(title: String, action: () -> Void)?]
    @ViewBuilder var label: () -> Label
    // Rebuilt with the view; `updateNSView` hands the newest one its NSView.
    private let anchor = MenuAnchor.Box()

    var body: some View {
        Button { anchor.pop(items) } label: { label().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .background(MenuAnchor(box: anchor))
            .fixedSize()
    }
}

/// The AppKit view a `KeycapMenu` pops its menu from.
struct MenuAnchor: NSViewRepresentable {
    final class Box {
        weak var view: NSView?
        private var actions: [() -> Void] = []

        func pop(_ items: [(title: String, action: () -> Void)?]) {
            guard let view else { return }
            let menu = NSMenu()
            actions = []
            for item in items {
                guard let item else { menu.addItem(.separator()); continue }
                let m = NSMenuItem(title: item.title, action: #selector(picked(_:)), keyEquivalent: "")
                m.target = self
                m.tag = actions.count
                actions.append(item.action)
                menu.addItem(m)
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.isFlipped ? view.bounds.maxY + 4 : -4), in: view)
        }

        @objc func picked(_ item: NSMenuItem) {
            guard actions.indices.contains(item.tag) else { return }
            actions[item.tag]()
        }
    }

    let box: Box
    func makeNSView(context: Context) -> NSView { let v = NSView(); box.view = v; return v }
    func updateNSView(_ v: NSView, context: Context) { box.view = v }
}

// MARK: Shortcut recorder

/// A field that records a shortcut as hum writes it ("control+space",
/// "right_command"). Click it, press the keys; Escape cancels, Delete clears.
struct ShortcutField: NSViewRepresentable {
    var spec: String?
    var placeholder = "Set shortcut"
    var dim = false
    /// A cancel key: Escape on its own records, a lone modifier doesn't.
    var forCancel = false
    /// A key the tap swallows (mute, paste last): a lone modifier doesn't record.
    var keyOnly = false
    /// Waits for keys as soon as it shows.
    var autoStart = false
    /// The row that already uses a key, which is then refused.
    var isTaken: (String) -> String? = { _ in nil }
    var onChange: (String?) -> Void = { _ in }
    var onRecording: (Bool) -> Void = { _ in }

    func makeNSView(context: Context) -> ShortcutRecorder {
        let v = ShortcutRecorder()
        v.onChange = onChange
        v.onRecording = onRecording
        v.forCancel = forCancel
        v.keyOnly = keyOnly
        v.isTaken = isTaken
        if autoStart { DispatchQueue.main.async { v.beginRecording() } }
        return v
    }

    func updateNSView(_ v: ShortcutRecorder, context: Context) {
        v.onChange = onChange
        v.onRecording = onRecording
        v.placeholder = placeholder
        v.forCancel = forCancel
        v.keyOnly = keyOnly
        v.isTaken = isTaken
        v.dim = dim
        v.spec = spec
    }
}

extension ShortcutField {
    /// Lines the field up with its row's title, as a text field would; an
    /// AppKit view otherwise sits on its bottom edge, a line below.
    func titleAligned() -> some View {
        frame(height: 24).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
    }
}

final class ShortcutRecorder: NSView {
    var spec: String? { didSet { if spec != oldValue { invalidateIntrinsicContentSize(); needsDisplay = true } } }
    var placeholder = "Set shortcut"
    var onChange: (String?) -> Void = { _ in }
    var onRecording: (Bool) -> Void = { _ in }
    private var recording = false {
        didSet {
            guard recording != oldValue else { return }
            held = []
            refused = nil
            onRecording(recording)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    /// Modifiers held while it waits for keys, drawn as solid keycaps.
    private var held: NSEvent.ModifierFlags = [] { didSet { if held != oldValue { needsDisplay = true } } }
    /// The row that already has the key just pressed, said in red for a moment.
    private var refused: String? { didSet { if refused != oldValue { invalidateIntrinsicContentSize(); needsDisplay = true } } }
    var isTaken: (String) -> String? = { _ in nil }
    /// Modifiers seen while recording, to catch a lone modifier tapped on its own.
    private var loneCandidate: UInt16?

    override var acceptsFirstResponder: Bool { true }
    var forCancel = false
    var keyOnly = false

    func beginRecording() {
        guard !dim, window != nil else { return }
        recording = true
        window?.makeFirstResponder(self)
    }
    /// Drawn dimmed: a row that only shows another row's key.
    var dim = false { didSet { needsDisplay = true } }

    override var intrinsicContentSize: NSSize {
        if recording { return NSSize(width: max(ShortcutRecorder.listeningWidth, ceil(refusal?.size().width ?? 0)), height: 24) }
        return NSSize(width: max(60, ceil(caps().last?.cap.maxX ?? text.size().width)), height: 24)
    }

    /// While waiting: a ghost cap per modifier, then the slot for the key.
    static let listeningMods: [(String, NSEvent.ModifierFlags)] = [("⌃", .control), ("⌥", .option), ("⌘", .command), ("⇧", .shift)]
    static let listeningWidth: CGFloat = CGFloat(listeningMods.count) * 26 + 44

    private var refusal: NSAttributedString? {
        refused.map { NSAttributedString(string: "Taken by \($0)", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium),
                                                                              .foregroundColor: NSColor.systemRed]) }
    }

    private func drawListening() {
        if let t = refusal {
            let size = t.size()
            t.draw(at: NSPoint(x: bounds.width - size.width, y: (bounds.height - size.height) / 2))
            return
        }
        var x = bounds.width - ShortcutRecorder.listeningWidth
        let y = (bounds.height - 20) / 2
        let font = NSFont.systemFont(ofSize: 11, weight: .medium)
        for (glyph, flag) in ShortcutRecorder.listeningMods {
            let r = NSRect(x: x, y: y, width: 22, height: 20)
            let down = held.contains(flag)
            if down {
                ShortcutRecorder.keyFace.setFill()
                NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
            } else {
                NSColor.tertiaryLabelColor.setStroke()
                let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
                p.lineWidth = 1
                p.stroke()
            }
            let t = NSAttributedString(string: glyph, attributes: [.font: font, .foregroundColor: down ? NSColor.labelColor : NSColor.tertiaryLabelColor])
            let size = t.size()
            t.draw(at: NSPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2))
            x += 26
        }
        let slot = NSRect(x: x, y: y, width: 44, height: 20)
        NSColor.controlAccentColor.setStroke()
        let p = NSBezierPath(roundedRect: slot.insetBy(dx: 0.75, dy: 0.75), xRadius: 4, yRadius: 4)
        p.lineWidth = 1.5
        p.stroke()
    }

    static let keyFace = NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(srgbRed: 0x3A / 255, green: 0x3A / 255, blue: 0x3D / 255, alpha: 1)
            : NSColor(srgbRed: 0xE8 / 255, green: 0xE8 / 255, blue: 0xED / 255, alpha: 1)
    }

    /// Each keycap's text and frame, left to right from x = 0.
    private func caps() -> [(text: NSAttributedString, cap: NSRect)] {
        guard !recording, let spec else { return [] }
        var x: CGFloat = 0
        return ShortcutRecorder.parts(spec).map { part in
            let t = NSAttributedString(string: part, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium),
                                                                   .foregroundColor: NSColor.labelColor])
            let w = max(22, ceil(t.size().width) + 12)
            defer { x += w + 4 }
            return (t, NSRect(x: x, y: 2, width: w, height: 20))
        }
    }

    /// One keycap per part: ["⌃", "Space"], ["Right ⌘"].
    static func parts(_ spec: String) -> [String] { display(spec).components(separatedBy: " ").reduce(into: []) { out, p in
        // "Right ⌘" stays one cap.
        if let last = out.last, last == "Right" || last == "Left" { out[out.count - 1] = last + " " + p } else { out.append(p) }
    } }

    /// Shown as macOS writes shortcuts: ⌃ Space, Right ⌘.
    static func display(_ spec: String) -> String {
        let names: [String: String] = ["control": "⌃", "ctrl": "⌃", "option": "⌥", "alt": "⌥", "command": "⌘", "cmd": "⌘", "shift": "⇧",
                                       "space": "Space", "escape": "esc", "esc": "esc", "return": "↩", "tab": "⇥", "grave": "`",
                                       "fn": "fn", "slash": "/", "period": ".", "comma": ",", "semicolon": ";", "quote": "'"]
        return spec.lowercased().split(separator: "+").map { part -> String in
            let p = String(part)
            if let n = names[p] { return n }
            if p.hasPrefix("right_") || p.hasPrefix("left_") {
                let side = p.hasPrefix("right_") ? "Right " : "Left "
                return side + (names[String(p.split(separator: "_").last ?? "")] ?? p)
            }
            return p.uppercased()
        }.joined(separator: " ")
    }

    private var text: NSAttributedString {
        let s = recording ? "Press keys…" : spec.map(ShortcutRecorder.display) ?? placeholder
        let color: NSColor = recording ? .controlAccentColor : spec == nil ? .secondaryLabelColor : .labelColor
        return NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: color])
    }

    /// Keycaps, right-aligned as the design has them; "Set shortcut" or
    /// "Press keys…" in their place when there is none or one is being typed.
    override func draw(_ dirtyRect: NSRect) {
        if recording { return drawListening() }
        let caps = self.caps()
        guard let end = caps.last?.cap.maxX else {
            let t = text, size = t.size()
            NSGraphicsContext.current?.cgContext.setAlpha(dim ? 0.5 : 1)
            t.draw(at: NSPoint(x: bounds.width - size.width, y: (bounds.height - size.height) / 2))
            return
        }
        let shift = bounds.width - end
        NSGraphicsContext.current?.cgContext.setAlpha(dim ? 0.5 : 1)
        for (t, cap) in caps {
            let r = cap.offsetBy(dx: shift, dy: (bounds.height - 24) / 2)
            ShortcutRecorder.keyFace.setFill()
            NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
            let size = t.size()
            t.draw(at: NSPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2))
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard !dim else { return }
        recording.toggle()
        if recording { window?.makeFirstResponder(self) }
    }

    override func resignFirstResponder() -> Bool {
        recording = false
        return super.resignFirstResponder()
    }

    /// Leaving the window (another app, another window) ends the wait for keys:
    /// the hotkeys are off while it waits, and must not stay off out of sight.
    private var keyObserver: NSObjectProtocol?
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
        keyObserver = nil
        if newWindow == nil { recording = false }
        guard let newWindow else { return }
        keyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: newWindow,
                                                             queue: .main) { [weak self] _ in self?.recording = false }
    }

    /// Whether it is waiting for keys (for tests).
    var isWaitingForKeys: Bool { recording }

    override func keyDown(with event: NSEvent) {
        guard recording else { return super.keyDown(with: event) }
        loneCandidate = nil
        refused = nil
        let code = Int(event.keyCode)
        let flags = event.modifierFlags.intersection([.control, .option, .command, .shift])
        if flags.isEmpty && code == kVK_Escape { return forCancel ? finish("escape") : (recording = false) }
        if flags.isEmpty && (code == kVK_Delete || code == kVK_ForwardDelete) {
            recording = false
            onChange(nil)
            return
        }
        guard let name = Hotkey.keyCodes.first(where: { Int($0.value) == code && $0.key != "esc" })?.key else { NSSound.beep(); return }
        var parts: [String] = []
        if flags.contains(.control) { parts.append("control") }
        if flags.contains(.option) { parts.append("option") }
        if flags.contains(.command) { parts.append("command") }
        if flags.contains(.shift) { parts.append("shift") }
        // A bare letter would fire while typing.
        guard !parts.isEmpty || name.hasPrefix("f") && name.count > 1 else { NSSound.beep(); return }
        parts.append(name)
        finish(parts.joined(separator: "+"))
    }

    /// A modifier pressed and let go with nothing else is a lone-modifier shortcut (Right ⌘, fn).
    override func flagsChanged(with event: NSEvent) {
        guard recording else { return super.flagsChanged(with: event) }
        held = event.modifierFlags.intersection([.control, .option, .command, .shift])
        if held.isEmpty == false { refused = nil }
        let code = event.keyCode
        let names = Hotkey.modifierKeyCodes
        guard !forCancel, !keyOnly, let name = names.first(where: { $0.value == code })?.key else { return }
        let down = event.modifierFlags.intersection([.control, .option, .command, .shift, .function]).isEmpty == false
        if down {
            loneCandidate = loneCandidate == nil ? code : UInt16.max
        } else if loneCandidate == code {
            finish(name)
        }
    }

    private func finish(_ spec: String) {
        guard Hotkey.parse(spec) != nil else { recording = false; NSSound.beep(); return }
        if let owner = isTaken(spec) { return refuse(owner) }
        recording = false
        onChange(spec)
    }

    /// A key another row has: shake, say whose it is, and keep waiting.
    private func refuse(_ owner: String) {
        held = []
        refused = owner
        wantsLayer = true
        let shake = CAKeyframeAnimation(keyPath: "transform.translation.x")
        shake.values = [0, -5, 5, -4, 4, -2, 0]
        shake.duration = 0.3
        layer?.add(shake, forKey: "shake")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
            if self?.refused == owner { self?.refused = nil }
        }
    }
}

// MARK: Colour well

/// A colour row: the hex, and a plain swatch with no frame that opens the colour panel.
struct PillColorWell: View {
    let title: String
    let key: WritableKeyPath<PillLook.Colors, String?>
    let look: PillLook
    let model: SettingsModel
    @Environment(\.humTheme) private var theme

    var body: some View {
        let color = look.colors.color(key)
        let custom = look.colors[keyPath: key] != nil
        LabeledContent(title) {
            HStack(spacing: 10) {
                if custom {
                    Button { model.setColor(key, nil) } label: { Image(systemName: "arrow.counterclockwise") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary)
                        .help("Reset \(title.lowercased())")
                }
                Text(PillLook.hex(color)).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary)
                Button { ColorPanelLink.shared.open(color, title: title) { model.setColor(key, $0) } } label: {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color(nsColor: color))
                        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(theme.border, lineWidth: 0.5))
                        .frame(width: 34, height: 20)
                }
                .buttonStyle(.plain)
                .help("Choose \(title.lowercased())")
                .accessibilityLabel(title)
            }
        }
    }
}

/// The shared colour panel, pointed at whichever swatch was clicked last.
final class ColorPanelLink: NSObject {
    static let shared = ColorPanelLink()
    private var apply: ((NSColor) -> Void)?

    func open(_ color: NSColor, title: String, _ apply: @escaping (NSColor) -> Void) {
        let panel = NSColorPanel.shared
        self.apply = nil
        panel.showsAlpha = false
        panel.color = color
        panel.title = title
        self.apply = apply
        panel.setTarget(self)
        panel.setAction(#selector(changed(_:)))
        panel.isContinuous = true
        panel.orderFront(nil)
    }

    @objc private func changed(_ panel: NSColorPanel) {
        apply?(panel.color.usingColorSpace(.sRGB) ?? panel.color)
    }
}

// MARK: The design's palette, switch and icons

/// Settings in Hum's own greys: graphite where macOS would use the accent blue.
struct HumTheme {
    let dark: Bool
    private func c(_ light: UInt32, _ dark: UInt32, _ alpha: CGFloat = 1) -> Color {
        Color(nsColor: PillStyle.srgb(self.dark ? dark : light, alpha))
    }
    var window: Color { c(0xECECEE, 0x1E1E20) }
    var sidebar: Color { c(0xE3E3E6, 0x232326) }
    var border: Color { dark ? Color.white.opacity(0.12) : Color.black.opacity(0.10) }
    var selected: Color { dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08) }
    var strong: Color { dark ? Color.white.opacity(0.42) : Color.black.opacity(0.38) }
    var inset: Color { dark ? Color.white.opacity(0.04) : Color.black.opacity(0.025) }
    /// A switch that is on, a slider's fill, the picked radio: the coral of the icon's heart.
    var on: Color { Color(nsColor: PillStyle.coral) }
    var off: Color { c(0xDADADE, 0x3A3A3D) }
    /// A keycap's face, as the design draws shortcuts.
    var key: Color { c(0xE8E8ED, 0x3A3A3D) }
    /// The chosen segment: near black on light, near white on dark, so its label reads clearly.
    var picked: Color { c(0x1D1D1F, 0xF5F5F7) }
    var pickedText: Color { c(0xFFFFFF, 0x1D1D1F) }
}

extension EnvironmentValues {
    var humTheme: HumTheme { HumTheme(dark: colorScheme == .dark) }
}

/// The design's switch: a squared track that flips a squared knob across.
struct FlipToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { FlipToggle(configuration: configuration) }
}

struct FlipToggle: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.humTheme) private var theme
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            configuration.label
            Spacer(minLength: 0)
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(configuration.isOn ? theme.on : theme.off)
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .fill(Color.white)
                    .frame(width: 14, height: 14)
                    .shadow(color: .black.opacity(0.3), radius: 0.75, y: 0.5)
                    .padding(2)
            }
            .frame(width: 30, height: 18)
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.easeOut(duration: 0.12)) { configuration.isOn.toggle() } }
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
        }
    }
}

/// The sidebar's line icons, drawn as in the design: 16 pt, 1.3 pt strokes.
struct PageIcon: View {
    let page: SettingsModel.Page

    var body: some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: size.width / 16, y: size.height / 16)
            let line = StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round)
            let ink = GraphicsContext.Shading.foreground
            func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
            }
            func segment(_ a: CGPoint, _ b: CGPoint) -> Path { Path { $0.move(to: a); $0.addLine(to: b) } }
            switch page {
            case .general:
                ctx.stroke(circle(8, 8, 2.5), with: ink, style: line)
                ctx.stroke(circle(8, 8, 6), with: ink, style: StrokeStyle(lineWidth: 1.3, dash: [2.4, 1.6]))
            case .appearance:
                ctx.stroke(circle(8, 8, 6), with: ink, style: line)
                ctx.fill(Path { p in
                    p.addArc(center: CGPoint(x: 8, y: 8), radius: 6, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
                    p.closeSubpath()
                }, with: ink)
            case .shortcuts:
                ctx.stroke(Path(roundedRect: CGRect(x: 1.5, y: 4, width: 13, height: 8), cornerRadius: 2), with: ink, style: line)
                ctx.stroke(segment(CGPoint(x: 5, y: 9.5), CGPoint(x: 11, y: 9.5)), with: ink, style: line)
            case .transcription:
                let bars: [(CGFloat, CGFloat, CGFloat, Double)] = [(1.5, 6, 4, 0.55), (4.9, 3.5, 9, 1), (8.3, 1.5, 13, 1), (11.7, 4.5, 7, 1)]
                for (x, y, h, o) in bars {
                    var c = ctx
                    c.opacity = o
                    c.fill(Path(roundedRect: CGRect(x: x, y: y, width: 1.8, height: h), cornerRadius: 0.9), with: ink)
                }
            case .dictionary:
                ctx.stroke(Path { p in
                    p.move(to: CGPoint(x: 3, y: 2.5))
                    p.addLine(to: CGPoint(x: 11.5, y: 2.5))
                    p.addArc(tangent1End: CGPoint(x: 13, y: 2.5), tangent2End: CGPoint(x: 13, y: 4), radius: 1.5)
                    p.addLine(to: CGPoint(x: 13, y: 13.5))
                    p.addLine(to: CGPoint(x: 4.5, y: 13.5))
                    p.addArc(tangent1End: CGPoint(x: 3, y: 13.5), tangent2End: CGPoint(x: 3, y: 12), radius: 1.5)
                    p.closeSubpath()
                }, with: ink, style: line)
                ctx.stroke(segment(CGPoint(x: 6, y: 6), CGPoint(x: 10, y: 6)), with: ink, style: line)
            case .recordings:
                ctx.stroke(Path(roundedRect: CGRect(x: 2, y: 3, width: 12, height: 10), cornerRadius: 2), with: ink, style: line)
                ctx.fill(circle(8, 8, 2), with: ink)
            case .updates:
                ctx.stroke(Path { p in
                    p.move(to: CGPoint(x: 8, y: 2.5)); p.addLine(to: CGPoint(x: 8, y: 10.5))
                    p.move(to: CGPoint(x: 4.5, y: 7)); p.addLine(to: CGPoint(x: 8, y: 10.5)); p.addLine(to: CGPoint(x: 11.5, y: 7))
                    p.move(to: CGPoint(x: 3, y: 13.5)); p.addLine(to: CGPoint(x: 13, y: 13.5))
                }, with: ink, style: line)
            }
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
    }
}

/// The design's segmented control: a hairline outline, each choice as wide as
/// its word, the chosen one filled graphite.
struct Segments<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(Value, String)]
    @Environment(\.humTheme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, title in
                let on = value == selection
                Button { selection = value } label: {
                    Text(title)
                        .font(.system(size: 12))
                        .fontWeight(on ? .medium : .regular)
                        .foregroundStyle(on ? theme.pickedText : Color.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 3, style: .continuous).fill(on ? theme.picked : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(2)
        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(theme.strong, lineWidth: 0.5))
        .fixedSize()
    }
}

/// Keys as the design draws a shortcut: a cap per key, then a word for how
/// it is pressed ("hold", "twice").
struct Keycaps: View {
    let keys: [String]
    var how: String? = nil
    var dim = false
    @Environment(\.humTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key).font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 6).frame(minWidth: 22, minHeight: 20)
                    .background(RoundedRectangle(cornerRadius: 4).fill(theme.key))
            }
            if let how { Text(how).font(.system(size: 12)).foregroundStyle(.secondary) }
        }
        .opacity(dim ? 0.5 : 1)
    }
}


/// The pill's font: System, any family in Font Book, or a font file chosen from
/// disk (kept as its path). An AppKit pop-up, so picking a family always writes it.
struct FontPopUp: NSViewRepresentable {
    /// `pillFont` as set: nil for System, a family name, or a file's path.
    var value: String?
    var set: (String?) -> Void

    static let chooseFile = "\u{0}choose"

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.target = context.coordinator
        button.action = #selector(Coordinator.picked(_:))
        button.controlSize = .regular
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        // Built once; again only when the chosen file's own row comes or goes.
        let row = value.flatMap { PillStyle.isFontFile($0) ? $0 : nil }
        if context.coordinator.built != .some(row) { FontPopUp.fill(button.menu!, value: value); context.coordinator.built = .some(row) }
        button.selectItem(at: FontPopUp.index(in: button.menu!, of: value))
    }

    /// System, the families, a chosen file (if one is set), and Choose File….
    static func fill(_ menu: NSMenu, value: String?) {
        menu.removeAllItems()
        func add(_ title: String, _ tag: String) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = tag
            menu.addItem(item)
        }
        add("System", "")
        menu.addItem(.separator())
        if let value, PillStyle.isFontFile(value) {
            add((value as NSString).lastPathComponent, value)
            menu.addItem(.separator())
        }
        for family in SettingsModel.fontFamilies {
            add(family, family)
            // Each family in its own face, as Font Book shows them; one that can't
            // spell its own name (a symbol font) keeps the menu's.
            if let font = FontPopUp.sample(family) {
                menu.items.last?.attributedTitle = NSAttributedString(string: family, attributes: [.font: font])
            }
        }
        menu.addItem(.separator())
        add("Choose Font File…", chooseFile)
    }

    /// `family` at the menu's size, if it has glyphs for every letter of its name.
    static func sample(_ family: String) -> NSFont? {
        guard let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: NSFont.systemFontSize) else { return nil }
        let chars = Array(family.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: chars.count)
        guard CTFontGetGlyphsForCharacters(font as CTFont, chars, &glyphs, chars.count) else { return nil }
        // A font that maps letters to pictures (Webdings and the like) reads as nonsense.
        let classBits = font.fontDescriptor.symbolicTraits.rawValue & NSFontDescriptor.SymbolicTraits.classMask.rawValue
        if classBits == NSFontDescriptor.SymbolicTraits.classSymbolic.rawValue { return nil }
        return font
    }

    static func index(in menu: NSMenu, of value: String?) -> Int {
        menu.items.firstIndex { ($0.representedObject as? String) == (value ?? "") } ?? 0
    }

    final class Coordinator: NSObject {
        var parent: FontPopUp?
        var built: String?? = .none

        @objc func picked(_ sender: NSPopUpButton) {
            guard let parent, let tag = sender.selectedItem?.representedObject as? String else { return }
            // System is written as a word: an unset font is the default, Charter.
            guard tag == FontPopUp.chooseFile else { return parent.set(tag.isEmpty ? Config.systemFont : tag) }
            // Back on what was set until a file is picked.
            sender.selectItem(at: FontPopUp.index(in: sender.menu!, of: parent.value))
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.font]
            panel.allowsMultipleSelection = false
            panel.message = "A font file for the pill and the key hints"
            // A sheet on Settings, not a modal loop: the rest of Hum keeps running.
            let chosen: (NSApplication.ModalResponse) -> Void = { response in
                guard response == .OK, let url = panel.url else { return }
                guard PillStyle.family(url.path) != nil else { return NSSound.beep() }
                parent.set(url.path)
            }
            if let window = sender.window { panel.beginSheetModal(for: window, completionHandler: chosen) } else { panel.begin(completionHandler: chosen) }
        }
    }
}
