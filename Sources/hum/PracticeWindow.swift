import AppKit

/// The tour's practice window: graphite like the pill, whatever the system
/// appearance, with the three lessons along the top, a field for the words
/// to land in, and Skip and Next below.
final class PracticeView: NSView {
    static let size = NSSize(width: 440, height: 232)
    static let graphite = PillStyle.srgb(0x1C1C20)
    /// Where the lesson strip, the field and the buttons sit (y up).
    static let fieldFrame = NSRect(x: 20, y: 60, width: size.width - 40, height: 120)
    static let lessons = ["Talk", "Cancel", "Rewind"]
    /// Every word in the window, typed ones included, is this size.
    static let textSize: CGFloat = 13

    let text: NSTextView
    let skip: PracticeButton
    let next: PracticeButton
    /// The lesson under way, and how many are done.
    var progress = WelcomeTour.Progress(current: 0, done: 0) { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        let scroll = NSScrollView(frame: PracticeView.fieldFrame.insetBy(dx: 10, dy: 8))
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

    /// Talk · Cancel · Rewind, centred in the title bar: a small dot cluster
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
        let keyW: CGFloat = 22, keyH: CGFloat = 18, gap: CGFloat = 7
        let key = NSRect(x: bounds.maxX - 4 - keyW, y: (midY - keyH / 2).rounded(), width: keyW, height: keyH)
        // draw(at:) takes the line's bottom left; the baseline sits the descender above it.
        let baseline = midY - font.capHeight / 2
        let x0 = key.minX - gap - ws.width
        words.draw(at: NSPoint(x: x0.rounded(), y: (baseline + font.descender).rounded()))
        NSColor.white.withAlphaComponent(lit ? 0.1 : 0.05).setFill()
        NSBezierPath(roundedRect: key, xRadius: 4.5, yRadius: 4.5).fill()
        NSColor.white.withAlphaComponent(lit ? 0.6 : 0.36).setStroke()
        let edge = NSBezierPath(roundedRect: key.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
        edge.lineWidth = 0.75
        edge.stroke()
        if let symbol = NSImage(systemSymbolName: "return", accessibilityDescription: "Return")?
            .withSymbolConfiguration(.init(pointSize: 9.5, weight: .medium)) {
            let tinted = NSImage(size: symbol.size, flipped: false) { r in
                symbol.draw(in: r)
                ink.set()
                r.fill(using: .sourceAtop)
                return true
            }
            let sz = symbol.size
            tinted.draw(in: NSRect(x: (key.midX - sz.width / 2).rounded(), y: (key.midY - sz.height / 2).rounded(), width: sz.width, height: sz.height))
        }
    }
}
