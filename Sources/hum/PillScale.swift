import AppKit

/// How big the pill is drawn: dragging either end scales it as a whole,
/// light, waveform and label, and the size is kept like its position.
enum PillScale {
    static let range: ClosedRange<CGFloat> = 0.8...1.6
    private static let key = "indicatorScale"

    static func clamp(_ scale: CGFloat) -> CGFloat {
        guard scale.isFinite else { return 1 }
        return min(range.upperBound, max(range.lowerBound, scale))
    }

    static var saved: CGFloat {
        get {
            let v = UserDefaults.standard.double(forKey: key)
            return v == 0 ? 1 : clamp(CGFloat(v))
        }
        set { UserDefaults.standard.set(Double(clamp(newValue)), forKey: key) }
    }

    /// A 1x size at `scale`, on whole points.
    static func size(_ size: NSSize, _ scale: CGFloat) -> NSSize {
        NSSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }

    /// The scale while an end grabbed at `a` is at `b`: the end's distance
    /// from the middle grows or shrinks the pill in proportion.
    static func scale(from start: CGFloat, grabbedAt a: CGFloat, now b: CGFloat, center: CGFloat) -> CGFloat {
        let from = abs(a - center)
        guard from > 1 else { return start }
        return clamp(start * abs(b - center) / from)
    }
}

/// The pill window's content: the surface laid out at 1x, scaled to fit,
/// and a grip at each end that resizes instead of moving the pill.
final class PillContainer: NSView {
    enum Phase { case began, moved, ended, reset }

    /// Screen x of the pointer while an end is dragged.
    var onResize: ((Phase, CGFloat) -> Void)?

    var surface: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let surface { addSubview(surface, positioned: .below, relativeTo: nil) }
            layoutContent()
        }
    }

    var scale: CGFloat = PillScale.saved {
        didSet { layoutContent() }
    }

    /// Off mid-rewind, where the ends hold the rewind's own controls.
    var grips = true {
        didSet { for g in [left, right] { g.isHidden = !grips } }
    }

    private let left = Grip()
    private let right = Grip()
    static let gripWidth: CGFloat = 10

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for g in [left, right] {
            g.onDrag = { [weak self] phase, x in self?.onResize?(phase, x) }
            addSubview(g)
        }
    }

    convenience init() { self.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutContent()
    }

    /// The surface keeps its 1x size inside a frame `scale` times bigger.
    private func layoutContent() {
        let logical = NSSize(width: frame.width / scale, height: frame.height / scale)
        setBoundsSize(logical)
        surface?.frame = NSRect(origin: .zero, size: logical)
        let w = PillContainer.gripWidth / scale
        left.frame = NSRect(x: 0, y: 0, width: w, height: logical.height)
        right.frame = NSRect(x: logical.width - w, y: 0, width: w, height: logical.height)
        window?.invalidateCursorRects(for: left)
        window?.invalidateCursorRects(for: right)
    }

    final class Grip: NSView {
        var onDrag: ((Phase, CGFloat) -> Void)?

        override var mouseDownCanMoveWindow: Bool { false }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }

        /// A double-click puts the pill back to its own size.
        override func mouseDown(with event: NSEvent) {
            onDrag?(event.clickCount == 2 ? .reset : .began, NSEvent.mouseLocation.x)
        }
        override func mouseDragged(with event: NSEvent) { onDrag?(.moved, NSEvent.mouseLocation.x) }
        override func mouseUp(with event: NSEvent) { onDrag?(.ended, NSEvent.mouseLocation.x) }
    }
}
