import AppKit

/// The hummingbird that stands in for the pill while you record (`pillBird`): it
/// pops up in its zone where the pill would sit, its heart beating coral with the
/// time under it, and hovers about. Tap it to stop; scroll on it to rewind (the
/// pill shows above it for that, `Indicator`); drag it to move its zone. At the
/// stop the coral flushes out through the body and ice waves follow while it
/// decodes; when the text lands it fades out.
final class RecordingBird {
    enum State { case recording, transcribing, done }

    /// Points to a `BirdDots` dot: the bird is 36 dots by 28.
    static let unit: CGFloat = 2.2
    static var box: CGSize { CGSize(width: 36 * unit, height: 28 * unit) }
    /// All it shows, the clock under it included.
    static var footprint: CGSize { CGSize(width: box.width, height: box.height + 2 * BirdView.clockHeight) }
    /// Its zone, in birds: about five across and two and a third high.
    static var zoneSize: CGSize { CGSize(width: 160 * unit, height: 65 * unit) }
    private static let homeKey = "recordingBirdHome"

    let panel: NSPanel
    private let view: BirdView
    private var timer: Timer?
    private var last = Date()
    private var t = 0.0
    private var driver = BirdFlight.Driver()
    private var hover: BirdMotion.Hover?
    private var zone = CGRect.zero
    private var room = CGRect.zero
    private var shown = false
    private var hoverOffAt: Date?
    private var stoppedAt: Date?
    private var screens: NSObjectProtocol?

    /// The take started here; the clock under the bird counts from it.
    var takeStart = Date()
    /// The voice (0...1, normalized) for the wings and the heart.
    var level: Float = 0
    var state: State = .recording {
        didSet {
            guard state != oldValue else { return }
            if state == .transcribing { stoppedAt = Date(); view.frozenClock = BirdMotion.clock(Date().timeIntervalSince(takeStart)) }
            if state == .recording { stoppedAt = nil; view.frozenClock = nil }
            view.state = state
        }
    }

    /// Tapped: stop the recording.
    var onTap: (() -> Void)?
    /// Scrolled on: the rewind's scroll.
    var onScroll: ((NSEvent) -> Void)?
    /// The pointer came onto the bird (true) or has been off it a moment (false).
    var onHover: ((Bool) -> Void)?
    /// The bird's window moved (nil: gone): anything shown with it follows.
    var onMove: ((NSRect?) -> Void)?
    /// Every frame while shown, for work that rides on the bird's clock.
    var onFrame: (() -> Void)?
    /// Another window that counts as the bird for hovering (the pill shown above it).
    var alsoHovered: (() -> NSRect?)?
    private(set) var hovered = false
    var isShown: Bool { shown }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init() {
        view = BirdView(frame: NSRect(origin: .zero, size: BirdView.size))
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: BirdView.size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.isFloatingPanel = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.alphaValue = 0
        p.contentView = view
        panel = p
        view.onTap = { [weak self] in
            guard let self, self.state == .recording else { return false }
            self.onTap?()
            return true
        }
        view.onScroll = { [weak self] e in self?.onScroll?(e) }
        view.onDrag = { [weak self] d in self?.dragged(d) }
        view.onDragEnd = { [weak self] in self?.dragEnded() }
    }

    deinit {
        timer?.invalidate()
        if let screens { NotificationCenter.default.removeObserver(screens) }
    }

    /// Pops up in its zone: the one it was dragged to if that is still on a screen,
    /// else about `anchor`, where the pill would sit.
    func show(anchor: NSRect) {
        let centre: CGPoint
        if let saved = RecordingBird.savedHome, NSScreen.screens.contains(where: { $0.visibleFrame.contains(saved) }) {
            centre = saved
        } else {
            centre = CGPoint(x: anchor.midX, y: anchor.minY + RecordingBird.zoneSize.height / 2)
        }
        settle(around: centre, screenAt: anchor.width > 0 && RecordingBird.savedHome == nil ? CGPoint(x: anchor.midX, y: anchor.midY) : centre)
        // From a little below, so it rises as it pops in.
        var h = BirdMotion.Hover(pos: CGPoint(x: zone.midX, y: zone.midY - 14), pointer: NSEvent.mouseLocation)
        h.face = zone.midX > room.midX ? -1 : 1
        hover = h
        driver = BirdFlight.Driver()
        state = .recording
        stoppedAt = nil
        view.frozenClock = nil
        view.state = .recording
        shown = true
        t = 0
        last = Date()
        hovered = false
        hoverOffAt = nil
        step()
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 1
        }
        if screens == nil {
            screens = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.shown else { return }
                self.settle(around: CGPoint(x: self.zone.midX, y: self.zone.midY), screenAt: CGPoint(x: self.zone.midX, y: self.zone.midY))
            }
        }
        startTimer()
    }

    /// Puts the zone about `centre` on the screen under `screenAt` (or the nearest), kept on it.
    private func settle(around centre: CGPoint, screenAt: CGPoint) {
        let screen = NSScreen.screens.first { $0.frame.contains(screenAt) }
            ?? NSScreen.screens.min { distance($0.frame, screenAt) < distance($1.frame, screenAt) } ?? NSScreen.main
        room = screen?.visibleFrame ?? CGRect(origin: .zero, size: CGSize(width: 1440, height: 900))
        zone = BirdMotion.zone(centre: centre, size: RecordingBird.zoneSize, screen: room)
    }

    private func distance(_ r: CGRect, _ p: CGPoint) -> CGFloat {
        hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY))
    }

    /// 30 frames a second while it flies; with Reduce Motion it stays put and only its clock moves.
    private func startTimer() {
        let every = reduceMotion ? 0.25 : PillClock.frame
        if let timer, abs(timer.timeInterval - every) < 0.001 { return }
        timer?.invalidate()
        let timer = Timer(timeInterval: every, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Fades out; `quick` when the text has landed.
    func hide(quick: Bool) {
        guard shown else { return }
        shown = false
        state = .done
        timer?.invalidate()
        timer = nil
        if hovered { hovered = false; onHover?(false) }
        onMove?(nil)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = quick ? 0.12 : 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, !self.shown else { return }
            self.panel.orderOut(nil)
        })
    }

    private func step() {
        guard shown, var h = hover else { return }
        let now = Date(), dt = min(0.1, max(0.001, now.timeIntervalSince(last)))
        last = now
        t += dt
        let still = reduceMotion
        startTimer()
        let mouse = NSEvent.mouseLocation
        let onPill = alsoHovered?().map { $0.contains(mouse) } ?? false
        let voice = Double(min(1, max(0, level)))
        let u = RecordingBird.unit
        h.step(dt, t: t, zone: zone, room: room, pointer: mouse, onPill: onPill,
               beak: CGVector(dx: (34.3 - 18) * u, dy: (14 - 10.2) * u), box: RecordingBird.box, footprint: RecordingBird.footprint)
        if still { h.pos = CGPoint(x: zone.midX, y: zone.midY); h.vel = .zero }
        hover = h
        updateHover(h.holding, now: now)

        let mode: BirdFlight.Driver.Mode = still ? .idle : state == .recording ? .listening : state == .transcribing ? .transcribing : .idle
        driver.step(dt, level: voice, mode: mode)
        view.show(phi: driver.phi, amp: driver.shownAmp, face: h.face, tilt: still ? 0 : h.tilt,
                  heart: state == .recording ? (still ? 1 : BirdMotion.heartGrow(t, level: voice)) : nil,
                  waves: still ? [] : stoppedAt.map { BirdMotion.waves(sinceStop: now.timeIntervalSince($0), decoding: state == .transcribing) } ?? [],
                  clock: view.frozenClock ?? BirdMotion.clock(now.timeIntervalSince(takeStart)))
        // It bobs: a slow rise and fall as it hovers, and a lift on each downstroke.
        let bob = still ? 0 : 3.5 * sin(t * 2 * .pi / 1.7) + 2.5 * driver.shownAmp * sin(driver.phi)
        place(CGPoint(x: h.pos.x, y: h.pos.y + CGFloat(bob)))
        onFrame?()
    }

    private func place(_ pos: CGPoint) {
        let size = BirdView.size, m = BirdView.margin
        let origin = NSPoint(x: (pos.x - size.width / 2).rounded(), y: (pos.y - (size.height - m - RecordingBird.box.height / 2)).rounded())
        guard panel.frame.origin != origin else { return }
        panel.setFrameOrigin(origin)
        onMove?(panel.frame)
    }

    /// On at once; off only after the pointer has been away a moment, so passing
    /// between the bird and the pill above it does not flicker.
    private func updateHover(_ on: Bool, now: Date) {
        if on {
            hoverOffAt = nil
            if !hovered { hovered = true; onHover?(true) }
        } else if hovered {
            if hoverOffAt == nil { hoverOffAt = now }
            if let off = hoverOffAt, now.timeIntervalSince(off) > 0.35 { hovered = false; hoverOffAt = nil; onHover?(false) }
        }
    }

    /// Dragged: the bird and its zone move with the pointer, straight away.
    private func dragged(_ d: CGVector) {
        guard var h = hover else { return }
        zone = zone.offsetBy(dx: d.dx, dy: d.dy)
        h.pos.x += d.dx; h.pos.y += d.dy
        h.vel = .zero
        hover = h
        place(h.pos)
    }

    /// Let go: the zone lands on the screen it was dropped on, kept on it, and is remembered.
    private func dragEnded() {
        guard var h = hover else { return }
        let centre = CGPoint(x: zone.midX, y: zone.midY)
        settle(around: centre, screenAt: h.pos)
        let inner = zone.insetBy(dx: RecordingBird.footprint.width / 2, dy: RecordingBird.footprint.height / 2)
        h.pos = CGPoint(x: min(inner.maxX, max(inner.minX, h.pos.x)), y: min(inner.maxY, max(inner.minY, h.pos.y)))
        hover = h
        place(h.pos)
        RecordingBird.savedHome = CGPoint(x: zone.midX, y: zone.midY)
    }

    private static var savedHome: CGPoint? {
        get {
            guard let a = UserDefaults.standard.array(forKey: homeKey) as? [Double], a.count == 2 else { return nil }
            return CGPoint(x: a[0], y: a[1])
        }
        set {
            if let p = newValue { UserDefaults.standard.set([p.x, p.y], forKey: homeKey) }
            else { UserDefaults.standard.removeObject(forKey: homeKey) }
        }
    }

    /// Forgets a dragged zone, as a new `indicatorPosition` does for the pill.
    static func forgetHome() { savedHome = nil }
}

/// Draws the bird on the fine screen, its heart and waves over it, and the clock
/// under it. Each pose is drawn once into an image, shadow and all; a frame only
/// redraws when what it shows has changed.
final class BirdView: NSView {
    /// Room round the bird for its tilt and shadow.
    static let margin: CGFloat = 14, clockHeight: CGFloat = 14
    static var size: NSSize {
        let b = RecordingBird.box
        return NSSize(width: (b.width + margin * 2).rounded(.up), height: (b.height + clockHeight + margin * 2).rounded(.up))
    }
    /// The heart beats in this many sizes, so each is drawn once per pose.
    private static let heartSteps = 8

    private var phi = 0.0, amp = 0.0
    private var face: CGFloat = 1
    private var tilt: CGFloat = 0
    private var heart: Double?
    private var waves: [BirdMotion.Wave] = []
    private var clock = "0:00"
    var frozenClock: String?
    var state: RecordingBird.State = .recording

    /// Returns whether the tap did anything (it stops a recording only).
    var onTap: (() -> Bool)?
    var onScroll: ((NSEvent) -> Void)?
    var onDrag: ((CGVector) -> Void)?
    var onDragEnd: (() -> Void)?
    private var downAt: NSPoint?
    private var dragging = false

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// A pose on the fine screen: drawn behind and in front of the heart, and its
    /// heart and wave dots, kept while the pose is held.
    private final class Pose {
        let dots: [BirdFlight.Dot]
        let behind: NSImage, near: NSImage
        let arrivals: [Double]
        let heartDots: [Int]
        let bob: CGFloat
        var hearts: [Int: NSBezierPath] = [:]
        init(dots: [BirdFlight.Dot], behind: NSImage, near: NSImage, arrivals: [Double], heartDots: [Int], bob: CGFloat) {
            self.dots = dots; self.behind = behind; self.near = near; self.arrivals = arrivals; self.heartDots = heartDots; self.bob = bob
        }
    }
    private var poses: [Int: Pose] = [:]
    private var clockText: (String, NSAttributedString, NSSize)?
    private var shownKey: [Int] = []

    /// What to show; it redraws only if that changed (or waves are running).
    func show(phi: Double, amp: Double, face: CGFloat, tilt: CGFloat = 0, heart: Double?, waves: [BirdMotion.Wave], clock: String) {
        self.phi = phi; self.amp = amp; self.face = face; self.heart = heart; self.waves = waves; self.clock = clock
        // The tilt is drawn in half degrees: finer than that does not show.
        self.tilt = (tilt * 2).rounded() / 2
        let heartStep = heart.map { Int((($0 - 1) / 0.3 * Double(BirdView.heartSteps)).rounded()) } ?? -1
        let key = [poseID, Int(face), Int(self.tilt * 2), heartStep, clock.hashValue]
        guard key != shownKey || !waves.isEmpty else { return }
        shownKey = key
        needsDisplay = true
    }

    private var poseID: Int {
        let key = amp > 0 ? BirdFlight.key(phi) : 0
        let step = amp > 0 ? max(1, Int((min(1, amp) * 8).rounded())) : 0
        return key * 16 + step
    }

    /// Dark dots printed on a pale paper backing in the bird's shape, so it reads on a
    /// light window and a dark one alike: Hum cannot see what is under it.
    private let ink = NSColor(calibratedRed: 0.114, green: 0.114, blue: 0.122, alpha: 1)
    private let paper = NSColor(calibratedRed: 0.98, green: 0.976, blue: 0.96, alpha: 0.92)
    /// How far the paper reaches past the dots, in dots.
    private static let paperReach: CGFloat = 1.5

    override func viewDidChangeEffectiveAppearance() { forget() }
    override func viewDidChangeBackingProperties() { forget() }
    private func forget() { poses = [:]; clockText = nil; shownKey = []; needsDisplay = true }

    /// From dot units to the view, facing right.
    private func toView(_ ctx: CGContext) {
        let u = RecordingBird.unit, m = BirdView.margin
        ctx.translateBy(x: m + RecordingBird.box.width / 2 - 18 * u, y: m)
        ctx.scaleBy(x: u, y: u)
    }

    private func pose() -> Pose {
        let id = poseID
        if let p = poses[id] { return p }
        let key = id / 16, step = id % 16
        let a = Double(step) / 8, phase = BirdFlight.phases[key]
        let dots = BirdFlight.dots(phi: phase, amp: a, screen: .fine)
        let bob = CGFloat(BirdFlight.bob(phi: phase, amp: a))
        let behind = NSBezierPath(), near = NSBezierPath()
        for d in dots { (d.part == .near ? near : behind).appendOval(in: NSRect(x: d.x - d.r, y: d.y - d.r, width: d.r * 2, height: d.r * 2)) }
        let hx = BirdDots.heart.x, hy = BirdDots.heart.y + bob
        let heartDots = dots.indices.filter { dots[$0].part == .body && hypot(dots[$0].x - hx, dots[$0].y - hy) < BirdDots.heartRadius * 1.2 }
        let p = Pose(dots: dots, behind: render(behind), near: render(near),
                     arrivals: dots.map { BirdMotion.arrival($0, bob: Double(bob)) }, heartDots: heartDots, bob: bob)
        poses[id] = p
        return p
    }

    /// `path` (in dot units) filled in ink with its soft shadow, as an image the size of the view.
    private func render(_ path: NSBezierPath) -> NSImage {
        let size = bounds.size, scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return NSImage(size: size) }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        if let g = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = g
            let ctx = g.cgContext
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
            toView(ctx)
            // The paper, with a soft shadow under it: the dots' shape grown so the gaps between them fill.
            ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 6, color: NSColor.black.withAlphaComponent(0.3).cgColor)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            paper.setFill()
            paper.setStroke()
            let backing = path.copy() as! NSBezierPath
            backing.lineWidth = BirdView.paperReach
            backing.lineJoinStyle = .round
            backing.fill()
            backing.stroke()
            ctx.endTransparencyLayer()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ink.setFill()
            path.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        return image
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let p = pose()
        ctx.saveGState()
        if face < 0 {
            // Facing left: the bird mirrored about its middle; the clock stays as it is.
            ctx.translateBy(x: bounds.midX, y: 0)
            ctx.scaleBy(x: -1, y: 1)
            ctx.translateBy(x: -bounds.midX, y: 0)
        }
        if tilt != 0 {
            // Leaning about its body, nose down into its flight.
            let pivot = CGPoint(x: bounds.midX, y: BirdView.margin + RecordingBird.box.height * 0.6)
            ctx.translateBy(x: pivot.x, y: pivot.y)
            ctx.rotate(by: tilt * .pi / 180)
            ctx.translateBy(x: -pivot.x, y: -pivot.y)
        }
        p.behind.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        if let grow = heart {
            // The heart lights the body's dots round it, growing in place; the near
            // wing is drawn after, so it covers the heart when it is in front.
            let step = min(BirdView.heartSteps, max(0, Int(((grow - 1) / 0.3 * Double(BirdView.heartSteps)).rounded())))
            let path = p.hearts[step] ?? {
                let g = 1 + 0.3 * CGFloat(step) / CGFloat(BirdView.heartSteps), s = CGFloat(BirdArt.scale)
                let hx = BirdDots.heart.x, hy = BirdDots.heart.y + p.bob, reach = BirdDots.heartRadius * (1 + 0.5 * (g - 1))
                let path = NSBezierPath()
                for i in p.heartDots {
                    let d = p.dots[i]
                    guard hypot(d.x - hx, d.y - hy) < reach else { continue }
                    let r = min(0.62 / s, max(d.r, 0.42 / s) * g)
                    path.appendOval(in: NSRect(x: d.x - r, y: d.y - r, width: r * 2, height: r * 2))
                }
                p.hearts[step] = path
                return path
            }()
            ctx.saveGState()
            toView(ctx)
            PillStyle.coral.setFill()
            path.fill()
            ctx.restoreGState()
        }
        p.near.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        if !waves.isEmpty {
            ctx.saveGState()
            toView(ctx)
            for wave in waves {
                let colour = wave.kind == .flush ? PillStyle.coral : PillStyle.ice
                let bands = [NSBezierPath(), NSBezierPath(), NSBezierPath()]
                for (i, d) in p.dots.enumerated() {
                    let b = BirdMotion.band(arrival: p.arrivals[i], wave: wave)
                    if b > 0 { bands[b - 1].appendOval(in: NSRect(x: d.x - d.r, y: d.y - d.r, width: d.r * 2, height: d.r * 2)) }
                }
                for (b, alpha) in zip(bands.indices, [1.0, 0.55, 0.22]) {
                    colour.withAlphaComponent(alpha).setFill()
                    bands[b].fill()
                }
            }
            ctx.restoreGState()
        }
        ctx.restoreGState()

        if clockText?.0 != clock {
            let text = NSAttributedString(string: clock, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium),
                .foregroundColor: ink.withAlphaComponent(0.8),
            ])
            clockText = (clock, text, text.size())
        }
        if let (_, text, size) = clockText {
            // On a little paper tab of its own, so it reads anywhere too.
            let at = NSPoint(x: (bounds.width - size.width) / 2, y: BirdView.margin + RecordingBird.box.height + 1)
            paper.setFill()
            NSBezierPath(roundedRect: NSRect(x: at.x - 5, y: at.y - 0.5, width: size.width + 10, height: size.height + 1),
                         xRadius: (size.height + 1) / 2, yRadius: (size.height + 1) / 2).fill()
            text.draw(at: at)
        }
    }

    // MARK: input

    override func mouseDown(with event: NSEvent) {
        downAt = NSEvent.mouseLocation
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = downAt else { return }
        let now = NSEvent.mouseLocation
        if !dragging, hypot(now.x - start.x, now.y - start.y) > 3 { dragging = true }
        guard dragging else { return }
        onDrag?(CGVector(dx: now.x - start.x, dy: now.y - start.y))
        downAt = now
    }

    override func mouseUp(with event: NSEvent) {
        if dragging { onDragEnd?() } else if downAt != nil { _ = onTap?() }
        downAt = nil
        dragging = false
    }

    override func scrollWheel(with event: NSEvent) { onScroll?(event) }

    // MARK: accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { state == .recording ? .button : .staticText }
    override func accessibilityLabel() -> String? {
        switch state {
        case .recording: "Stop recording, \(clock)"
        case .transcribing: "Transcribing"
        case .done: "Hum"
        }
    }
    override func isAccessibilityEnabled() -> Bool { state == .recording }
    override func accessibilityPerformPress() -> Bool { onTap?() ?? false }
}
