import AppKit

/// How wide the pill rests: dragging either side widens or narrows it,
/// showing more or less waveform. Height, corners and text stay as they
/// are. Kept like its position.
enum PillWidth {
    static let range: ClosedRange<CGFloat> = 150...420
    private static let key = "indicatorWidth"

    static func clamp(_ width: CGFloat) -> CGFloat {
        guard width.isFinite else { return PillStyle.size.width }
        return min(range.upperBound, max(range.lowerBound, width.rounded()))
    }

    static var saved: CGFloat {
        get {
            let v = UserDefaults.standard.double(forKey: key)
            return v == 0 ? PillStyle.size.width : clamp(CGFloat(v))
        }
        set {
            if newValue == PillStyle.size.width { UserDefaults.standard.removeObject(forKey: key) }
            else { UserDefaults.standard.set(Double(clamp(newValue)), forKey: key) }
        }
    }

    /// The width while a side grabbed at `a` is at `b`, the middle kept:
    /// the side moves with the pointer and the other side mirrors it.
    static func width(from start: CGFloat, grabbedAt a: CGFloat, now b: CGFloat, center: CGFloat) -> CGFloat {
        clamp(start + 2 * (abs(b - center) - abs(a - center)))
    }
}

/// The pill window's content: the surface, and a grip at each side that
/// resizes instead of moving the pill.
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

    private func layoutContent() {
        surface?.frame = bounds
        let w = PillContainer.gripWidth
        left.frame = NSRect(x: 0, y: 0, width: w, height: bounds.height)
        right.frame = NSRect(x: bounds.width - w, y: 0, width: w, height: bounds.height)
        window?.invalidateCursorRects(for: left)
        window?.invalidateCursorRects(for: right)
    }

    final class Grip: NSView {
        var onDrag: ((Phase, CGFloat) -> Void)?

        override var mouseDownCanMoveWindow: Bool { false }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }

        /// A double-click puts the pill back to its own width.
        override func mouseDown(with event: NSEvent) {
            onDrag?(event.clickCount == 2 ? .reset : .began, NSEvent.mouseLocation.x)
        }
        override func mouseDragged(with event: NSEvent) { onDrag?(.moved, NSEvent.mouseLocation.x) }
        override func mouseUp(with event: NSEvent) { onDrag?(.ended, NSEvent.mouseLocation.x) }
    }
}
