import AppKit

/// Hum's mark in small: the light and five bars, as on the pill. In the
/// menu's top line it shows the state live: still bars when ready, flat and
/// dim when the model is unloaded, moving with the voice while recording,
/// and a sweep while transcribing.
final class MiniWave: NSView {
    static let bars = 5
    /// Rest heights, as a share of the tallest bar: the mark's own shape.
    static let rest: [CGFloat] = [0.45, 0.8, 0.6, 1, 0.5]

    /// The status and a voice level (0...1), read each frame while shown.
    var status: () -> MenuStatus = { .ready }
    var level: () -> Float = { 0 }

    private var heights = MiniWave.rest
    /// The status last drawn, for its light.
    private var drawn: MenuStatus?
    private var phase: CGFloat = 0
    private var timer: Timer?

    override var intrinsicContentSize: NSSize {
        let bars: CGFloat = CGFloat(MiniWave.bars) * 4.2
        return NSSize(width: 13 + bars, height: 16)
    }

    /// Bar heights (share of the tallest) for `status` at `phase`, with `level`.
    static func heights(_ status: MenuStatus, phase: CGFloat, level: Float, previous: [CGFloat]) -> [CGFloat] {
        switch status {
        case .ready: return rest
        case .inactive: return Array(repeating: 0.2, count: bars)
        case .transcribing:
            return (0..<bars).map { i in 0.3 + 0.7 * max(0, sin(phase - CGFloat(i) * 0.7)) }
        case .recording:
            // The newest level enters on the right and the rest scroll left.
            let shaped = 0.2 + 0.8 * CGFloat(min(1, max(0, level)))
            let wobble = 0.85 + 0.15 * sin(phase * 2.3)
            return Array(previous.dropFirst()) + [shaped * wobble]
        }
    }

    /// Fixed heights, for an offscreen render.
    func preview(_ heights: [CGFloat]) { self.heights = heights }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = nil
        guard window != nil else { return }
        // Runs only while the menu is open, in its tracking run loop mode too.
        let t = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        step()
    }

    private func step() {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if !reduce { phase += 0.35 }
        let s = status()
        let next = reduce && s != .inactive ? MiniWave.rest
            : MiniWave.heights(s, phase: phase, level: level(), previous: heights)
        // Ready and Inactive hold still: redraw only what moved, or a new light.
        guard next != heights || s != drawn else { return }
        heights = next
        drawn = s
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let s = status()
        let mid = bounds.midY
        s.color.setFill()
        NSBezierPath(ovalIn: NSRect(x: 0, y: mid - 3.5, width: 7, height: 7)).fill()
        let ink = s == .inactive ? NSColor.tertiaryLabelColor : NSColor.labelColor.withAlphaComponent(0.85)
        ink.setFill()
        let tallest = bounds.height - 2
        for (i, h) in heights.enumerated() {
            let height = max(2.4, tallest * h)
            let x = 13 + CGFloat(i) * 4.2
            NSBezierPath(roundedRect: NSRect(x: x, y: mid - height / 2, width: 2.4, height: height), xRadius: 1.2, yRadius: 1.2).fill()
        }
    }
}
