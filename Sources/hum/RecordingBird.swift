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

    /// How it goes. `fade`: just fades. `landed`: the text is in, a quick fade.
    /// `nod`: a send went too, so it dips forward as it fades. `drop`: cancelled, its
    /// heart shrinks back to its centre dot and out as it drops away.
    enum Leave {
        /// now: gone on this frame, as another bird takes its place.
        case fade, landed, nod, drop, now
        var seconds: TimeInterval { self == .now ? 0 : self == .landed ? 0.12 : 0.2 }
        /// Points it moves as it goes, across (the way it faces) and down.
        var travel: CGVector {
            switch self {
            case .nod: CGVector(dx: 3, dy: 3)
            case .drop: CGVector(dx: 0, dy: 6)
            case .fade, .landed, .now: .zero
            }
        }
    }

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
    /// The cloud behind it where what is under it fights its ink (`BirdShroud`).
    private let shroud = BirdShroud()
    private var timer: Timer?
    private var last = Date()
    private var t = 0.0
    private var driver = BirdFlight.Driver()
    private var hover: BirdMotion.Hover?
    private var room = CGRect.zero
    private var screen: NSScreen?
    /// The screen's display, to find it again after screens change.
    private var displayID: CGDirectDisplayID?
    /// Counts shows, drags and hides, so a look at the backdrop that comes back late is dropped.
    private var lookCount = 0
    /// What it showed last frame, kept while the pointer holds it still.
    private var shownBob: CGFloat = 0, shownTilt: CGFloat = 0
    private var clockSecond = -1, clockText = "0:00"
    /// Picks its colour from what is under it (`birdMatchesBackground`); else from the system.
    var matchesBackground = false
    /// The time shows under it all take, not only while pointed at.
    var clockAlways = false
    /// Where its time or note shows and how far it has faded in (nil: not shown), from `Indicator`.
    var lineShown: (frame: NSRect, alpha: CGFloat)?
    /// The rewind panel's frame while it is open (nil: not rewinding): the shroud grows
    /// over it, and looks again as it opens and closes.
    var rewindFrame: NSRect? {
        didSet { if (rewindFrame == nil) != (oldValue == nil), shown { pickColour() } }
    }
    /// This take has had a look at what is under it, so a failed look keeps its ink.
    private var sawBackdrop = false
    /// The text landed: its shroud leaves from the rim as it holds.
    var landing = false { didSet { if landing, !oldValue { shroud.land() } } }
    private var lastLook = Date.distantPast
    private var shown = false
    private var hoverOffAt: Date?
    private var stoppedAt: Date?
    private var screens: NSObjectProtocol?
    /// Going, frame by frame: how, and since when.
    private var leaving: (style: Leave, at: Date)?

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
    /// It turned black or white: the waveform shown with it follows.
    var onColour: ((NSColor) -> Void)?
    /// Another window that counts as the bird for hovering (the pill shown above it).
    var alsoHovered: (() -> NSRect?)?
    /// What the bird says for the state shown with it, asked each frame with whether it
    /// is white: the line under it (shown without hovering) and its heart's colour.
    var look: ((_ white: Bool) -> (note: BirdNote?, heart: NSColor))?
    private(set) var hovered = false
    var isShown: Bool { shown }
    /// The waveform's reach over the bird at rest, in dots: from a little behind the far
    /// wingtip (1.0), by `pastWing`, to a little past the beak tip (34.6), by `pastBeak`.
    /// Behind, it reaches over the time by the bird's tail.
    static let pastBeak: CGFloat = 3, pastWing: CGFloat = 5
    static let span: CGFloat = 33.6 + pastBeak + pastWing, spanMid: CGFloat = 17.8 + (pastBeak - pastWing) / 2
    /// How far the middle of that span is from its window's, across, the way it faces.
    var spanOffset: CGFloat { RecordingBird.spanOffset(face: hover?.face ?? 1) }
    /// Its colour now: the waveform shown with it is drawn the same.
    var ink: NSColor { view.ink }
    /// Its time or note, for the line behind it by its tail (`BirdView.line`).
    var line: (text: NSAttributedString, keycap: Bool, colour: NSColor, alpha: CGFloat)? { view.line }
    var white: Bool { view.white }
    /// Its window where it rests, without its bob: what is shown with it picks a side by this.
    var restingFrame: NSRect {
        guard let h = hover else { return panel.frame }
        return NSRect(origin: origin(for: h.home), size: BirdView.size)
    }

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

    /// The way it faces: 1 right, -1 left.
    var facing: CGFloat { hover?.face ?? 1 }

    /// Pops up on `screen` (the one with the pointer): where it was dragged
    /// to, as a share of the screen, else about `anchor`, where the pill would
    /// sit there.
    func show(anchor: NSRect, on screen: NSScreen?) {
        leaving = nil
        panel.ignoresMouseEvents = false
        view.resetClock()
        self.screen = screen
        displayID = screen.flatMap(RecordingBird.displayID)
        lookCount += 1
        room = screen?.visibleFrame ?? CGRect(origin: .zero, size: CGSize(width: 1440, height: 900))
        let home: CGPoint
        if let f = RecordingBird.savedSpot {
            home = CGPoint(x: room.minX + f.x * room.width, y: room.minY + f.y * room.height)
        } else {
            home = CGPoint(x: anchor.midX, y: anchor.minY + RecordingBird.footprint.height / 2)
        }
        var h = BirdMotion.Hover(home: keptOnScreen(home), pointer: NSEvent.mouseLocation)
        h.face = RecordingBird.face(at: h.home, in: room)
        // From a little below, so it rises as it pops in.
        h.pos.y -= 14
        hover = h
        driver = BirdFlight.Driver()
        state = .recording
        stoppedAt = nil
        view.frozenClock = nil
        view.state = .recording
        shown = true
        clockSecond = -1
        landing = false
        lineShown = nil
        rewindFrame = nil
        sawBackdrop = false
        shroud.begin(under: panel.level)
        pickColour()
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
                // Found again by its display; gone, the main screen.
                self.screen = NSScreen.screens.first { s in self.displayID.map { RecordingBird.displayID(s) == $0 } ?? false } ?? NSScreen.main
                self.room = self.screen?.visibleFrame ?? self.room
                h.home = self.keptOnScreen(h.home)
                h.pos = h.home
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
        guard matchesBackground, BirdBackdrop.allowed, let screen, let h = hover, let spot = shroudSpot() else {
            setWhite(dark)
            shroud.clear()
            return
        }
        // One look at the patch the shroud covers, a cell every 2 points: the bird's ink
        // from under its body and waveform (`lookedAt`), and the shroud's colour and the
        // need of each part from the rest.
        let ink = RecordingBird.lookedAt(home: h.home, room: room, face: h.face)
        let rect = spot.frame.intersection(screen.frame)
        guard !rect.isNull, rect.width >= 2, rect.height >= 2 else { return }
        let count = lookCount
        // Always called on main: from its timer, a show or a drag.
        MainActor.assumeIsolated {
            BirdBackdrop.sample(rect, on: screen, width: Int(rect.width / 2), height: Int(rect.height / 2)) { [weak self] patch in
                // Only for this take and this spot, and only if it still matches the background.
                guard let self, self.shown, self.lookCount == count, self.matchesBackground else { return }
                // A failed look keeps the ink and the cloud as they were until the next.
                guard let patch else {
                    if !self.sawBackdrop { self.setWhite(dark) }
                    return
                }
                self.sawBackdrop = true
                self.setWhite(BirdBackdrop.white(patch, ink: ink, parts: [spot.body, spot.wave], systemDark: dark, wasWhite: self.view.white))
                self.shroud.look(patch, at: spot, white: self.view.white)
            }
        }
    }

    /// What is under the bird's body and its waveform, resting at `home`.
    /// The way it faces standing at `home`: toward the middle of the screen, the open side.
    static func face(at home: CGPoint, in room: CGRect) -> CGFloat { home.x > room.midX ? -1 : 1 }

    static func lookedAt(home: CGPoint, room: CGRect, face: CGFloat = 1) -> CGRect {
        let b = box
        let body = CGRect(x: home.x - b.width * 0.35, y: home.y - b.height * 0.4, width: b.width * 0.7, height: b.height * 0.8)
        // Where `Indicator.follow` puts the bars, worked out the same way.
        let resting = NSRect(origin: windowOrigin(for: home), size: BirdView.size)
        return body.union(Indicator.bareBars(birdResting: resting, visible: room, spanOffset: spanOffset(face: face)))
    }

    /// How far the middle of the waveform's span is from the bird window's, facing `face`.
    static func spanOffset(face: CGFloat) -> CGFloat { (spanMid - 18) * unit * face }

    /// The bird's window origin for its body centred at `pos`.
    static func windowOrigin(for pos: CGPoint) -> NSPoint {
        let size = BirdView.size, m = BirdView.margin
        return NSPoint(x: (pos.x - size.width / 2).rounded(), y: (pos.y - (size.height - m - box.height / 2)).rounded())
    }

    private func setWhite(_ white: Bool) {
        guard view.white != white else { return }
        view.white = white
        onColour?(view.ink)
    }

    /// 30 frames a second, Reduce Motion or not: the waveform above it is drawn on them.
    private func startTimer() {
        let every = PillClock.frame
        if let timer, abs(timer.timeInterval - every) < 0.001 { return }
        timer?.invalidate()
        let timer = Timer(timeInterval: every, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Goes: fades out, and for a send or a cancel moves as it does (`Leave`).
    func hide(_ style: Leave = .fade) {
        guard shown else { return }
        shown = false
        lookCount += 1
        state = .done
        shroud.leave(style.seconds)
        // Going, it can't be tapped, scrolled or dragged: its click exemption is gone already.
        panel.ignoresMouseEvents = true
        if hovered { hovered = false; onHover?(false) }
        onMove?(nil)
        // Moving as it goes is drawn frame by frame on its own clock; with Reduce Motion it just fades.
        if reduceMotion || style.travel == .zero { return fadeOut(style.seconds) }
        leaving = (style, Date())
        startTimer()
    }

    private func fadeOut(_ seconds: TimeInterval) {
        timer?.invalidate()
        timer = nil
        let count = lookCount
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = seconds
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            // Not a later take's bird, shown or going since.
            guard let self, !self.shown, self.lookCount == count, self.leaving == nil else { return }
            self.panel.orderOut(nil)
        })
    }

    /// A frame of going: it fades, moves by `travel` and, dropping, its heart shrinks out.
    private func stepLeaving(_ leave: (style: Leave, at: Date), now: Date) {
        guard let h = hover else { return }
        let p = min(1, now.timeIntervalSince(leave.at) / leave.style.seconds)
        // Eased in, so it starts gently and is gone by the end.
        let e = CGFloat(p * p)
        panel.alphaValue = 1 - CGFloat(p)
        let travel = leave.style.travel
        let tilt = shownTilt + (leave.style == .nod ? 5 * e : 0)
        let reveal = leave.style == .drop ? 1 - p : 1
        view.show(phi: driver.phi, amp: driver.shownAmp, face: h.face, tilt: tilt,
                  heart: leave.style == .drop ? 1 : nil, heartReveal: reveal, waves: [], clock: clockText)
        place(CGPoint(x: h.pos.x + travel.dx * e * h.face, y: h.pos.y + shownBob - travel.dy * e))
        onFrame?()
        guard p >= 1 else { return }
        leaving = nil
        timer?.invalidate()
        timer = nil
        panel.orderOut(nil)
    }

    private func step() {
        if !shown, let leaving { return stepLeaving(leaving, now: Date()) }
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
        // Held under the pointer it does not drift or lean; it still bobs and tilts a little.
        if h.holding { h.vel = .zero }
        hover = h
        updateHover(h.holding, now: now)

        // Always flying: a slow, steady flap, faster as you talk.
        driver.step(dt, level: state == .recording ? voice : 0, mode: still ? .idle : .flying)
        // The time shows while you point at it (or all take, `clockAlways`), only while it records; a
        // state with something to say says it there without pointing.
        view.showClock = (hovered || clockAlways) && state == .recording
        let said = look?(view.white)
        view.note = said?.note
        view.heartColour = said?.heart ?? PillStyle.coral
        shownTilt = still ? 0 : h.tilt(t)
        // It bobs a little: a slow rise and fall as it hovers, and a lift on each downstroke.
        shownBob = still ? 0 : CGFloat(2.5 * sin(t * 2 * .pi / 1.7) + 1.5 * driver.shownAmp * sin(driver.phi))
        // The clock is made once a second, not every frame.
        let secs = Int(now.timeIntervalSince(takeStart))
        if secs != clockSecond { clockSecond = secs; clockText = BirdMotion.clock(Double(secs)) }
        view.show(phi: driver.phi, amp: driver.shownAmp, face: h.face, tilt: shownTilt,
                  heart: state == .recording ? (still ? 1 : BirdMotion.heartGrow(t, level: voice, phi: driver.phi)) : nil,
                  heartReveal: still ? (t > BirdMotion.openBeat ? 1 : 0) : BirdMotion.heartReveal(t),
                  waves: still ? [] : BirdMotion.waves(sinceStop: stoppedAt.map { now.timeIntervalSince($0) }),
                  clock: view.frozenClock ?? clockText)
        place(CGPoint(x: h.pos.x, y: h.pos.y + shownBob))
        // A fresh look each second: what is under it changes as you scroll or switch
        // windows, and light or dark mode can change too.
        if now.timeIntervalSince(lastLook) >= 1 { pickColour() }
        onFrame?()
        if let spot = shroudSpot() {
            shroud.step(dt, at: spot, pose: view.poseID, line: lineShown?.alpha ?? 0, alpha: panel.alphaValue, still: still)
        }
    }

    private func origin(for pos: CGPoint) -> NSPoint { RecordingBird.windowOrigin(for: pos) }

    /// Where its shroud goes, by where it rests: its waveform's bars as `Indicator`
    /// places them, and its time where it shows.
    private func shroudSpot() -> BirdShroud.Spot? {
        guard let h = hover else { return nil }
        let resting = NSRect(origin: origin(for: h.home), size: BirdView.size)
        let bars = Indicator.bareBars(birdResting: resting, visible: room, spanOffset: RecordingBird.spanOffset(face: h.face))
        return BirdShroud.spot(home: h.home, face: h.face, wave: bars, line: lineShown?.frame, room: room, rewind: rewindFrame)
    }

    private func place(_ pos: CGPoint) {
        let origin = origin(for: pos)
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
        place(CGPoint(x: h.pos.x, y: h.pos.y + shownBob))
        if let spot = shroudSpot() { shroud.move(spot) }
    }

    /// Let go: it stays where it was dropped, on that screen, and opens at the same
    /// spot on whichever screen it opens on next.
    private func dragEnded() {
        guard var h = hover else { return }
        screen = NSScreen.screens.first { $0.frame.contains(h.home) } ?? screen
        room = screen?.visibleFrame ?? room
        h.home = keptOnScreen(h.home)
        h.pos = h.home
        // Dropped on the other half of the screen, it turns to face the open side.
        h.face = RecordingBird.face(at: h.home, in: room)
        hover = h
        displayID = screen.flatMap(RecordingBird.displayID)
        lookCount += 1
        place(CGPoint(x: h.pos.x, y: h.pos.y + shownBob))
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

    static func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    /// The screen with input focus: the one holding most of the frontmost app's focused
    /// window, asked of Accessibility (which Hum has); failing that, its front window
    /// from the window list, which needs no permission. Nil if there is none.
    static func focusedScreen() -> NSScreen? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let app = AXUIElementCreateApplication(pid)
        // An app that does not answer must not hold up the bird: give it a moment at most.
        AXUIElementSetMessagingTimeout(app, 0.1)
        var window: CFTypeRef?, pos: CFTypeRef?, size: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success, let w = window,
           AXUIElementCopyAttributeValue(w as! AXUIElement, kAXPositionAttribute as CFString, &pos) == .success,
           AXUIElementCopyAttributeValue(w as! AXUIElement, kAXSizeAttribute as CFString, &size) == .success {
            var p = CGPoint.zero, s = CGSize.zero
            if AXValueGetValue(pos as! AXValue, .cgPoint, &p), AXValueGetValue(size as! AXValue, .cgSize, &s), s.width > 40, s.height > 40 {
                // Accessibility gives global display coordinates, origin top left, as the window list does.
                if let screen = screen(holdingMostOf: CGRect(origin: p, size: s)) { return screen }
            }
        }
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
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

/// The line under the bird for a state with something to say: a word, a countdown
/// or a key, in `color` (nil: the bird's own).
struct BirdNote: Equatable {
    var text: String
    var color: NSColor?
    /// Drawn as a key, outlined (Escape once more cancels).
    var keycap = false
    /// Figures that change in place (a countdown).
    var mono = false
}

/// Draws the bird on the fine screen, its heart and waves over it, and the clock
/// under it. Each pose is drawn once into an image; a frame only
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
    private static let heartSteps = 10
    /// The most the heart grows on a beat, as a share of its size: steps run up to it.
    private static let heartRange = 0.5

    private var phi = 0.0, amp = 0.0
    private var face: CGFloat = 1
    private var tilt: CGFloat = 0
    private var heart: Double?
    /// How far the heart has grown in, in tenths: -1 none yet, 0 its centre dot alone, 10 full.
    private var heartStage = 10
    private var waves: [BirdMotion.Wave] = []
    private var clock = "0:00"
    var frozenClock: String?
    /// The time under it fades in while pointed at and out after.
    var showClock = false
    /// How far the time has faded in, 0...1, a step a frame.
    private var clockAlpha: CGFloat = 0
    static let clockFade: TimeInterval = 0.18
    /// Said under it without pointing, in place of the time.
    var note: BirdNote? { didSet { if note != oldValue { noteText = nil; needsDisplay = true } } }
    private var noteText: (NSAttributedString, NSSize)?
    /// A new take: the time starts hidden, not half faded in from the last one.
    func resetClock() { clockAlpha = 0; showClock = false; note = nil }
    /// The heart's colour: coral while it records.
    var heartColour = PillStyle.coral { didSet { if heartColour != oldValue { needsDisplay = true } } }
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
        // Grown in by tenths: finer than that does not show. Any at all is at least its centre dot.
        heartStage = heartReveal <= 0 ? -1 : min(10, Int((heartReveal * 10).rounded(.down)))
        // The tilt is drawn in half degrees: finer than that does not show.
        self.tilt = (tilt * 2).rounded() / 2
        let heartStep: Int = heart.map { (h: Double) -> Int in
            let share: Double = (h - 1) / BirdView.heartRange
            return Int((share * Double(BirdView.heartSteps)).rounded())
        } ?? -1
        let fade = CGFloat(PillClock.frame / BirdView.clockFade)
        clockAlpha = min(1, max(0, clockAlpha + (showClock ? fade : -fade)))
        let key = [poseID, Int(face), Int(self.tilt * 2), heartStep, heartStage]
        guard key != shownKey || !waves.isEmpty else { return }
        shownKey = key
        needsDisplay = true
    }

    var poseID: Int {
        let key = amp > 0 ? BirdFlight.key(phi) : 0
        let step = amp > 0 ? max(1, Int((min(1, amp) * 8).rounded())) : 0
        return key * 16 + step
    }

    /// White dots over something dark, black over something light (`BirdBackdrop`),
    /// with a light shadow under them.
    var white = true { didSet { if white != oldValue { forget() } } }
    var ink: NSColor { white ? NSColor(white: 0.97, alpha: 1) : NSColor(calibratedRed: 0.114, green: 0.114, blue: 0.122, alpha: 1) }
    /// A light shadow, 40% of the first one, under the bird and the words below it:
    /// enough to lift them off a busy backdrop without a dark halo.
    private var shade: NSColor { NSColor.black.withAlphaComponent(white ? 0.18 : 0.08) }

    override func viewDidChangeEffectiveAppearance() { forget() }
    override func viewDidChangeBackingProperties() { forget() }
    private func forget() { poses = [:]; clockText = nil; noteText = nil; shownKey = []; needsDisplay = true }

    /// Under-the-bird text: the clock's look, with a faint shadow so it reads on a busy backdrop.
    private func underText(_ text: String, color: NSColor, mono: Bool) -> NSAttributedString {
        let shadow = NSShadow()
        shadow.shadowColor = shade
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: text, attributes: [
            // The pill's font (`pillFont`), digits all one width so the time holds still.
            .font: PillStyle.font(size: 9.5, weight: mono ? .semibold : .medium),
            .foregroundColor: color,
            .shadow: shadow,
            .paragraphStyle: style,
        ])
    }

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

    /// `path` (in dot units) filled in ink with its light shadow, as an image the size of the view.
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

    /// The font its words were set in: a new one sets them again.
    private var textFace: PillStyle.Typeface?

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        if textFace != PillStyle.typeface { textFace = PillStyle.typeface; clockText = nil; noteText = nil }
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
        if let grow = heart, heartStage >= 0 {
            // The heart lights the body's dots round it, growing in place; the near
            // wing is drawn after, so it covers the heart when it is in front.
            let beat = min(BirdView.heartSteps, max(0, Int(((grow - 1) / BirdView.heartRange * Double(BirdView.heartSteps)).rounded())))
            let grown = heartStage, step = beat + grown * 16
            let path = p.hearts[step] ?? {
                let g = 1 + CGFloat(BirdView.heartRange) * CGFloat(beat) / CGFloat(BirdView.heartSteps), s = CGFloat(RecordingBird.screen.scale)
                let hx = BirdDots.heart.x, hy = BirdDots.heart.y + p.bob
                // Growing in: the dot at the centre first, then out to the full heart.
                let nearest = p.heartDots.first.map { hypot(p.dots[$0].x - hx, p.dots[$0].y - hy) } ?? 0
                // A beat spreads the heart out over the dots round it, a ring or so: the dots are
                // already near full size, so growing them alone would hardly show.
                let full = BirdDots.heartRadius * (1 + 1.1 * (g - 1))
                let reach = max(nearest + 0.01, full * CGFloat(grown) / 10)
                let path = NSBezierPath()
                for i in p.heartDots {
                    let d = p.dots[i]
                    guard hypot(d.x - hx, d.y - hy) < reach else { break }
                    let r = min(0.7 / s, max(d.r, 0.42 / s) * (1 + 0.5 * (g - 1)))
                    path.appendOval(in: NSRect(x: d.x - r, y: d.y - r, width: r * 2, height: r * 2))
                }
                p.hearts[step] = path
                return path
            }()
            ctx.saveGState()
            toView(ctx)
            heartColour.setFill()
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
    }

    /// The line the bird shows behind it by its tail (`Indicator`'s line
    /// panel): its note, else the time while it is shown. Not drawn under the bird, so
    /// the bird is never boxed in between the waveform and words, and the words hold
    /// still while the bird bobs.
    var line: (text: NSAttributedString, keycap: Bool, colour: NSColor, alpha: CGFloat)? {
        if textFace != PillStyle.typeface { textFace = PillStyle.typeface; clockText = nil; noteText = nil }
        if let note {
            if noteText == nil {
                let text = underText(note.text, color: (note.color ?? ink).withAlphaComponent(0.95), mono: note.mono)
                noteText = (text, text.size())
            }
            guard let (text, _) = noteText else { return nil }
            return (text, note.keycap, note.color ?? ink, 1)
        }
        guard clockAlpha > 0 else { return nil }
        if clockText?.0 != clock {
            let text = underText(clock, color: ink.withAlphaComponent(0.9), mono: true)
            clockText = (clock, text, text.size())
        }
        guard let (_, text, _) = clockText else { return nil }
        return (text, false, ink, clockAlpha)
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
