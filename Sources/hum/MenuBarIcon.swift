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
    static let bird: NSImage = makeBird(Frame())

    /// A pose of the bird in flight: which of `BirdFlight.keys` poses, at
    /// which stroke size. The zero frame is the icon at rest.
    struct Frame: Hashable {
        var key = 0
        /// Stroke size in steps of 1 / `ampSteps`; 0 at rest.
        var amp = 0
    }
    /// Stroke sizes kept: few enough to cache, enough that the beat grows smoothly with the voice.
    static let ampSteps = 8

    static func frame(phi: Double, amp: Double) -> Frame {
        guard amp > 0 else { return Frame() }
        return Frame(key: BirdFlight.key(phi), amp: max(1, Int((min(1, amp) * Double(ampSteps)).rounded())))
    }

    /// The bird at `frame`, as a template image.
    static func bird(_ frame: Frame) -> NSImage {
        if frame == Frame() { return bird }
        frameLock.lock()
        defer { frameLock.unlock() }
        if let cached = birds[frame] { return cached }
        let image = makeBird(frame)
        birds[frame] = image
        return image
    }

    private static var birds: [Frame: NSImage] = [:]
    private static var poses: [Frame: [(CGFloat, CGFloat, CGFloat)]] = [:]
    private static let frameLock = NSLock()

    private static func dots(_ frame: Frame) -> [(CGFloat, CGFloat, CGFloat)] {
        if frame == Frame() { return BirdDots.dots }
        poseLock.lock()
        defer { poseLock.unlock() }
        if let cached = poses[frame] { return cached }
        let d = BirdFlight.pose(key: frame.key, amp: Double(frame.amp) / Double(ampSteps))
        poses[frame] = d
        return d
    }
    private static let poseLock = NSLock()

    private static func makeBird(_ frame: Frame) -> NSImage {
        let d = dots(frame)
        let image = NSImage(size: size, flipped: true) { rect in
            NSColor.black.setFill()
            draw(in: rect, d) { _ in true }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Hum"
        return image
    }

    /// What goes over the bird for `state`, or nil when nothing does.
    /// Loudness steps the heart pulses through while recording; 0 is at rest.
    static let pulseSteps = 4

    /// A normalized level (0...1) as a pulse step.
    static func pulseStep(_ level: Float) -> Int {
        Int((min(1, max(0, level)) * Float(pulseSteps)).rounded())
    }

    /// `pulse`: the heart's dots grow about its centre with the voice, a step at a time.
    /// `frame`: the pose under it, so the heart rides with the body.
    static func overlay(_ state: State, update: Bool, pulse: Int = 0, frame: Frame = Frame()) -> NSImage? {
        let key = "\(state)-\(update)-\(pulse)-\(frame.key)-\(frame.amp)"
        // Locked: the tests call it from several threads at once, and a
        // dictionary written from two at a time corrupts itself.
        overlayLock.lock()
        defer { overlayLock.unlock() }
        if let cached = overlays[key] { return cached }
        let image = drawOverlay(state, update: update, pulse: pulse, frame: frame)
        overlays[key] = image
        return image
    }

    private static var overlays: [String: NSImage?] = [:]
    private static let overlayLock = NSLock()

    private static func drawOverlay(_ state: State, update: Bool, pulse: Int, frame: Frame) -> NSImage? {
        let heart: NSColor? = switch state {
        case .recording: PillStyle.coral
        case .transcribing: PillStyle.ice
        case .idle, .dim: nil
        }
        guard heart != nil || update else { return nil }
        let d = dots(frame)
        let bob = frame.amp == 0 ? 0 : CGFloat(BirdFlight.bob(key: frame.key, amp: Double(frame.amp) / Double(ampSteps)))
        return NSImage(size: size, flipped: true) { rect in
            let unit = rect.height / BirdDots.height
            if let heart {
                heart.setFill()
                let grow = 1 + 0.09 * CGFloat(pulse)
                let c = NSPoint(x: BirdDots.heart.x * unit, y: (BirdDots.heart.y + bob) * unit)
                let t = NSAffineTransform()
                t.translateX(by: c.x, yBy: c.y)
                t.scale(by: grow)
                t.translateX(by: -c.x, yBy: -c.y)
                NSGraphicsContext.saveGraphicsState()
                t.concat()
                draw(in: rect, d, bigger: true) { inHeart(CGPoint(x: $0.x, y: $0.y - bob)) }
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
    private static func draw(in rect: NSRect, _ dots: [(CGFloat, CGFloat, CGFloat)], bigger: Bool = false, _ which: (CGPoint) -> Bool) {
        let unit = rect.height / BirdDots.height
        let path = NSBezierPath()
        for (x, y, r) in dots where which(CGPoint(x: x, y: y)) {
            let radius = (bigger ? max(r, 0.46) : r) * unit
            path.appendOval(in: NSRect(x: x * unit - radius, y: y * unit - radius, width: radius * 2, height: radius * 2))
        }
        path.fill()
    }
}

// MARK: Other icons (`menuBarIcon`)

extension MenuBarIcon {
    /// The classic look: a ring at rest, a dot in the state's colour.
    enum Dot: Equatable { case idle, dim, recording, armed, ending, transcribing, landed }

    /// What the classic dot shows for the icon's state and the pill's mode.
    static func dot(_ state: State, mode: Indicator.Mode?) -> Dot {
        switch state {
        case .dim: return .dim
        case .transcribing: return .transcribing
        case .recording: return mode == .armed ? .armed : mode == .ending ? .ending : .recording
        case .idle: return [.pasted, .sent, .copied].contains(mode) ? .landed : .idle
        }
    }

    /// The dot's colour when it is filled; nil: a ring in the menu bar's ink.
    static func color(_ dot: Dot) -> NSColor? {
        switch dot {
        case .idle, .dim: nil
        case .recording: PillStyle.coral
        case .armed: PillStyle.amber
        case .ending: PillStyle.violet
        case .transcribing: PillStyle.ice
        case .landed: PillStyle.mint
        }
    }

    /// The dot, 18 points square. Drawn when shown, so a ring follows the menu bar's light or dark.
    static func dot(_ dot: Dot) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let r: CGFloat = 4.5, c = NSPoint(x: 9, y: 9)
            let disc = NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
            switch dot {
            case .idle, .dim:
                (dot == .dim ? NSColor.tertiaryLabelColor : NSColor.labelColor).setStroke()
                let ring = NSBezierPath(ovalIn: disc.insetBy(dx: 0.7, dy: 0.7))
                ring.lineWidth = 1.4
                ring.stroke()
            case .transcribing:
                // Half full, as the old ◐: working on it.
                PillStyle.ice.setStroke()
                let ring = NSBezierPath(ovalIn: disc.insetBy(dx: 0.7, dy: 0.7))
                ring.lineWidth = 1.4
                ring.stroke()
                PillStyle.ice.setFill()
                let half = NSBezierPath()
                half.appendArc(withCenter: c, radius: r, startAngle: 90, endAngle: 270)
                half.close()
                half.fill()
            default:
                color(dot)?.setFill()
                NSBezierPath(ovalIn: disc).fill()
            }
            return true
        }
        image.accessibilityDescription = "Hum"
        return image
    }

    /// Five bars, as the menu's top line draws them, with the state's light before
    /// them when it has one (`light`). Drawn when shown, in the menu bar's ink.
    static func waveform(_ heights: [CGFloat], light: NSColor?) -> NSImage {
        let lead: CGFloat = light == nil ? 0 : 8
        let width = lead + CGFloat(heights.count) * 4.2 - 1.8 + 4
        let image = NSImage(size: NSSize(width: ceil(width), height: 18), flipped: false) { _ in
            let mid: CGFloat = 9
            if let light {
                light.setFill()
                NSBezierPath(ovalIn: NSRect(x: 2, y: mid - 2.75, width: 5.5, height: 5.5)).fill()
            }
            NSColor.labelColor.setFill()
            for (i, h) in heights.enumerated() {
                let height = max(2.4, 13 * h)
                let x = 2 + lead + CGFloat(i) * 4.2
                NSBezierPath(roundedRect: NSRect(x: x, y: mid - height / 2, width: 2.4, height: height), xRadius: 1.2, yRadius: 1.2).fill()
            }
            return true
        }
        image.accessibilityDescription = "Hum"
        return image
    }
}
