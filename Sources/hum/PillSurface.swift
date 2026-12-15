import AppKit

/// The pill's body: native HUD blur clipped to a capsule, a graphite glass
/// tint with a uniform fine rim, and the waveform on
/// top. The glass redraws only when the pill changes size, so it adds nothing
/// to a frame.
final class PillSurface: NSView {
    let wave: WaveView
    private let blur = NSVisualEffectView()
    private let glass = PillGlass()

    /// `standIn`: draw an approximation of the blur, for offscreen renders
    /// where the material has no window behind it to sample.
    init(frame: NSRect, wave: WaveView, standIn: Bool = false) {
        self.wave = wave
        self.standIn = standIn
        super.init(frame: frame)
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.appearance = NSAppearance(named: .darkAqua)
        glass.standIn = standIn
        for v in [blur, glass, wave] as [NSView] {
            v.frame = bounds
            v.autoresizingMask = [.width, .height]
            addSubview(v)
        }
        if standIn { blur.isHidden = true }
        updateMask()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Corner radius for a pill of height `h`: a capsule at rest, a rounded
    /// rectangle once a rewind makes it taller.
    static func radius(_ h: CGFloat) -> CGFloat { PillLook.Corners.capsule.radius(h) }

    /// Corners, tint and colours from Settings › Appearance.
    var look = PillLook() {
        didSet {
            guard look != oldValue else { return }
            glass.look = look
            glass.needsDisplay = true
            wave.look = look
            wave.needsDisplay = true
            // Fully opaque: the blur behind would never show, so it is not run.
            blur.isHidden = standIn || !look.transparent
            updateMask()
        }
    }
    private let standIn: Bool

    /// "Increase contrast": a denser tint and a firmer rim.
    var highContrast = false {
        didSet { if highContrast != oldValue { glass.highContrast = highContrast; glass.needsDisplay = true } }
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { updateMask() }
    }

    private func updateMask() {
        let r = look.corners.radius(bounds.height)
        let side = r * 2 + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        image.resizingMode = .stretch
        blur.maskImage = image
    }
}

/// The glass over the blur: tint and rim, all static.
final class PillGlass: NSView {
    var standIn = false
    var highContrast = false
    var look = PillLook()

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// The look's tint; Increase Contrast makes it at least as dense as its high-contrast glass.
    private var tint: NSColor {
        let t = look.tint
        guard highContrast else { return t }
        // The stock graphite keeps its own denser shade; a chosen colour just gets denser.
        let base = look.colors.background == nil ? PillStyle.tintHighContrast : t
        return base.withAlphaComponent(max(t.alphaComponent, PillStyle.tintHighContrast.alphaComponent))
    }

    override func draw(_ dirtyRect: NSRect) {
        let b = bounds
        let r = look.corners.radius(b.height)
        let shape = NSBezierPath(roundedRect: b, xRadius: r, yRadius: r)

        if standIn && look.transparent {
            // Roughly what the dark HUD material does to what is behind it:
            // darkens and evens it out.
            PillStyle.srgb(0x2C2C30, 0.55).setFill()
            shape.fill()
        }
        tint.setFill()
        shape.fill()

        if look.wave == .halftone {
            // A faint dot screen, as if the glass were printed too.
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            NSColor(white: 1, alpha: 0.07).setFill()
            let dots = NSBezierPath()
            let pitch: CGFloat = 3
            var y = pitch / 2
            while y < b.height {
                var x = pitch / 2
                while x < b.width {
                    dots.appendOval(in: NSRect(x: x - 0.6, y: y - 0.6, width: 1.2, height: 1.2))
                    x += pitch
                }
                y += pitch
            }
            dots.fill()
            NSGraphicsContext.restoreGraphicsState()
        }

        // A single even outline keeps the edge visible on dark backgrounds.
        NSColor(white: 1, alpha: highContrast ? 0.34 : 0.12).setStroke()
        let edge = NSBezierPath(roundedRect: b.insetBy(dx: 0.25, dy: 0.25), xRadius: r - 0.25, yRadius: r - 0.25)
        edge.lineWidth = 0.5
        edge.stroke()
    }
}
