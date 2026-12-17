import AppKit

/// Floating pill: a status light and a scrolling waveform of the live input
/// level, with a short label beside the light when the state needs one, on
/// dark graphite glass (`PillSurface`, `PillStyle`). It widens only for a
/// label that would not fit. Draggable, on every Space, never takes focus. It
/// redraws only while something moves (`PillClock.tick`): a still pill costs
/// nothing. With Reduce Motion neither the decode nor a pending send sweeps.
///
/// Swiping left on it while recording widens it into the whole take so far,
/// with a cut line that follows the fingers (`Rewind.snap`); what is
/// right of the line is greyed out. The cut is made `graceSeconds` after the
/// fingers (or the mouse button) let go and any coasting ends, or at the
/// stop; swiping back to the end makes none.
final class Indicator {
    /// `recording`: the live waveform. `armed`: one Escape pressed on a long
    /// take. `ending`: near the safety stop, counting down to `endsAt`.
    /// `micIssue`: the input is silent or switching; shows `note` if set.
    /// `transcribing`: the frozen waveform, swept once the decode is not instant.
    /// `nothing`: the recording held no speech, shown briefly before hiding.
    /// `sendArmed`: Return follows the paste; the bars are swept with mint. `copied`: focus moved, so the
    /// text was copied instead of pasted.
    /// `nothing`: sound, but no words in it (too quiet); `silent`: no sound over the room.
    /// `pasted`: the text landed; a beat of green so the pill does not just vanish.
    /// `sent`: the Return went too: the wave is already green from the send, so the border lights instead.
    /// A send's text pastes before its Return: the clock stops there and the border lights plain
    /// (`pastedAhead`), turning green when the Return goes.
    enum Mode { case recording, muted, armed, ending, micIssue, noMic, transcribing, nothing, silent, sendArmed, copied, pasted, sent }

    private let panel: NSPanel
    private let wave = WaveView()
    private let surface: PillSurface
    private var timer: Timer?
    /// What `timer` does, so a reschedule that wants the same keeps it.
    private var running: PillClock.Tick = .idle
    /// Read on the audio thread: whether a level has to wake the timer.
    private var framesRunning = false
    private var shown = false
    /// When the pill entered its current mode.
    private var since = Date()
    /// When the pill was shown for a recording: its timer counts from here
    /// through a cancel arm and back.
    private var takeStart = Date()
    /// When the decode began: kept while a held send comes and goes, so the
    /// clock does not start over.
    private var decodeStart = Date()
    /// From the stop to the text landing, held on Pasted and Sent; nil when
    /// the pill did not see the decode.
    private var decodedIn: TimeInterval?
    /// When a send's text pasted, ahead of its Return; nil until then.
    private var pastedAt: Date?

    /// A pending send's text has pasted: its time stops here, and the border
    /// lights plain until the Return turns it green.
    func pastedAhead(at: Date) {
        guard mode == .sendArmed, pastedAt == nil else { return }
        pastedAt = at
        wave.pastedAt = at
        changed(realign: true)
    }

    /// Seconds `mode`'s animation has run, for `PillClock.tick`.
    private func clockElapsed(_ now: Date = Date()) -> TimeInterval {
        Indicator.animationAge(mode, now: now, since: since, takeStart: takeStart, decodeStart: decodeStart)
    }

    /// The take's time for a recording, the decode's while it runs, and
    /// otherwise time in the mode. Pasted and Sent count from when the text
    /// landed, so their green has frames to fill or light in: their label's
    /// frozen decode time is the label's alone.
    static func animationAge(_ mode: Mode, now: Date, since: Date, takeStart: Date, decodeStart: Date) -> TimeInterval {
        switch mode {
        case .recording, .muted: return now.timeIntervalSince(takeStart)
        case .transcribing, .sendArmed: return now.timeIntervalSince(decodeStart)
        default: return now.timeIntervalSince(since)
        }
    }
    /// The accessibility label last set.
    private var spoken = ""
    private var placing = false
    private static let size = PillStyle.size
    private static let editWidth: CGFloat = 460
    /// Mid-rewind the pill grows a caption row under the waveform.
    private static let editHeight: CGFloat = PillStyle.size.height + WaveView.captionHeight
    private static let originKey = "indicatorOrigin"
    /// The cut is made this long after the fingers let go.
    static let graceSeconds = 0.9
    /// How wide the pill is mid-rewind, from its resting width.
    static func editingWidth(resting: CGFloat) -> CGFloat { max(editWidth, resting) }
    /// The track a swipe moves the cut line along: the widened pill's, however wide it is now.
    static func scrubTrack(resting: CGFloat) -> CGFloat { WaveView.editTrack(editingWidth(resting: resting)) }

    /// The take so far, for a rewind. nil: no rewinding.
    var recorded: (() -> [Float])?
    /// What was said up to a sample, word by word, for the rewind's caption.
    /// `trustFrom`: where its words stand for all that was said (`Dictation.preview`).
    var transcript: ((_ end: Int, _ completion: @escaping (_ words: [Rewind.Word], _ trustFrom: Int?) -> Void) -> Void)?
    /// Counts rewinds, so a caption that arrives late lands on its own.
    private var rewindCount = 0
    /// A rewind was made: drop samples `cut..<end` of the take. `kept`: the
    /// words left dark, nil if the caption was not in yet.
    var onRewind: ((_ cut: Int, _ end: Int, _ kept: [Rewind.Word]?) -> Void)?
    private var graceTimer: Timer?
    /// The pill's frame before it widened for a rewind.
    private var collapsedFrame: NSRect?

    /// Style, corners, glass and colours.
    var look: PillLook {
        get { surface.look }
        set {
            surface.look = newValue
            hints.corners = newValue.corners
        }
    }

    /// Keys and what they do, shown by the pill while recording. Empty: none.
    var keyHints: [KeyHints.Hint] = [] {
        didSet { if keyHints != oldValue { hints.hints = keyHints; updateHints() } }
    }
    private let hints = KeyHints()

    /// Anchor used when the pill has not been dragged.
    var position: Config.IndicatorPosition = .bottom {
        didSet {
            // The first value set is the configured one, not a change: spots dragged
            // to before a restart are kept.
            if position != oldValue && positionSet { Indicator.savedOrigin = nil; RecordingBird.forgetHome() }
            positionSet = true
        }
    }
    private var positionSet = false

    /// The bird stands in for the pill while recording (`pillBird`): the pill shows
    /// above it only while the pointer is on it, a rewind is open, or it has
    /// something to say (a cancel armed, the limit near, no input, nothing heard).
    var birdEnabled = false
    /// The bird picks black or white from what is under it (`birdMatchesBackground`).
    var birdMatchesBackground = false
    /// The take's time shows under the bird all the time, not only on hover (`birdClock`).
    var birdClockAlways = false { didSet { bird?.clockAlways = birdClockAlways } }
    /// The mode as shown changed (nil: hidden), for the menu bar icon.
    var onMode: ((Mode?) -> Void)?
    /// The pill came up (true) or started to go (false): the tutorial shows its
    /// still pill in the gap.
    var onShown: ((Bool) -> Void)?
    /// The bird was tapped: stop the recording.
    var onBirdTap: (() -> Void)?
    /// Where the bird is on screen (nil: not shown), for clicks on it not to count as a shortcut.
    var onBirdFrame: (([NSRect]) -> Void)?
    private var bird: RecordingBird?
    /// The bird is this take's indicator: set at the show, so a setting changed
    /// mid-take only takes effect at the next one.
    private var birdOn = false
    /// Whether the pill shows above the bird.
    private var revealed = false
    /// Counts shows, so a fade begun for one take does not hide the next one's pill.
    private var showCount = 0
    /// Over the bird, pointed at while recording: just a short waveform, no glass, light or label.
    private var bare = false
    /// The bird's width at rest, wingtip to beak tip, plus the waveform's insets.
    static var bareWidth: CGFloat { RecordingBird.span * RecordingBird.unit + 2 * PillStyle.rightInset }
    /// The pill is hidden under the bird: its own clock stops and the bird's moves its waveform.
    private var underBird: Bool { birdOn && !revealed }
    /// The pill's own clock is off: hidden under the bird, or only its bare waveform
    /// above it, which the bird's frames move.
    private var onBirdsClock: Bool { birdOn && (!revealed || bare) }
    var margin: CGFloat = 14
    /// The pill's centre on screen, fixed: the tutorial pins it in its window.
    /// Set before the show; the bird stays away while it is set.
    var pinned: NSPoint?

    init() {
        let p = NSPanel(
            contentRect: NSRect(origin: .zero, size: NSSize(width: PillWidth.saved, height: Indicator.size.height)),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = false
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false
        p.isFloatingPanel = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.alphaValue = 0
        // Dark glass on any desktop, in light mode too.
        p.appearance = NSAppearance(named: .darkAqua)

        surface = PillSurface(frame: NSRect(origin: .zero, size: NSSize(width: PillWidth.saved, height: Indicator.size.height)), wave: wave)
        surface.wantsLayer = true
        container.surface = surface
        p.contentView = container
        container.frame = NSRect(origin: .zero, size: p.frame.size)
        panel = p
        container.onResize = { [weak self] phase, x in self?.dragEnd(phase, x) }
        p.addChildWindow(hints.panel, ordered: .above)
        wave.onScroll = { [weak self] dx in self?.scrolled(dx) }
        wave.onHold = { [weak self] held in self?.held(held) }
        // Over the bird, the pill's frame is part of where clicks are on Hum: kept up to date.
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            NotificationCenter.default.addObserver(forName: name, object: p, queue: .main) { [weak self] _ in
                guard let self, self.birdOn, self.revealed else { return }
                self.publishBirdFrame()
            }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: p, queue: .main) { [weak self] _ in
            // Above the bird the pill goes where the bird goes; its own spot is the pill's.
            guard let self, !self.placing, !self.birdOn, self.panel.alphaValue > 0 else { return }
            // Saved as where a resting-width pill would sit, so a widened one comes back centred.
            let f = self.panel.frame
            Indicator.savedOrigin = NSPoint(x: f.midX - self.restingWidth / 2, y: f.minY)
            self.updateHints()
        }
    }

    /// Origin left by the last drag, if any.
    /// The bird flies over its waveform (`birdSide`); off, the waveform is over the bird.
    static var birdAbove = true

    private static var savedOrigin: NSPoint? {
        get {
            guard let a = UserDefaults.standard.array(forKey: originKey) as? [Double], a.count == 2 else { return nil }
            return NSPoint(x: a[0], y: a[1])
        }
        set {
            if let p = newValue { UserDefaults.standard.set([p.x, p.y], forKey: originKey) }
            else { UserDefaults.standard.removeObject(forKey: originKey) }
        }
    }

    /// Setting the mode it already has changes nothing, so a decode keeps its clock.
    var mode: Mode = .recording {
        didSet { if mode != oldValue { enter(from: oldValue) } }
    }

    /// When the safety stop comes, counted down in `.ending`. nil: no countdown.
    var endsAt: Date? {
        didSet { wave.endsAt = endsAt; changed(realign: true) }
    }

    /// Shown in `.micIssue` in place of `PillClock.noInput`, and in `.noMic` in place of `PillClock.noMic`.
    var note: String? {
        didSet { wave.note = note; changed(realign: false) }
    }

    func show(_ mode: Mode) {
        endRewind(apply: false)
        birdOn = birdEnabled && pinned == nil
        showCount += 1
        if !birdOn, let bird { bird.hide(.landed); birdLine.hide() }
        revealed = false
        panel.ignoresMouseEvents = false
        // Whatever the last take left, this one starts as the whole pill.
        setBare(false)
        wave.reset()
        surface.highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        shown = true
        takeStart = Date()
        wave.takeStart = takeStart
        // A new mode enters itself; the same one starts its clock over here.
        if self.mode == mode { enter() } else { self.mode = mode }
        place()
        if birdOn {
            // The bird pops up where the pill would sit; the pill waits, hidden.
            revealed = false
            panel.alphaValue = 0
            panel.orderOut(nil)
            let b = bird ?? makeBird()
            bird = b
            b.takeStart = takeStart
            b.matchesBackground = birdMatchesBackground
            b.clockAlways = birdClockAlways
            // On the screen you are typing on, where the pill would rest there.
            let mouse = NSEvent.mouseLocation
            let screen = RecordingBird.focusedScreen() ?? NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
            b.show(anchor: screen.map { restingFrame(on: $0) } ?? panel.frame, on: screen)
            publishBirdFrame()
            birdFollowsMode()
            reschedule()
            updateReveal()
            return
        }
        panel.orderFrontRegardless()
        updateHints()
        onShown?(true)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 1
        }
    }

    /// Feed a linear RMS level (0...1) from the audio thread or main.
    func push(level: Float) {
        wave.target = level
        if birdOn { bird?.level = WaveView.normalize(level) }
        // A still pill has no timer; the first audible level starts it. Under the
        // bird it has none: the bird's frames move its waveform.
        guard !framesRunning, !onBirdsClock, WaveView.normalize(level) > 0 else { return }
        DispatchQueue.main.async { [weak self] in self?.reschedule() }
    }

    /// How long the green after a paste or send stays before the pill fades.
    static let pastedHold: TimeInterval = PillClock.fillIn + 0.5

    /// Whether going idle with no new outcome hides the pill now: not while
    /// the last one's green is still holding (`holding`).
    static func hidesAtIdle(outcome: Mode?, holding: Bool) -> Bool { outcome == nil && !holding }

    func hide() {
        endRewind(apply: false)
        shown = false
        onMode?(nil)
        onShown?(false)
        // Whatever this take showed, a bird still up goes.
        // Held green as the pill is (`pastedHold`), then gone; a send nods as it goes.
        bird?.hide(mode == .sent ? .nod : mode == .pasted ? .landed : .fade)
        birdLine.hide()
        revealed = false
        updateHints()
        stopTimer()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self, panel, count = showCount] in
            guard self?.showCount == count, panel.alphaValue == 0 else { return }
            panel.orderOut(nil)
        })
    }

    /// The take was cancelled: over the bird, its waveform sinks flat as the bird drops
    /// away and its heart shrinks out. The pill just goes, at the hide that follows.
    func cancelled() {
        guard shown, birdOn else { return }
        leaveBird(wave.reduceMotion ? .fade : .drop)
    }

    /// The bird goes, and the waveform over it fades out with it.
    private func leaveBird(_ style: RecordingBird.Leave) {
        guard birdOn, let bird, bird.isShown else { return }
        if style == .drop { wave.sinkFrom = Date() }
        bird.hide(style)
        birdLine.hide()
        // Going, it takes no clicks: its click exemption went with the bird.
        panel.ignoresMouseEvents = true
        let count = showCount
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = style.seconds
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self, panel] in
            guard self?.showCount == count, panel.alphaValue == 0 else { return }
            panel.orderOut(nil)
        })
    }

    // MARK: Redraw

    /// The mode changed, or the pill was shown: its clock starts over.
    private func enter(from old: Mode? = nil) {
        since = Date()
        // The decode starts at the stop, whether the pill shows it as
        // transcribing or, with a send coming, as send armed.
        let decoding: Set<Mode?> = [.transcribing, .sendArmed]
        if decoding.contains(mode) && !decoding.contains(old) {
            decodeStart = since
            wave.decodeStart = since
        }
        // A paste ahead of a send belongs to that send alone.
        if ![.sendArmed, .pasted, .sent].contains(mode) || (mode == .sendArmed && !decoding.contains(old)) {
            pastedAt = nil
            wave.pastedAt = nil
        }
        if mode == .pasted || mode == .sent {
            // Up to when the text landed: a send's paste, not its Return.
            let decoding: Set<Mode?> = [.transcribing, .sendArmed, .pasted]
            decodedIn = decoding.contains(old) ? (pastedAt ?? since).timeIntervalSince(decodeStart) : nil
            wave.decodedIn = decodedIn
        }
        wave.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        wave.mode = mode
        wave.since = since
        if mode == .transcribing || mode == .sendArmed { wave.startSweep() }
        changed(realign: true)
        onMode?(mode)
        // Only a bird already up: a new take's bird is set up by `show`.
        if birdOn && shown && bird?.isShown == true { birdFollowsMode(); updateReveal() }
        updateHints()
    }

    /// Something drawn changed outside a tick.
    private func changed(realign: Bool) {
        wave.needsDisplay = true
        fit()
        speak()
        reschedule(realign: realign)
    }

    /// One timer fire: move what moves, then check the timer is still wanted.
    private func step() {
        // A still waveform under a countdown or a still decode: only the label changes.
        let counting = mode == .ending || mode == .transcribing || mode == .recording
        if !wave.tick(), counting { wave.needsDisplay = true }
        // Only a count changes its label's width on its own.
        if counting { fit() }
        speak()
        reschedule()
    }

    /// Widens the pill about its middle for a label that needs it, and back.
    private func fit() {
        // Not under a rewind or mid-resize: those own the frame. Nor hidden under the bird.
        guard shown, !rewinding, !placing, !underBird else { return }
        let width = bare ? Indicator.bareWidth : PillStyle.width(label: wave.labelWidth(at: Date()), resting: restingWidth)
        let old = panel.frame
        guard abs(width - old.width) > 0.5 else { return }
        placing = true
        defer { placing = false }
        panel.setFrame(NSRect(x: old.midX - width / 2, y: old.minY, width: width, height: old.height), display: true)
        panel.invalidateShadow()
        updateHints()
    }

    /// Keeps the timer to what `PillClock.tick` wants now. `realign` restarts
    /// a countdown so it turns over on the second.
    private func reschedule(realign: Bool = false) {
        guard shown, !onBirdsClock else { return stopTimer() }
        let want = PillClock.tick(mode, elapsed: clockElapsed(), moving: wave.moving,
                                  remaining: endsAt?.timeIntervalSinceNow, reduceMotion: wave.reduceMotion)
        let live = timer?.isValid == true
        switch (want, running) {
        case (.idle, _):
            return stopTimer()
        case (.frames, .frames) where live:
            break
        case (.countdown, .countdown) where live && !realign:
            break
        case (.frames, _):
            start(every: PillClock.frame, first: PillClock.frame)
        case (.countdown(let first), _):
            start(every: 1, first: first)
        }
        running = want
        framesRunning = want == .frames
    }

    private func start(every interval: TimeInterval, first: TimeInterval) {
        timer?.invalidate()
        let t = Timer(fire: Date().addingTimeInterval(first), interval: interval, repeats: true) { [weak self] _ in self?.step() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        running = .idle
        framesRunning = false
    }

    /// VoiceOver reads the pill's state.
    private func speak() {
        let text = PillClock.spoken(mode, elapsed: Date().timeIntervalSince(since),
                                    remaining: endsAt?.timeIntervalSinceNow, note: note)
        guard text != spoken else { return }
        spoken = text
        panel.setAccessibilityLabel(text)
    }

    // MARK: Rewind

    private var rewinding: Bool { wave.edit != nil }
    /// The modes of a take still recording: where a rewind may open, and after
    /// which recording takes over again when it closes.
    static let takeModes: Set<Mode> = [.recording, .muted, .armed, .ending, .micIssue]

    /// `dx`: points the fingers moved, left negative.
    private func scrolled(_ dx: CGFloat) {
        if !rewinding {
            guard dx < 0, Indicator.takeModes.contains(mode), let recorded else { return }
            let pcm = recorded()
            let rate = Int(Recorder.targetRate)
            guard pcm.count >= rate else { return }
            // Opening, the trackpad knocks.
            Rewind.Feel.open.play()
            let from = collapsedFrame ?? panel.frame
            wave.edit = WaveView.Edit(pcm, stops: Rewind.stops(pcm, rate: rate), bars: WaveView.editBars(Indicator.editingWidth(resting: restingWidth)))
            resize(to: NSSize(width: Indicator.editingWidth(resting: restingWidth), height: Indicator.editHeight))
            // Over the bird the window widens at once (nothing shows it) and the live
            // waveform zooms out into the take inside it, from where it sat.
            if bare {
                let to = panel.frame
                wave.morphLive = NSRect(x: from.minX - to.minX, y: from.minY - to.minY, width: from.width, height: from.height)
            }
            container.grips = false
            updateHints()
            rewindCount += 1
            updateReveal()
            let count = rewindCount
            transcript?(pcm.count) { [weak self] words, trustFrom in
                guard let self, self.rewindCount == count, self.wave.edit != nil else { return }
                self.wave.edit?.trustFrom = trustFrom
                self.wave.edit?.words = words
                self.wave.needsDisplay = true
            }
        }
        // Against the rewind's own track, not the pill's width as it is now: the first
        // swipe arrives before it has widened (from the bird's short waveform, much
        // narrower), and would throw the line far back.
        // Passing a sentence end, the trackpad ticks lightly; the line goes on.
        if wave.edit?.scrub(dx, width: Indicator.scrubTrack(resting: restingWidth)) == true {
            Rewind.Feel.sentence.play()
        }
        wave.needsDisplay = true
    }

    /// Fingers or the button down (true) hold the rewind open; let go, the
    /// cut is made `graceSeconds` later unless they come back, and recording
    /// takes over again.
    private func held(_ held: Bool) {
        graceTimer?.invalidate()
        guard rewinding, !held else { return }
        graceTimer = Timer.scheduledTimer(withTimeInterval: Indicator.graceSeconds, repeats: false) { [weak self] _ in
            self?.endRewind(apply: true, resuming: true)
        }
    }

    /// Closes a rewind in progress; with `apply`, makes its cut. `resuming`:
    /// the take goes on (the fingers let go), so when the live waveform is back
    /// the trackpad knocks as it did on opening: talk again now. A take that
    /// stops, cancels or hides with the rewind open does not knock.
    func endRewind(apply: Bool, resuming: Bool = false) {
        graceTimer?.invalidate()
        guard let edit = wave.edit else { return }
        // Which take and which rewind this close belongs to: the knock below may
        // come after the bird's zoom back, by when the take may have ended.
        let take = (show: showCount, rewind: rewindCount)
        let knock = { [weak self] in
            guard let self else { return }
            if Rewind.knocksOnResume(resuming: resuming, shown: self.shown, recording: Indicator.takeModes.contains(self.mode) && self.mode != .micIssue,
                                     sameTake: take == (self.showCount, self.rewindCount), rewinding: self.rewinding) {
                Rewind.Feel.resume.play()
            }
        }
        let tail = apply && edit.cut < edit.end ? edit.cut : edit.end
        wave.close(tail: tail)
        wave.needsDisplay = true
        container.grips = !bare
        if wave.morphLive != nil && !wave.reduceMotion {
            // Over the bird it zooms back into the live waveform first, then the window narrows.
            DispatchQueue.main.asyncAfter(deadline: .now() + WaveView.morphClose) { [weak self] in
                guard let self, !self.rewinding else { return }
                self.wave.finishClose()
                if let frame = self.collapsedFrame { self.resize(to: frame.size) } else { self.updateHints() }
                knock()
            }
        } else {
            wave.finishClose()
            // Placed again once the pill has shrunk back: see `resize`.
            if let frame = collapsedFrame { resize(to: frame.size) } else { updateHints() }
            knock()
        }
        if apply, edit.cut < edit.end { onRewind?(edit.cut, edit.end, edit.keptText) }
        updateReveal()
    }

    /// Grows or shrinks the pill about its middle and its bottom edge, kept on its screen.
    private func resize(to size: NSSize) {
        let old = panel.frame
        if collapsedFrame == nil { collapsedFrame = old }
        // Under the bird it grows down, away from it.
        let underBird = birdOn && bird.map { old.midY < $0.panel.frame.midY } == true
        var frame = NSRect(x: old.midX - size.width / 2, y: underBird ? old.maxY - size.height : old.minY,
                           width: size.width, height: size.height)
        if size == collapsedFrame?.size, let c = collapsedFrame {
            frame = c
            collapsedFrame = nil
        } else if let screen = panel.screen?.visibleFrame {
            frame.origin.x = min(max(frame.minX, screen.minX), screen.maxX - size.width)
            frame.origin.y = min(max(frame.minY, screen.minY), screen.maxY - size.height)
        }
        placing = true
        let opening = rewinding
        NSAnimationContext.runAnimationGroup({ ctx in
            // Opening, it eases out to its width with the take unrolling in it; closing, it
            // eases in and out as the rewind fades.
            // Over the bird there is no glass to grow: the window changes size at once and
            // the waveform inside zooms (`WaveView.morphLive`).
            ctx.duration = wave.reduceMotion || bare ? 0 : opening ? WaveView.openSeconds : WaveView.closeSeconds + 0.04
            ctx.timingFunction = opening ? CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
                : CAMediaTimingFunction(controlPoints: 0.45, 0, 0.25, 1)
            if ctx.duration == 0 { panel.setFrame(frame, display: true) } else { panel.animator().setFrame(frame, display: true) }
        }, completionHandler: { [weak self] in
            guard let self else { return }
            self.placing = false
            self.panel.invalidateShadow()
            // Above the bird: placed again for its new size, where the bird is now.
            if let bird = self.bird, self.birdOn { self.follow(bird.panel.frame) }
            // Back from a rewind: a label that changed meanwhile gets its width.
            if !self.rewinding { self.fit() }
            self.updateHints()
        })
    }

    /// The resting pill's width on screen, at its size.
    private var restingWidth: CGFloat = PillWidth.saved

    /// Holds the pill and scales it: everything inside is laid out at 1x.
    private let container = PillContainer()
    private var dragStart: (width: CGFloat, x: CGFloat, center: CGFloat)?

    /// A side of the pill dragged: it widens or narrows about its middle.
    private func dragEnd(_ phase: PillContainer.Phase, _ x: CGFloat) {
        let f = panel.frame
        switch phase {
        case .reset:
            setRestingWidth(PillStyle.size.width, center: f.midX)
            PillWidth.saved = restingWidth
            if !birdOn { Indicator.savedOrigin = NSPoint(x: f.midX - restingWidth / 2, y: f.minY) }
        case .began:
            dragStart = (restingWidth, x, f.midX)
        case .moved:
            guard let start = dragStart else { return }
            setRestingWidth(PillWidth.width(from: start.width, grabbedAt: start.x, now: x, center: start.center), center: start.center)
        case .ended:
            guard dragStart != nil else { return }
            dragStart = nil
            PillWidth.saved = restingWidth
            if !birdOn { Indicator.savedOrigin = NSPoint(x: f.midX - restingWidth / 2, y: f.minY) }
        }
    }

    private func setRestingWidth(_ width: CGFloat, center: CGFloat) {
        guard width != restingWidth else { return }
        restingWidth = width
        let w = PillStyle.width(label: wave.labelWidth(at: Date()), resting: width)
        let f = panel.frame
        placing = true
        panel.setFrame(NSRect(x: (center - w / 2).rounded(), y: f.minY, width: w, height: f.height), display: true)
        placing = false
        panel.invalidateShadow()
        updateHints()
    }

    /// The dragged spot if it is still on some screen, else the configured
    /// anchor on the screen under the pointer.
    /// The hints show while a take records, not mid-rewind; under the pill,
    /// or over it when the pill sits too low for them.
    private func updateHints() {
        let wanted = shown && !rewinding && collapsedFrame == nil && !keyHints.isEmpty && Indicator.takeModes.contains(mode)
            && (!birdOn || revealed) && !bare
        if wanted {
            let pill = panel.frame
            let size = hints.size
            let visible = (panel.screen ?? NSScreen.main)?.visibleFrame ?? pill
            let below = pill.minY - KeyHints.gap - size.height, above = pill.maxY + KeyHints.gap
            var y = below >= visible.minY ? below : above
            // Over the bird, the hints go on the far side of the pill, off the bird.
            if birdOn, let bird = bird?.panel.frame {
                let pillAbove = pill.midY > bird.midY
                y = pillAbove ? (above + size.height <= visible.maxY ? above : below) : (below >= visible.minY ? below : above)
            }
            hints.panel.setFrame(NSRect(x: (pill.midX - size.width / 2).rounded(), y: y, width: size.width, height: size.height),
                                 display: true)
            hints.watching = true
            if hints.panel.alphaValue < 1 {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.15
                    hints.panel.animator().alphaValue = 1
                }
            }
        } else {
            hints.watching = false
            guard hints.panel.alphaValue > 0 else { return }
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.15
                hints.panel.animator().alphaValue = 0
            }
        }
    }

    // MARK: Bird

    private func makeBird() -> RecordingBird {
        let b = RecordingBird()
        b.onTap = { [weak self] in self?.onBirdTap?() }
        // Scrolling on the bird is scrolling the waveform: a rewind, as on the pill.
        b.onScroll = { [weak self] event in self?.wave.scrollWheel(with: event) }
        b.onHover = { [weak self] _ in self?.updateReveal() }
        b.onMove = { [weak self] frame in
            if let frame { self?.follow(frame) }
            // Dragged, the bird moves on every mouse event: its time goes with it, not on
            // the next of its 12 fps frames.
            self?.updateBirdLine()
            self?.publishBirdFrame()
        }
        // Hidden, the pill's waveform still keeps up, on the bird's frames.
        // Hidden or bare, the pill's waveform keeps up on the bird's frames: one clock, not two.
        b.onFrame = { [weak self] in
            guard let self else { return }
            self.updateBirdLine()
            // A cancel's sink is drawn on the bird's last frames.
            if self.wave.sinkFrom != nil { self.wave.needsDisplay = true; return }
            guard self.onBirdsClock, self.shown else { return }
            _ = self.wave.tick()
            // The pill's own clock is off: its spoken countdown and time keep up here
            // (`speak` only sets the label when the words change).
            if self.mode == .ending || self.mode == .recording { self.speak() }
        }
        b.onColour = { [weak self, weak b] ink in
            guard let self else { return }
            self.wave.bareInk = ink
            self.wave.bareWhite = b?.white ?? true
            if self.bare { self.wave.needsDisplay = true }
        }
        b.look = { [weak self] white in
            guard let self else { return (nil, PillStyle.coral) }
            // Whole seconds, so the countdown's words are made once a second.
            return Indicator.birdSays(self.mode, white: white, note: self.note,
                                      remaining: self.endsAt.map { $0.timeIntervalSinceNow.rounded(.up) })
        }
        b.alsoHovered = { [weak self] in self.flatMap { $0.revealed ? $0.panel.frame : nil } }
        return b
    }

    /// The bird's state for the pill's mode. A landing's mint fills in before it goes (`enter`).
    private func birdFollowsMode() {
        guard let bird else { return }
        switch mode {
        case .recording, .muted, .armed, .ending, .micIssue: bird.state = .recording
        case .transcribing, .sendArmed: bird.state = .transcribing
        case .pasted, .sent, .nothing, .silent, .copied, .noMic: bird.state = .done
        }
        // The text is in: the shroud leaves from its rim as the bird holds.
        bird.landing = mode == .pasted || mode == .sent
    }

    /// What the bird says in `mode`: the line under it, shown without pointing, and its
    /// heart's colour. Amber with a cancel armed and violet near the limit, heart,
    /// waveform and line alike; a word for no input, nothing heard or copied, in the
    /// bird's own colour. Recording and a decode say nothing: the time is for pointing at.
    static func birdSays(_ mode: Mode, white: Bool, note: String?, remaining: TimeInterval?) -> (note: BirdNote?, heart: NSColor) {
        switch mode {
        case .armed:
            let amber = PillStyle.BirdTint.amber.color(white: white)
            return (BirdNote(text: PillClock.escape, color: amber, keycap: true), amber)
        case .ending:
            let violet = PillStyle.BirdTint.violet.color(white: white)
            return (remaining.map { BirdNote(text: PillClock.countdown(max(0, $0)), color: violet, mono: true) }, violet)
        case .micIssue: return (BirdNote(text: note ?? PillClock.noInput), PillStyle.coral)
        // Muted: the heart goes grey, and the still waveform says the rest.
        case .muted: return (nil, PillStyle.BirdTint.grey.color(white: white))
        case .noMic: return (BirdNote(text: note ?? PillClock.noMic), PillStyle.coral)
        case .nothing: return (BirdNote(text: PillClock.tooQuiet), PillStyle.coral)
        case .silent: return (BirdNote(text: PillClock.noSpeech), PillStyle.coral)
        case .copied: return (BirdNote(text: PillClock.copied), PillStyle.coral)
        case .recording, .transcribing, .sendArmed, .pasted, .sent: return (nil, PillStyle.coral)
        }
    }

    /// Shows or hides the pill above the bird. Shown, it runs its own clock again.
    private func updateReveal() {
        guard birdOn, let bird else { return }
        // Its bare waveform shows above the bird all the take, whatever the state.
        let want = shown && bird.isShown
        guard want != revealed else { return updateBare() }
        revealed = want
        defer { publishBirdFrame() }
        if want {
            // Bare or whole before it shows, so its glass never flashes up.
            updateBare()
            fit()
            follow(bird.panel.frame)
            wave.needsDisplay = true
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.12
                panel.animator().alphaValue = 1
            }
        } else {
            let count = showCount
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.15
                panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                guard let self, !self.revealed, self.showCount == count else { return }
                self.panel.orderOut(nil)
            })
        }
        reschedule(realign: true)
        updateBare()
        updateHints()
    }

    /// Bare while it is only pointed at; the full pill for a rewind or a message.
    private func updateBare() {
        // Going away it keeps the look it had, so its glass never shows as it fades.
        guard revealed else { return }
        // Over the bird it is always bare, a rewind too: no glass.
        let want = birdOn
        guard want != bare else { return }
        setBare(want)
        fit()
        if let bird { follow(bird.panel.frame) }
        reschedule(realign: true)
        updateHints()
    }

    /// Bare: just the waveform, which can't be resized or dragged; else the whole pill.
    private func setBare(_ on: Bool) {
        bare = on
        surface.bare = on
        wave.bare = on
        if let bird { wave.bareInk = bird.ink; wave.bareWhite = bird.white }
        if !rewinding { container.grips = !on }
        panel.isMovableByWindowBackground = !on
        wave.needsDisplay = true
    }

    /// Where clicks are on Hum's bird and the pill shown with it (nil: neither shows),
    /// so a click there is not taken for part of a shortcut.
    private func publishBirdFrame() {
        guard birdOn, let bird, bird.isShown else { onBirdFrame?([]); return }
        // Each window apart: a box round both would take in whatever is between them.
        onBirdFrame?(revealed ? [bird.panel.frame, panel.frame] : [bird.panel.frame])
    }

    /// Keeps the pill just above the bird (below it at the top of the screen).
    /// The bird's time or note, behind it by its tail: never between it and its
    /// waveform, and still while the bird bobs. Gone mid-rewind (its words show)
    /// and as the bird goes.
    private lazy var birdLine = BirdLinePanel()

    private func updateBirdLine() {
        bird?.rewindFrame = rewinding ? panel.frame : nil
        guard birdOn, revealed, bare, !rewinding, let bird, bird.isShown, let line = bird.line else {
            birdLine.hide()
            bird?.lineShown = nil
            return
        }
        let r = bird.restingFrame
        // Where the bird's centre rests (`RecordingBird.windowOrigin` worked back).
        let home = CGPoint(x: r.midX, y: r.minY + BirdView.size.height - BirdView.margin - RecordingBird.box.height / 2)
        let visible = (bird.panel.screen ?? NSScreen.main)?.visibleFrame ?? r
        birdLine.show(line, place: { Indicator.birdLineOrigin(size: $0, home: home, face: bird.facing, visible: visible) },
                      alpha: line.alpha * bird.panel.alphaValue)
        bird.lineShown = (birdLine.panel.frame, line.alpha)
    }

    /// Where the bird's time or note goes: behind it, under its wing and level with its
    /// tail, ending a little short of the tail, so bird, words and waveform read as one.
    /// Mirrored when it faces left. `home`: where the bird's centre rests.
    static func birdLineOrigin(size: NSSize, home: CGPoint, face: CGFloat, visible: NSRect) -> NSPoint {
        let back = BirdLinePanel.behindTail * RecordingBird.unit, low = BirdLinePanel.tailHeight * RecordingBird.unit
        let x = face >= 0 ? home.x - back - size.width : home.x + back
        return NSPoint(x: min(max(x, visible.minX), visible.maxX - size.width), y: home.y - low - size.height / 2)
    }

    private func follow(_ birdFrame: NSRect) {
        guard birdOn, revealed, !placing else { return }
        let f = panel.frame
        let visible = (bird?.panel.screen ?? NSScreen.main)?.visibleFrame ?? birdFrame
        // Right above the bird: bare, its bars' foot sits `BirdView.gap` above the bird's
        // box, as the clock sits below it. Above or below is decided by where the bird
        // rests, with room for its bob, so it does not flip as the bird bobs.
        // Mid-rewind the words are the bottom row: their letters sit the gap above the bird.
        let row = Indicator.editHeight - Indicator.size.height
        let foot = rewinding ? ((row - WaveView.captionFont.capHeight) / 2).rounded() : (Indicator.size.height - WaveView.bareBarHeight) / 2
        let lift = bare ? BirdView.gap - foot : 2
        // Under the bird the waveform is the top row, rewinding or not.
        let underFoot = (Indicator.size.height - WaveView.bareBarHeight) / 2
        let liftUnder = bare || rewinding ? BirdView.gap - underFoot : 2
        // Where the bird rests, not where it bobs or leans: the waveform holds still
        // by it, and only the bird moves.
        let resting = bird?.restingFrame ?? birdFrame
        let origin = Indicator.overBird(resting: resting, visible: visible, size: f.size, lift: lift, liftUnder: liftUnder,
                                        spanOffset: bird?.spanOffset ?? 0)
        guard origin != f.origin else { return }
        placing = true
        panel.setFrameOrigin(origin)
        placing = false
        publishBirdFrame()
        if !keyHints.isEmpty { updateHints() }
    }

    /// Where a window `size` goes by a bird resting at `resting`: `lift` from its box,
    /// under the bird when it flies above its waveform, else over it; flipped where the
    /// screen has no room. Centred on the waveform's span.
    static func overBird(resting: NSRect, visible: NSRect, size: NSSize, lift: CGFloat, liftUnder: CGFloat? = nil,
                         spanOffset: CGFloat, birdAbove: Bool = Indicator.birdAbove) -> NSPoint {
        // The bird's box is at the top of its window: a margin over it, and the margin
        // and the old clock's row under it.
        let over = resting.maxY - BirdView.margin + lift
        let under = resting.minY + BirdView.margin + BirdView.clockHeight - (liftUnder ?? lift) - size.height
        let roomOver = over + size.height + 4 <= visible.maxY, roomUnder = under - 4 >= visible.minY
        let y = (birdAbove ? (roomUnder || !roomOver) : !roomOver) ? under : over
        // Over the bird from wingtip to beak tip.
        let centre = resting.midX + spanOffset
        let x = min(max(centre - size.width / 2, visible.minX), visible.maxX - size.width)
        return NSPoint(x: x.rounded(), y: y.rounded())
    }

    /// Where the bare waveform's bars are drawn over a bird resting at `resting`, as
    /// `follow` places them: what Match the background looks at with the bird.
    static func bareBars(birdResting resting: NSRect, visible: NSRect, spanOffset: CGFloat) -> NSRect {
        let size = NSSize(width: bareWidth, height: Indicator.size.height)
        let foot = (size.height - WaveView.bareBarHeight) / 2
        let o = overBird(resting: resting, visible: visible, size: size, lift: BirdView.gap - foot, spanOffset: spanOffset)
        return NSRect(x: o.x + PillStyle.rightInset, y: o.y + foot, width: size.width - 2 * PillStyle.rightInset, height: WaveView.bareBarHeight)
    }

    private func place() {
        placing = true
        defer { placing = false }
        // A label may have widened it; it stays centred on the resting spot.
        let extra = (panel.frame.width - restingWidth) / 2
        if let pinned {
            panel.setFrameOrigin(NSPoint(x: (pinned.x - panel.frame.width / 2).rounded(), y: (pinned.y - panel.frame.height / 2).rounded()))
            return
        }
        if let saved = Indicator.savedOrigin,
           NSScreen.screens.contains(where: { $0.visibleFrame.insetBy(dx: -Indicator.size.width / 2, dy: 0).contains(saved) }) {
            panel.setFrameOrigin(NSPoint(x: saved.x - extra, y: saved.y))
            return
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let screen else { return }
        let r = restingFrame(on: screen)
        panel.setFrameOrigin(NSPoint(x: r.minX - extra, y: r.minY))
    }

    /// Where a resting pill sits on `screen` by `position` and `margin`.
    private func restingFrame(on screen: NSScreen) -> NSRect {
        let f = screen.visibleFrame
        let w = restingWidth, h = Indicator.size.height, m = margin
        let x: CGFloat, y: CGFloat
        switch position {
        case .bottom:      x = f.midX - w / 2;  y = f.minY + m
        case .top:         x = f.midX - w / 2;  y = f.maxY - h - m
        case .topLeft:     x = f.minX + m;      y = f.maxY - h - m
        case .topRight:    x = f.maxX - w - m;  y = f.maxY - h - m
        case .bottomLeft:  x = f.minX + m;      y = f.minY + m
        case .bottomRight: x = f.maxX - w - m;  y = f.minY + m
        }
        return NSRect(x: x, y: y, width: w, height: h)
    }
}

/// When the pill redraws and what it says, from its mode and how long it has
/// been in it. No AppKit, so it is table-tested.
enum PillClock {
    /// What the redraw timer should do.
    enum Tick: Equatable {
        /// Nothing moves: no timer.
        case idle
        /// Every `frame` (30 fps).
        case frames
        /// Every second, first after `first` seconds, so the count turns over on time.
        case countdown(first: TimeInterval)
    }

    static let frame: TimeInterval = 1.0 / 30
    /// On a paste, green fills the dimmed wave from the left over this long.
    static let fillIn: TimeInterval = 0.22
    /// How soft the fill's leading edge is, as a share of the run.
    static let fillEdge: CGFloat = 0.3
    /// On a send, the border lights over this long.
    static let litIn: TimeInterval = 0.12
    /// The border once a send's text has pasted, before the Return turns it green.
    static let pastedEdge = NSColor(white: 1, alpha: 0.8)

    /// How far the landed wave goes toward the send's green.
    static let pastedTint: CGFloat = 0.85

    /// How far green has reached a column `f` (0...1 across) `elapsed` into
    /// a paste: 0 is the decode's dim grey, 1 full green.
    static func landed(_ f: CGFloat, elapsed: TimeInterval) -> CGFloat {
        let front = CGFloat(min(1, max(0, elapsed / fillIn))) * (1 + fillEdge)
        return min(1, max(0, (front - f) / fillEdge))
    }

    /// From the stop, the frozen wave dims to `dimAlpha` over this long.
    static let dimSeconds: TimeInterval = 0.2
    static let dimAlpha: CGFloat = 0.3

    /// Drawn in a flat badge after a first Escape.
    static let escape = "⎋"
    static let noInput = "No input"
    /// The hotkey found no microphone to record from.
    static let noMic = "No microphone"
    static let tooQuiet = "Too quiet"
    static let noSpeech = "No speech"
    static let copied = "Copied"
    /// A pending send's mint band starts this far off the left end, moves
    /// this much of the track a frame, and comes round again past the right.
    static let sendStart: CGFloat = -0.25, sendStep: CGFloat = 0.11, sendEnd: CGFloat = 1.25

    /// How the pill should redraw. `moving`: the waveform has something to
    /// animate (an audible level, or bars not yet flat). `remaining`: seconds
    /// to `endsAt`. `reduceMotion`: a decode holds still, waking only for its
    /// seconds, and a pending send holds its mint still.
    static func tick(_ mode: Indicator.Mode, elapsed: TimeInterval, moving: Bool, remaining: TimeInterval?,
                     reduceMotion: Bool = false) -> Tick {
        switch mode {
        case .recording, .muted:
            // The timer turns over each second even while the waveform is still.
            return moving ? .frames : .countdown(first: untilNextSecond(elapsed))
        case .armed, .micIssue, .noMic, .nothing, .silent:
            return moving ? .frames : .idle
        case .ending:
            if moving { return .frames }
            guard let remaining, remaining > 0 else { return .idle }
            return .countdown(first: untilTurnover(remaining))
        case .transcribing:
            // Its clock counts hundredths, so it ticks even with Reduce Motion.
            return .frames
        case .sendArmed:
            return reduceMotion ? .idle : .frames
        case .copied:
            return .idle
        case .pasted:
            // A frame past the fill, so its last step is drawn.
            return elapsed < fillIn + frame ? .frames : .idle
        case .sent:
            return elapsed < litIn + frame ? .frames : .idle
        }
    }

    /// Seconds until `elapsed(_:)` shows the next number.
    static func untilNextSecond(_ elapsed: TimeInterval) -> TimeInterval {
        elapsed.rounded(.down) + 1 - elapsed + 0.01
    }

    /// Seconds until `countdown(remaining)` shows the next number.
    static func untilTurnover(_ remaining: TimeInterval) -> TimeInterval {
        let part = remaining - remaining.rounded(.down)
        // Just past the turn, so the new number is what gets drawn.
        return (part == 0 ? 1 : part) + 0.01
    }

    /// m:ss, rounded up as countdowns are: 29.4 s left is "0:30", and
    /// "0:00" shows only once the time is up.
    static func countdown(_ remaining: TimeInterval) -> String {
        let s = max(0, Int(remaining.rounded(.up)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// m:ss of a recording so far, counted in whole seconds: "0:14".
    static func clock(_ elapsed: TimeInterval) -> String {
        let s = max(0, Int(elapsed))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// A decode's time in hundredths, as most take well under a second: "0.42s".
    static func elapsed(_ seconds: TimeInterval) -> String { String(format: "%.2fs", max(0, seconds)) }

    /// The time a label shows: the take's while recording, the decode's while
    /// it runs, and once the text has landed the time it took, held. A send's
    /// text lands at its paste, so its clock stops there, not at the Return.
    static func shown(_ mode: Indicator.Mode, now: Date, since: Date, takeStart: Date, decodeStart: Date,
                      decodedIn: TimeInterval?, pastedAt: Date?) -> TimeInterval {
        switch mode {
        case .recording, .muted: return now.timeIntervalSince(takeStart)
        case .transcribing: return now.timeIntervalSince(decodeStart)
        case .sendArmed: return (pastedAt ?? now).timeIntervalSince(decodeStart)
        case .pasted, .sent: return decodedIn ?? 0
        default: return now.timeIntervalSince(since)
        }
    }

    /// The text drawn beside the dot; nil draws only the waveform.
    static func label(_ mode: Indicator.Mode, elapsed: TimeInterval, remaining: TimeInterval?, note: String?) -> String? {
        switch mode {
        case .recording, .muted: return clock(elapsed)
        case .armed: return escape
        case .ending: return remaining.map(countdown)
        case .micIssue: return note ?? noInput
        case .noMic: return note ?? noMic
        case .transcribing: return self.elapsed(elapsed)
        case .nothing: return tooQuiet
        case .silent: return noSpeech
        case .sendArmed: return self.elapsed(elapsed)
        case .copied: return copied
        case .pasted, .sent: return self.elapsed(elapsed)
        }
    }

    /// The pill's accessibility label.
    static func spoken(_ mode: Indicator.Mode, elapsed: TimeInterval, remaining: TimeInterval?, note: String?) -> String {
        switch mode {
        case .recording: return "Recording"
        case .muted: return "Muted"
        case .armed: return "Press Escape again to cancel"
        case .ending: return remaining.map { "Stops in \(countdown($0))" } ?? "Stopping soon"
        case .micIssue: return note ?? noInput
        case .noMic: return note ?? noMic
        case .transcribing: return "Transcribing"
        case .nothing: return tooQuiet
        case .silent: return noSpeech
        case .sendArmed: return "Will send"
        case .copied: return copied
        case .pasted: return "Pasted"
        case .sent: return "Sent"
        }
    }

    /// The frozen wave's alpha in a decode: dimming to `dimAlpha` from the stop.
    static func dim(_ elapsed: TimeInterval) -> CGFloat {
        let t = min(1, max(0, elapsed / dimSeconds))
        return 1 - (1 - dimAlpha) * CGFloat(t)
    }

}

/// Draws the light, the label and the bars. Levels enter on the right and
/// scroll left, the run tapering toward both ends. Mid-rewind it draws the
/// whole take instead, with the cut line.
final class WaveView: NSView {
    var mode: Indicator.Mode = .recording
    /// When `mode` began, for the decode's settle and elapsed time.
    var since = Date()
    /// When the take began, for the recording timer.
    var takeStart = Date()
    /// When the decode began, for its clock (`Indicator.decodeStart`).
    var decodeStart = Date()
    /// The decode's time, held on Pasted and Sent (`Indicator.decodedIn`).
    var decodedIn: TimeInterval?
    /// When a pending send's text pasted (`Indicator.pastedAhead`).
    var pastedAt: Date?
    var endsAt: Date?
    var note: String?
    /// With Reduce Motion a decode and a pending send hold still instead of sweeping.
    var reduceMotion = false
    /// Draw as of this moment rather than now, for a sample render.
    var frozenNow: Date?
    /// Mid-rewind, the caption row under the waveform.
    static let captionHeight: CGFloat = 26
    /// The waveform's style and colours.
    var look = PillLook()
    /// Levels appended so far, so a strip style's texture scrolls with them.
    private var scrolled = 0

    override var isOpaque: Bool { false }
    /// Fingers moved this many points (left negative) on a swipe over it.
    var onScroll: ((CGFloat) -> Void)?
    /// Fingers on the trackpad, a swipe coasting or the button down (true),
    /// or all let go.
    var onHold: ((Bool) -> Void)?
    /// The rewind in progress.
    var edit: Edit? {
        didSet {
            // Closed on the pill: it fades over the waveform coming back, as the pill narrows.
            // (Over the bird, `close` zooms it back into the live waveform instead.)
            if edit == nil, let old = oldValue, !reduceMotion, closing == nil, morphLive == nil { closing = (old, Date(), old.end) }
            if edit != nil { closing = nil }
        }
    }
    /// A rewind just closed, and when; `tail`: the sample its kept part ends at.
    private var closing: (edit: Edit, at: Date, tail: Int)?

    /// Over the bird: where the live waveform sat, in this (widened) view, as the
    /// rewind opened. The rewind grows out of it and closes back into it, one
    /// waveform zooming out to the whole take and in again. nil on the pill.
    var morphLive: NSRect?
    /// The zoom out to the whole take, and back in to the live end.
    static let morphOpen: TimeInterval = 0.36, morphClose: TimeInterval = 0.32

    /// Closes the rewind: over the bird it zooms back into the live waveform, ending
    /// at `tail` (the cut, if one was made), and `finishClose` takes it from there.
    func close(tail: Int) {
        if let edit, morphLive != nil, !reduceMotion { closing = (edit, Date(), tail) }
        edit = nil
    }

    /// The zoom back in is done: the live waveform carries on from the take's own
    /// levels up to `tail`, so it is the same waveform the rewind closed into.
    func finishClose() {
        if let c = closing, morphLive != nil { adopt(c.edit, upTo: c.tail) }
        closing = nil
        morphLive = nil
        needsDisplay = true
    }

    /// The live waveform's levels from the take: one per frame of `PillClock`, ending at `tail`.
    private func adopt(_ edit: Edit, upTo tail: Int) {
        let tick = Double(PillClock.frame * Recorder.targetRate)
        history = (0..<bars).map { k in
            let end = Double(tail) - Double(bars - 1 - k) * tick
            return Float(max(CGFloat(WaveView.idleLevel(k)), edit.average(end - tick, end)))
        }
        current = history.last ?? 0
    }

    /// The rewind opens over this long: the take unrolls leftward from its newest end.
    static let openSeconds: TimeInterval = 0.34
    /// Its words come in one after another from the end, each fading in over `wordFade`.
    static let wordStagger: TimeInterval = 0.03, wordFade: TimeInterval = 0.22
    /// Closed, it fades out over this long.
    static let closeSeconds: TimeInterval = 0.22

    /// Eases out: quick at first, settling gently.
    static func easeOut(_ t: Double) -> CGFloat { CGFloat(1 - pow(1 - min(1, max(0, t)), 3)) }

    /// Whether the rewind is still opening, its words still coming in or a closed one fading.
    private func animating(_ now: Date) -> Bool {
        if let edit {
            if now.timeIntervalSince(edit.openedAt) < WaveView.openSeconds { return true }
            if let at = edit.wordsAt, let n = edit.words?.count,
               now.timeIntervalSince(at) < WaveView.wordFade + WaveView.wordStagger * Double(n) { return true }
            if morphLive != nil, now.timeIntervalSince(edit.openedAt) < WaveView.morphOpen { return true }
            return false
        }
        return closing.map { now.timeIntervalSince($0.at) < max(WaveView.closeSeconds, WaveView.morphClose) } ?? false
    }

    struct Edit {
        /// When it opened, for the take unrolling in.
        var openedAt = Date()
        /// When its words arrived, for them coming in one by one.
        var wordsAt: Date?
        /// Level of each bar of the take, 0...1.
        let bars: [Float]
        /// Running sums of each frame's level as the waveform shows it (0...1), for `average`.
        private let sums: [Float]

        /// The waveform's level over samples `a..<b` of the take, frame by frame: 0 outside it.
        func average(_ a: Double, _ b: Double) -> CGFloat {
            let n = sums.count - 1
            let i = max(0, min(n, Int((a / Double(frame)).rounded(.down))))
            let j = max(0, min(n, Int((b / Double(frame)).rounded(.up))))
            guard j > i else { return 0 }
            return CGFloat((sums[j] - sums[i]) / Float(j - i))
        }
        let stops: [Int]
        /// Loudness of each `Silence.frameSeconds` frame of the take.
        let levels: [Float]
        let frame: Int
        /// Samples in the take when the rewind began.
        let end: Int
        /// Where the swipe has taken the line, as a fraction of the take.
        /// The line is drawn exactly here; only the cut settles (`cut`).
        private(set) var position: CGFloat = 1
        /// The words said, once transcribed (`Rewind.place`).
        var words: [Rewind.Word]? {
            didSet {
                if words != nil, oldValue == nil { wordsAt = Date() }
                caption = words.map { words in
                    let attributes: [NSAttributedString.Key: Any] = [.font: WaveView.captionFont]
                    return Rewind.Caption(words, widths: words.map { ceil(($0.text as NSString).size(withAttributes: attributes).width * 2) / 2 },
                                          space: WaveView.captionSpace, end: end)
                }
            }
        }
        /// `words` laid out in a row, measured once.
        private(set) var caption: Rewind.Caption?
        /// How many words the cut keeps: the words shown grey are exactly the
        /// ones it takes (`Rewind.cut`).
        var keptWords: Int { cutting.kept }
        /// The words left dark, which are the text the cut keeps of the take's
        /// end; nil until the words are in.
        var keptText: [Rewind.Word]? { words.map { Array($0.prefix(keptWords)) } }
        /// Where `words` stand for all that was said: past the last part of the
        /// take that failed to decode; nil when part of the caption failed. A
        /// cut before it is placed by the line alone and what it leaves is
        /// decoded again, as before the words are in, but for what an earlier
        /// rewind made of words (`Pieces.rewind`).
        var trustFrom: Int? = 0
        /// The sample under the line.
        var line: Int { Int(position * CGFloat(end)) }
        /// Where a cut at the line lands: in the gap before the first word the
        /// line greys (`Rewind.cut`), or before the words are in, at a pause
        /// or quiet frame just before the line. Never inside a grey word.
        var cut: Int { cutting.at }
        private var cutting: (at: Int, kept: Int) {
            guard position < 1 else { return (end, words?.count ?? 0) }
            if let words, let trustFrom {
                let c = Rewind.cut(line, words: words, stops: stops, levels: levels, threshold: threshold,
                                   frame: frame, rate: Int(Recorder.targetRate))
                if c.at >= trustFrom { return c }
            }
            var at = Rewind.snap(line, stops: stops, levels: levels, frame: frame, rate: Int(Recorder.targetRate))
            // Kept before where the words are trusted, so the transcriber too decodes what it leaves again.
            if words != nil, let trustFrom, trustFrom > 0 { at = min(at, trustFrom - 1) }
            return (at, caption?.kept(line: at) ?? 0)
        }
        /// The take's room level, under which a frame is a gap between words.
        private let threshold: Float

        init(_ pcm: [Float], stops: [Int], bars count: Int) {
            end = pcm.count
            self.stops = stops
            frame = Int(Silence.frameSeconds * Recorder.targetRate)
            levels = Silence.levels(pcm[...], frame: frame)
            threshold = Silence.threshold(levels[...])
            var run: Float = 0
            sums = [0] + levels.map { run += WaveView.normalize($0); return run }
            let per = max(1, pcm.count / max(1, count))
            bars = (0..<count).map { b in
                let from = min(pcm.count, b * per), to = min(pcm.count, from + per)
                return WaveView.normalize(Silence.level(pcm[from..<to]))
            }
        }

        /// Where sentences end in the take, as fractions of it: after each word
        /// ending in . ? or !, once the words are in. Passing one ticks the trackpad.
        var sentenceEnds: [CGFloat] {
            guard let words, end > 0 else { return [] }
            return words.filter { w in w.text.last.map { ".?!".contains($0) } ?? false }
                .map { CGFloat($0.end) / CGFloat(end) }
                .filter { $0 > 0.005 && $0 < 0.995 }
        }
        /// Moves the line by `dx` points on a track `width` points wide. It never
        /// stops or holds anywhere: the fingers alone say where it goes. True
        /// when it passed a sentence end on the way, for a light tick.
        @discardableResult
        mutating func scrub(_ dx: CGFloat, width: CGFloat) -> Bool {
            let from = position, to = min(1, max(0, position + dx / max(1, width)))
            position = to
            return Rewind.passed(sentenceEnds, from: from, to: to)
        }
    }

    static let barWidth: CGFloat = 2, barGap: CGFloat = 1.5
    private static let editInset: CGFloat = 16, editLabelWidth: CGFloat = 44
    /// The width of the bars mid-rewind, in a view `width` wide.
    static func editTrack(_ width: CGFloat) -> CGFloat { width - editInset * 2 - editLabelWidth }
    static func editBars(_ width: CGFloat) -> Int { Int((editTrack(width) + barGap) / (barWidth + barGap)) }

    override func scrollWheel(with event: NSEvent) {
        // A fling coasts on (momentum events), as any scroll on the Mac does.
        // Natural scrolling flips the delta; the line follows the fingers either way.
        var dx = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaX : event.scrollingDeltaX
        if !event.hasPreciseScrollingDeltas { dx *= 8 }
        if dx != 0 { onScroll?(dx) }
        let phase = event.phase, momentum = event.momentumPhase
        if phase.isEmpty && momentum.isEmpty {
            // A mouse wheel has no touch: each notch is let go at once.
            onHold?(false)
        } else if !phase.isDisjoint(with: [.mayBegin, .began, .changed, .stationary])
                    || !momentum.isDisjoint(with: [.began, .changed]) {
            onHold?(true)
        } else {
            // Lifted (a coast may still follow and hold again), or the coast ended.
            onHold?(false)
        }
    }

    // Mid-rewind a press holds it and a drag moves the line, instead of moving the pill.
    override var mouseDownCanMoveWindow: Bool { edit == nil }

    override func mouseDown(with event: NSEvent) {
        guard edit != nil else { return super.mouseDown(with: event) }
        onHold?(true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard edit != nil else { return super.mouseDragged(with: event) }
        onScroll?(event.deltaX)
    }

    override func mouseUp(with event: NSEvent) {
        guard edit != nil else { return super.mouseUp(with: event) }
        onHold?(false)
    }
    /// Latest level from the recorder; `tick` smooths it into `current`.
    var target: Float = 0
    private var current: Float = 0
    private var history: [Float]
    private var phase: CGFloat = 0
    /// Enough levels for the widest pill.
    private let bars = PillStyle.maxBars

    override init(frame: NSRect) {
        history = Array(repeating: 0, count: bars)
        super.init(frame: frame)
    }
    required init?(coder: NSCoder) { fatalError() }

    func reset() {
        history = Array(repeating: 0, count: bars)
        current = 0
        target = 0
        phase = 0
        scrolled = 0
        sinkFrom = nil
    }

    /// The highlight starts off the left end and sweeps in.
    func startSweep() { phase = mode == .sendArmed ? PillClock.sendStart : -0.6 }

    /// Sets what the waveform shows, for a sample render: `levels` (0...1,
    /// oldest first, the newest at the right), the light's `level`, and where
    /// a decode's sweep is (0...1 across the bars).
    func preview(levels: [Float], level: Float, sweep: CGFloat? = nil) {
        history = Array((Array(repeating: 0, count: bars) + levels).suffix(bars))
        scrolled = levels.count
        current = level
        if let sweep { phase = sweep }
        needsDisplay = true
    }

    private var flat: Bool { current == 0 && history.allSatisfy { $0 == 0 } }

    /// Whether a tick would change anything drawn.
    var moving: Bool {
        switch mode {
        // Recording runs from the start, sound or not: it is listening.
        case .recording, .armed, .ending: return true
        case .micIssue: return !flat || WaveView.normalize(target) > 0
        case .nothing, .silent, .noMic: return !flat
        case .muted: return !flat
        case .transcribing, .sendArmed: return !reduceMotion
        case .copied: return false
        case .pasted: return Date().timeIntervalSince(since) < PillClock.fillIn + PillClock.frame
        case .sent: return Date().timeIntervalSince(since) < PillClock.litIn + PillClock.frame
        }
    }

    /// Advances one frame. false: nothing changed, so nothing is redrawn.
    @discardableResult
    func tick() -> Bool {
        switch mode {
        case .recording, .armed, .ending, .micIssue:
            // Eased attack, slow release, then scroll. While it records, silence
            // still scrolls by at a faint floor, so it runs from the first frame.
            let t = WaveView.normalize(target)
            if t == 0, flat, mode == .micIssue { return false }
            current = PillStyle.follow(current, toward: mode == .micIssue ? t : max(t, WaveView.idleLevel(scrolled)))
            history.removeFirst()
            history.append(current)
            scrolled &+= 1
            // Over the bird no input is a still dotted line: nothing to redraw.
            if mode == .micIssue && bare { return false }
        case .transcribing:
            guard !reduceMotion else { return false }
            phase += 0.045
            if phase > 1.6 { phase = -0.6 }
        case .sendArmed:
            guard !reduceMotion else { return false }
            phase += PillClock.sendStep
            if phase > PillClock.sendEnd { phase = PillClock.sendStart }
        case .muted:
            // The mic is off: what was drawn sinks to nothing, then holds still.
            guard !flat else { return false }
            current = 0
            history = history.map { $0 < 0.01 ? 0 : $0 * 0.8 }
        case .nothing, .silent, .noMic:
            // Flatten what was drawn; over the bird the bars stay, greyed.
            guard !flat, !bare else { return false }
            current = 0
            history = history.map { $0 < 0.01 ? 0 : $0 * 0.8 }
        case .copied:
            return false
        case .pasted, .sent:
            guard moving else { return false }
        }
        // Mid-rewind the take is drawn instead; the waveform carries on unseen. While it
        // opens, its words come in or it fades out closing, it is drawn every frame.
        if edit == nil || animating(Date()) { needsDisplay = true }
        return true
    }

    /// A small picture of `wave` for a menu: a made-up voice drawn by the waveform
    /// itself, as a template so it takes the menu's ink.
    static func menuIcon(_ wave: PillLook.Wave) -> NSImage {
        if let cached = menuIcons[wave] { return cached }
        let inset = PillStyle.rightInset, size = NSSize(width: 26, height: 14)
        let view = WaveView(frame: NSRect(x: 0, y: 0, width: size.width + inset * 2, height: size.height + PillStyle.barPad * 2))
        var look = PillLook()
        look.wave = wave
        view.look = look
        view.bare = true
        view.bareInk = .black
        // Typed step by step: one long literal expression is too slow for older compilers.
        let levels: [Float] = (0..<40).map { (i: Int) -> Float in
            let x = Double(i)
            let slow: Double = 0.3 * sin(x * 0.9)
            let fast: Double = 0.2 * sin(x * 2.1)
            return Float(0.45 + slow + fast)
        }
        view.preview(levels: levels, level: 0.5)
        // Drawn now, on main, into bitmaps at 1x and 2x: the image keeps no view.
        let image = NSImage(size: size)
        for scale in [1, 2] as [CGFloat] {
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                  let g = NSGraphicsContext(bitmapImageRep: rep) else { continue }
            rep.size = size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = g
            g.cgContext.scaleBy(x: scale, y: scale)
            g.cgContext.translateBy(x: -inset, y: -PillStyle.barPad)
            view.draw(view.bounds)
            NSGraphicsContext.restoreGraphicsState()
            image.addRepresentation(rep)
        }
        image.isTemplate = true
        image.accessibilityDescription = wave.title
        menuIcons[wave] = image
        return image
    }
    private static var menuIcons: [PillLook.Wave: NSImage] = [:]

    /// The faint level silence scrolls by at while recording, varying a little from
    /// bar to bar so it reads as moving rather than a still line.
    static func idleLevel(_ n: Int) -> Float { Float(0.03 + 0.05 * noise(n, 91)) }

    /// Map RMS to 0...1 on a dB scale so quiet speech still moves.
    static func normalize(_ rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        let db = 20 * log10(rms)
        return min(1, max(0, (db + 50) / 40))
    }

    /// Just the waveform, in `bareInk`: no light, no label, over the recording bird.
    var bare = false
    /// The tallest the bars stand in the pill, centred on its middle.
    static let bareBarHeight: CGFloat = 22
    var bareInk = NSColor.white
    /// The bird is white (over something dark): its state colours are picked to read on that.
    var bareWhite = true
    /// A cancel: the bare waveform sinks flat from here as the bird drops away.
    var sinkFrom: Date?
    static let sinkSeconds: TimeInterval = 0.2

    /// The bare waveform's colour in each mode: amber with a cancel armed, violet near
    /// the limit, else the bird's own (a landing's mint is mixed in as it is drawn).
    var bareColor: NSColor {
        switch mode {
        case .armed: PillStyle.BirdTint.amber.color(white: bareWhite)
        case .ending: PillStyle.BirdTint.violet.color(white: bareWhite)
        default: bareInk
        }
    }

    /// The send's and landing's green: the pill's, or over the bird one that reads on what is under it.
    private var mintColor: NSColor { bare ? PillStyle.BirdTint.mint.color(white: bareWhite) : look.colors.color(\.sendArmed) }

    /// Over the bird, a decode is a sine passing along the bars, `f` of the way
    /// across, rather than the pill's dim and sweep: the level's new height and the
    /// alpha it is drawn at. A cancel's sink flattens it.
    static func bareShape(_ level: CGFloat, f: CGFloat, mode: Indicator.Mode, decoding t: TimeInterval,
                          sinking: TimeInterval?, still: Bool) -> (level: CGFloat, alpha: CGFloat) {
        var l = level, a: CGFloat = 1
        if mode == .transcribing || mode == .sendArmed {
            if still {
                a = 0.7
            } else {
                // Crests travel left to right; a quiet end still shows the wave passing.
                let s = 0.5 + 0.5 * sin(2 * .pi * (f * 1.2 - CGFloat(t) * 1.1))
                l = l * (0.7 + 0.4 * s) + 0.15 * s
                a = 0.45 + 0.55 * s
            }
        }
        if let sinking { l *= CGFloat(max(0, 1 - sinking / sinkSeconds)) }
        return (min(1, max(0, l)), a)
    }

    private func bareShape(_ level: CGFloat, f: CGFloat, now: Date) -> (level: CGFloat, alpha: CGFloat) {
        WaveView.bareShape(level, f: f, mode: mode, decoding: now.timeIntervalSince(decodeStart),
                           sinking: sinkFrom.map { now.timeIntervalSince($0) }, still: reduceMotion)
    }

    override func draw(_ dirtyRect: NSRect) {
        let now = Date()
        if let edit {
            // Over the bird the live waveform zooms out into the whole take.
            if let live = morphLive, frozenNow == nil, !reduceMotion {
                let t = now.timeIntervalSince(edit.openedAt) / WaveView.morphOpen
                if t < 1 { return drawMorph(edit, p: WaveView.easeInOut(t), live: live, tail: edit.end) }
                return draw(edit)
            }
            return drawOpening(edit)
        }
        // And closes back into it, nothing else drawn meanwhile.
        if let c = closing, let live = morphLive {
            let t = now.timeIntervalSince(c.at) / WaveView.morphClose
            return drawMorph(c.edit, p: 1 - WaveView.easeInOut(t), live: live, tail: c.tail)
        }
        drawLive()
        // A rewind just closed fades out over the waveform coming back.
        if let c = closing, let cg = NSGraphicsContext.current?.cgContext {
            let t = Date().timeIntervalSince(c.at) / WaveView.closeSeconds
            guard t < 1 else { closing = nil; return }
            cg.saveGState()
            cg.setAlpha(1 - WaveView.easeOut(t))
            cg.beginTransparencyLayer(auxiliaryInfo: nil)
            draw(c.edit)
            cg.endTransparencyLayer()
            cg.restoreGState()
        }
    }

    /// The rewind, unrolling leftward from the take's newest end as it opens: the
    /// part not yet reached is cleared, with a soft edge.
    private func drawOpening(_ edit: Edit) {
        let t = Date().timeIntervalSince(edit.openedAt) / WaveView.openSeconds
        // A still render (`frozenNow`) shows it open.
        guard t < 1, !reduceMotion, frozenNow == nil, let cg = NSGraphicsContext.current?.cgContext else { return draw(edit) }
        cg.beginTransparencyLayer(auxiliaryInfo: nil)
        draw(edit)
        let soft: CGFloat = 36
        let edge = bounds.maxX - (bounds.width + soft) * WaveView.easeOut(t)
        cg.setBlendMode(.destinationOut)
        NSColor.black.setFill()
        NSRect(x: bounds.minX, y: bounds.minY, width: max(0, edge - bounds.minX), height: bounds.height).fill(using: .destinationOut)
        NSGradient(starting: .black, ending: .clear)?.draw(in: NSRect(x: edge, y: bounds.minY, width: soft, height: bounds.height), angle: 0)
        cg.endTransparencyLayer()
    }

    /// Eases in and out: a zoom that starts and settles gently.
    static func easeInOut(_ t: Double) -> CGFloat {
        let x = min(1, max(0, t))
        return CGFloat(x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2)
    }

    /// One waveform part way between the live one over the bird (`p` 0: the last
    /// moments up to `tail`, where it sat, `live`) and the rewind (`p` 1: the whole
    /// take across its track), drawn from the take's own levels in the look's style.
    /// The cut line, its time and the words come in over the last part of the way.
    private func drawMorph(_ e: Edit, p: CGFloat, live: NSRect, tail: Int) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * p }
        let h = bounds.height, waveH = min(h, PillStyle.size.height)
        let w = PillStyle.barWidth, step = w + PillStyle.barGap
        let liveStart = live.minX + PillStyle.rightInset, liveRight = live.maxX - PillStyle.rightInset
        // As many of the bird's frames as the live waveform shows.
        let tick = CGFloat(PillClock.frame * Recorder.targetRate)
        let shown = CGFloat(max(1, Int((liveRight - liveStart + PillStyle.barGap) / step)))
        let left = WaveView.editInset, right = left + WaveView.editTrack(bounds.width)
        let x0 = mix(liveStart, left), x1 = mix(liveRight, right), mid = mix(live.midY, h - waveH / 2)
        let t1 = mix(CGFloat(tail), CGFloat(e.end)), t0 = mix(CGFloat(tail) - shown * tick, 0)
        guard x1 - x0 > 1 else { return }
        let perPoint = (t1 - t0) / (x1 - x0)
        let span = x1 - x0, maxH = waveH - PillStyle.barPad * 2
        func level(_ x: CGFloat) -> CGFloat {
            let at = t0 + (x - x0) * perPoint, half = max(tick / 2, perPoint * step / 2)
            return max(0.04, e.average(Double(at - half), Double(at + half)))
        }
        // The live waveform tapers at its ends; the rewind runs full to them.
        func taper(_ x: CGFloat) -> CGFloat { 1 - (1 - PillStyle.taper(at: (x - x0) / span, count: span / step)) * (1 - p) }
        // Kept solid, the part past the line dim (none while it is still the live end).
        let lineAt = CGFloat(min(tail, e.line)), cutX = min(x1, x0 + (lineAt - t0) / perPoint)
        let color = editInk
        if look.wave == .bars {
            let n = Int((span + PillStyle.barGap) / step)
            let start = x1 - CGFloat(n) * step + PillStyle.barGap
            for j in 0..<max(0, n) {
                let x = start + CGFloat(j) * step, c = x + w / 2, tp = taper(c)
                let bh = w + (maxH - w) * level(c) * tp
                color.withAlphaComponent((c < cutX ? 0.92 : 0.22) * (0.35 + 0.65 * tp)).setFill()
                NSBezierPath(roundedRect: NSRect(x: x, y: mid - bh / 2, width: w, height: bh), xRadius: w / 2, yRadius: w / 2).fill()
            }
        } else {
            let send = look.colors.color(\.sendArmed)
            for (rect, alpha) in [(NSRect(x: 0, y: 0, width: cutX, height: h), 0.92),
                                  (NSRect(x: cutX, y: 0, width: bounds.width - cutX, height: h), 0.22)] {
                cg.saveGState()
                cg.clip(to: rect)
                cg.setAlpha(alpha)
                strip(cg, start: x0, right: x1, mid: mid, half: maxH / 2, shift: 0, color: color, send: send,
                      level: level, taper: taper, ink: { _, _ in (0, 1) })
                cg.restoreGState()
            }
        }
        // The line, its time and the words, at their places in the rewind, coming in late.
        let a = max(0, (p - 0.55) / 0.45)
        guard a > 0 else { return }
        cg.saveGState()
        cg.setAlpha(a * a)
        cg.beginTransparencyLayer(auxiliaryInfo: nil)
        drawCut(e, cutX: left + WaveView.editTrack(bounds.width) * CGFloat(lineAt) / CGFloat(max(1, e.end)), mid: h - waveH / 2, waveH: waveH, h: h)
        cg.endTransparencyLayer()
        cg.restoreGState()
    }

    private func drawLive() {
        let now = frozenNow ?? Date()
        let elapsed = now.timeIntervalSince(since)
        let tone = PillStyle.tone(mode, look)
        let mid = bounds.midY
        if bare {
            // Inset the same both ends, so it sits centred.
            let start = PillStyle.rightInset
            guard let cg = NSGraphicsContext.current?.cgContext else { return }
            if mode == .micIssue || mode == .noMic { return drawFlatLine(from: start, mid: mid) }
            cg.saveGState()
            defer { cg.restoreGState() }
            // Nothing heard: the bars grey out, in the bird's colour let down.
            if mode == .nothing || mode == .silent || mode == .muted { cg.setAlpha(0.4) }
            if look.wave == .bars { drawBars(from: start, mid: mid, color: bareColor, elapsed: elapsed) } else { drawStrip(from: start, mid: mid, color: bareColor, elapsed: elapsed) }
            return
        }
        // A paste fills green into the decode's grey (`landed`).
        let barColor = mode == .pasted || mode == .sent ? PillStyle.tone(.transcribing, look).bars : tone.bars
        drawLight(tone.light, at: NSPoint(x: PillStyle.lightX, y: mid))

        // A label sits right of the light; the bars give way to it from the left.
        var start = PillStyle.labelX
        if mode == .armed {
            start = drawKeycap(at: PillStyle.labelX, mid: mid) + PillStyle.labelGap
        } else if let label = styledLabel(at: now, color: tone.text) {
            let room = bounds.width - PillStyle.labelX - PillStyle.labelGap - PillStyle.minWave - PillStyle.rightInset
            let width = min(ceil(label.size().width), max(0, room))
            let font = PillStyle.labelFont
            // Centred on the cap height, so the words sit level with the light.
            let baseline = (mid - font.capHeight / 2).rounded()
            // Laid out from the rect's top, so its top sits an ascender above the baseline.
            let lineHeight = ceil(font.ascender - font.descender) + 1
            label.draw(with: NSRect(x: PillStyle.labelX, y: baseline + font.ascender - lineHeight, width: width, height: lineHeight),
                       options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
            start = PillStyle.labelX + width + PillStyle.labelGap
        }
        if look.wave == .bars {
            drawBars(from: start, mid: mid, color: barColor, elapsed: elapsed)
        } else {
            drawStrip(from: start, mid: mid, color: barColor, elapsed: elapsed)
        }
        if mode == .sendArmed, let pastedAt {
            drawLitBorder(PillClock.pastedEdge, elapsed: reduceMotion ? PillClock.litIn : now.timeIntervalSince(pastedAt))
        }
        if mode == .sent {
            // Lit plain at the paste already: the green comes up over it.
            if pastedAt != nil { drawLitBorder(PillClock.pastedEdge, elapsed: PillClock.litIn) }
            drawLitBorder(tone.light, elapsed: elapsed)
        }
    }

    /// The pill's edge in the send's green, coming up over `litIn`: the Return went.
    private func drawLitBorder(_ color: NSColor, elapsed: TimeInterval) {
        let t = CGFloat(min(1, max(0, elapsed / PillClock.litIn)))
        let r = look.corners.radius(bounds.height)
        // Exactly over the glass's own edge (`PillGlass`), as fine as it is.
        let edge = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: max(0, r - 0.25), yRadius: max(0, r - 0.25))
        edge.lineWidth = 0.5
        color.withAlphaComponent(0.9 * t).setStroke()
        edge.stroke()
    }

    /// The label for the mode at `now`, set in the pill's font; nil: none.
    private func styledLabel(at now: Date, color: NSColor) -> NSAttributedString? {
        if (mode == .pasted || mode == .sent) && decodedIn == nil { return nil }
        let clock = PillClock.shown(mode, now: now, since: since, takeStart: takeStart, decodeStart: decodeStart,
                                    decodedIn: decodedIn, pastedAt: pastedAt)
        guard let text = PillClock.label(mode, elapsed: clock,
                                         remaining: endsAt?.timeIntervalSince(now), note: note) else { return nil }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: text, attributes: [
            .font: PillStyle.labelFont, .foregroundColor: color, .paragraphStyle: style,
        ])
    }

    /// Points the label (or the ⎋ badge) takes beside the light; 0: none.
    func labelWidth(at now: Date) -> CGFloat {
        if mode == .armed { return PillStyle.keycap.width }
        return styledLabel(at: now, color: .white).map { ceil($0.size().width) } ?? 0
    }

    /// A flat dot in the mode's colour.
    private func drawLight(_ color: NSColor, at c: NSPoint) {
        let r = PillStyle.lightRadius
        let bead = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        color.setFill()
        bead.fill()
    }

    /// A flat ⎋ badge: Escape once more cancels.
    private func drawKeycap(at x: CGFloat, mid: CGFloat) -> CGFloat {
        let k = PillStyle.keycap
        let face = NSRect(x: x, y: (mid - k.height / 2).rounded(), width: k.width, height: k.height)
        // A light key on the glass, as the key hints draw theirs: no slab of white.
        NSColor(white: 1, alpha: 0.16).setFill()
        NSBezierPath(roundedRect: face, xRadius: 4.5, yRadius: 4.5).fill()
        let glyph = NSAttributedString(string: PillClock.escape, attributes: [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: PillStyle.primaryText,
        ])
        // Centred on the glyph's ink, not its line box, which sits it low and to one side.
        guard let cg = NSGraphicsContext.current?.cgContext else { return face.maxX }
        let line = CTLineCreateWithAttributedString(glyph)
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        cg.saveGState()
        cg.textMatrix = .identity
        cg.textPosition = CGPoint(x: face.midX - ink.midX, y: face.midY - ink.midY)
        CTLineDraw(line, cg)
        cg.restoreGState()
        return face.maxX
    }

    /// The run of bars from `start` to the right inset, newest at the right,
    /// centred in the space and tapered toward both ends.
    private func drawBars(from start: CGFloat, mid: CGFloat, color: NSColor, elapsed: TimeInterval) {
        let right = bounds.width - PillStyle.rightInset
        let w = PillStyle.barWidth, step = w + PillStyle.barGap
        let n = min(bars, max(0, Int((right - start + PillStyle.barGap) / step)))
        guard n > 0 else { return }
        // On the half point, so the bars land on Retina pixels.
        let x0 = ((start + (right - start - (CGFloat(n) * step - PillStyle.barGap)) / 2) * 2).rounded() / 2
        let maxH = bounds.height - PillStyle.barPad * 2
        let base = baseAlpha(elapsed)
        let sweeping = mode == .transcribing && !reduceMotion && !bare
        let ink = color.alphaComponent, now = frozenNow ?? Date(), mint = mintColor
        // Over the bird a landing is all mint; on the pill it keeps a little of the bars' white.
        let tint = bare ? 1 : PillClock.pastedTint
        for j in 0..<n {
            let f = CGFloat(j) / CGFloat(max(1, n - 1))
            var level = CGFloat(history[bars - n + j])
            let taper = PillStyle.taper(j, of: n)
            var alpha = base
            if bare {
                let shaped = bareShape(level, f: f, now: now)
                level = shaped.level
                alpha *= shaped.alpha
            }
            if sweeping {
                // Dim the frozen waveform and sweep a highlight across it.
                let d = abs(CGFloat(j) / CGFloat(n) - phase)
                alpha = base + (1 - base) * max(0, 1 - d * 6)
            }
            var color = color
            if mode == .pasted || mode == .sent {
                // A send's wave is green already: no second fill.
                let g = mode == .sent ? 1 : PillClock.landed(f, elapsed: elapsed)
                color = PillStyle.mix(color, mint, tint * g)
                alpha = PillClock.dimAlpha + (1 - PillClock.dimAlpha) * g
            }
            if mode == .copied && bare { color = mint }
            if mode == .sendArmed && !bare {
                // Mint passing through the frozen wave, as the text goes out.
                let wash = reduceMotion ? PillStyle.sendStill : PillStyle.sendWash(CGFloat(j) / CGFloat(n) - phase)
                color = PillStyle.mix(color, mint, wash.mint)
                alpha = wash.alpha
            }
            alpha *= ink * (0.35 + 0.65 * taper)
            let bh = w + (maxH - w) * level * taper
            let rect = NSRect(x: x0 + CGFloat(j) * step, y: mid - bh / 2, width: w, height: bh)
            color.withAlphaComponent(alpha).setFill()
            NSBezierPath(roundedRect: rect, xRadius: w / 2, yRadius: w / 2).fill()
        }
    }

    /// The mode's alpha before any sweep: a decode dims and Copied is dim on the pill;
    /// over the bird neither is (a decode there is the sine of `bareShape`).
    private func baseAlpha(_ elapsed: TimeInterval) -> CGFloat {
        switch mode {
        case .transcribing where !bare: reduceMotion ? 0.5 : PillClock.dim(elapsed)
        case .copied where !bare: PillClock.dimAlpha
        default: 1
        }
    }

    /// No input over the bird: the bars dropped to nothing, a flat dotted line.
    private func drawFlatLine(from start: CGFloat, mid: CGFloat) {
        let right = bounds.width - PillStyle.rightInset, d: CGFloat = 2, pitch = (PillStyle.barWidth + PillStyle.barGap) * 2
        let n = max(0, Int((right - start - d) / pitch) + 1)
        guard n > 0 else { return }
        let x0 = ((start + (right - start - (CGFloat(n - 1) * pitch + d)) / 2) * 2).rounded() / 2
        let dots = NSBezierPath()
        for i in 0..<n { dots.appendOval(in: NSRect(x: x0 + CGFloat(i) * pitch, y: mid - d / 2, width: d, height: d)) }
        bareInk.withAlphaComponent(0.55).setFill()
        dots.fill()
    }

    // MARK: Strip styles

    /// How bright a column is and how far toward the send colour, `f` of the
    /// way across the run with envelope `taper`: the same dimming, sweep and
    /// send wash as the bars.
    private func inker(elapsed: TimeInterval) -> (_ f: CGFloat, _ taper: CGFloat) -> (mint: CGFloat, alpha: CGFloat) {
        let base = baseAlpha(elapsed), bare = bare
        let sweeping = mode == .transcribing && !reduceMotion && !bare
        let sending = mode == .sendArmed && !bare, still = reduceMotion, phase = phase
        let pasted = mode == .pasted || mode == .sent, sent = mode == .sent, copied = mode == .copied && bare
        let tint = bare ? 1 : PillClock.pastedTint, now = frozenNow ?? Date()
        return { [self] f, taper in
            var alpha = base, mint: CGFloat = 0
            if bare { alpha *= bareShape(0, f: f, now: now).alpha }
            if pasted {
                let g = sent ? 1 : PillClock.landed(f, elapsed: elapsed)
                mint = tint * g
                alpha = PillClock.dimAlpha + (1 - PillClock.dimAlpha) * g
            }
            if copied { mint = 1 }
            if sweeping { alpha = base + (1 - base) * max(0, 1 - abs(f - phase) * 6) }
            if sending {
                let wash = still ? PillStyle.sendStill : PillStyle.sendWash(f - phase)
                mint = wash.mint
                alpha = wash.alpha
            }
            return (mint, alpha * (0.35 + 0.65 * taper))
        }
    }

    /// Shapes grouped by colour, so a frame sets a handful of colours instead of one per dot.
    /// Dots and line segments are kept as plain lists: drawn one call at a
    /// time they cost far less than one path of hundreds of subpaths.
    private struct Batch {
        let color: NSColor, send: NSColor
        struct Group {
            let color: NSColor
            var ovals: [CGRect] = [], rects: [CGRect] = [], segments: [CGPoint] = [], polygons: [[CGPoint]] = []
        }
        var groups: [Int: Group] = [:]

        private mutating func key(_ mint: CGFloat, _ alpha: CGFloat) -> Int {
            let a = Int((min(1, max(0, alpha)) * 48).rounded()), m = Int((min(1, max(0, mint)) * 24).rounded())
            let key = m * 64 + a
            if groups[key] == nil {
                let ink = PillStyle.mix(color, send, CGFloat(m) / 24)
                groups[key] = Group(color: ink.withAlphaComponent(ink.alphaComponent * CGFloat(a) / 48))
            }
            return key
        }
        mutating func oval(_ r: CGRect, mint: CGFloat, alpha: CGFloat) { groups[key(mint, alpha)]!.ovals.append(r) }
        mutating func rect(_ r: CGRect, mint: CGFloat, alpha: CGFloat) { groups[key(mint, alpha)]!.rects.append(r) }
        mutating func polygon(_ p: [CGPoint], mint: CGFloat, alpha: CGFloat) { groups[key(mint, alpha)]!.polygons.append(p) }
        mutating func segment(_ a: CGPoint, _ b: CGPoint, mint: CGFloat, alpha: CGFloat) {
            let k = key(mint, alpha)
            groups[k]!.segments.append(a)
            groups[k]!.segments.append(b)
        }

        func draw(_ cg: CGContext, lineWidth: CGFloat = 1, cap: CGLineCap = .round) {
            cg.setLineWidth(lineWidth)
            cg.setLineCap(cap)
            for g in groups.values {
                cg.setFillColor(g.color.cgColor)
                cg.setStrokeColor(g.color.cgColor)
                for r in g.ovals { cg.fillEllipse(in: r) }
                if !g.rects.isEmpty { cg.fill(g.rects) }
                if !g.segments.isEmpty { cg.strokeLineSegments(between: g.segments) }
                if !g.polygons.isEmpty {
                    for p in g.polygons { cg.addLines(between: p); cg.closePath() }
                    cg.fillPath()
                }
            }
        }
    }

    /// A repeatable 0..<1 for column `a`, so texture scrolls with the levels instead of flickering.
    /// Halftone's dot spacing: three to the scroll step, so the grid holds still.
    /// How lit row `row` (1 is next to the centre) of an LED stack is at
    /// level `e`: on past its threshold, with a short ramp so rows fade in.
    static func ledLit(_ e: CGFloat, row: Int, of rows: Int) -> CGFloat {
        let thresholds: [CGFloat] = [0.12, 0.35, 0.65]
        let t = thresholds[min(thresholds.count - 1, (row - 1) * 3 / max(1, rows))]
        return min(1, max(0, (e - t) / 0.08 + 0.5))
    }

    /// One Mosaic stone: its four corners, the x its colour is taken at,
    /// and its shade.
    struct Stone { let corners: [CGPoint]; let x: CGFloat; let shade: CGFloat }

    /// Mosaic's stones for the scroll columns in `range`: irregular, off any
    /// grid. A piece is one scroll step wide or two, its stack starts up to
    /// half a stone off the centre, each stone has its own height, and its
    /// corners lean. All of it is fixed by the column's number, so a stone
    /// travels with its syllable. A sharp rise knocks the outer stone out.
    static func mosaic(range: ClosedRange<Int>?, shift: CGFloat, mid: CGFloat, half: CGFloat, right: CGFloat,
                       level: (CGFloat) -> CGFloat, taper: (CGFloat) -> CGFloat) -> [Stone] {
        guard let range else { return [] }
        let step = PillStyle.barWidth + PillStyle.barGap, gap: CGFloat = 0.8
        let unit = min(3.4, (half - 1) / 3)
        func joins(_ a: Int) -> Bool { noise(a, 1) < 0.35 && !(noise(a - 1, 1) < 0.35) }
        var stones: [Stone] = []
        for a in range where !joins(a - 1) {
            let wide = joins(a) && a < range.upperBound
            let x0 = CGFloat(a) * step - shift - PillStyle.barWidth / 2
            let x1 = min(right, x0 + (wide ? 2 * step : step) - gap)
            guard x1 - x0 > 1.2 else { continue }
            let cx = (x0 + x1) / 2
            let e = max(level(x0 + 1) * taper(x0 + 1), level(x1 - 1) * taper(x1 - 1))
            let reach = e * (half - 0.4)
            let onset = level(x1) - level(x1 - step) > 0.22
            // The stack's centre, up to half a stone off the pill's.
            let c0 = mid + (noise(a, 2) - 0.5) * unit * 0.9
            func lean(_ k: Int) -> CGFloat { (noise(a, 50 + k) - 0.5) * 0.9 }
            func add(_ lo: CGFloat, _ hi: CGFloat, _ k: Int, shade: CGFloat) {
                let lo = max(mid - half, lo), hi = min(mid + half, hi)
                guard hi - lo > 0.6 else { return }
                let corners = [CGPoint(x: x0 + lean(k) * 0.4, y: lo + lean(k + 7) * 0.5),
                               CGPoint(x: x1 + lean(k + 1) * 0.4, y: lo + lean(k + 8) * 0.5),
                               CGPoint(x: x1 + lean(k + 2) * 0.4, y: hi + lean(k + 9) * 0.5),
                               CGPoint(x: x0 + lean(k + 3) * 0.4, y: hi + lean(k + 10) * 0.5)]
                stones.append(Stone(corners: corners, x: cx, shade: shade))
            }
            // The centre stone, always there: dim in silence.
            let h0 = unit * (0.7 + 0.5 * noise(a, 3))
            add(c0 - h0 / 2 + gap / 2, c0 + h0 / 2 - gap / 2, 0, shade: e < 0.08 ? 0.3 : 0.6 + 0.4 * noise(a, 4))
            for dir in [CGFloat(1), -1] {
                var edge = c0 + dir * h0 / 2
                for k in 1...4 {
                    let h = unit * (0.6 + 0.8 * noise(a, (dir > 0 ? 10 : 30) + k))
                    let inner = abs(edge - mid)
                    // A stone shows once the level reaches past its middle.
                    guard inner + h / 2 <= reach + 0.3 else { break }
                    let outer = inner + h + gap >= reach - unit * 0.4
                    let pop: CGFloat = onset && outer ? 1.2 : 0
                    let a0 = edge + dir * (gap / 2 + pop), a1 = edge + dir * (h - gap / 2 + pop)
                    add(min(a0, a1), max(a0, a1), k * (dir > 0 ? 1 : 20), shade: 0.55 + 0.45 * noise(a, 70 + k * Int(dir)))
                    edge += dir * h
                }
            }
        }
        return stones
    }

    static let halftonePitch = (PillStyle.barWidth + PillStyle.barGap) / 3

    static func noise(_ a: Int, _ salt: Int) -> CGFloat {
        var x = UInt64(bitPattern: Int64(a)) &* 0x9E37_79B9_7F4A_7C15 ^ UInt64(bitPattern: Int64(salt)) &* 0xBF58_476D_1CE4_E5B9
        x ^= x >> 31; x &*= 0x94D0_49BB_1331_11EB; x ^= x >> 29
        return CGFloat(x >> 11) / CGFloat(UInt64(1) << 53)
    }

    /// Halftone, silk, weave or steps across `start`...the right inset: the
    /// newest level at the right, scrolling left as the bars do.
    private func drawStrip(from start: CGFloat, mid: CGFloat, color: NSColor, elapsed: TimeInterval) {
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        let right = bounds.width - PillStyle.rightInset
        let span = right - start
        guard span > 4 else { return }
        let step = PillStyle.barWidth + PillStyle.barGap
        let half = (bounds.height - PillStyle.barPad * 2) / 2
        let shift = CGFloat(scrolled) * step
        let ink = inker(elapsed: elapsed)
        let send = mintColor
        let count = span / step, history = history, bars = bars, bare = bare, now = frozenNow ?? Date()
        func raw(_ x: CGFloat) -> CGFloat {
            let p = CGFloat(bars - 1) - (right - x) / step
            guard p >= 0 else { return 0 }
            let i = min(bars - 1, Int(p)), t = Float(p - CGFloat(i))
            let a = history[i], b = history[min(bars - 1, i + 1)]
            return CGFloat(a + (b - a) * t)
        }
        func level(_ x: CGFloat) -> CGFloat {
            bare ? bareShape(raw(x), f: (x - start) / span, now: now).level : raw(x)
        }
        func taper(_ x: CGFloat) -> CGFloat { PillStyle.taper(at: (x - start) / span, count: count) }
        strip(cg, start: start, right: right, mid: mid, half: half, shift: shift, color: color, send: send,
              level: level, taper: taper, ink: ink)
    }

    /// Draws the look's strip between `start` and `right`: the live pill and the rewind share it.
    private func strip(_ cg: CGContext, start: CGFloat, right: CGFloat, mid: CGFloat, half: CGFloat, shift: CGFloat,
                       color: NSColor, send: NSColor, level: (CGFloat) -> CGFloat, taper: (CGFloat) -> CGFloat,
                       ink: (_ f: CGFloat, _ taper: CGFloat) -> (mint: CGFloat, alpha: CGFloat)) {
        let span = right - start
        /// Absolute column numbers at `pitch` that land inside the run.
        func columns(_ pitch: CGFloat, inset: CGFloat) -> ClosedRange<Int>? {
            let a = Int(((start + inset + shift) / pitch).rounded(.up)), b = Int(((right - inset + shift) / pitch).rounded(.down))
            return a <= b ? a...b : nil
        }
        var batch = Batch(color: color, send: send)

        switch look.wave {
        case .bars:
            return
        case .halftone:
            // Three dots to a scroll step: the grid holds still while the wave
            // moves through it whole dots at a time. A grid that slips part of
            // a dot each frame shimmers and reads as slow.
            let pitch = WaveView.halftonePitch
            // Dots sized as they were at the old 1.75 pitch, scaled to this one.
            let k = pitch / 1.75
            let rows = Int((half - 0.4) / pitch)
            guard let range = columns(pitch, inset: 0.9) else { return }
            for a in range {
                let x = CGFloat(a) * pitch - shift, tp = taper(x), e = level(x) * tp
                let reachBase = (0.15 + 0.85 * e) * (0.7 + 0.3 * WaveView.noise(a, 1)) * (half - 0.4)
                let spike = pow(WaveView.noise(a, 2), 3) * e * (half - 0.4) * 1.1
                let reach = reachBase + spike
                let (mint, alpha) = ink((x - start) / span, tp)
                for j in -rows...rows {
                    let d = CGFloat(abs(j)) * pitch
                    var r: CGFloat
                    if d <= reachBase {
                        r = 0.82 * k * pow(1 - d / (reachBase + 1), 0.55)
                    } else if d <= reach, WaveView.noise(a * 31 + j, 3) < 0.85 {
                        r = (0.42 * (1 - (d - reachBase) / (reach - reachBase + 0.01)) + 0.12) * k
                    } else if WaveView.noise(a * 31 + j, 4) < 0.03 * k * k * (0.3 + e) {
                        // Stray specks, as rare per area as they were with fewer dots.
                        r = 0.2 * k
                    } else { continue }
                    if r < 0.14 * k { continue }
                    r = min(r, 0.82 * k)
                    let dot = CGRect(x: x - r, y: mid + CGFloat(j) * pitch - r, width: r * 2, height: r * 2)
                    // A speck a pixel or so across looks the same square, and fills far faster.
                    if r < 0.32 * k { batch.rect(dot, mint: mint, alpha: alpha) } else { batch.oval(dot, mint: mint, alpha: alpha) }
                }
            }
            batch.draw(cg)
        case .silk:
            // Six threads to a scroll step, so they hold still as the wave
            // moves through them (see Halftone).
            let pitch = (PillStyle.barWidth + PillStyle.barGap) / 6
            let ribbons: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
                (0.045, 0.2, 0.95, 0.07, 2.6, 0.55), (0.06, 1.4, 0.8, 0.03, 4.0, 0.9), (0.09, 3.1, 0.6, 0.05, 0.9, 0.7),
            ]
            guard let range = columns(pitch, inset: 0.5) else { return }
            var line = Batch(color: color, send: send)
            for a in range {
                let x = CGFloat(a) * pitch - shift, X = CGFloat(a) * pitch, tp = taper(x)
                // A flat 1.35× lift, so speech fills more of the pill; loud speech
                // stops at the edge rather than bending the curve.
                let e = min(1, PillStyle.silkGain * (0.1 + 0.9 * level(x))) * tp
                let (mint, alpha) = ink((x - start) / span, tp)
                for (f1, p1, a1, f2, p2, a2) in ribbons {
                    let y1 = mid + e * a1 * (half - 0.8) * sin(X * f1 + p1), y2 = mid + e * a2 * (half - 0.8) * sin(X * f2 + p2)
                    guard abs(y1 - y2) >= 0.3 else { continue }
                    batch.segment(CGPoint(x: x, y: y1), CGPoint(x: x, y: y2), mint: mint, alpha: alpha * 0.5)
                }
                line.segment(CGPoint(x: x - pitch / 2, y: mid), CGPoint(x: x + pitch / 2, y: mid), mint: mint, alpha: alpha * 0.7)
            }
            batch.draw(cg, lineWidth: 0.35)
            line.draw(cg, lineWidth: 0.6, cap: .butt)
        case .weave:
            let pitch: CGFloat = 1
            guard let range = columns(pitch, inset: 1) else { return }
            var dots = Batch(color: color, send: send)
            // Each curve is stroked in runs of one shade, so it stays one smooth line where the shade holds.
            cg.setLineWidth(1.15)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            for (k, f, ph, fade) in [(CGFloat(1), CGFloat(0.11), CGFloat(0), CGFloat(1)), (0.8, 0.075, 2.1, 0.55)] {
                var run: [CGPoint] = [], shade: (Int, Int)?
                func flush() {
                    if let shade, run.count > 1 {
                        let ink = PillStyle.mix(color, send, CGFloat(shade.0) / 24)
                        cg.setStrokeColor(ink.withAlphaComponent(ink.alphaComponent * CGFloat(shade.1) / 48).cgColor)
                        cg.addLines(between: run)
                        cg.strokePath()
                    }
                }
                for a in range {
                    let x = CGFloat(a) * pitch - shift, X = CGFloat(a) * pitch, tp = taper(x)
                    let e = (0.08 + 0.92 * level(x)) * tp
                    let p = CGPoint(x: x, y: mid - e * (half - 1.5) * k * sin(X * f + ph))
                    let (mint, alpha) = ink((x - start) / span, tp)
                    let now = (Int((min(1, max(0, mint)) * 24).rounded()), Int((min(1, max(0, alpha * fade)) * 48).rounded()))
                    if let s = shade, s != now {
                        flush()
                        run = [run.last ?? p]
                    }
                    shade = now
                    run.append(p)
                }
                flush()
            }
            if let marks = columns(2.8, inset: 1) {
                for a in marks {
                    let x = CGFloat(a) * 2.8 - shift, tp = taper(x)
                    let (mint, alpha) = ink((x - start) / span, tp)
                    dots.oval(CGRect(x: x - 0.4, y: mid - 0.4, width: 0.8, height: 0.8), mint: mint, alpha: alpha * 0.55)
                }
            }
            dots.draw(cg)
        case .steps:
            // An LED meter: a centre square and three rows either side, one
            // column to a scroll step. Both sides light at once, the lower a
            // beat behind, so it stacks over and under rather than picking a side.
            let pitch = PillStyle.barWidth + PillStyle.barGap, sq = PillStyle.barWidth, gap: CGFloat = 0.7
            let rows = max(1, min(3, Int((half - sq / 2) / (sq + gap))))
            guard let range = columns(pitch, inset: sq / 2) else { return }
            var marks = Batch(color: color, send: send)
            for a in range {
                let x = CGFloat(a) * pitch - shift, tp = taper(x)
                let up = level(x) * tp, down = (0.75 * level(x) + 0.25 * level(x - pitch)) * tp
                let (mint, alpha) = ink((x - start) / span, tp)
                marks.rect(CGRect(x: x - sq / 2, y: mid - sq / 2, width: sq, height: sq),
                           mint: mint, alpha: alpha * (0.3 + 0.7 * min(1, up / 0.12)))
                for (e, side) in [(up, CGFloat(1)), (down, -1)] {
                    let lit = (1...rows).map { WaveView.ledLit(e, row: $0, of: rows) }
                    let top = lit.lastIndex { $0 > 0.5 }
                    for (k, on) in lit.enumerated() where on > 0.02 {
                        // The outermost lit square a touch brighter: a meter's peak.
                        let shade = on * (k == top ? 1 : 0.78)
                        let y = mid + side * CGFloat(k + 1) * (sq + gap) - sq / 2
                        batch.rect(CGRect(x: x - sq / 2, y: y, width: sq, height: sq), mint: mint, alpha: alpha * shade)
                    }
                }
            }
            marks.draw(cg)
            batch.draw(cg)
        case .waterfall:
            // Five traces, each further back a little higher and to the right,
            // reading older sound. A nearer trace hides what is behind it, by
            // clipping rather than painting over, so the glass stays clear.
            let pitch = (PillStyle.barWidth + PillStyle.barGap) / 2, layers = 5
            let lift = half / 11, reach = 9 * lift
            let fades: [CGFloat] = [1, 0.75, 0.55, 0.38, 0.23], widths: [CGFloat] = [1, 0.75, 0.7, 0.7, 0.65]
            let back = CGFloat(layers - 1) * 2
            guard let range = columns(pitch, inset: 0.5) else { return }
            let top = mid + half + 2
            cg.saveGState()
            cg.setLineJoin(.round)
            for k in 0..<layers {
                let dx = CGFloat(k) * 2, base = mid + (-4.5 + CGFloat(k) * 2.25) * lift
                var pts: [(CGPoint, CGFloat, CGFloat)] = []
                for a in range {
                    let x = CGFloat(a) * pitch - shift
                    guard x + dx <= right - 0.5 else { continue }
                    let tp = taper(x)
                    let older = level(x - CGFloat(k) * 3 * (PillStyle.barWidth + PillStyle.barGap))
                    let p = CGPoint(x: x + dx, y: min(mid + half, base + reach * (1 - 0.1 * CGFloat(k)) * pow(older, 0.7) * tp))
                    let (mint, alpha) = ink((x + dx - start) / span, tp)
                    pts.append((p, mint, alpha * fades[k]))
                }
                guard let first = pts.first, let last = pts.last else { continue }
                WaveView.strokeRuns(cg, pts, color: color, send: send, width: widths[k])
                // Everything further back shows only above this trace.
                if k < layers - 1 {
                    let above = CGMutablePath()
                    above.move(to: CGPoint(x: start - back, y: first.0.y))
                    for (p, _, _) in pts { above.addLine(to: p) }
                    above.addLine(to: CGPoint(x: right + back, y: last.0.y))
                    above.addLine(to: CGPoint(x: right + back, y: top))
                    above.addLine(to: CGPoint(x: start - back, y: top))
                    above.closeSubpath()
                    cg.addPath(above)
                    cg.clip()
                }
            }
            cg.restoreGState()
        case .mosaic:
            for stone in WaveView.mosaic(range: columns(PillStyle.barWidth + PillStyle.barGap, inset: 1.9), shift: shift,
                                         mid: mid, half: half, right: right, level: level, taper: taper) {
                let (mint, alpha) = ink((stone.x - start) / span, taper(stone.x))
                batch.polygon(stone.corners, mint: mint, alpha: alpha * stone.shade)
            }
            batch.draw(cg)
        }
    }

    /// Strokes a line whose shade changes along it, in runs of one shade so
    /// it stays one smooth line where the shade holds.
    static func strokeRuns(_ cg: CGContext, _ pts: [(CGPoint, CGFloat, CGFloat)], color: NSColor, send: NSColor, width: CGFloat) {
        cg.setLineWidth(width)
        // Butt ends: round caps where two runs meet overlap into bright dots.
        cg.setLineCap(.butt)
        var run: [CGPoint] = [], shade: (Int, Int)?
        func flush() {
            if let shade, run.count > 1 {
                let ink = PillStyle.mix(color, send, CGFloat(shade.0) / 24)
                cg.setStrokeColor(ink.withAlphaComponent(ink.alphaComponent * CGFloat(shade.1) / 48).cgColor)
                cg.addLines(between: run)
                cg.strokePath()
            }
        }
        for (p, mint, alpha) in pts {
            let now = (Int((min(1, max(0, mint)) * 24).rounded()), Int((min(1, max(0, alpha)) * 48).rounded()))
            if let s = shade, s != now {
                flush()
                run = [run.last ?? p]
            }
            shade = now
            run.append(p)
        }
        flush()
    }

    /// The whole take, kept part solid and the part to cut dim, the line
    /// between; under it, the words either side of the line.
    private func draw(_ edit: Edit) {
        let h = bounds.height
        // The waveform keeps the pill's own height at the top; the caption takes the rest.
        let waveH = min(h, PillStyle.size.height), mid = h - waveH / 2, maxH = waveH - PillStyle.barPad * 2
        let left = WaveView.editInset, track = WaveView.editTrack(bounds.width)
        // Fractional, so the line glides rather than stepping a pixel or a bar at a time.
        let cutX = left + track * edit.position
        if look.wave != .bars, let cg = NSGraphicsContext.current?.cgContext {
            // The take in the pill's own style: kept part solid, the part to cut dim.
            let step = WaveView.barWidth + WaveView.barGap, levels = edit.bars
            let right = left + CGFloat(levels.count) * step
            func level(_ x: CGFloat) -> CGFloat {
                let p = (x - left) / step
                guard p >= 0, !levels.isEmpty else { return 0 }
                let i = min(levels.count - 1, Int(p)), t = Float(p - CGFloat(i))
                let a = levels[i], b = levels[min(levels.count - 1, i + 1)]
                return CGFloat(a + (b - a) * t)
            }
            let color = editInk, send = look.colors.color(\.sendArmed)
            for (rect, alpha) in [(NSRect(x: 0, y: 0, width: cutX, height: h), 0.92),
                                  (NSRect(x: cutX, y: 0, width: bounds.width - cutX, height: h), 0.22)] {
                cg.saveGState()
                cg.clip(to: rect)
                cg.setAlpha(alpha)
                strip(cg, start: left, right: right, mid: mid, half: maxH / 2, shift: 0, color: color, send: send,
                      level: level, taper: { _ in 1 }, ink: { _, _ in (0, 1) })
                cg.restoreGState()
            }
        } else {
            drawEditBars(edit, left: left, mid: mid, maxH: maxH, cutX: cutX, h: h)
        }
        drawCut(edit, cutX: cutX, mid: mid, waveH: waveH, h: h)
    }

    /// The take as bars, as the pill drew it before it had styles.
    private func drawEditBars(_ edit: Edit, left: CGFloat, mid: CGFloat, maxH: CGFloat, cutX: CGFloat, h: CGFloat) {
        let w = WaveView.barWidth, step = w + WaveView.barGap
        let bars = NSBezierPath()
        for (i, level) in edit.bars.enumerated() {
            let x = left + CGFloat(i) * step
            let bh = w + (maxH - w) * CGFloat(level)
            bars.append(NSBezierPath(roundedRect: NSRect(x: x, y: mid - bh / 2, width: w, height: bh),
                                     xRadius: w / 2, yRadius: w / 2))
        }
        // Solid left of the line and dim right of it, splitting a bar the line crosses.
        for (rect, alpha) in [(NSRect(x: 0, y: 0, width: cutX, height: h), 0.92),
                              (NSRect(x: cutX, y: 0, width: bounds.width - cutX, height: h), 0.22)] {
            NSGraphicsContext.saveGraphicsState()
            rect.clip()
            editInk.withAlphaComponent(alpha).setFill()
            bars.fill()
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    /// The cut line, the seconds to cut and the caption.
    private func drawCut(_ edit: Edit, cutX: CGFloat, mid: CGFloat, waveH: CGFloat, h: CGFloat) {
        // The cut line in the recording light's coral, with a bead on top for
        // the fingers to follow. It marks the waveform only: the words below
        // hold still, so it stops short of them.
        let top = h - 6, bottom: CGFloat = h - waveH + 5
        look.colors.color(\.recording).setFill()
        NSBezierPath(roundedRect: NSRect(x: cutX - 0.6, y: bottom, width: 1.2, height: top - bottom), xRadius: 0.6, yRadius: 0.6).fill()
        NSBezierPath(ovalIn: NSRect(x: cutX - 2.5, y: top - 4.5, width: 5, height: 5)).fill()

        if edit.cut < edit.end {
            let seconds = Double(edit.end - edit.cut) / Recorder.targetRate
            let label = NSAttributedString(string: String(format: "−%.1fs", seconds), attributes: textAttributes(
                PillStyle.labelFont, bare ? bareInk.withAlphaComponent(0.7) : PillStyle.secondaryText))
            let size = label.size()
            label.draw(at: NSPoint(x: bounds.width - WaveView.editInset - size.width, y: mid - size.height / 2))
        }
        if h > waveH { drawCaption(edit, height: h - waveH) }
    }

    /// Words to be cut: present but plainly set aside.
    static let cutText = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.4)

    /// The take's colour mid-rewind: the pill's waveform colour, or the bird's over it.
    private var editInk: NSColor { bare ? bareInk : look.colors.color(\.waveform) }
    private var keptText: NSColor { bare ? bareInk : PillStyle.primaryText }
    private var setAsideText: NSColor { bare ? bareInk.withAlphaComponent(0.35) : WaveView.cutText }

    /// Text over the glass as it is; with no glass behind it (over the bird), a soft
    /// shadow as the bird's clock has, so it reads on what is under it.
    private func textAttributes(_ font: NSFont, _ color: NSColor) -> [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if bare {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(bareWhite ? 0.18 : 0.08)
            shadow.shadowBlurRadius = 3
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            a[.shadow] = shadow
        }
        return a
    }

    /// The rewind's words, in the pill's font (`pillFont`).
    static var captionFont: NSFont { PillStyle.font(size: 11.5, weight: .regular) }
    static let captionSpace: CGFloat = 3.5
    /// A long caption slides to keep this much of the kept words in view.
    static let captionLead: CGFloat = 110

    /// The words said, in a row `height` tall at the bottom, ending under the
    /// end of the take. The row holds still as the line moves: the words the
    /// cut takes turn grey where they are. Only a row too long to fit slides,
    /// and only once the cut has gone back past its visible part.
    private func drawCaption(_ edit: Edit, height: CGFloat) {
        let font = WaveView.captionFont
        let y = ((height - font.capHeight) / 2 + font.descender).rounded()
        let left = WaveView.editInset, right = left + WaveView.editTrack(bounds.width)
        guard let words = edit.words, let caption = edit.caption else {
            let dots = NSAttributedString(string: "…", attributes: textAttributes(font, setAsideText))
            dots.draw(at: NSPoint(x: right - dots.size().width, y: y))
            return
        }
        let origin = caption.origin(line: edit.line, left: left, right: right, lead: WaveView.captionLead)
        let kept = edit.keptWords
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        NSGraphicsContext.saveGraphicsState()
        NSRect(x: left, y: 0, width: right - left, height: height).clip()
        defer { NSGraphicsContext.restoreGraphicsState() }
        cg.beginTransparencyLayer(auxiliaryInfo: nil)
        // Made once a draw, not once a word.
        let keptStyle = textAttributes(font, keptText), asideStyle = textAttributes(font, setAsideText)
        let since = frozenNow == nil ? edit.wordsAt.map { Date().timeIntervalSince($0) } ?? .infinity : .infinity
        for (i, word) in words.enumerated() {
            let x = origin + caption.starts[i]
            guard x + caption.widths[i] > left else { continue }
            guard x < right else { break }
            // In one after another from the end, the words nearest the line first.
            let a = reduceMotion ? 1 : WaveView.easeOut((since - WaveView.wordStagger * Double(words.count - 1 - i)) / WaveView.wordFade)
            guard a > 0 else { continue }
            var style = i < kept ? keptStyle : asideStyle
            if a < 1, let c = style[.foregroundColor] as? NSColor { style[.foregroundColor] = c.withAlphaComponent(c.alphaComponent * a) }
            NSAttributedString(string: word.text, attributes: style).draw(at: NSPoint(x: x, y: y))
        }
        // Words running off either end fade out rather than being clipped.
        let fade: CGFloat = 28
        let before = min(1, max(0, (left - origin) / fade)), after = min(1, max(0, (origin + caption.width - right) / fade))
        cg.setBlendMode(.destinationOut)
        if before > 0 {
            NSGradient(starting: NSColor.black.withAlphaComponent(before), ending: .clear)?
                .draw(in: NSRect(x: left, y: 0, width: fade, height: height), angle: 0)
        }
        if after > 0 {
            NSGradient(starting: .clear, ending: NSColor.black.withAlphaComponent(after))?
                .draw(in: NSRect(x: right - fade, y: 0, width: fade, height: height), angle: 0)
        }
        cg.endTransparencyLayer()
    }
}


/// The recording bird's time or note, behind it by its tail (`Indicator.updateBirdLine`).
final class BirdLinePanel {
    /// From the bird's centre back to where the words end, and down to their middle,
    /// in the bird's dots: under the wing, clear of the tail by more than the bird
    /// leans toward the pointer (`BirdMotion.Hover.most`).
    static let behindTail: CGFloat = 8.6, tailHeight: CGFloat = 9.2
    let panel: NSPanel
    private let view = LineView()

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = view
    }

    /// `line` at the origin `place` gives for its size.
    func show(_ line: (text: NSAttributedString, keycap: Bool, colour: NSColor, alpha: CGFloat), place: (NSSize) -> NSPoint, alpha: CGFloat) {
        let size = LineView.size(line.text, keycap: line.keycap)
        let o = place(size)
        let frame = NSRect(x: o.x.rounded(), y: o.y.rounded(), width: size.width, height: size.height)
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        view.frame = NSRect(origin: .zero, size: size)
        if view.text != line.text || view.keycap != line.keycap || view.colour != line.colour {
            view.text = line.text; view.keycap = line.keycap; view.colour = line.colour
            view.needsDisplay = true
        }
        panel.alphaValue = alpha
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func hide() {
        if panel.isVisible { panel.orderOut(nil) }
    }

    final class LineView: NSView {
        var text = NSAttributedString()
        var keycap = false
        var colour = NSColor.white
        static let keyPad = NSSize(width: 4, height: 1)

        static func size(_ text: NSAttributedString, keycap: Bool) -> NSSize {
            let s = text.size()
            // Room for the shadow, and for a keycap's outline.
            let pad = keycap ? keyPad : .zero
            return NSSize(width: ceil(s.width + 2 * pad.width) + 4, height: ceil(s.height + 2 * pad.height) + 4)
        }

        override func draw(_ dirtyRect: NSRect) {
            let s = text.size()
            let at = NSPoint(x: bounds.width - 2 - s.width - (keycap ? LineView.keyPad.width : 0), y: (bounds.height - s.height) / 2)
            if keycap {
                // Outlined, as a key: Escape again cancels.
                let face = NSRect(x: at.x - LineView.keyPad.width, y: at.y - LineView.keyPad.height,
                                  width: s.width + 2 * LineView.keyPad.width, height: s.height + 2 * LineView.keyPad.height)
                colour.setStroke()
                let key = NSBezierPath(roundedRect: face.insetBy(dx: 0.5, dy: 0.5), xRadius: 3.5, yRadius: 3.5)
                key.lineWidth = 1
                key.stroke()
            }
            text.draw(at: at)
        }
    }
}
