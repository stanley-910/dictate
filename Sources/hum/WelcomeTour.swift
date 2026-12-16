import AppKit

/// The first-launch tour: Gaz, the recording bird, says one line at a time in a
/// speech bubble beside a small practice window, and has you dictate, cancel and
/// rewind once each. Shown once on a new install, and from the menu bar's Welcome
/// Tour. While a take runs the real recording bird stands where Gaz was
/// (`Indicator.tourHome`), so it reads as one bird.
final class WelcomeTour: NSObject, NSWindowDelegate {
    enum Step: Equatable { case hello, yourTurn, listening, landed, cancelLesson, rewindLesson, goodbye, done }
    /// What happens: the tour's own timing and buttons, and the takes it watches.
    enum Event: Equatable { case helloSaid, started, delivered, cancelled, nothingHeard, next, skip, idle }

    /// The step after `step` on `event`, and Gaz's line for it (nil: say nothing new).
    /// `key` is the start key as macOS writes it ("⌃ Space").
    static func after(_ step: Step, _ event: Event, key: String) -> (step: Step, line: String?) {
        switch (step, event) {
        case (.goodbye, _), (.done, _): return (step, nil)
        case (_, .skip): return (.goodbye, Line.goodbye)
        case (.hello, .helloSaid): return (.yourTurn, Line.yourTurn(key))
        case (.yourTurn, .idle): return (.yourTurn, Line.whenReady)
        case (.yourTurn, .started): return (.listening, Line.listening(key))
        case (.listening, .delivered), (.yourTurn, .delivered): return (.landed, Line.landed)
        case (.listening, .nothingHeard), (.yourTurn, .nothingHeard): return (.yourTurn, Line.nothingHeard)
        case (.listening, .cancelled): return (.yourTurn, Line.yourTurn(key))
        case (.landed, .next): return (.cancelLesson, Line.cancelLesson)
        case (.cancelLesson, .cancelled): return (.rewindLesson, Line.cancelDone)
        case (.cancelLesson, .delivered): return (.cancelLesson, Line.thatWorksToo)
        case (.cancelLesson, .next): return (.rewindLesson, Line.rewindLesson)
        case (.rewindLesson, .delivered): return (.rewindLesson, Line.rewindDone)
        case (.rewindLesson, .next): return (.goodbye, Line.goodbye)
        case (_, .nothingHeard): return (step, Line.nothingHeard)
        default: return (step, nil)
        }
    }

    enum Line {
        static let hello = "Hi! I’m Gaz. Welcome to Hum."
        static func yourTurn(_ key: String) -> String { "Press \(key) and say anything." }
        static let whenReady = "Whenever you’re ready."
        static func listening(_ key: String) -> String { "I’m listening. Press \(key) again when you’re done." }
        static let landed = "That’s it. It goes wherever your cursor is."
        static let nothingHeard = "I didn’t catch that. Try again, a little closer."
        static let cancelLesson = "Changed your mind? Start again, then press esc or tap ⌃ twice."
        static let cancelDone = "Gone. Nothing was typed. Last one: while you talk, scroll on me to take words back."
        static let thatWorksToo = "That works too. Try once more and cancel it this time."
        static let rewindLesson = "Said it wrong? While you talk, scroll on me to take words back."
        static let rewindDone = "Only what’s left gets typed."
        static let goodbye = "I’ll show up whenever you talk. Everything else is in the menu bar."
    }

    private(set) var step: Step = .done
    private let key: String
    private let gaz = RecordingBird()
    private let bubble = SpeechBubble()
    private var window: NSWindow?
    private var field: NSTextView?
    private var nextButton: NSButton?
    private var timers: [Timer] = []
    private var recording = false
    /// Where Gaz stands, and the real bird during a take.
    private(set) var home: (point: CGPoint, screen: NSScreen?)?
    /// The tour is over (finished, skipped or closed).
    var onEnd: (() -> Void)?

    init(key: String) {
        self.key = key
        super.init()
        gaz.showsClock = false
        gaz.onMove = { [weak self] frame in
            guard let self, !self.recording, let frame else { return }
            self.bubble.follow(frame, facing: self.gaz.facing)
        }
    }

    func start() {
        guard step == .done else { return }
        openWindow()
        step = .hello
        log("welcome tour started")
        showGaz()
        say(Line.hello)
        after(2.6) { [weak self] in self?.handle(.helloSaid) }
    }

    // MARK: what the app reports

    func recordingStarted() {
        guard step != .done else { return }
        cancelTimers()
        recording = true
        gaz.hide(.landed)
        if step == .yourTurn || step == .hello { step = .yourTurn; handle(.started) }
        // While they talk, the line steps out of the way.
        after(3.5) { [weak self] in if self?.recording == true { self?.bubble.hide() } }
    }

    func delivered() { finishedTake(.delivered, gazBackAfter: 1.4) }
    func cancelled() { finishedTake(.cancelled, gazBackAfter: 0.5) }
    func nothingHeard() { finishedTake(.nothingHeard, gazBackAfter: 0.9) }

    /// The real bird's window while a take runs: the bubble stays by it.
    func realBirdMoved(_ frame: NSRect?) {
        guard recording, let frame else { return }
        // It stands where Gaz stood, so it faces the same way.
        bubble.follow(frame, facing: gaz.facing)
    }

    private func finishedTake(_ event: Event, gazBackAfter seconds: TimeInterval) {
        guard step != .done, recording else { return }
        recording = false
        bubble.hide()
        after(seconds) { [weak self] in
            guard let self, !self.recording, self.step != .done else { return }
            self.showGaz()
            self.handle(event)
        }
    }

    // MARK: steps

    private func handle(_ event: Event) {
        let (next, line) = WelcomeTour.after(step, event, key: key)
        step = next
        if let line { say(line) }
        nextButton?.isHidden = ![.landed, .cancelLesson, .rewindLesson].contains(step)
        nextButton?.title = step == .rewindLesson ? "Finish" : "Next"
        switch step {
        case .yourTurn:
            cancelTimers()
            after(20) { [weak self] in
                guard let self, self.step == .yourTurn, !self.recording else { return }
                self.handle(.idle)
            }
        case .goodbye:
            goodbye()
        default: break
        }
    }

    private func goodbye() {
        cancelTimers()
        let w = window
        window = nil
        w?.delegate = nil
        w?.close()
        if !gaz.isShown && !recording { showGaz() }
        after(3.6) { [weak self] in
            guard let self else { return }
            self.bubble.hide()
            self.gaz.hide(.fade)
            self.step = .done
            log("welcome tour ended")
            self.onEnd?()
        }
    }

    @objc private func nextPressed() { handle(.next) }
    @objc private func skipPressed() { handle(.skip) }

    func windowWillClose(_ notification: Notification) {
        window = nil
        if step != .goodbye && step != .done { handle(.skip) }
    }

    // MARK: drawing

    private func say(_ text: String) {
        bubble.say(text, animated: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if gaz.isShown { bubble.follow(gaz.panel.frame, facing: gaz.facing) }
    }

    private func showGaz() {
        guard let home else { return }
        gaz.show(anchor: .zero, on: home.screen, home: home.point)
    }

    private func openWindow() {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let room = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = NSSize(width: 380, height: 168)
        let w = NSWindow(contentRect: NSRect(x: (room.midX - size.width / 2).rounded(), y: (room.minY + room.height * 0.3).rounded(),
                                             width: size.width, height: size.height),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Try Hum"
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.delegate = self
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        let scroll = NSScrollView(frame: NSRect(x: 14, y: 46, width: size.width - 28, height: size.height - 60))
        scroll.borderType = .bezelBorder
        scroll.hasVerticalScroller = true
        let text = NSTextView(frame: scroll.contentView.bounds)
        text.font = .systemFont(ofSize: 14)
        text.isRichText = false
        text.autoresizingMask = [.width]
        text.textContainerInset = NSSize(width: 4, height: 6)
        scroll.documentView = text
        content.addSubview(scroll)
        let skip = NSButton(title: "Skip the rest", target: self, action: #selector(skipPressed))
        skip.bezelStyle = .inline
        skip.isBordered = false
        skip.contentTintColor = .secondaryLabelColor
        skip.frame = NSRect(x: 10, y: 12, width: 110, height: 24)
        content.addSubview(skip)
        let next = NSButton(title: "Next", target: self, action: #selector(nextPressed))
        next.bezelStyle = .rounded
        next.keyEquivalent = "\r"
        next.frame = NSRect(x: size.width - 104, y: 8, width: 90, height: 32)
        next.isHidden = true
        content.addSubview(next)
        w.contentView = content
        window = w
        field = text
        nextButton = next
        // Gaz stands over the window's top right corner.
        home = (CGPoint(x: w.frame.maxX - 46, y: w.frame.maxY + RecordingBird.footprint.height / 2 - 6), screen)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(text)
    }

    private func after(_ seconds: TimeInterval, _ work: @escaping () -> Void) {
        let t = Timer(timeInterval: seconds, repeats: false) { _ in work() }
        RunLoop.main.add(t, forMode: .common)
        timers.append(t)
    }

    private func cancelTimers() {
        timers.forEach { $0.invalidate() }
        timers = []
    }
}

/// Gaz's speech bubble: white, its corner by his beak, the line shown a word at a time.
final class SpeechBubble {
    static let maxTextWidth: CGFloat = 210
    static let padding = NSSize(width: 11, height: 8)
    let panel: NSPanel
    private let view = BubbleView()
    private var timer: Timer?

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = view
    }

    /// The bubble's size for `text`: wrapped at `maxTextWidth`.
    static func size(for text: String) -> NSSize {
        let r = BubbleView.attributed(text, shown: text.count).boundingRect(
            with: NSSize(width: maxTextWidth, height: 400), options: [.usesLineFragmentOrigin, .usesFontLeading])
        return NSSize(width: ceil(r.width) + 2 * padding.width, height: ceil(r.height) + 2 * padding.height)
    }

    func say(_ text: String, animated: Bool) {
        timer?.invalidate()
        let size = SpeechBubble.size(for: text)
        panel.setContentSize(size)
        view.frame = NSRect(origin: .zero, size: size)
        view.text = text
        view.shown = animated ? 0 : text.count
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        guard animated else { return }
        // A word at a time, about as fast as it would be said.
        let words = text.split(separator: " ", omittingEmptySubsequences: false)
        var ends: [Int] = []
        var at = 0
        for w in words { at += w.count; ends.append(at); at += 1 }
        var k = 0
        let t = Timer(timeInterval: 0.11, repeats: true) { [weak self] t in
            guard let self, k < ends.count else { t.invalidate(); return }
            self.view.shown = ends[k]
            k += 1
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Beside the bird's window `bird`, on its beak's side, level with its head.
    func follow(_ bird: NSRect, facing: CGFloat) {
        view.tailLeft = facing > 0
        panel.setFrameOrigin(SpeechBubble.origin(bird: bird, size: panel.frame.size, facing: facing))
    }

    /// Where a bubble of `size` goes for the bird's window `bird` (y up).
    static func origin(bird: NSRect, size: NSSize, facing: CGFloat) -> NSPoint {
        let x = facing > 0 ? bird.midX + RecordingBird.box.width * 0.42 : bird.midX - RecordingBird.box.width * 0.42 - size.width
        let y = bird.midY + RecordingBird.box.height * 0.05
        return NSPoint(x: x.rounded(), y: y.rounded())
    }

    func hide() {
        timer?.invalidate()
        guard panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 0
        }, completionHandler: { [panel] in if panel.alphaValue == 0 { panel.orderOut(nil) } })
    }
}

final class BubbleView: NSView {
    var text = "" { didSet { needsDisplay = true } }
    /// Characters shown so far; the rest is laid out but clear, so the bubble never resizes.
    var shown = 0 { didSet { needsDisplay = true } }
    /// The sharp corner, by the beak: bottom left (facing right) or bottom right.
    var tailLeft = false { didSet { needsDisplay = true } }

    static func attributed(_ text: String, shown: Int) -> NSAttributedString {
        let s = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor(srgbRed: 0.114, green: 0.114, blue: 0.122, alpha: 1),
        ])
        let cut = min(shown, text.count)
        let start = text.index(text.startIndex, offsetBy: cut)
        s.addAttribute(.foregroundColor, value: NSColor.clear, range: NSRange(start..., in: text))
        return s
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5), big: CGFloat = 12, small: CGFloat = 3
        let path = NSBezierPath()
        let bl = tailLeft ? small : big, br = tailLeft ? big : small
        path.move(to: NSPoint(x: r.minX + bl, y: r.minY))
        path.line(to: NSPoint(x: r.maxX - br, y: r.minY))
        path.appendArc(withCenter: NSPoint(x: r.maxX - br, y: r.minY + br), radius: br, startAngle: 270, endAngle: 360)
        path.line(to: NSPoint(x: r.maxX, y: r.maxY - big))
        path.appendArc(withCenter: NSPoint(x: r.maxX - big, y: r.maxY - big), radius: big, startAngle: 0, endAngle: 90)
        path.line(to: NSPoint(x: r.minX + big, y: r.maxY))
        path.appendArc(withCenter: NSPoint(x: r.minX + big, y: r.maxY - big), radius: big, startAngle: 90, endAngle: 180)
        path.line(to: NSPoint(x: r.minX, y: r.minY + bl))
        path.appendArc(withCenter: NSPoint(x: r.minX + bl, y: r.minY + bl), radius: bl, startAngle: 180, endAngle: 270)
        path.close()
        NSColor.white.setFill()
        path.fill()
        NSColor.black.withAlphaComponent(0.14).setStroke()
        path.lineWidth = 0.5
        path.stroke()
        let p = SpeechBubble.padding
        BubbleView.attributed(text, shown: shown).draw(with: NSRect(x: p.width, y: p.height, width: bounds.width - 2 * p.width,
                                                                    height: bounds.height - 2 * p.height),
                                                       options: [.usesLineFragmentOrigin, .usesFontLeading])
    }
}
