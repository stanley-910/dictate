import AppKit

/// The pill's body: native HUD blur clipped to a capsule, a graphite glass
/// tint with a fine rim and a soft top highlight over it, and the waveform on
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
    static func radius(_ h: CGFloat) -> CGFloat { min(h / 2, PillStyle.size.height / 2) }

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
        let r = PillSurface.radius(bounds.height)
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

/// The glass over the blur: tint, highlight and rim, all static.
final class PillGlass: NSView {
    var standIn = false
    var highContrast = false

    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let b = bounds
        let r = PillSurface.radius(b.height)
        let shape = NSBezierPath(roundedRect: b, xRadius: r, yRadius: r)

        if standIn {
            // Roughly what the dark HUD material does to what is behind it:
            // darkens and evens it out.
            PillStyle.srgb(0x2C2C30, 0.55).setFill()
            shape.fill()
        }
        (highContrast ? PillStyle.tintHighContrast : PillStyle.tint).setFill()
        shape.fill()

        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        // Soft light falling on the upper half.
        NSGradient(colors: [.init(white: 1, alpha: 0.085), .init(white: 1, alpha: 0.02), .init(white: 1, alpha: 0)],
                   atLocations: [0, 0.45, 1], colorSpace: .sRGB)?
            .draw(in: NSRect(x: b.minX, y: b.midY - 2, width: b.width, height: b.height / 2 + 2), angle: -90)

        // A fine inner rim, brighter along the top edge, as on lit glass.
        let inner = NSBezierPath(roundedRect: b.insetBy(dx: 1, dy: 1), xRadius: r - 1, yRadius: r - 1)
        let ring = NSBezierPath(roundedRect: b.insetBy(dx: 0.5, dy: 0.5), xRadius: r - 0.5, yRadius: r - 0.5)
        ring.append(inner)
        ring.windingRule = .evenOdd
        ring.addClip()
        let top: CGFloat = highContrast ? 0.42 : 0.24, bottom: CGFloat = highContrast ? 0.2 : 0.06
        NSGradient(starting: NSColor(white: 1, alpha: top), ending: NSColor(white: 1, alpha: bottom))?
            .draw(in: b, angle: -90)
        NSGraphicsContext.restoreGraphicsState()

        // A dark hairline at the very edge holds the shape on a light desktop.
        NSColor(white: 0, alpha: highContrast ? 0.6 : 0.28).setStroke()
        let edge = NSBezierPath(roundedRect: b.insetBy(dx: 0.25, dy: 0.25), xRadius: r - 0.25, yRadius: r - 0.25)
        edge.lineWidth = 0.5
        edge.stroke()
    }
}
