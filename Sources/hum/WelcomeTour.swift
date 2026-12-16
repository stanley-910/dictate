import AppKit

/// The first-launch tour: Gaz, the recording bird, says one line at a time in a
/// speech bubble beside a small practice window, and has you dictate, cancel and
/// rewind once each. Shown once on a new install, and from the menu bar's Welcome
/// Tour. While a take runs the real recording bird stands where Gaz was
/// (`Indicator.tourHome`), so it reads as one bird.
final class WelcomeTour: NSObject, NSWindowDelegate {
    enum Step: Equatable { case hello, yourTurn, listening, landed, rewindLesson, rewound, rewindLanded, look, goodbye, done }
    /// What happens: the tour's own timing and buttons, and the takes it watches.
    enum Event: Equatable { case helloSaid, started, rewound, delivered, cancelled, nothingHeard, next, skip, idle }

    /// The step after `step` on `event`, and Gaz's line for it (nil: say nothing new).
    /// `key` is the start key as Config writes it ("control+space"), shown as keycaps.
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
        case (.landed, .next): return (.rewindLesson, Line.rewindLesson)
        // Mid-take, the scroll took words back: now the right one.
        case (.rewindLesson, .rewound): return (.rewound, Line.rewound(key))
        case (.rewound, .rewound): return (.rewound, nil)
        case (.rewound, .delivered): return (.rewindLanded, Line.rewindDone)
        case (.rewindLesson, .delivered): return (.rewindLesson, Line.noRewind)
        case (.rewindLesson, .cancelled), (.rewound, .cancelled), (.rewound, .nothingHeard): return (.rewindLesson, Line.rewindAgain)
        case (.rewindLesson, .next): return (.look, Line.look)
        case (.rewindLanded, .next): return (.look, Line.look)
        case (.look, .next): return (.goodbye, Line.goodbye)
        // Trying a pattern out: no comment.
        case (.look, _): return (.look, nil)
        case (_, .nothingHeard): return (step, Line.nothingHeard)
        default: return (step, nil)
        }
    }

    /// Talk · Rewind · Look in the practice window: the lesson under way and how many are done.
    struct Progress: Equatable { var current: Int; var done: Int }
    static func progress(_ step: Step) -> Progress {
        switch step {
        case .hello, .yourTurn, .listening: Progress(current: 0, done: 0)
        case .landed, .rewindLesson, .rewound: Progress(current: 1, done: 1)
        case .rewindLanded, .look: Progress(current: 2, done: 2)
        case .goodbye, .done: Progress(current: 3, done: 3)
        }
    }

    /// Gaz is a cheeky Brit.
    enum Line {
        static let hello = "Alright? I’m Gaz. Welcome to Hum."
        static func yourTurn(_ key: String) -> String { "Go on then. Press ⟦\(key)⟧ and say anything." }
        static let whenReady = "No rush. Whenever you fancy."
        static func listening(_ key: String) -> String { "I’m all ears. Press ⟦\(key)⟧ again when you’re done." }
        static let landed = "Lovely. It goes wherever your cursor is."
        static let nothingHeard = "Didn’t catch that, mate. Bit closer to the mic?"
        static let rewindLesson = "Say you muck it up. Start a take, say “lunch on Tuesday”, then scroll left on me to take back “Tuesday”."
        static func rewound(_ key: String) -> String { "Spot on. Now say “Wednesday” and press ⟦\(key)⟧." }
        static let noRewind = "That went in whole. Have another go, and scroll left on me before you stop."
        static let rewindAgain = "No worries. Again: “lunch on Tuesday”, then scroll left on me."
        static let rewindDone = "Sorted. Only what’s left gets typed."
        static let look = "Now make me look the part. Pick a pattern for my waves, then have a natter to see it on me."
        static let goodbye = "Right, I’ll pop up whenever you talk. ⟦esc⟧ bins a take. The rest is in the menu bar. Cheerio!"
    }

    /// How far right of the practice window Gaz stands, his centre from its edge:
    /// far enough that the waveform under him, wingtip to beak, stays off it.
    static var besideWindow: CGFloat { Indicator.bareWidth / 2 + 16 }

    private(set) var step: Step = .done
    private let key: String
    private let gaz = RecordingBird()
    private let bubble = SpeechBubble()
    private var window: NSWindow?
    private var practice: PracticeView?
    /// Where the take's bird last stood, for Gaz to come back to.
    private var realBirdAt: CGPoint?
    private var timers: [Timer] = []
    private var recording = false
    /// Where Gaz stands, and the real bird during a take.
    private(set) var home: (point: CGPoint, screen: NSScreen?)?
    /// The tour is over (finished, skipped or closed).
    var onEnd: (() -> Void)?
    /// A waveform pattern picked in the last lesson.
    var onPickWave: ((PillLook.Wave) -> Void)?

    init(key: String) {
        self.key = key
        super.init()
        gaz.showsClock = false
        gaz.onMove = { [weak self] frame in
            guard let self, !self.recording, let frame else { return }
            self.bubble.follow(frame, facing: self.gaz.facing, white: self.gaz.white)
        }
        // His ink flips with what is behind him; the bubble's goes with it.
        gaz.onColour = { [weak self] _ in
            guard let self else { return }
            self.bubble.setWhite(self.gaz.white)
        }
    }

    func start() {
        guard step == .done else { return }
        openWindow()
        step = .hello
        log("welcome tour started")
        showGaz()
        // He chirps as he arrives, then says hello.
        say(Line.hello, chirp: true)
        after(SpeechBubble.duration(words: BubbleView.wordCount(Line.hello), chirp: true) + 1.6) { [weak self] in self?.handle(.helloSaid) }
    }

    // MARK: what the app reports

    /// Where Gaz stands now, while shown: the take's bird starts there.
    var gazPosition: CGPoint? { gaz.position }

    /// How long a pressed shortcut shows in the line before it moves on.
    static let pressBeat: TimeInterval = 0.6

    func recordingStarted() {
        guard step != .done else { return }
        cancelTimers()
        recording = true
        realBirdAt = nil
        // The take's bird has just appeared where he stands: he goes on the same frame.
        gaz.hide(.now)
        practice?.take = .listening
        if step == .yourTurn || step == .hello {
            step = .yourTurn
            // The keys stay shown pressed a beat before the line moves on, so the
            // press is seen: the shortcut is let go almost as it goes down.
            Keycap.latch(Keycap.keys(key), for: WelcomeTour.pressBeat)
            after(WelcomeTour.pressBeat) { [weak self] in
                guard let self, self.recording, self.step == .yourTurn else { return }
                self.handle(.started)
            }
        }
        // While they talk, the line steps out of the way.
        after(3.5) { [weak self] in if self?.recording == true { self?.bubble.hide() } }
    }

    func delivered() { finishedTake(.delivered, gazBackAfter: 1.4) }
    /// Mid-take, a scroll on the bird took words back.
    func rewound() {
        guard recording, step != .done else { return }
        practice?.take = .rewound
        handle(.rewound)
    }
    func cancelled() { finishedTake(.cancelled, gazBackAfter: 0.5) }
    func nothingHeard() { finishedTake(.nothingHeard, gazBackAfter: 0.9) }

    /// The real bird's window while a take runs: the bubble stays by it.
    func realBirdMoved(_ frame: NSRect?) {
        guard recording, let frame else { return }
        realBirdAt = RecordingBird.position(ofWindowAt: frame.origin)
        // It stands where Gaz stood, so it faces the same way, over the same backdrop.
        bubble.follow(frame, facing: gaz.facing, white: gaz.white)
    }

    private func finishedTake(_ event: Event, gazBackAfter seconds: TimeInterval) {
        guard step != .done, recording else { return }
        recording = false
        practice?.take = event == .delivered ? .typed : event == .cancelled ? .cancelled : .nothingHeard
        bubble.hide()
        after(seconds) { [weak self] in
            guard let self, !self.recording, self.step != .done else { return }
            // Back where the take's bird last stood.
            self.showGaz(at: self.realBirdAt)
            self.handle(event)
        }
    }

    // MARK: steps

    private func handle(_ event: Event) {
        let (next, line) = WelcomeTour.after(step, event, key: key)
        step = next
        if let line { say(line) }
        practice?.next.isHidden = ![.landed, .rewindLesson, .rewindLanded, .look].contains(step)
        practice?.next.title = step == .look ? "Finish" : "Next"
        practice?.picking = step == .look
        practice?.progress = WelcomeTour.progress(step)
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

    private func say(_ text: String, chirp: Bool = false) {
        bubble.say(text, animated: !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, chirp: chirp)
        if gaz.isShown { bubble.follow(gaz.panel.frame, facing: gaz.facing, white: gaz.white) }
    }

    private func showGaz(at start: CGPoint? = nil) {
        guard let home else { return }
        gaz.show(anchor: .zero, on: home.screen, home: home.point, at: start)
    }

    private func openWindow() {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let room = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = PracticeView.size
        // With Gaz off its right side, the two of them sit about the middle.
        let w = NSWindow(contentRect: NSRect(x: (room.midX - size.width / 2 - WelcomeTour.besideWindow / 2).rounded(), y: (room.minY + room.height * 0.3).rounded(),
                                             width: size.width, height: size.height),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Try Hum"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isMovableByWindowBackground = true
        w.backgroundColor = PracticeView.graphite
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false
        w.level = .floating
        w.delegate = self
        let view = PracticeView(frame: NSRect(origin: .zero, size: size))
        view.skip.target = self
        view.skip.action = #selector(skipPressed)
        view.next.target = self
        view.next.action = #selector(nextPressed)
        view.next.isHidden = true
        view.picker.onPick = { [weak self] wave in self?.onPickWave?(wave) }
        w.contentView = view
        window = w
        practice = view
        // Gaz stands off the window's right side, near its top: his waveform hangs under him
        // clear of the window, and his line has room over it.
        home = (CGPoint(x: w.frame.maxX + WelcomeTour.besideWindow, y: w.frame.maxY - 10), screen)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.makeFirstResponder(view.text)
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

/// Gaz's speech bubble: a rounded body whose bottom corner sweeps out into a
/// tail that ends just short of his head, outlined in his dots. It screens in
/// out of the tail tip and its words come in one after another, evenly.
final class SpeechBubble {
    static let maxTextWidth: CGFloat = 220
    /// Room round the text inside the body: across, and from the capitals' tops
    /// and the last baseline to the edge, so the words sit optically centred.
    static let padding = NSSize(width: 15, height: 12)
    /// How far the tail reaches out past the body, and below it.
    static let tail: CGFloat = 12
    static let drop: CGFloat = 8
    /// Space between the top of his head and the tail tip.
    static let gap: CGFloat = 8
    /// The top of his head at rest, facing right, as a fraction of the bird's
    /// window from its bottom left (y up): found from a 4x render.
    static let head = CGPoint(x: 0.68, y: 1 - 0.29)
    let panel: NSPanel
    private let view = BubbleView()
    private var timer: Timer?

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

    /// Let go of (the tour over), it takes its panel with it.
    deinit {
        timer?.invalidate()
        panel.orderOut(nil)
    }

    /// The text's width for `text`, wrapped at `maxTextWidth` and then as
    /// narrow as it goes without another line, so the lines come out even;
    /// and its height from the first line's capitals to the last baseline.
    static func textSize(for text: String) -> NSSize {
        let s = BubbleView.attributed(text, time: .infinity)
        func lines(_ w: CGFloat) -> Int { BubbleView.layout(s, width: w).lines }
        let full = BubbleView.layout(s, width: maxTextWidth)
        var lo: CGFloat = 40, hi = ceil(full.width)
        while hi - lo > 1 {
            let mid = ((lo + hi) / 2).rounded()
            if lines(mid) > full.lines { lo = mid } else { hi = mid }
        }
        let l = BubbleView.layout(s, width: hi)
        return NSSize(width: ceil(l.width), height: ceil(l.lastBaseline - l.capTop))
    }

    /// The panel's size for `text`: the body round the text, the tail beside
    /// and below it, and a margin all round.
    static func size(for text: String) -> NSSize {
        let t = textSize(for: text), m = BubbleView.margin
        return NSSize(width: t.width + 2 * padding.width + tail + 2 * m, height: t.height + 2 * padding.height + drop + 2 * m)
    }

    /// His chirp before his first line, on his own frames (12 a second): two beamed
    /// eighth notes pop out over his head, then a quarter note, each overshooting a
    /// touch; they hang there rising on twos. The bubble screens in from under them.
    static let chirp: [BubbleView.Notes] = {
        typealias N = BubbleView.Notes
        var f: [N] = [0.5, 1.15, 1].map { N(eighths: $0) }
        f += [0.5, 1.15, 1].map { N(eighths: 1, quarter: $0) }
        f += [0, 0, 1, 1, 2, 2, 3].map { N(eighths: 1, quarter: 1, lift: $0) }
        return f
    }()

    /// How long it takes to screen in out of the tail, and back into it.
    static let growSeconds = 0.32, shrinkSeconds = 0.2
    /// Words come in this far apart, each fading up over `wordFade`: an even pace.
    static let wordStagger = 0.09, wordFade = 0.14

    /// Where the bubble is `t` seconds after it starts to say something:
    /// how far it has grown, Gaz's notes, and how long its words have been coming in.
    struct State: Equatable {
        var grow: CGFloat = 0
        var notes = BubbleView.Notes()
        var textTime: Double = -1
    }

    static func state(at t: Double, chirp: Bool) -> State {
        let notesFor = chirp ? Double(SpeechBubble.chirp.count) / BirdFlight.fps : 0
        var s = State()
        if t < notesFor {
            s.notes = SpeechBubble.chirp[min(SpeechBubble.chirp.count - 1, Int(t * BirdFlight.fps))]
            return s
        }
        let g = (t - notesFor) / growSeconds
        s.grow = BubbleView.easeOut(g)
        if chirp {
            // His notes fade as the bubble grows out from under them.
            var n = SpeechBubble.chirp.last!
            n.alpha = 1 - BubbleView.easeOut(g / 0.6)
            s.notes = n
        }
        // The words start once it is whole.
        s.textTime = t - notesFor - growSeconds
        return s
    }

    /// Seconds until a line of `words` has all come in.
    static func duration(words: Int, chirp: Bool) -> Double {
        (chirp ? Double(SpeechBubble.chirp.count) / BirdFlight.fps : 0) + growSeconds
            + wordStagger * Double(max(0, words - 1)) + wordFade
    }

    /// Says `text`: animated, it screens in out of the tail tip (after his chirp,
    /// with `chirp`) and the words come in, drawn at the display's rate.
    func say(_ text: String, animated: Bool, chirp: Bool = false) {
        timer?.invalidate()
        let size = SpeechBubble.size(for: text)
        panel.setContentSize(size)
        view.frame = NSRect(origin: .zero, size: size)
        view.text = text
        panel.alphaValue = 1
        guard animated else { view.state = State(grow: 1, textTime: .infinity); panel.orderFrontRegardless(); return }
        view.state = SpeechBubble.state(at: 0, chirp: chirp)
        panel.orderFrontRegardless()
        let start = Date(), end = SpeechBubble.duration(words: BubbleView.wordCount(text), chirp: chirp)
        let view = view
        let t = Timer(timeInterval: 1 / 60, repeats: true) { t in
            let now = Date().timeIntervalSince(start)
            view.state = SpeechBubble.state(at: now, chirp: chirp)
            if now > end { t.invalidate(); view.state.textTime = .infinity }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// Over the bird's window `bird`, the tail tip above his head, in his ink.
    func follow(_ bird: NSRect, facing: CGFloat, white: Bool) {
        view.tailLeft = facing > 0
        view.white = white
        panel.setFrameOrigin(SpeechBubble.origin(bird: bird, size: panel.frame.size, facing: facing))
    }

    /// Where a bubble panel of `size` goes for the bird's window `bird` (y up):
    /// its tail tip `gap` above the top of his head, the body up and out on
    /// his beak's side.
    static func origin(bird: NSRect, size: NSSize, facing: CGFloat) -> NSPoint {
        let m = BubbleView.margin
        let headX = facing > 0 ? bird.minX + bird.width * head.x : bird.maxX - bird.width * head.x
        let y = bird.minY + bird.height * head.y + gap - m
        let x = facing > 0 ? headX - m : headX - size.width + m
        return NSPoint(x: x.rounded(), y: y.rounded())
    }

    func setWhite(_ white: Bool) { view.white = white }

    /// Screens back into the tail tip and fades (only fades, with Reduce Motion).
    /// It finishes even if the tour lets go of it meanwhile.
    func hide() {
        timer?.invalidate()
        guard panel.isVisible else { return }
        let panel = panel, view = view
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.18
                panel.animator().alphaValue = 0
            }, completionHandler: { if panel.alphaValue == 0 { panel.orderOut(nil) } })
            return
        }
        let start = Date(), from = view.state.grow
        let t = Timer(timeInterval: 1 / 60, repeats: true) { t in
            let k = Date().timeIntervalSince(start) / SpeechBubble.shrinkSeconds
            if k >= 1 { t.invalidate(); panel.orderOut(nil); return }
            view.state.grow = from * (1 - BubbleView.easeIn(k))
            panel.alphaValue = 1 - BubbleView.easeIn(k)
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
}

final class BubbleView: NSView {
    /// Room round the bubble in its panel.
    static let margin: CGFloat = 6
    static let fontSize: CGFloat = 13.5

    var text = "" {
        didSet {
            needsDisplay = true
            watch.keys = BubbleView.keys(in: text).flatMap { $0 }
            if watch.keys.isEmpty { watch.stop() } else { watch.start() }
        }
    }
    /// Redraws as a key the line names goes down or up.
    private lazy var watch = KeyWatch { [weak self] in self?.needsDisplay = true }
    /// How far it has grown, Gaz's notes and how far the words have come in.
    var state = SpeechBubble.State(grow: 1, textTime: .infinity) { didSet { if state != oldValue { needsDisplay = true } } }
    /// The tail on the left (Gaz facing right) or on the right.
    var tailLeft = false { didSet { needsDisplay = true } }
    /// Drawn for a white bird (over something dark) or a black one.
    var white = false { didSet { needsDisplay = true } }

    static func easeOut(_ t: Double) -> CGFloat { CGFloat(1 - pow(1 - min(1, max(0, t)), 3)) }
    static func easeIn(_ t: Double) -> CGFloat { CGFloat(pow(min(1, max(0, t)), 2)) }

    /// Gaz's chirp over his head: each note's size (0 not there, 1 full), how far
    /// they have risen in points, and how much they show.
    struct Notes: Equatable {
        var eighths: CGFloat = 0, quarter: CGFloat = 0, lift: CGFloat = 0, alpha: CGFloat = 1
    }

    /// The dot grid: the recording bird's own, for his notes.
    static let pitch = RecordingBird.unit

    /// His ink: white over something dark, near-black over something light.
    static func ink(white: Bool) -> NSColor { white ? NSColor.white : PillStyle.srgb(0x1D1D1F) }

    /// A key named in a line, `⟦control+space⟧`, is drawn as its keycaps, lit while held.
    static let keyOpen: Character = "⟦", keyClose: Character = "⟧"
    static let capHeight: CGFloat = 17, capGap: CGFloat = 3

    /// The keys a line names, each a run of caps.
    static func keys(in text: String) -> [[Keycap.Key]] {
        var out: [[Keycap.Key]] = [], spec: String?
        for c in text {
            if c == keyOpen { spec = "" } else if c == keyClose, let s = spec { out.append(Keycap.keys(s)); spec = nil } else { spec?.append(c) }
        }
        return out
    }

    static func wordCount(_ text: String) -> Int { text.split(separator: " ").count }

    /// `text` with its keys as keycaps, each word as far in as `time` (seconds
    /// since the words began) has brought it: fading up in place, one after another.
    static func attributed(_ text: String, time: Double, white: Bool = false) -> NSAttributedString {
        let para = NSMutableParagraphStyle()
        para.lineHeightMultiple = 1.08
        let font = PillStyle.font(size: fontSize, weight: .regular), colour = ink(white: white)
        let s = NSMutableAttributedString()
        var word = 0, spec: String?
        func shown() -> CGFloat {
            time.isInfinite ? 1 : CGFloat(min(1, max(0, (time - SpeechBubble.wordStagger * Double(word)) / SpeechBubble.wordFade)))
        }
        for c in text {
            if c == " " { word += 1 }
            if c == keyOpen { spec = ""; continue }
            if c == keyClose, let k = spec {
                s.append(NSAttributedString(attachment: keycaps(Keycap.keys(k), ink: colour, alpha: shown(), font: font)))
                spec = nil
                continue
            }
            if spec != nil { spec?.append(c); continue }
            let a = shown()
            s.append(NSAttributedString(string: String(c), attributes: [.foregroundColor: colour.withAlphaComponent(a)]))
        }
        s.addAttributes([.font: font, .paragraphStyle: para], range: NSRange(location: 0, length: s.length))
        return s
    }

    /// The caps for one key, inline: centred on the capitals' middle.
    private static func keycaps(_ keys: [Keycap.Key], ink: NSColor, alpha: CGFloat, font: NSFont) -> NSTextAttachment {
        let h = capHeight, size = NSSize(width: Keycap.width(keys, height: h, gap: capGap), height: h)
        let a = NSTextAttachment()
        a.image = NSImage(size: size, flipped: false) { _ in
            guard alpha > 0, let cg = NSGraphicsContext.current?.cgContext else { return true }
            cg.saveGState()
            cg.setAlpha(alpha)
            Keycap.draw(keys, at: .zero, height: h, gap: capGap, ink: ink)
            cg.restoreGState()
            return true
        }
        a.bounds = NSRect(x: 0, y: ((font.capHeight - h) / 2).rounded(), width: size.width, height: h)
        return a
    }

    /// `s` laid out `width` wide, as it is drawn: how wide it came out, how many
    /// lines, and from its top (y down) the first line's capitals and the last baseline.
    static func layout(_ s: NSAttributedString, width: CGFloat) -> (width: CGFloat, lines: Int, capTop: CGFloat, lastBaseline: CGFloat) {
        let storage = NSTextStorage(attributedString: s), lm = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: 10_000))
        container.lineFragmentPadding = 0
        lm.addTextContainer(container)
        storage.addLayoutManager(lm)
        lm.ensureLayout(for: container)
        var frags: [(rect: NSRect, glyph: Int)] = []
        lm.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: lm.numberOfGlyphs)) { rect, _, _, range, _ in
            frags.append((rect, range.location))
        }
        let used = lm.usedRect(for: container)
        guard let first = frags.first, let last = frags.last else { return (0, 0, 0, 0) }
        let font = PillStyle.font(size: fontSize, weight: .regular)
        let firstBase = first.rect.minY + lm.location(forGlyphAt: first.glyph).y
        let lastBase = last.rect.minY + lm.location(forGlyphAt: last.glyph).y
        return (used.width, frags.count, firstBase - font.capHeight, lastBase)
    }

    /// The outline, tail on the left, in a box whose bottom left is the tail tip:
    /// the body runs from x = `tail` to the right and from y = `drop` up; its
    /// bottom left corner is replaced by a curve that leaves the left side,
    /// sweeps down and out to the tip and hollows back under to the bottom,
    /// meeting both edges at a tangent.
    static func outline(in r: NSRect) -> NSBezierPath {
        let t = SpeechBubble.tail, d = SpeechBubble.drop
        let body = NSRect(x: r.minX + t, y: r.minY + d, width: r.width - t, height: r.height - d)
        let rad = min(body.height / 2, 14)
        let up = min(body.height / 2, 14), along: CGFloat = 12
        let tip = NSPoint(x: r.minX, y: r.minY)
        let p = NSBezierPath()
        p.move(to: tip)
        p.curve(to: NSPoint(x: body.minX + along, y: body.minY),
                controlPoint1: NSPoint(x: tip.x + t * 0.9, y: tip.y + d * 0.15),
                controlPoint2: NSPoint(x: body.minX + along * 0.35, y: body.minY))
        p.line(to: NSPoint(x: body.maxX - rad, y: body.minY))
        p.appendArc(withCenter: NSPoint(x: body.maxX - rad, y: body.minY + rad), radius: rad, startAngle: 270, endAngle: 360)
        p.line(to: NSPoint(x: body.maxX, y: body.maxY - rad))
        p.appendArc(withCenter: NSPoint(x: body.maxX - rad, y: body.maxY - rad), radius: rad, startAngle: 0, endAngle: 90)
        p.line(to: NSPoint(x: body.minX + rad, y: body.maxY))
        p.appendArc(withCenter: NSPoint(x: body.minX + rad, y: body.maxY - rad), radius: rad, startAngle: 90, endAngle: 180)
        p.line(to: NSPoint(x: body.minX, y: body.minY + up))
        p.curve(to: tip,
                controlPoint1: NSPoint(x: body.minX, y: body.minY + up * 0.3),
                controlPoint2: NSPoint(x: tip.x + t * 0.45, y: tip.y + d * 0.5))
        p.close()
        return p
    }

    /// Dots on the grid whose centres fall inside `path`, each with its size from
    /// 0 to 1: full on the outline, shrinking to none `fade` cells in.
    static func cells(in path: NSBezierPath, fade: Int) -> [(NSPoint, CGFloat)] {
        let g = pitch, b = path.bounds
        let ways: [(CGFloat, CGFloat)] = [(1, 0), (-1, 0), (0, 1), (0, -1), (0.7, 0.7), (-0.7, 0.7), (0.7, -0.7), (-0.7, -0.7)]
        var out: [(NSPoint, CGFloat)] = []
        var y = (b.minY / g).rounded(.down) * g + g / 2
        while y < b.maxY {
            var x = (b.minX / g).rounded(.down) * g + g / 2
            while x < b.maxX {
                defer { x += g }
                guard path.contains(NSPoint(x: x, y: y)) else { continue }
                // Cells to the outline, the nearest of eight ways.
                var n = 0
                while n < fade, ways.allSatisfy({ path.contains(NSPoint(x: x + $0.0 * g * CGFloat(n + 1), y: y + $0.1 * g * CGFloat(n + 1))) }) { n += 1 }
                let k = max(0, 1 - CGFloat(n) / CGFloat(fade))
                if k > 0 { out.append((NSPoint(x: x, y: y), k)) }
            }
            y += g
        }
        return out
    }

    /// Dots on the grid whose centres fall inside `path`, radius `r`: his notes in his dots.
    static func dots(in path: NSBezierPath, r: CGFloat) -> NSBezierPath {
        let out = NSBezierPath()
        for (p, _) in cells(in: path, fade: 99) { out.appendOval(in: NSRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)) }
        return out
    }

    /// The outline's dots, worked out once for a size and side.
    private var outlineCells: (key: [CGFloat], cells: [(NSPoint, CGFloat)])?
    /// How many cells in the dotted edge thins to nothing, and the dots' full size on
    /// the grid: a light ring, so the words sit on clear ground.
    static let edgeCells = 2, dotSize: CGFloat = 0.36

    override func draw(_ dirtyRect: NSRect) {
        let m = BubbleView.margin, g = BubbleView.pitch
        let box = bounds.insetBy(dx: m, dy: m)
        let tip = NSPoint(x: tailLeft ? box.minX : box.maxX, y: box.minY)
        drawNotes(tip: tip)
        let grow = state.grow
        guard grow > 0.01 else { return }
        let key = [box.width, box.height, tailLeft ? 1 : 0]
        if outlineCells?.key != key {
            let path = BubbleView.outline(in: NSRect(origin: .zero, size: box.size))
            path.transform(using: tailLeft ? AffineTransform(translationByX: box.minX, byY: box.minY)
                : AffineTransform(m11: -1, m12: 0, m21: 0, m22: 1, tX: box.maxX, tY: box.minY))
            outlineCells = (key, BubbleView.cells(in: path, fade: BubbleView.edgeCells))
        }
        // Screening in, it grows out of the tail tip over his head: a soft front of dots.
        let front = 4 * g, reach = grow >= 1 ? CGFloat.infinity : grow * (hypot(box.width, box.height) + front)
        let r = g * BubbleView.dotSize, dots = NSBezierPath()
        for (p, k) in outlineCells?.cells ?? [] {
            let f = reach.isInfinite ? 1 : min(1, max(0, (reach - hypot(p.x - tip.x, p.y - tip.y)) / front))
            guard f > 0.12 else { continue }
            let d = r * (k * f).squareRoot()
            guard d >= g * 0.08 else { continue }
            dots.appendOval(in: NSRect(x: p.x - d, y: p.y - d, width: 2 * d, height: 2 * d))
        }
        BubbleView.ink(white: white).setFill()
        dots.fill()

        guard state.textTime > 0 else { return }
        let p = SpeechBubble.padding, t = SpeechBubble.tail
        let s = BubbleView.attributed(text, time: state.textTime, white: white)
        let width = box.width - t - 2 * p.width
        let l = BubbleView.layout(s, width: width)
        // The first line's capitals `padding.height` under the top: the layout's top sits that far above them.
        let top = box.maxY - p.height + l.capTop
        s.draw(with: NSRect(x: box.minX + (tailLeft ? t : 0) + p.width, y: top - 400, width: width, height: 400),
               options: [.usesLineFragmentOrigin, .usesFontLeading])
    }

    /// A staff space for his notes, in points: the notes stand a little shorter than the words.
    static let staffSpace: CGFloat = 3

    /// An engraved notehead: an oval tilted up to the right, as in printed music, centred on `c`.
    private static func notehead(_ c: NSPoint, sp: CGFloat) -> NSBezierPath {
        let p = NSBezierPath(ovalIn: NSRect(x: -0.66 * sp, y: -0.44 * sp, width: 1.32 * sp, height: 0.88 * sp))
        var t = AffineTransform(translationByX: c.x, byY: c.y)
        t.rotate(byDegrees: 20)
        p.transform(using: t)
        return p
    }

    /// A note as printed music draws it, its head centred on `c`, `sp` a staff space:
    /// a quarter (head and stem) or two eighths joined by a beam.
    static func engraved(beamed: Bool, at c: NSPoint, sp: CGFloat) -> NSBezierPath {
        let p = NSBezierPath()
        let stemW = 0.13 * sp, stemX = 0.6 * sp, top = 3.4 * sp
        p.append(notehead(c, sp: sp))
        p.append(NSBezierPath(rect: NSRect(x: c.x + stemX - stemW, y: c.y + 0.2 * sp, width: stemW, height: top - 0.2 * sp)))
        guard beamed else { return p }
        // The second eighth a step higher, the beam rising with it.
        let gap = 2.3 * sp, rise = 0.5 * sp, thick = 0.5 * sp
        let second = NSPoint(x: c.x + gap, y: c.y + rise)
        p.append(notehead(second, sp: sp))
        p.append(NSBezierPath(rect: NSRect(x: second.x + stemX - stemW, y: second.y + 0.2 * sp, width: stemW, height: top - 0.2 * sp)))
        let beam = NSBezierPath()
        let x0 = c.x + stemX - stemW, x1 = second.x + stemX
        beam.move(to: NSPoint(x: x0, y: c.y + top - thick))
        beam.line(to: NSPoint(x: x1, y: second.y + top - thick))
        beam.line(to: NSPoint(x: x1, y: second.y + top))
        beam.line(to: NSPoint(x: x0, y: c.y + top))
        beam.close()
        p.append(beam)
        return p
    }

    /// His chirp over the tail tip: two beamed eighths, then a quarter, engraved in
    /// his ink, out on the side he faces, each popping in at its size in `notes`.
    private func drawNotes(tip: NSPoint) {
        let notes = state.notes
        guard notes.alpha > 0, notes.eighths > 0 || notes.quarter > 0 else { return }
        let way: CGFloat = tailLeft ? 1 : -1, up = notes.lift, sp = BubbleView.staffSpace
        BubbleView.ink(white: white).withAlphaComponent(notes.alpha).setFill()
        func note(beamed: Bool, size k: CGFloat, at c: NSPoint) {
            guard k > 0 else { return }
            let path = BubbleView.engraved(beamed: beamed, at: .zero, sp: sp)
            // Pops about its middle; facing left the pair sits mirrored about the tip, the shapes kept.
            let mid = NSPoint(x: path.bounds.midX, y: path.bounds.midY)
            var t = AffineTransform(translationByX: c.x, byY: c.y)
            t.scale(k)
            t.translate(x: -mid.x, y: -mid.y)
            path.transform(using: t)
            path.fill()
        }
        note(beamed: true, size: notes.eighths, at: NSPoint(x: tip.x + way * 11, y: tip.y + 12 + up))
        note(beamed: false, size: notes.quarter, at: NSPoint(x: tip.x + way * 23, y: tip.y + 16 + up))
    }
}
