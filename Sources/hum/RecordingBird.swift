import AppKit

/// The hummingbird that stands in for the pill while you record (`pillBird`): it
/// pops up where the pill would sit on the screen with the pointer, its heart
/// beating coral with the time under it, and hovers there, bobbing a little and
/// leaning toward the pointer when it comes near. White in dark mode and black in
/// light, or from what is under it with `birdMatchesBackground` (`BirdBackdrop`). Tap it to stop; scroll on it to rewind (the pill
/// shows above it for that, `Indicator`); drag it to move it. At the
/// start and at the stop the coral flushes out once through the body; when the
/// text lands it fades out.
final class RecordingBird {
    enum State { case recording, transcribing, done }

    /// Points to a `BirdDots` dot: the bird is 36 dots by 28.
    static let unit: CGFloat = 1.85
    /// Screened as the menu bar bird is, one dot to a cell: big enough dots to see as
    /// blotches, so it reads as printed rather than smooth.
    static let screen = BirdFlight.Screen.coarse
    static var box: CGSize { CGSize(width: 36 * unit, height: 28 * unit) }
    /// All it shows, the clock under it included.
    static var footprint: CGSize { CGSize(width: box.width, height: box.height + 2 * BirdView.clockHeight) }
    /// Where it was dragged to, as a share of its screen's width and height, so it
    /// keeps that spot on whichever screen it opens on.
    private static let spotKey = "recordingBirdSpot"

    let panel: NSPanel
    private let view: BirdView
    private var timer: Timer?
    private var last = Date()
    private var t = 0.0
    private var driver = BirdFlight.Driver()
    private var hover: BirdMotion.Hover?
    private var room = CGRect.zero
    private var screen: NSScreen?
    /// Picks its colour from what is under it (`birdMatchesBackground`); else from the system.
    var matchesBackground = false
    private var lastLook = Date.distantPast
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
    /// The bird at rest, from the far wingtip (1.0) to the beak tip (34.6), in dots.
    static let span: CGFloat = 33.6, spanMid: CGFloat = 17.8
    /// How far the middle of that span is from its window's, across, the way it faces.
    var spanOffset: CGFloat { (RecordingBird.spanMid - 18) * RecordingBird.unit * (hover?.face ?? 1) }
    /// Its colour now: the waveform shown with it is drawn the same.
    var ink: NSColor { view.ink }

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

    /// Pops up on `screen` (the one with the pointer): where it was dragged to, as a
    /// share of the screen, else about `anchor`, where the pill would sit there.
    func show(anchor: NSRect, on screen: NSScreen?) {
        self.screen = screen
        room = screen?.visibleFrame ?? CGRect(origin: .zero, size: CGSize(width: 1440, height: 900))
        let home: CGPoint
        if let f = RecordingBird.savedSpot {
            home = CGPoint(x: room.minX + f.x * room.width, y: room.minY + f.y * room.height)
        } else {
            home = CGPoint(x: anchor.midX, y: anchor.minY + RecordingBird.footprint.height / 2)
        }
        var h = BirdMotion.Hover(home: keptOnScreen(home), pointer: NSEvent.mouseLocation)
        h.face = h.home.x > room.midX ? -1 : 1
        // From a little below, so it rises as it pops in.
        h.pos.y -= 14
        hover = h
        pickColour()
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
                guard let self, self.shown, var h = self.hover else { return }
                self.room = self.screen?.visibleFrame ?? self.room
                h.home = self.keptOnScreen(h.home)
                self.hover = h
            }
        }
        startTimer()
    }

    /// `p` moved so all the bird shows stays on its screen.
    private func keptOnScreen(_ p: CGPoint) -> CGPoint {
        let f = RecordingBird.footprint, inner = room.insetBy(dx: min(room.width / 2, f.width / 2), dy: min(room.height / 2, f.height / 2))
        return CGPoint(x: min(inner.maxX, max(inner.minX, p.x)), y: min(inner.maxY, max(inner.minY, p.y)))
    }

    /// Looks at what is under it to pick white or black (`matchesBackground`, with
    /// Screen Recording allowed); otherwise white in dark mode, black in light.
    private func pickColour() {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        lastLook = Date()
        guard matchesBackground, let screen, let h = hover else {
            view.white = dark
            return
        }
        // The patch under the bird's body, where it rests.
        let b = RecordingBird.box
        let rect = CGRect(x: h.home.x - b.width * 0.35, y: h.home.y - b.height * 0.4, width: b.width * 0.7, height: b.height * 0.8)
        BirdBackdrop.sample(rect, on: screen) { [weak self] l in
            guard let self, self.shown else { return }
            self.view.white = BirdBackdrop.white(luminance: l, systemDark: dark, wasWhite: self.view.white)
        }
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
        h.step(dt, pointer: mouse, onPill: onPill, box: RecordingBird.box)
        if still { h.pos = h.home; h.vel = .zero }
        hover = h
        updateHover(h.holding, now: now)

        // Always flying: a slow, steady flap, faster as you talk.
        driver.step(dt, level: state == .recording ? voice : 0, mode: still ? .idle : .flying)
        // The time shows only while you point at it.
        view.showClock = hovered
        view.show(phi: driver.phi, amp: driver.shownAmp, face: h.face, tilt: still ? 0 : h.tilt(t),
                  heart: state == .recording ? (still ? 1 : BirdMotion.heartGrow(t, level: voice)) : nil,
                  heartReveal: still ? 1 : BirdMotion.heartReveal(t),
                  waves: still ? [] : BirdMotion.waves(sinceStop: stoppedAt.map { now.timeIntervalSince($0) }),
                  clock: view.frozenClock ?? BirdMotion.clock(now.timeIntervalSince(takeStart)))
        // It bobs a little: a slow rise and fall as it hovers, and a lift on each downstroke.
        let bob = still ? 0 : 2.5 * sin(t * 2 * .pi / 1.7) + 1.5 * driver.shownAmp * sin(driver.phi)
        place(CGPoint(x: h.pos.x, y: h.pos.y + CGFloat(bob)))
        // What is under it changes as you scroll or switch windows: a fresh look each second.
        if matchesBackground, now.timeIntervalSince(lastLook) >= 1 { pickColour() }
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

    /// Dragged: the bird moves with the pointer, straight away.
    private func dragged(_ d: CGVector) {
        guard var h = hover else { return }
        h.home.x += d.dx; h.home.y += d.dy
        h.pos.x += d.dx; h.pos.y += d.dy
        h.vel = .zero
        hover = h
        place(h.pos)
    }

    /// Let go: it stays where it was dropped, on that screen, and opens at the same
    /// spot on whichever screen it opens on next.
    private func dragEnded() {
        guard var h = hover else { return }
        screen = NSScreen.screens.first { $0.frame.contains(h.home) } ?? screen
        room = screen?.visibleFrame ?? room
        h.home = keptOnScreen(h.home)
        h.pos = h.home
        hover = h
        place(h.pos)
        RecordingBird.savedSpot = CGPoint(x: (h.home.x - room.minX) / room.width, y: (h.home.y - room.minY) / room.height)
        pickColour()
    }

    private static var savedSpot: CGPoint? {
        get {
            guard let a = UserDefaults.standard.array(forKey: spotKey) as? [Double], a.count == 2,
                  (0...1).contains(a[0]), (0...1).contains(a[1]) else { return nil }
            return CGPoint(x: a[0], y: a[1])
        }
        set {
            if let p = newValue { UserDefaults.standard.set([Double(p.x), Double(p.y)], forKey: spotKey) }
            else { UserDefaults.standard.removeObject(forKey: spotKey) }
        }
    }

    /// The screen with input focus: the one holding most of the frontmost app's front
    /// window. Window positions need no Screen Recording. Nil if there is none.
    static func focusedScreen() -> NSScreen? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        // Front to back: the first ordinary window of the frontmost app is the one in focus.
        for w in list where (w[kCGWindowOwnerPID as String] as? Int32) == pid && (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b),
                  r.width > 40, r.height > 40 else { continue }
            return screen(holdingMostOf: r)
        }
        return nil
    }

    /// The screen holding most of `cgRect` (global display coordinates, origin top left).
    static func screen(holdingMostOf cgRect: CGRect) -> NSScreen? {
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let r = CGRect(x: cgRect.minX, y: top - cgRect.maxY, width: cgRect.width, height: cgRect.height)
        return NSScreen.screens.max { a, b in
            let x = a.frame.intersection(r), y = b.frame.intersection(r)
            return (x.isNull ? 0 : x.width * x.height) < (y.isNull ? 0 : y.width * y.height)
        }.flatMap { $0.frame.intersects(r) ? $0 : nil }
    }

    /// Forgets a dragged spot, as a new `indicatorPosition` does for the pill.
    static func forgetHome() {
        savedSpot = nil
        UserDefaults.standard.removeObject(forKey: "recordingBirdHome")
    }
}

/// Draws the bird on the fine screen, its heart and waves over it, and the clock
/// under it. Each pose is drawn once into an image, shadow and all; a frame only
/// redraws when what it shows has changed.
final class BirdView: NSView {
    /// Room round the bird for its tilt and shadow.
    static let margin: CGFloat = 14, clockHeight: CGFloat = 14
    /// The clock below the bird and the waveform above it each sit this far from its box.
    static let gap: CGFloat = 4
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
    private var heartReveal = 1.0
    private var waves: [BirdMotion.Wave] = []
    private var clock = "0:00"
    var frozenClock: String?
    var showClock = false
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
    func show(phi: Double, amp: Double, face: CGFloat, tilt: CGFloat = 0, heart: Double?, heartReveal: Double = 1,
              waves: [BirdMotion.Wave], clock: String) {
        self.phi = phi; self.amp = amp; self.face = face; self.heart = heart; self.waves = waves; self.clock = clock
        // Grown in by tenths: finer than that does not show.
        self.heartReveal = (heartReveal * 10).rounded() / 10
        // The tilt is drawn in half degrees: finer than that does not show.
        self.tilt = (tilt * 2).rounded() / 2
        let heartStep = heart.map { Int((($0 - 1) / 0.3 * Double(BirdView.heartSteps)).rounded()) } ?? -1
        let key = [poseID, Int(face), Int(self.tilt * 2), heartStep, Int(self.heartReveal * 10), showClock ? clock.hashValue : 0]
        guard key != shownKey || !waves.isEmpty else { return }
        shownKey = key
        needsDisplay = true
    }

    private var poseID: Int {
        let key = amp > 0 ? BirdFlight.key(phi) : 0
        let step = amp > 0 ? max(1, Int((min(1, amp) * 8).rounded())) : 0
        return key * 16 + step
    }

    /// White dots over something dark, black over something light (`BirdBackdrop`),
    /// with a soft shadow under them.
    var white = true { didSet { if white != oldValue { forget() } } }
    var ink: NSColor { white ? NSColor(white: 0.97, alpha: 1) : NSColor(calibratedRed: 0.114, green: 0.114, blue: 0.122, alpha: 1) }
    private var shade: NSColor { NSColor.black.withAlphaComponent(white ? 0.45 : 0.2) }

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
        // The coarse screen leaves the beak out: it is the menu bar's, laid along its own line.
        let bob = CGFloat(BirdFlight.bob(phi: phase, amp: a))
        var dots = BirdFlight.dots(phi: phase, amp: a, screen: RecordingBird.screen)
        if RecordingBird.screen.scale == 1 {
            dots += BirdDots.fine.map { BirdFlight.Dot(x: $0.0, y: $0.1 + bob, r: $0.2, part: .beak) }
        }
        let behind = NSBezierPath(), near = NSBezierPath()
        for d in dots { (d.part == .near ? near : behind).appendOval(in: NSRect(x: d.x - d.r, y: d.y - d.r, width: d.r * 2, height: d.r * 2)) }
        let hx = BirdDots.heart.x, hy = BirdDots.heart.y + bob
        // Nearest the heart's centre first, so it can grow in from there.
        let heartDots = dots.indices.filter { dots[$0].part == .body && hypot(dots[$0].x - hx, dots[$0].y - hy) < BirdDots.heartRadius * 1.2 }
            .sorted { hypot(dots[$0].x - hx, dots[$0].y - hy) < hypot(dots[$1].x - hx, dots[$1].y - hy) }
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
            ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 4, color: shade.cgColor)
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
        if let grow = heart, heartReveal > 0 {
            // The heart lights the body's dots round it, growing in place; the near
            // wing is drawn after, so it covers the heart when it is in front.
            let beat = min(BirdView.heartSteps, max(0, Int(((grow - 1) / 0.3 * Double(BirdView.heartSteps)).rounded())))
            let grown = Int(heartReveal * 10), step = beat + grown * 16
            let path = p.hearts[step] ?? {
                let g = 1 + 0.3 * CGFloat(beat) / CGFloat(BirdView.heartSteps), s = CGFloat(RecordingBird.screen.scale)
                let hx = BirdDots.heart.x, hy = BirdDots.heart.y + p.bob
                // Growing in: the dot at the centre first, then out to the full heart.
                let nearest = p.heartDots.first.map { hypot(p.dots[$0].x - hx, p.dots[$0].y - hy) } ?? 0
                let full = BirdDots.heartRadius * (1 + 0.5 * (g - 1))
                let reach = max(nearest + 0.01, full * CGFloat(grown) / 10)
                let path = NSBezierPath()
                for i in p.heartDots {
                    let d = p.dots[i]
                    guard hypot(d.x - hx, d.y - hy) < reach else { break }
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
                let colour = PillStyle.coral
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

        guard showClock else { return }
        if clockText?.0 != clock {
            let shadow = NSShadow()
            shadow.shadowColor = shade
            shadow.shadowBlurRadius = 3
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            let text = NSAttributedString(string: clock, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium),
                .foregroundColor: ink.withAlphaComponent(0.9),
                .shadow: shadow,
            ])
            clockText = (clock, text, text.size())
        }
        if let (_, text, size) = clockText {
            text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: BirdView.margin + RecordingBird.box.height + BirdView.gap))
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
