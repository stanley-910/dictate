import AppKit

/// The tour's practice window: graphite like the pill, whatever the system
/// appearance, with the three lessons along the top, a field for the words
/// to land in (in the last lesson, the waveform patterns to pick from), and
/// Skip and Next below.
final class PracticeView: NSView, NSTextViewDelegate {
    static let size = NSSize(width: 440, height: 232)
    static let graphite = PillStyle.srgb(0x1C1C20)
    /// Where the lesson strip, the field and the buttons sit (y up).
    static let fieldFrame = NSRect(x: 20, y: 60, width: size.width - 40, height: 120)
    static let pickerFrame = NSRect(x: 20, y: 54, width: size.width - 40, height: 136)
    static let lessons = ["Talk", "Rewind", "Look"]
    /// Every word in the window, typed ones included, is this size.
    static let textSize: CGFloat = 13

    let text: NSTextView
    private let scroll: NSScrollView
    /// The last lesson's patterns, in the field's place.
    let picker = WavePicker(frame: PracticeView.pickerFrame)
    /// The last lesson's page: the field's place and a little more.
    /// Showing the patterns instead of the field.
    var picking = false {
        didSet {
            guard picking != oldValue else { return }
            scroll.isHidden = picking
            picker.isHidden = !picking
            needsDisplay = true
            window?.makeFirstResponder(picking ? picker : text)
        }
    }
    let skip: PracticeButton
    let next: PracticeButton
    /// The lesson under way, and how many are done.
    var progress = WelcomeTour.Progress(current: 0, done: 0) { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        scroll = NSScrollView(frame: PracticeView.fieldFrame.insetBy(dx: 10, dy: 8))
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.borderType = .noBorder
        text = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
        text.drawsBackground = false
        text.isRichText = false
        text.font = PillStyle.font(size: PracticeView.textSize, weight: .regular)
        text.textColor = PillStyle.primaryText
        text.insertionPointColor = .white
        text.autoresizingMask = [.width]
        text.textContainerInset = NSSize(width: 4, height: 6)
        let italic = NSFontManager.shared.convert(PillStyle.font(size: PracticeView.textSize, weight: .regular), toHaveTrait: .italicFontMask)
        text.setValue(NSAttributedString(string: "Your words land here.", attributes: [
            .font: italic, .foregroundColor: NSColor.white.withAlphaComponent(0.32),
        ]), forKey: "placeholderAttributedString")
        scroll.documentView = text
        skip = PracticeButton(title: "Skip the rest", filled: false)
        next = PracticeButton(title: "Next", filled: true)
        super.init(frame: frame)
        appearance = NSAppearance(named: .darkAqua)
        addSubview(scroll)
        picker.isHidden = true
        addSubview(picker)
        skip.frame = NSRect(x: 14, y: 14, width: 112, height: 30)
        next.frame = NSRect(x: PracticeView.size.width - 20 - 84, y: 14, width: 84, height: 30)
        next.keyEquivalent = "\r"
        text.delegate = self
        addSubview(skip)
        addSubview(next)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        PracticeView.graphite.setFill()
        bounds.fill()
        drawLessons()
        // The last lesson is its own page: no field.
        guard !picking else { return }
        // The field: a plain hairline edge on a faintly lighter ground.
        let edge = NSBezierPath(roundedRect: PracticeView.fieldFrame.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        NSColor.white.withAlphaComponent(0.03).setFill()
        edge.fill()
        NSColor.white.withAlphaComponent(0.16).setStroke()
        edge.lineWidth = 1
        edge.stroke()
        drawTake()
    }

    /// What became of the take, in the field's bottom right corner: a dot in the
    /// state's colour and a word or two. Hum's state, shown where the words land.
    enum Take: Equatable {
        case listening, rewound, typed, cancelled, nothingHeard
        var words: String {
            switch self {
            case .listening: "Listening…"
            case .rewound: "Rewound. Say the rest."
            case .typed: "Typed."
            case .cancelled: "Cancelled. Nothing typed."
            case .nothingHeard: "Nothing heard."
            }
        }
        var colour: NSColor {
            switch self {
            case .listening: PillStyle.coral
            case .rewound: NSColor.white
            case .typed: PillStyle.mint
            case .cancelled: PillStyle.amber
            case .nothingHeard: NSColor(white: 0.6, alpha: 1)
            }
        }
        /// An outcome stays a few seconds; a take under way stays while it runs.
        var lasts: Bool { self == .listening || self == .rewound }
    }
    var take: Take? {
        didSet {
            needsDisplay = true
            clearTake?.invalidate()
            guard let take, !take.lasts else { return }
            clearTake = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in self?.take = nil }
        }
    }
    private var clearTake: Timer?

    private func drawTake() {
        guard let take else { return }
        let font = PillStyle.font(size: PracticeView.textSize, weight: .regular)
        let s = NSAttributedString(string: take.words, attributes: [.font: font, .foregroundColor: NSColor.white.withAlphaComponent(0.6)])
        let f = PracticeView.fieldFrame, w = ceil(s.size().width)
        let base = f.minY + 12
        s.draw(at: NSPoint(x: f.maxX - 14 - w, y: base + font.descender))
        take.colour.setFill()
        PracticeView.cluster(center: NSPoint(x: f.maxX - 14 - w - 10, y: base + font.capHeight / 2), full: true).fill()
    }

    /// Return in the field presses Next while it shows, instead of starting a new line.
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)), !next.isHidden else { return false }
        next.performClick(nil)
        return true
    }

    /// Talk · Rewind · Look, centred in the title bar: a small dot cluster
    /// each, mint once done, white for the one under way, dim for those to come.
    private func drawLessons() {
        let font = PillStyle.font(size: PracticeView.textSize, weight: .regular)
        let gap: CGFloat = 22, mark: CGFloat = 9, between: CGFloat = 6
        let labels = PracticeView.lessons.map { NSAttributedString(string: $0, attributes: [.font: font]) }
        let total = labels.reduce(0) { $0 + mark + between + ceil($1.size().width) } + gap * CGFloat(labels.count - 1)
        var x = ((bounds.width - total) / 2).rounded()
        let midY = bounds.height - 21
        for (i, label) in labels.enumerated() {
            let done = i < progress.done, now = i == progress.current && !done
            let color = done ? PillStyle.mint : now ? NSColor.white.withAlphaComponent(0.92) : NSColor.white.withAlphaComponent(0.3)
            color.setFill()
            PracticeView.cluster(center: NSPoint(x: x + mark / 2, y: midY), full: done || now).fill()
            x += mark + between
            let s = NSAttributedString(string: label.string, attributes: [.font: font, .foregroundColor: color])
            let h = s.size().height
            s.draw(at: NSPoint(x: x, y: (midY - h / 2).rounded()))
            x += ceil(s.size().width) + gap
        }
    }

    /// A 3x3 cluster on Gaz's grid, round: full-size dots for a lesson done or
    /// under way, smaller for one to come.
    static func cluster(center c: NSPoint, full: Bool) -> NSBezierPath {
        let g = BubbleView.pitch * 1.4, p = NSBezierPath()
        for j in -1...1 { for i in -1...1 {
            let corner = abs(i) + abs(j) == 2
            let r = (full ? 1.25 : 0.85) * (corner ? 0.7 : 1)
            p.appendOval(in: NSRect(x: c.x + CGFloat(i) * g - r, y: c.y + CGFloat(j) * g - r, width: 2 * r, height: 2 * r))
        } }
        return p
    }
}

/// A button on the practice window. Skip is only words, quiet until hovered;
/// Next is its word beside a return keycap, since Return presses it too.
final class PracticeButton: NSButton {
    private let filled: Bool
    private var hovered = false { didSet { needsDisplay = true } }
    static let returnKey = Keycap.keys("return")[0]
    static let keySide: CGFloat = 20
    /// Redraws the keycap as Return goes down and up.
    private lazy var watch = KeyWatch { [weak self] in self?.needsDisplay = true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard filled else { return }
        watch.keys = [PracticeButton.returnKey]
        if window != nil { watch.start() } else { watch.stop() }
    }

    init(title: String, filled: Bool) {
        self.filled = filled
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        bezelStyle = .regularSquare
        setButtonType(.momentaryChange)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func draw(_ dirtyRect: NSRect) {
        let lit = hovered || isHighlighted
        guard filled else {
            let s = NSAttributedString(string: title, attributes: [
                .font: PillStyle.font(size: PracticeView.textSize, weight: .regular),
                .foregroundColor: NSColor.white.withAlphaComponent(lit ? 0.85 : 0.5),
            ])
            // On the same line as Next: the capitals' middle on the button's.
            let font = PillStyle.font(size: PracticeView.textSize, weight: .regular)
            s.draw(at: NSPoint(x: 6, y: (bounds.midY - font.capHeight / 2 + font.descender).rounded()))
            return
        }
        let ink = NSColor.white.withAlphaComponent(isHighlighted ? 0.6 : 0.92)
        let words = NSAttributedString(string: title, attributes: [.font: PillStyle.font(size: PracticeView.textSize, weight: .regular), .foregroundColor: ink])
        let ws = words.size(), midY = bounds.midY
        // The words beside a return keycap, both centred on the capitals' middle.
        let font = PillStyle.font(size: PracticeView.textSize, weight: .regular)
        let side = PracticeButton.keySide, gap: CGFloat = 7
        let key = NSRect(x: bounds.maxX - 4 - side, y: (midY - side / 2).rounded(), width: side, height: side)
        // draw(at:) takes the line's bottom left; the baseline sits the descender above it.
        let baseline = midY - font.capHeight / 2
        words.draw(at: NSPoint(x: (key.minX - gap - ws.width).rounded(), y: (baseline + font.descender).rounded()))
        // Lit while Return is held in this window, or the button is pressed.
        let held = isHighlighted || (window.map(\.isKeyWindow) ?? true) && Keycap.isHeld(PracticeButton.returnKey)
        Keycap.draw(PracticeButton.returnKey, in: key, ink: .white, held: held, behind: PracticeView.graphite)
    }
}

/// The last lesson, a page of its own in place of the field: the waveform
/// patterns as tiles, each playing a made-up voice, the one picked ringed.
/// A click (or ← →) picks one.
final class WavePicker: NSView {
    var picked: PillLook.Wave = .bars { didSet { needsDisplay = true } }
    /// A pattern picked.
    var onPick: ((PillLook.Wave) -> Void)?

    private var waves: [PillLook.Wave: WaveView] = [:]
    private var tick = 0
    private var timer: Timer?
    private var hovered: PillLook.Wave?
    static let columns = 4, gap: CGFloat = 8, nameHeight: CGFloat = 22

    override init(frame r: NSRect) {
        super.init(frame: r)
        for w in PillLook.Wave.allCases {
            let v = WaveView(frame: .zero)
            var look = PillLook(); look.wave = w
            v.look = look
            v.bare = true
            v.bareWhite = true
            v.bareInk = NSColor(white: 0.97, alpha: 1)
            v.mode = .recording
            addSubview(v)
            waves[w] = v
        }
        step()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate(); timer = nil
        guard window != nil else { return }
        // On the bird's own frames: twelve a second.
        let t = Timer(timeInterval: 1 / BirdFlight.fps, repeats: true) { [weak self] _ in
            guard let self, !self.isHiddenOrHasHiddenAncestor else { return }
            self.step()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// One frame: the made-up voice moves on a step in every tile.
    private func step() {
        tick += 1
        let levels = PillPreviewView.voice(60, from: tick)
        for v in waves.values { v.preview(levels: levels, level: levels.last ?? 0.5) }
    }

    /// Each pattern's tile: four to a row, the last row centred.
    func tile(_ w: PillLook.Wave) -> NSRect {
        let all = PillLook.Wave.allCases, i = all.firstIndex(of: w)!
        let cols = WavePicker.columns, rows = (all.count + cols - 1) / cols, g = WavePicker.gap
        let tw = ((bounds.width - g * CGFloat(cols - 1)) / CGFloat(cols)).rounded(.down)
        let th = ((bounds.height - g * CGFloat(rows - 1)) / CGFloat(rows)).rounded(.down)
        let row = i / cols, col = i % cols
        let inRow = min(cols, all.count - row * cols)
        let x0 = (bounds.width - (tw * CGFloat(inRow) + g * CGFloat(inRow - 1))) / 2
        return NSRect(x: (x0 + CGFloat(col) * (tw + g)).rounded(), y: bounds.height - CGFloat(row + 1) * th - CGFloat(row) * g, width: tw, height: th)
    }

    override func layout() {
        super.layout()
        let h = PillStyle.size.height
        for (w, v) in waves {
            let t = tile(w)
            // The waveform in the tile's top, its name under it.
            v.frame = NSRect(x: t.minX + 6, y: (t.minY + WavePicker.nameHeight + (t.height - WavePicker.nameHeight - h) / 2).rounded(),
                             width: t.width - 12, height: h)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let font = PillStyle.font(size: PracticeView.textSize, weight: .regular)
        for w in PillLook.Wave.allCases {
            let t = tile(w), on = w == picked, over = w == hovered
            let edge = NSBezierPath(roundedRect: t.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
            NSColor.white.withAlphaComponent(on ? 0.07 : over ? 0.05 : 0.03).setFill()
            edge.fill()
            NSColor.white.withAlphaComponent(on ? 0.7 : over ? 0.28 : 0.14).setStroke()
            edge.lineWidth = on ? 1.5 : 1
            edge.stroke()
            let name = NSAttributedString(string: w.title, attributes: [
                .font: font, .foregroundColor: NSColor.white.withAlphaComponent(on ? 0.95 : over ? 0.75 : 0.5)])
            let ns = name.size()
            name.draw(at: NSPoint(x: (t.midX - ns.width / 2).rounded(), y: t.minY + 7 + font.descender.rounded() * 0))
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    private func wave(at p: NSPoint) -> PillLook.Wave? { PillLook.Wave.allCases.first { tile($0).contains(p) } }
    override func mouseMoved(with event: NSEvent) {
        let h = wave(at: convert(event.locationInWindow, from: nil))
        if h != hovered { hovered = h; needsDisplay = true }
    }
    override func mouseExited(with event: NSEvent) { hovered = nil; needsDisplay = true }
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func mouseDown(with event: NSEvent) {
        guard let w = wave(at: convert(event.locationInWindow, from: nil)) else { return }
        pick(w)
    }
    private func pick(_ w: PillLook.Wave) {
        guard w != picked else { return }
        picked = w
        onPick?(w)
    }
    // ← and → step through them.
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        let all = PillLook.Wave.allCases, i = all.firstIndex(of: picked) ?? 0
        switch Int(event.keyCode) {
        case 123: if i > 0 { pick(all[i - 1]) }
        case 124: if i < all.count - 1 { pick(all[i + 1]) }
        default: super.keyDown(with: event)
        }
    }
}
