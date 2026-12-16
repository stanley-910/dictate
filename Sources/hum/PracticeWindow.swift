import AppKit

/// The tour's practice window: graphite like the pill, whatever the system
/// appearance, with the three lessons along the top, a field for the words
/// to land in (in the last lesson, the waveform patterns to pick from), and
/// Skip and Next below.
final class PracticeView: NSView {
    static let size = NSSize(width: 440, height: 232)
    static let graphite = PillStyle.srgb(0x1C1C20)
    /// Where the lesson strip, the field and the buttons sit (y up).
    static let fieldFrame = NSRect(x: 20, y: 60, width: size.width - 40, height: 120)
    static let lessons = ["Talk", "Rewind", "Look"]
    /// Every word in the window, typed ones included, is this size.
    static let textSize: CGFloat = 13

    let text: NSTextView
    private let scroll: NSScrollView
    /// The last lesson's patterns, in the field's place.
    let picker = WavePicker(frame: PracticeView.fieldFrame.insetBy(dx: 1, dy: 1))
    /// Showing the patterns instead of the field.
    var picking = false {
        didSet {
            guard picking != oldValue else { return }
            scroll.isHidden = picking
            picker.isHidden = !picking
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
        addSubview(skip)
        addSubview(next)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        PracticeView.graphite.setFill()
        bounds.fill()
        // The field: a plain hairline edge on a faintly lighter ground.
        let edge = NSBezierPath(roundedRect: PracticeView.fieldFrame.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12)
        NSColor.white.withAlphaComponent(0.03).setFill()
        edge.fill()
        NSColor.white.withAlphaComponent(0.16).setStroke()
        edge.lineWidth = 1
        edge.stroke()
        drawLessons()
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

/// The last lesson's picker, in the field's place: the bird over its waveform,
/// flying and talking in the pattern picked, and the patterns named in a row
/// under it. A click picks one; the bird shows it at once.
final class WavePicker: NSView {
    var picked: PillLook.Wave = .bars {
        didSet { var l = PillLook(); l.wave = picked; wave.look = l; needsDisplay = true }
    }
    /// A pattern clicked.
    var onPick: ((PillLook.Wave) -> Void)?

    private let bird = BirdView(frame: NSRect(origin: .zero, size: BirdView.size))
    private let wave = WaveView(frame: .zero)
    private var driver = BirdFlight.Driver()
    private var tick = 0
    private var timer: Timer?
    private var hovered: PillLook.Wave?
    static let rowGap: CGFloat = 12

    override init(frame r: NSRect) {
        super.init(frame: r)
        bird.white = true
        wave.bare = true
        wave.bareWhite = true
        wave.bareInk = bird.ink
        wave.mode = .recording
        addSubview(wave)
        addSubview(bird)
        picked = .bars
        step()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate(); timer = nil
        guard window != nil else { return }
        // On the bird's own frames: twelve a second.
        let t = Timer(timeInterval: 1 / BirdFlight.fps, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    override func removeFromSuperview() { timer?.invalidate(); timer = nil; super.removeFromSuperview() }

    /// One frame: the made-up voice moves on a step, and the bird flaps to it.
    private func step() {
        tick += 1
        let levels = PillPreviewView.voice(60, from: tick)
        wave.preview(levels: levels, level: levels.last ?? 0.5)
        driver.step(1 / BirdFlight.fps, level: Double(levels.last ?? 0.5), mode: .flying)
        bird.show(phi: driver.phi, amp: driver.shownAmp, face: 1, heart: 1, waves: [], clock: "")
    }

    /// The names' row, laid out across the bottom: each name's rect.
    private var names: [(PillLook.Wave, NSAttributedString, NSRect)] {
        let font = PillStyle.font(size: PracticeView.textSize, weight: .regular)
        let all = PillLook.Wave.allCases.map { w in (w, NSAttributedString(string: w.title, attributes: [.font: font])) }
        let total = all.reduce(0) { $0 + ceil($1.1.size().width) } + WavePicker.rowGap * CGFloat(all.count - 1)
        var x = ((bounds.width - total) / 2).rounded()
        return all.map { w, s in
            let r = NSRect(x: x, y: 9, width: ceil(s.size().width), height: ceil(s.size().height))
            x += r.width + WavePicker.rowGap
            return (w, s, r)
        }
    }

    override func layout() {
        super.layout()
        // The waveform above the names, and the bird over it, as it flies while you talk.
        let h = PillStyle.size.height
        let ww = Indicator.bareWidth
        let foot = (h - WaveView.bareBarHeight) / 2
        let waveY: CGFloat = 33 - foot
        let birdBox = RecordingBird.box
        // The waveform runs wingtip to beak: its middle is off the bird's by the span's offset.
        let birdX = (bounds.midX - BirdView.size.width / 2 - RecordingBird.spanOffset(face: 1)).rounded()
        wave.frame = NSRect(x: (bounds.midX - ww / 2).rounded(), y: waveY, width: ww, height: h)
        // The bird's box sits at the top of its view, a margin down; its foot the gap over the bars.
        let boxBottom = waveY + foot + WaveView.bareBarHeight + BirdView.gap
        bird.frame = NSRect(x: birdX, y: boxBottom - (BirdView.size.height - BirdView.margin - birdBox.height),
                            width: BirdView.size.width, height: BirdView.size.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        for (w, s, r) in names {
            let a: CGFloat = w == picked ? 0.95 : w == hovered ? 0.7 : 0.38
            let t = NSMutableAttributedString(attributedString: s)
            t.addAttribute(.foregroundColor, value: (w == picked ? NSColor.white : NSColor.white).withAlphaComponent(a),
                           range: NSRange(location: 0, length: t.length))
            t.draw(at: r.origin)
            // The one picked: a short rule of Gaz's dots under it.
            guard w == picked else { continue }
            NSColor.white.withAlphaComponent(0.85).setFill()
            let g = BubbleView.pitch * 1.4, n = Int(r.width / g)
            let x0 = r.midX - CGFloat(n - 1) * g / 2
            let dots = NSBezierPath()
            for i in 0..<n { dots.appendOval(in: NSRect(x: x0 + CGFloat(i) * g - 0.9, y: r.minY - 4.5, width: 1.8, height: 1.8)) }
            dots.fill()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    private func name(at p: NSPoint) -> PillLook.Wave? { names.first { $0.2.insetBy(dx: -5, dy: -6).contains(p) }?.0 }
    override func mouseMoved(with event: NSEvent) {
        let h = name(at: convert(event.locationInWindow, from: nil))
        if h != hovered { hovered = h; needsDisplay = true }
    }
    override func mouseExited(with event: NSEvent) { hovered = nil; needsDisplay = true }
    override func mouseDown(with event: NSEvent) {
        guard let w = name(at: convert(event.locationInWindow, from: nil)), w != picked else { return }
        picked = w
        onPick?(w)
    }
    // ← and → step through them.
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) {
        let all = PillLook.Wave.allCases, i = all.firstIndex(of: picked) ?? 0
        switch Int(event.keyCode) {
        case 123: if i > 0 { picked = all[i - 1]; onPick?(picked) }
        case 124: if i < all.count - 1 { picked = all[i + 1]; onPick?(picked) }
        default: super.keyDown(with: event)
        }
    }
}
