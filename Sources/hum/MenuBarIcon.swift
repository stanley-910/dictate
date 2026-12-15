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

    /// The bird alone, as a template image, wings up.
    static var bird: NSImage { birds[0] }

    /// The bird at each beat of a flap, as template images: wings up, half
    /// down, down, half down. Choppy on purpose, a few frames like an old
    /// sprite.
    static let birds: [NSImage] = (0..<flapFrames).map { frame in
        let image = NSImage(size: size, flipped: true) { rect in
            NSColor.black.setFill()
            draw(in: rect, flap: frame) { _ in true }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Hum"
        return image
    }

    static let flapFrames = 4
    /// How far each frame turns the wings down about the shoulder, in radians.
    static let flapAngles: [CGFloat] = [0, 0.38, 0.76, 0.38]
    /// Where the wings meet the body.
    static let shoulder = CGPoint(x: 14.5, y: 11.5)
    /// A frame a beat: eight a second, choppy on purpose.
    static let flapInterval: TimeInterval = 1.0 / 8

    /// The wing dots: up and left of the shoulder.
    static func inWing(_ dot: CGPoint) -> Bool { dot.x < 13.6 && dot.y < 13 }

    /// Where a dot sits in `flap`: a wing dot turned down about the shoulder.
    static func place(_ dot: CGPoint, flap: Int) -> CGPoint {
        let angle = flapAngles[flap % flapFrames]
        guard angle != 0, inWing(dot) else { return dot }
        let dx = dot.x - shoulder.x, dy = dot.y - shoulder.y
        // y runs down: turning anticlockwise on screen brings a wing on the left down.
        let c = cos(angle), s = sin(angle)
        return CGPoint(x: shoulder.x + dx * c + dy * s, y: shoulder.y - dx * s + dy * c)
    }

    /// The frame after `frame` for the voice at `level` (0...1): wings beat
    /// a frame each `flapInterval` while there is voice, and rest up in
    /// silence.
    static func nextFlap(_ frame: Int, level: Float, sinceLast: TimeInterval) -> Int {
        guard level >= 0.12 else { return 0 }
        return sinceLast >= flapInterval ? (frame + 1) % flapFrames : frame
    }

    /// What goes over the bird for `state`, or nil when nothing does.
    static func overlay(_ state: State, update: Bool) -> NSImage? {
        let key = "\(state)-\(update)"
        // Locked: the tests call it from several threads at once, and a
        // dictionary written from two at a time corrupts itself.
        overlayLock.lock()
        defer { overlayLock.unlock() }
        if let cached = overlays[key] { return cached }
        let image = drawOverlay(state, update: update)
        overlays[key] = image
        return image
    }

    private static var overlays: [String: NSImage?] = [:]
    private static let overlayLock = NSLock()

    private static func drawOverlay(_ state: State, update: Bool) -> NSImage? {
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
                draw(in: rect, bigger: true) { inHeart($0) }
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
    private static func draw(in rect: NSRect, bigger: Bool = false, flap: Int = 0, _ which: (CGPoint) -> Bool) {
        let unit = rect.height / BirdDots.height
        let path = NSBezierPath()
        for (x, y, r) in BirdDots.dots where which(CGPoint(x: x, y: y)) {
            let radius = (bigger ? max(r, 0.46) : r) * unit
            let p = place(CGPoint(x: x, y: y), flap: flap)
            path.appendOval(in: NSRect(x: p.x * unit - radius, y: p.y * unit - radius, width: radius * 2, height: radius * 2))
        }
        path.fill()
    }
}
