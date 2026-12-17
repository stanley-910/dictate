import AppKit
import SwiftUI

/// A number in Settings: scroll, swipe or drag sideways to move one stop at
/// a time, double-click (or Return) to type any value in range, ↑ ↓ to step.
/// The dots under it are its stops, the current one darkest.
struct StopField: NSViewRepresentable {
    struct Spec {
        var stops: [Double]
        /// "0.40 s", "Never", "Last 20".
        var format: (Double) -> String
        /// Typed values are rounded to whole numbers.
        var integer = false
    }

    var value: Double
    var spec: Spec
    var onChange: (Double) -> Void
    /// `onChange` on every stop a drag or scroll passes, for a cheap live
    /// preview; otherwise once, as it is let go of, since a write per stop
    /// makes the drag stutter.
    var live = false
    /// The value is let go of (a drag ends, a typed value lands); for writes
    /// that should happen once, like the pill's transparency.
    var onCommit: () -> Void = {}

    func makeNSView(context: Context) -> StopFieldView { StopFieldView() }

    func updateNSView(_ v: StopFieldView, context: Context) {
        v.spec = spec
        v.onChange = onChange
        v.onCommit = onCommit
        v.live = live
        // While a drag or scroll moves it, the field shows its own value.
        if !v.moving { v.value = value }
    }

    /// Lines up with its row's title.
    func titleAligned() -> some View {
        frame(width: StopFieldView.width, height: StopFieldView.height)
            .alignmentGuide(.firstTextBaseline) { _ in 15 }
    }

    // MARK: Rules

    /// The next stop above (`up`) or below `value`, nil at the end.
    static func step(_ value: Double, in stops: [Double], up: Bool) -> Double? {
        up ? stops.first { $0 > value + 1e-9 } : stops.last { $0 < value - 1e-9 }
    }

    /// What typing `text` sets: the number in it, clamped to the stops' range
    /// (`clamped` says it was out of range); nil when there is no number.
    static func typed(_ text: String, in spec: Spec) -> (value: Double, clamped: Bool)? {
        let digits = text.filter { "0123456789.-".contains($0) }
        guard var x = Double(digits) else { return nil }
        if spec.integer { x = x.rounded() }
        guard let lo = spec.stops.first, let hi = spec.stops.last else { return nil }
        let c = min(hi, max(lo, x))
        return (c, c != x)
    }

    /// The stop drawn darkest: the nearest to `value`.
    static func nearest(_ value: Double, in stops: [Double]) -> Int {
        stops.indices.min { abs(stops[$0] - value) < abs(stops[$1] - value) } ?? 0
    }

    // MARK: Specs

    static func seconds(_ stops: [Double], digits: Int? = nil, zero: String? = nil) -> Spec {
        Spec(stops: stops) { x in
            if x == 0, let zero { return zero }
            if let digits { return String(format: "%.\(digits)f s", x) }
            return String(format: "%g s", (x * 100).rounded() / 100)
        }
    }
}

final class StopFieldView: NSView, NSTextFieldDelegate {
    static let width: CGFloat = 96
    static let height: CGFloat = 30
    /// Points of sideways drag per stop.
    static let dragStep: CGFloat = 10
    private static let capHeight: CGFloat = 22

    var spec = StopField.Spec(stops: [0], format: { "\($0)" }) { didSet { needsDisplay = true } }
    var value: Double = 0 { didSet { if value != oldValue { needsDisplay = true; setAccessibilityValue(spec.format(value)) } } }
    var onChange: (Double) -> Void = { _ in }
    var onCommit: () -> Void = {}
    var live = false
    /// A drag, scroll or wheel spin is moving the value; it is reported once it stops.
    private(set) var moving = false
    /// The value last reported, so letting go without a change reports nothing.
    private var reported: Double?
    /// A mouse wheel has no end to its spin: it is let go of after a pause.
    private var wheelWork: DispatchWorkItem?

    private var hovering = false { didSet { needsDisplay = true } }
    /// "Highest is 60 s", said in red under the value for a moment.
    private var notice: String? { didSet { needsDisplay = true } }
    private var noticeWork: DispatchWorkItem?
    private var scrolled: CGFloat = 0
    private var editor: NSTextField?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.incrementor)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: Self.width, height: Self.height) }
    override var focusRingMaskBounds: NSRect { capsule }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: capsule, xRadius: 6, yRadius: 6).fill() }

    /// The value's box, right-aligned as the row's other controls are.
    private var capsule: NSRect {
        let w = max(56, ceil(label.size().width) + 20)
        return NSRect(x: bounds.width - w, y: 0, width: w, height: Self.capHeight)
    }

    private var label: NSAttributedString {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        return NSAttributedString(string: spec.format(value), attributes: [.font: font, .foregroundColor: NSColor.labelColor])
    }

    override func draw(_ dirtyRect: NSRect) {
        let box = capsule
        if editor == nil {
            (hovering ? NSColor.controlBackgroundColor.blended(withFraction: 0.04, of: .labelColor) ?? .controlBackgroundColor
                      : NSColor.controlBackgroundColor).setFill()
            let path = NSBezierPath(roundedRect: box.insetBy(dx: 0.25, dy: 0.25), xRadius: 6, yRadius: 6)
            path.fill()
            NSColor.separatorColor.setStroke()
            path.lineWidth = 0.5
            path.stroke()
            let t = label, size = t.size()
            t.draw(at: NSPoint(x: box.maxX - 10 - size.width, y: box.midY - size.height / 2))
        }
        if let notice {
            let t = NSAttributedString(string: notice, attributes: [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.systemRed])
            let size = t.size()
            t.draw(at: NSPoint(x: bounds.width - size.width, y: Self.capHeight + 1))
            return
        }
        // The stops, right-aligned under the box.
        let stops = spec.stops, at = StopField.nearest(value, in: stops)
        let exact = stops.indices.contains(at) && abs(stops[at] - value) < 1e-9
        var x = bounds.width - CGFloat(stops.count) * 7 + 3
        for i in stops.indices {
            let color: NSColor = i == at ? (exact ? .labelColor : .secondaryLabelColor) : .quaternaryLabelColor
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: Self.capHeight + 3, width: 4, height: 4)).fill()
            x += 7
        }
    }

    /// Taken away mid-move (the page or window changes): what it moved to is kept.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, moving { settle() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func resetCursorRects() { addCursorRect(capsule, cursor: .resizeLeftRight) }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    // MARK: Moving between stops

    private func step(up: Bool) {
        guard let next = StopField.step(value, in: spec.stops, up: up) else {
            let end = up ? spec.stops.last : spec.stops.first
            return say((up ? "Highest is " : "Lowest is ") + spec.format(end ?? value))
        }
        if !moving { moving = true; reported = value }
        value = next
        if live { onChange(next) }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// Let go of: reports the value it settled on, once.
    private func settle() {
        wheelWork?.cancel()
        wheelWork = nil
        let was = reported
        moving = false
        reported = nil
        if let was, value != was, !live { onChange(value) }
        onCommit()
    }

    private func say(_ text: String) {
        notice = text
        noticeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.notice = nil }
        noticeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }

    /// One stop per notch of a wheel, or per 24 points of a trackpad swipe.
    override func scrollWheel(with event: NSEvent) {
        guard editor == nil else { return }
        // Fingers or wheel moved up raise the value, whichever way scrolling runs.
        var delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 24
        if event.isDirectionInvertedFromDevice { delta = -delta }
        if event.phase == .began { scrolled = 0 }
        scrolled += delta
        while abs(scrolled) >= 24 {
            let up = scrolled > 0
            scrolled -= up ? 24 : -24
            step(up: up)
        }
        // A coast after the fingers lift moves it again, and is let go of at its own end.
        if [.ended, .cancelled].contains(where: { event.phase == $0 || event.momentumPhase == $0 }) {
            scrolled = 0
            settle()
        } else if event.phase == [] && event.momentumPhase == [] {
            wheelWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.settle() }
            wheelWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        if event.clickCount == 2 { return beginEditing() }
        // Drag sideways: one stop per `dragStep` points.
        var last = event.locationInWindow.x
        while let e = window?.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), e.type == .leftMouseDragged {
            while abs(e.locationInWindow.x - last) >= Self.dragStep {
                let up = e.locationInWindow.x > last
                last += up ? Self.dragStep : -Self.dragStep
                step(up: up)
            }
            displayIfNeeded()
        }
        settle()
    }

    override func keyDown(with event: NSEvent) {
        switch Int(event.keyCode) {
        case 126, 124: step(up: true); settle()     // ↑ →
        case 125, 123: step(up: false); settle()    // ↓ ←
        case 36, 76: beginEditing()                    // Return, Enter
        default: super.keyDown(with: event)
        }
    }

    override func accessibilityPerformIncrement() -> Bool { step(up: true); settle(); return true }
    override func accessibilityPerformDecrement() -> Bool { step(up: false); settle(); return true }

    // MARK: Typing

    private func beginEditing() {
        guard editor == nil else { return }
        // A scroll still under way is let go of first.
        if moving { settle() }
        let f = NSTextField(frame: capsule)
        f.stringValue = String(format: "%g", value)
        f.alignment = .right
        f.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        f.bezelStyle = .roundedBezel
        f.focusRingType = .exterior
        f.delegate = self
        addSubview(f)
        editor = f
        needsDisplay = true
        window?.makeFirstResponder(f)
        f.currentEditor()?.selectAll(nil)
    }

    private func endEditing(keep: Bool) {
        guard let f = editor else { return }
        editor = nil
        let text = f.stringValue
        f.removeFromSuperview()
        needsDisplay = true
        window?.makeFirstResponder(self)
        guard keep else { return }
        guard let typed = StopField.typed(text, in: spec) else { return say("Not a number") }
        value = typed.value
        onChange(typed.value)
        onCommit()
        if typed.clamped {
            let atTop = typed.value == spec.stops.last
            say((atTop ? "Highest is " : "Lowest is ") + spec.format(typed.value))
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) { endEditing(keep: false); return true }
        if selector == #selector(NSResponder.insertNewline(_:)) { endEditing(keep: true); return true }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) { endEditing(keep: true) }

    /// For tests: type `text` as if double-clicked, then Return.
    func type(_ text: String) {
        beginEditing()
        editor?.stringValue = text
        endEditing(keep: true)
    }

    /// For tests: a stop up or down, as one arrow key.
    func nudge(up: Bool) { step(up: up); settle() }

    /// For tests: a stop passed by a drag still under way.
    func moveWithoutLettingGo(up: Bool) { step(up: up) }

    /// For tests: stops passed in one drag, reported as it is let go of.
    func drag(stops: Int) {
        for _ in 0..<abs(stops) { step(up: stops > 0) }
        settle()
    }
}
