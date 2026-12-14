import AppKit

/// Floating pill: a status dot and a scrolling waveform of the live input
/// level, with a short label beside the dot when the state needs one.
/// Draggable, on every Space, never takes focus. It redraws only while
/// something moves (`PillClock.tick`): a still pill costs nothing.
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
    /// `sendArmed`: Return follows the paste. `copied`: focus moved, so the
    /// text was copied instead of pasted.
    enum Mode { case recording, armed, ending, micIssue, transcribing, nothing, sendArmed, copied }

    private let panel: NSPanel
    private let wave = WaveView()
    private var timer: Timer?
    /// What `timer` does, so a reschedule that wants the same keeps it.
    private var running: PillClock.Tick = .idle
    /// Read on the audio thread: whether a level has to wake the timer.
    private var framesRunning = false
    private var shown = false
    /// When the pill entered its current mode.
    private var since = Date()
    /// The accessibility label last set.
    private var spoken = ""
    private var placing = false
    private static let size = NSSize(width: 220, height: 44)
    private static let editWidth: CGFloat = 460
    /// Mid-rewind the pill grows a caption row under the waveform.
    private static let editHeight: CGFloat = 70
    private static let originKey = "indicatorOrigin"
    /// The cut is made this long after the fingers let go.
    static let graceSeconds = 0.9

    /// The take so far, for a rewind. nil: no rewinding.
    var recorded: (() -> [Float])?
    /// What was said up to a sample, word by word, for the rewind's caption.
    var transcript: ((_ end: Int, _ completion: @escaping ([Rewind.Word]) -> Void) -> Void)?
    /// Counts rewinds, so a caption that arrives late lands on its own.
    private var rewindCount = 0
    /// A rewind was made: drop samples `cut..<end` of the take.
    var onRewind: ((_ cut: Int, _ end: Int) -> Void)?
    private var graceTimer: Timer?
    /// The pill's frame before it widened for a rewind.
    private var collapsedFrame: NSRect?

    /// Anchor used when the pill has not been dragged.
    var position: Config.IndicatorPosition = .bottom {
        didSet { if position != oldValue { Indicator.savedOrigin = nil } }
    }
    var margin: CGFloat = 14

    init() {
        let p = NSPanel(
            contentRect: NSRect(origin: .zero, size: Indicator.size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.level = .statusBar
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.ignoresMouseEvents = false
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false
        p.isFloatingPanel = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        p.alphaValue = 0

        let blur = NSVisualEffectView(frame: NSRect(origin: .zero, size: Indicator.size))
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = Indicator.size.height / 2
        blur.layer?.masksToBounds = true
        wave.frame = blur.bounds
        wave.autoresizingMask = [.width, .height]
        blur.addSubview(wave)
        p.contentView = blur
        panel = p
        wave.onScroll = { [weak self] dx in self?.scrolled(dx) }
        wave.onHold = { [weak self] held in self?.held(held) }
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: p, queue: .main) { [weak self] _ in
            guard let self, !self.placing, self.panel.alphaValue > 0 else { return }
            Indicator.savedOrigin = self.panel.frame.origin
        }
    }

    /// Origin left by the last drag, if any.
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
        didSet { if mode != oldValue { enter() } }
    }

    /// When the safety stop comes, counted down in `.ending`. nil: no countdown.
    var endsAt: Date? {
        didSet { wave.endsAt = endsAt; changed(realign: true) }
    }

    /// Shown in `.micIssue` in place of `PillClock.noInput`.
    var note: String? {
        didSet { wave.note = note; changed(realign: false) }
    }

    func show(_ mode: Mode) {
        endRewind(apply: false)
        wave.reset()
        shown = true
        // A new mode enters itself; the same one starts its clock over here.
        if self.mode == mode { enter() } else { self.mode = mode }
        place()
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            panel.animator().alphaValue = 1
        }
    }

    /// Feed a linear RMS level (0...1) from the audio thread or main.
    func push(level: Float) {
        wave.target = level
        // A still pill has no timer; the first audible level starts it.
        guard !framesRunning, WaveView.normalize(level) > 0 else { return }
        DispatchQueue.main.async { [weak self] in self?.reschedule() }
    }

    func hide() {
        endRewind(apply: false)
        shown = false
        stopTimer()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: { [panel] in
            if panel.alphaValue == 0 { panel.orderOut(nil) }
        })
    }

    // MARK: Redraw

    /// The mode changed, or the pill was shown: its clock starts over.
    private func enter() {
        since = Date()
        wave.mode = mode
        wave.since = since
        if mode == .transcribing { wave.startSweep() }
        changed(realign: true)
    }

    /// Something drawn changed outside a tick.
    private func changed(realign: Bool) {
        wave.needsDisplay = true
        speak()
        reschedule(realign: realign)
    }

    /// One timer fire: move what moves, then check the timer is still wanted.
    private func step() {
        // A still waveform under a countdown: only the label changes.
        if !wave.tick(), mode == .ending, endsAt != nil { wave.needsDisplay = true }
        speak()
        reschedule()
    }

    /// Keeps the timer to what `PillClock.tick` wants now. `realign` restarts
    /// a countdown so it turns over on the second.
    private func reschedule(realign: Bool = false) {
        guard shown else { return stopTimer() }
        let want = PillClock.tick(mode, elapsed: Date().timeIntervalSince(since), moving: wave.moving,
                                  remaining: endsAt?.timeIntervalSinceNow)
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
        case (.wake(let after), _):
            start(every: nil, first: after)
        }
        running = want
        framesRunning = want == .frames
    }

    /// `every`: nil fires once.
    private func start(every interval: TimeInterval?, first: TimeInterval) {
        timer?.invalidate()
        let t = Timer(fire: Date().addingTimeInterval(first), interval: interval ?? 0,
                      repeats: interval != nil) { [weak self] _ in self?.step() }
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

    /// `dx`: points the fingers moved, left negative.
    private func scrolled(_ dx: CGFloat) {
        if !rewinding {
            guard dx < 0, [.recording, .armed, .ending, .micIssue].contains(mode), let recorded else { return }
            let pcm = recorded()
            let rate = Int(Recorder.targetRate)
            guard pcm.count >= rate else { return }
            wave.edit = WaveView.Edit(pcm, stops: Rewind.stops(pcm, rate: rate), bars: WaveView.editBars(Indicator.editWidth))
            resize(to: NSSize(width: Indicator.editWidth, height: Indicator.editHeight))
            rewindCount += 1
            let count = rewindCount
            transcript?(pcm.count) { [weak self] words in
                guard let self, self.rewindCount == count, self.wave.edit != nil else { return }
                self.wave.edit?.words = words
                self.wave.needsDisplay = true
            }
        }
        wave.edit?.scrub(dx, width: WaveView.editTrack(wave.bounds.width))
        wave.needsDisplay = true
    }

    /// Fingers or the button down (true) hold the rewind open; let go, the
    /// cut is made `graceSeconds` later unless they come back.
    private func held(_ held: Bool) {
        graceTimer?.invalidate()
        guard rewinding, !held else { return }
        graceTimer = Timer.scheduledTimer(withTimeInterval: Indicator.graceSeconds, repeats: false) { [weak self] _ in
            self?.endRewind(apply: true)
        }
    }

    /// Closes a rewind in progress; with `apply`, makes its cut.
    func endRewind(apply: Bool) {
        graceTimer?.invalidate()
        guard let edit = wave.edit else { return }
        wave.edit = nil
        wave.needsDisplay = true
        if let frame = collapsedFrame { resize(to: frame.size) }
        if apply, edit.cut < edit.end { onRewind?(edit.cut, edit.end) }
    }

    /// Grows or shrinks the pill about its middle and its bottom edge, kept on its screen.
    private func resize(to size: NSSize) {
        let old = panel.frame
        if collapsedFrame == nil { collapsedFrame = old }
        var frame = NSRect(x: old.midX - size.width / 2, y: old.minY, width: size.width, height: size.height)
        if size == collapsedFrame?.size, let c = collapsedFrame {
            frame = c
            collapsedFrame = nil
        } else if let screen = panel.screen?.visibleFrame {
            frame.origin.x = min(max(frame.minX, screen.minX), screen.maxX - size.width)
            frame.origin.y = min(max(frame.minY, screen.minY), screen.maxY - size.height)
        }
        placing = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            panel.animator().setFrame(frame, display: true)
        }, completionHandler: { [weak self] in self?.placing = false })
    }

    /// The dragged spot if it is still on some screen, else the configured
    /// anchor on the screen under the pointer.
    private func place() {
        placing = true
        defer { placing = false }
        if let saved = Indicator.savedOrigin,
           NSScreen.screens.contains(where: { $0.visibleFrame.insetBy(dx: -Indicator.size.width / 2, dy: 0).contains(saved) }) {
            panel.setFrameOrigin(saved)
            return
        }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let screen else { return }
        let f = screen.visibleFrame
        let w = Indicator.size.width, h = Indicator.size.height, m = margin
        let x: CGFloat, y: CGFloat
        switch position {
        case .bottom:      x = f.midX - w / 2;  y = f.minY + m
        case .top:         x = f.midX - w / 2;  y = f.maxY - h - m
        case .topLeft:     x = f.minX + m;      y = f.maxY - h - m
        case .topRight:    x = f.maxX - w - m;  y = f.maxY - h - m
        case .bottomLeft:  x = f.minX + m;      y = f.minY + m
        case .bottomRight: x = f.maxX - w - m;  y = f.minY + m
        }
        panel.setFrameOrigin(NSPoint(x: x, y: y))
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
        /// Once, after this long, to look again.
        case wake(after: TimeInterval)
    }

    static let frame: TimeInterval = 1.0 / 30
    /// A decode this quick keeps the frozen wave still: no sweep flashes by.
    static let settle: TimeInterval = 0.15
    /// A decode this slow shows its elapsed seconds, so it is visibly alive.
    static let slow: TimeInterval = 0.6
    /// After `settle`, the frozen wave dims to `dimAlpha` over this long.
    static let dimSeconds: TimeInterval = 0.2
    static let dimAlpha: CGFloat = 0.3

    static let escAgain = "Esc again"
    static let noInput = "No input"
    static let noSpeech = "No speech"
    static let copied = "Copied"
    static let send = "⏎"

    /// How the pill should redraw. `moving`: the waveform has something to
    /// animate (an audible level, or bars not yet flat). `remaining`: seconds
    /// to `endsAt`.
    static func tick(_ mode: Indicator.Mode, elapsed: TimeInterval, moving: Bool, remaining: TimeInterval?) -> Tick {
        switch mode {
        case .recording, .armed, .micIssue, .nothing:
            return moving ? .frames : .idle
        case .ending:
            if moving { return .frames }
            guard let remaining, remaining > 0 else { return .idle }
            return .countdown(first: untilTurnover(remaining))
        case .transcribing:
            return elapsed < settle ? .wake(after: settle - elapsed) : .frames
        case .sendArmed, .copied:
            return .idle
        }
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

    /// Whole seconds of a slow decode, at least 1: "1s", "2s".
    static func elapsed(_ seconds: TimeInterval) -> String { "\(max(1, Int(seconds)))s" }

    /// The text drawn beside the dot; nil draws only the waveform.
    static func label(_ mode: Indicator.Mode, elapsed: TimeInterval, remaining: TimeInterval?, note: String?) -> String? {
        switch mode {
        case .recording: return nil
        case .armed: return escAgain
        case .ending: return remaining.map(countdown)
        case .micIssue: return note ?? noInput
        case .transcribing: return elapsed >= slow ? self.elapsed(elapsed) : nil
        case .nothing: return noSpeech
        case .sendArmed: return send
        case .copied: return copied
        }
    }

    /// The pill's accessibility label.
    static func spoken(_ mode: Indicator.Mode, elapsed: TimeInterval, remaining: TimeInterval?, note: String?) -> String {
        switch mode {
        case .recording: return "Recording"
        case .armed: return "Press Escape again to cancel"
        case .ending: return remaining.map { "Stops in \(countdown($0))" } ?? "Stopping soon"
        case .micIssue: return note ?? noInput
        case .transcribing: return "Transcribing"
        case .nothing: return noSpeech
        case .sendArmed: return "Will send"
        case .copied: return copied
        }
    }

    /// The frozen wave's alpha in a decode: full while it settles, then
    /// dimming to `dimAlpha` as the sweep starts.
    static func dim(_ elapsed: TimeInterval) -> CGFloat {
        let t = min(1, max(0, (elapsed - settle) / dimSeconds))
        return 1 - (1 - dimAlpha) * CGFloat(t)
    }
}

/// Draws the dot, the label and the bars. Levels enter on the right and
/// scroll left. Mid-rewind it draws the whole take instead, with the cut line.
final class WaveView: NSView {
    var mode: Indicator.Mode = .recording
    /// When `mode` began, for the decode's settle and elapsed time.
    var since = Date()
    var endsAt: Date?
    var note: String?
    /// Fingers moved this many points (left negative) on a swipe over it.
    var onScroll: ((CGFloat) -> Void)?
    /// Fingers on the trackpad, a swipe coasting or the button down (true),
    /// or all let go.
    var onHold: ((Bool) -> Void)?
    /// The rewind in progress.
    var edit: Edit?

    struct Edit {
        /// Level of each bar of the take, 0...1.
        let bars: [Float]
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
        var words: [Rewind.Word]?
        /// The sample under the line.
        var line: Int { Int(position * CGFloat(end)) }
        /// Where a cut at the line lands (`Rewind.snap`), worked out once it is made.
        var cut: Int {
            position >= 1 ? end
                : Rewind.snap(line, stops: stops, levels: levels, frame: frame, rate: Int(Recorder.targetRate))
        }

        init(_ pcm: [Float], stops: [Int], bars count: Int) {
            end = pcm.count
            self.stops = stops
            frame = Int(Silence.frameSeconds * Recorder.targetRate)
            levels = Silence.levels(pcm[...], frame: frame)
            let per = max(1, pcm.count / max(1, count))
            bars = (0..<count).map { b in
                let from = min(pcm.count, b * per), to = min(pcm.count, from + per)
                return WaveView.normalize(Silence.level(pcm[from..<to]))
            }
        }

        /// Moves the line by `dx` points on a track `width` points wide.
        mutating func scrub(_ dx: CGFloat, width: CGFloat) {
            position = min(1, max(0, position + dx / max(1, width)))
        }
    }

    static let barWidth: CGFloat = 2, barGap: CGFloat = 1.5
    private static let editInset: CGFloat = 16, labelWidth: CGFloat = 44
    /// The width of the bars mid-rewind, in a view `width` wide.
    static func editTrack(_ width: CGFloat) -> CGFloat { width - editInset * 2 - labelWidth }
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
    private let bars = 40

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
    }

    /// The highlight starts off the left end and sweeps in.
    func startSweep() { phase = -0.6 }

    private var flat: Bool { current == 0 && history.allSatisfy { $0 == 0 } }

    /// Whether a tick would change anything drawn.
    var moving: Bool {
        switch mode {
        case .recording, .armed, .ending, .micIssue: return !flat || WaveView.normalize(target) > 0
        case .nothing: return !flat
        case .transcribing: return true
        case .sendArmed, .copied: return false
        }
    }

    /// Advances one frame. false: nothing changed, so nothing is redrawn.
    @discardableResult
    func tick() -> Bool {
        switch mode {
        case .recording, .armed, .ending, .micIssue:
            // Fast attack, slow release, then scroll.
            let t = WaveView.normalize(target)
            if t == 0, flat { return false }
            current = t > current ? t : max(t, current * 0.82)
            if current < 0.01 { current = t }
            history.removeFirst()
            history.append(current)
        case .transcribing:
            phase += 0.045
            if phase > 1.6 { phase = -0.6 }
        case .nothing:
            // Flatten what was drawn.
            guard !flat else { return false }
            current = 0
            history = history.map { $0 < 0.01 ? 0 : $0 * 0.8 }
        case .sendArmed, .copied:
            return false
        }
        // Mid-rewind the take is drawn instead; the waveform carries on unseen.
        if edit == nil { needsDisplay = true }
        return true
    }

    /// Map RMS to 0...1 on a dB scale so quiet speech still moves.
    static func normalize(_ rms: Float) -> Float {
        guard rms > 0 else { return 0 }
        let db = 20 * log10(rms)
        return min(1, max(0, (db + 50) / 40))
    }

    override func draw(_ dirtyRect: NSRect) {
        if let edit { return draw(edit) }
        let h = bounds.height
        let now = Date()
        let elapsed = now.timeIntervalSince(since)
        let dotColor: NSColor
        let barColor: NSColor
        var textColor = NSColor.labelColor
        switch mode {
        case .recording: dotColor = .systemRed; barColor = .labelColor
        case .armed: dotColor = .systemYellow; barColor = .systemYellow
        case .ending: dotColor = .systemPurple; barColor = .systemPurple
        case .micIssue: dotColor = .systemOrange; barColor = .secondaryLabelColor
        case .transcribing: dotColor = .systemOrange; barColor = .labelColor; textColor = .secondaryLabelColor
        case .nothing: dotColor = .systemGray; barColor = .systemGray; textColor = .secondaryLabelColor
        case .sendArmed: dotColor = .systemGreen; barColor = .labelColor
        case .copied: dotColor = .controlAccentColor; barColor = .labelColor
        }

        let dotR: CGFloat = 4.5
        dotColor.setFill()
        NSBezierPath(ovalIn: NSRect(x: 16, y: h / 2 - dotR, width: dotR * 2, height: dotR * 2)).fill()

        // A label sits right of the dot; the bars give way to it from the left.
        var start: CGFloat = 34
        if let text = PillClock.label(mode, elapsed: elapsed, remaining: endsAt?.timeIntervalSince(now), note: note) {
            let font = mode == .sendArmed ? NSFont.systemFont(ofSize: 15, weight: .semibold)
                : NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            let label = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: textColor])
            let size = label.size()
            label.draw(at: NSPoint(x: 31, y: (h - size.height) / 2))
            start = 31 + size.width + 8
        }

        let left: CGFloat = 34, right = bounds.width - 16
        let gap: CGFloat = 1.5
        let w = (right - left - gap * CGFloat(bars - 1)) / CGFloat(bars)
        let maxH = h - 18
        let base: CGFloat
        switch mode {
        case .transcribing: base = PillClock.dim(elapsed)
        case .sendArmed, .copied: base = PillClock.dimAlpha
        default: base = 1
        }
        let sweeping = mode == .transcribing && elapsed >= PillClock.settle
        for (i, level) in history.enumerated() {
            let x = left + CGFloat(i) * (w + gap)
            guard x >= start else { continue }
            let bh = max(2, CGFloat(level) * maxH)
            var alpha = base
            if sweeping {
                // Dim the frozen waveform and sweep a highlight across it.
                let d = abs(CGFloat(i) / CGFloat(bars) - phase)
                alpha = base + (1 - base) * max(0, 1 - d * 6)
            }
            barColor.withAlphaComponent(alpha).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: h / 2 - bh / 2, width: w, height: bh),
                         xRadius: w / 2, yRadius: w / 2).fill()
        }
    }

    /// The whole take, kept part solid and the part to cut dim, the line
    /// between; under it, the words either side of the line.
    private func draw(_ edit: Edit) {
        let h = bounds.height
        // The waveform keeps the pill's own height at the top; the caption takes the rest.
        let waveH = min(h, 44), mid = h - waveH / 2, maxH = waveH - 18
        let left = WaveView.editInset, track = WaveView.editTrack(bounds.width)
        // Fractional, so the line glides rather than stepping a pixel or a bar at a time.
        let cutX = left + track * edit.position
        let step = WaveView.barWidth + WaveView.barGap
        let bars = NSBezierPath()
        for (i, level) in edit.bars.enumerated() {
            let x = left + CGFloat(i) * step
            let bh = max(2, CGFloat(level) * maxH)
            bars.append(NSBezierPath(roundedRect: NSRect(x: x, y: mid - bh / 2, width: WaveView.barWidth, height: bh),
                                     xRadius: 1, yRadius: 1))
        }
        // Solid left of the line and dim right of it, splitting a bar the line crosses.
        for (rect, alpha) in [(NSRect(x: 0, y: 0, width: cutX, height: h), 1.0),
                              (NSRect(x: cutX, y: 0, width: bounds.width - cutX, height: h), 0.25)] {
            NSGraphicsContext.saveGraphicsState()
            rect.clip()
            NSColor.labelColor.withAlphaComponent(alpha).setFill()
            bars.fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        NSColor.systemRed.setFill()
        NSBezierPath(roundedRect: NSRect(x: cutX - 1, y: 6, width: 2, height: h - 12), xRadius: 1, yRadius: 1).fill()

        if edit.line < edit.end {
            let seconds = Double(edit.end - edit.line) / Recorder.targetRate
            let label = NSAttributedString(string: String(format: "−%.1fs", seconds), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor,
            ])
            let size = label.size()
            label.draw(at: NSPoint(x: bounds.width - WaveView.editInset - size.width, y: mid - size.height / 2))
        }
        if h > waveH { drawCaption(edit, at: cutX, height: h - waveH) }
    }

    /// The words kept, ending at the line, and the words to cut, starting
    /// there, in a row `height` tall at the bottom.
    private func drawCaption(_ edit: Edit, at x: CGFloat, height: CGFloat) {
        let font = NSFont.systemFont(ofSize: 12)
        let y = (height - font.ascender + font.descender) / 2 + 2
        let gap: CGFloat = 5
        NSGraphicsContext.saveGraphicsState()
        NSRect(x: WaveView.editInset, y: 0, width: bounds.width - WaveView.editInset * 2, height: height).clip()
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let words = edit.words else {
            NSAttributedString(string: "…", attributes: [.font: font, .foregroundColor: NSColor.tertiaryLabelColor])
                .draw(at: NSPoint(x: x + gap, y: y))
            return
        }
        // A word is kept when most of it is left of the line.
        let split = words.firstIndex { ($0.start + $0.end) / 2 >= edit.line } ?? words.count
        let kept = NSAttributedString(string: words[max(0, split - 30)..<split].map(\.text).joined(separator: " "),
                                      attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        let cut = NSAttributedString(string: words[split..<min(words.count, split + 30)].map(\.text).joined(separator: " "),
                                     attributes: [.font: font, .foregroundColor: NSColor.tertiaryLabelColor])
        guard let cg = NSGraphicsContext.current?.cgContext else { return }
        cg.beginTransparencyLayer(auxiliaryInfo: nil)
        kept.draw(at: NSPoint(x: x - gap - kept.size().width, y: y))
        cut.draw(at: NSPoint(x: x + gap, y: y))
        // Fade the words out toward the pill's ends rather than clipping them.
        cg.setBlendMode(.destinationOut)
        let fade: CGFloat = 28, inset = WaveView.editInset
        NSGradient(starting: .black, ending: .clear)?
            .draw(in: NSRect(x: inset, y: 0, width: fade, height: height), angle: 0)
        NSGradient(starting: .clear, ending: .black)?
            .draw(in: NSRect(x: bounds.width - inset - fade, y: 0, width: fade, height: height), angle: 0)
        cg.endTransparencyLayer()
    }
}
