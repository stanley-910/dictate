import AppKit

/// The menu bar item: the hummingbird in dots as a template image, so it
/// follows the menu bar's light or dark like its neighbours, and colour (the
/// heart while recording or decoding, the update dot) as a second, untinted
/// layer on top. Dimmed when Hum cannot paste yet.
enum MenuBarIcon {
    enum State: Equatable {
        /// Ready.
        case idle
        /// No Accessibility yet, or secure input is on: a stop could not paste.
        case dim
        /// Recording (also while a cancel is armed or the limit is near: those show on the pill).
        case recording
        case transcribing
    }

    /// Fits the menu bar's 22 pt with room above and below.
    static let height: CGFloat = 16
    static var size: NSSize { NSSize(width: (height * BirdDots.width / BirdDots.height).rounded(), height: height) }

    /// The bird alone, as a template image.
    static let bird: NSImage = {
        let image = NSImage(size: size, flipped: true) { rect in
            NSColor.black.setFill()
            draw(in: rect) { _ in true }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Hum"
        return image
    }()

    /// What goes over the bird for `state`, or nil when nothing does.
    /// Loudness steps the heart pulses through while recording; 0 is at rest.
    static let pulseSteps = 4

    /// A normalized level (0...1) as a pulse step.
    static func pulseStep(_ level: Float) -> Int {
        Int((min(1, max(0, level)) * Float(pulseSteps)).rounded())
    }

    /// `pulse`: the heart's dots grow about its centre with the voice, a step at a time.
    static func overlay(_ state: State, update: Bool, pulse: Int = 0) -> NSImage? {
        let key = "\(state)-\(update)-\(pulse)"
        // Locked: the tests call it from several threads at once, and a
        // dictionary written from two at a time corrupts itself.
        overlayLock.lock()
        defer { overlayLock.unlock() }
        if let cached = overlays[key] { return cached }
        let image = drawOverlay(state, update: update, pulse: pulse)
        overlays[key] = image
        return image
    }

    private static var overlays: [String: NSImage?] = [:]
    private static let overlayLock = NSLock()

    private static func drawOverlay(_ state: State, update: Bool, pulse: Int) -> NSImage? {
        let heart: NSColor? = switch state {
        case .recording: PillStyle.coral
        case .transcribing: PillStyle.ice
        case .idle, .dim: nil
        }
        guard heart != nil || update else { return nil }
        return NSImage(size: size, flipped: true) { rect in
            let unit = rect.height / BirdDots.height
            if let heart {
                heart.setFill()
                let grow = 1 + 0.09 * CGFloat(pulse)
                let c = NSPoint(x: BirdDots.heart.x * unit, y: BirdDots.heart.y * unit)
                let t = NSAffineTransform()
                t.translateX(by: c.x, yBy: c.y)
                t.scale(by: grow)
                t.translateX(by: -c.x, yBy: -c.y)
                NSGraphicsContext.saveGraphicsState()
                t.concat()
                draw(in: rect, bigger: true) { inHeart($0) }
                NSGraphicsContext.restoreGraphicsState()
            }
            if update {
                PillStyle.sky.setFill()
                let r = 2.5 * unit, c = CGPoint(x: rect.maxX - 1.0 * unit, y: 1.55 * unit)
                NSBezierPath(ovalIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)).fill()
            }
            return true
        }
    }

    static func inHeart(_ dot: CGPoint) -> Bool {
        hypot(dot.x - BirdDots.heart.x, dot.y - BirdDots.heart.y) < BirdDots.heartRadius
    }

    /// Fills the dots `which` picks, scaled to `rect`. `bigger`: a coloured
    /// dot is drawn a touch larger, so it covers the template dot under it.
    private static func draw(in rect: NSRect, bigger: Bool = false, _ which: (CGPoint) -> Bool) {
        let unit = rect.height / BirdDots.height
        let path = NSBezierPath()
        for (x, y, r) in BirdDots.dots where which(CGPoint(x: x, y: y)) {
            let radius = (bigger ? max(r, 0.46) : r) * unit
            path.appendOval(in: NSRect(x: x * unit - radius, y: y * unit - radius, width: radius * 2, height: radius * 2))
        }
        path.fill()
    }
}
