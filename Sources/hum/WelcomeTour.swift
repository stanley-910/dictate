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
        after(2.6 + Double(SpeechBubble.chirp.count - SpeechBubble.screenIn.count) / BirdFlight.fps) { [weak self] in self?.handle(.helloSaid) }
    }

    // MARK: what the app reports

    /// Where Gaz stands now, while shown: the take's bird starts there.
    var gazPosition: CGPoint? { gaz.position }

    func recordingStarted() {
        guard step != .done else { return }
        cancelTimers()
        recording = true
        realBirdAt = nil
        // The take's bird has just appeared where he stands: he goes on the same frame.
        gaz.hide(.now)
        practice?.take = .listening
        if step == .yourTurn || step == .hello { step = .yourTurn; handle(.started) }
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
/// tail that ends just short of his beak, the line shown a word at a time.
final class SpeechBubble {
    static let maxTextWidth: CGFloat = 220
    /// Room round the text inside the body.
    static let padding = NSSize(width: 14, height: 10)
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

    /// The text's size for `text`, wrapped at `maxTextWidth` and then as
    /// narrow as it goes without another line, so the lines come out even.
    static func textSize(for text: String) -> NSSize {
        let s = BubbleView.attributed(text, shown: text.count)
        func fit(_ w: CGFloat) -> NSSize {
            let r = s.boundingRect(with: NSSize(width: w, height: 400), options: [.usesLineFragmentOrigin, .usesFontLeading])
            return NSSize(width: ceil(r.width), height: ceil(r.height))
        }
        let full = fit(maxTextWidth)
        var lo: CGFloat = 40, hi = full.width
        while hi - lo > 1 {
            let mid = ((lo + hi) / 2).rounded()
            if fit(mid).height > full.height { lo = mid } else { hi = mid }
        }
        return fit(hi)
    }

    /// The panel's size for `text`: the body round the text, the tail beside
    /// and below it, and a margin all round.
    static func size(for text: String) -> NSSize {
        let t = textSize(for: text), m = BubbleView.margin
        return NSSize(width: t.width + 2 * padding.width + tail + 2 * m, height: t.height + 2 * padding.height + drop + 2 * m)
    }

    /// How far the bubble has grown out of the tail tip on each frame as it
    /// comes in, held one frame each at the bird's own rate (`BirdFlight.fps`).
    /// Going, it runs back the other way.
    static let screenIn: [CGFloat] = [0.3, 0.65, 1]

    /// A frame of the bubble coming in: how far it has screened in, and Gaz's notes.
    struct Frame: Equatable {
        var screen: CGFloat
        var notes = BubbleView.Notes()
    }

    /// His chirp before his first line, on his frames: two beamed eighth notes pop
    /// out over his head, then a quarter note, each overshooting a touch; they hang
    /// there rising on twos, then fade as the bubble grows out from under them.
    static let chirp: [Frame] = {
        typealias N = BubbleView.Notes
        var f: [Frame] = [0.5, 1.15, 1].map { Frame(screen: 0, notes: N(eighths: $0)) }
        f += [0.5, 1.15, 1].map { Frame(screen: 0, notes: N(eighths: 1, quarter: $0)) }
        f += [0, 0, 1, 1, 2, 2, 3].map { Frame(screen: 0, notes: N(eighths: 1, quarter: 1, lift: $0)) }
        f += zip(SpeechBubble.screenIn, [0.6, 0.25, 0] as [CGFloat]).map { Frame(screen: $0, notes: N(eighths: 1, quarter: 1, lift: 3, alpha: $1)) }
        return f
    }()

    /// Says `text`. Animated, it screens in on the bird's frames (after his chirp,
    /// with `chirp`), then shows a word at a time, about as fast as it would be said.
    func say(_ text: String, animated: Bool, chirp: Bool = false) {
        timer?.invalidate()
        let size = SpeechBubble.size(for: text)
        panel.setContentSize(size)
        view.frame = NSRect(origin: .zero, size: size)
        view.text = text
        view.shown = animated ? 0 : text.count
        view.notes = .init()
        panel.alphaValue = 1
        guard animated else { view.screen = 1; panel.orderFrontRegardless(); return }
        let frames = chirp ? SpeechBubble.chirp : SpeechBubble.screenIn.map { Frame(screen: $0) }
        view.screen = frames[0].screen
        view.notes = frames[0].notes
        panel.orderFrontRegardless()
        let words = text.split(separator: " ", omittingEmptySubsequences: false)
        var ends: [Int] = []
        var at = 0
        for w in words { at += w.count; ends.append(at); at += 1 }
        var frame = 1, k = 0
        let t = Timer(timeInterval: 1 / BirdFlight.fps, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            guard frame < frames.count else { return }
            self.view.screen = frames[frame].screen
            self.view.notes = frames[frame].notes
            frame += 1
            guard frame == frames.count else { return }
            t.invalidate()
            let w = Timer(timeInterval: 0.11, repeats: true) { [weak self] w in
                guard let self, k < ends.count else { w.invalidate(); return }
                self.view.shown = ends[k]
                k += 1
            }
            RunLoop.main.add(w, forMode: .common)
            self.timer = w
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

    /// Screens out on the bird's frames (fades, with Reduce Motion).
    func hide() {
        timer?.invalidate()
        guard panel.isVisible else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.18
                panel.animator().alphaValue = 0
            }, completionHandler: { [panel] in if panel.alphaValue == 0 { panel.orderOut(nil) } })
            return
        }
        var steps = Array(SpeechBubble.screenIn.dropLast().reversed())
        view.screen = steps.removeFirst()
        let t = Timer(timeInterval: 1 / BirdFlight.fps, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            if steps.isEmpty { t.invalidate(); self.panel.orderOut(nil); return }
            self.view.screen = steps.removeFirst()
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
    /// Characters shown so far; the rest is laid out but clear, so the bubble never resizes.
    var shown = 0 { didSet { needsDisplay = true } }
    /// The tail on the left (Gaz facing right) or on the right.
    var tailLeft = false { didSet { needsDisplay = true } }
    /// How far it has grown out of the tail tip: 1 whole, less part way, as it
    /// comes or goes. The words show only when it is whole.
    var screen: CGFloat = 1 { didSet { needsDisplay = true } }
    /// Drawn for a white bird (over something dark) or a black one.
    var white = false { didSet { needsDisplay = true } }

    /// Gaz's chirp over his head: each note's size (0 not there, 1 full), how far
    /// they have risen in dot rows, and how much they show.
    struct Notes: Equatable {
        var eighths: CGFloat = 0, quarter: CGFloat = 0, lift: CGFloat = 0, alpha: CGFloat = 1
    }
    var notes = Notes() { didSet { if notes != oldValue { needsDisplay = true } } }

    /// The notes' full size, from the shapes below.
    static let noteSize: CGFloat = 1.35

    /// A note head at `c`: an oval tilted up to the right, `s` times full size.
    private static func head(_ c: NSPoint, _ s: CGFloat) -> NSBezierPath {
        let p = NSBezierPath(ovalIn: NSRect(x: -4.2, y: -3, width: 8.4, height: 6))
        var t = AffineTransform(translationByX: c.x, byY: c.y)
        t.scale(s)
        t.rotate(byDegrees: 22)
        p.transform(using: t)
        return p
    }

    /// Two eighth notes beamed (`quarter` false) or a quarter note, its head at `c`, size `s`.
    static func note(beamed: Bool, at c: NSPoint, size s: CGFloat) -> NSBezierPath {
        let p = NSBezierPath()
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
            p.append(NSBezierPath(rect: NSRect(x: c.x + x * s, y: c.y + y * s, width: w * s, height: h * s)))
        }
        p.append(head(c, s))
        rect(2.6, 0.5, 2.4, 17)
        if beamed {
            let second = NSPoint(x: c.x + 12 * s, y: c.y + 2.5 * s)
            p.append(head(second, s))
            rect(14.6, 3, 2.4, 16.5)
            // The beam, rising a little to the right.
            let beam = NSBezierPath()
            beam.move(to: NSPoint(x: c.x + 2.6 * s, y: c.y + 14 * s))
            beam.line(to: NSPoint(x: c.x + 17 * s, y: c.y + 16 * s))
            beam.line(to: NSPoint(x: c.x + 17 * s, y: c.y + 19.5 * s))
            beam.line(to: NSPoint(x: c.x + 2.6 * s, y: c.y + 17.5 * s))
            beam.close()
            p.append(beam)
        }
        return p
    }
    /// The dot grid: the recording bird's own.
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

    /// `text` with its first `shown` characters showing (counted in `text`, a key's
    /// markup and all) and its keys as keycaps.
    static func attributed(_ text: String, shown: Int, white: Bool = false) -> NSAttributedString {
        let para = NSMutableParagraphStyle()
        para.lineHeightMultiple = 1.08
        let font = PillStyle.font(size: fontSize, weight: .regular), colour = ink(white: white)
        let s = NSMutableAttributedString()
        var i = 0, spec: String?, specAt = 0
        for c in text {
            defer { i += 1 }
            if c == keyOpen { spec = ""; specAt = i; continue }
            if c == keyClose, let k = spec {
                s.append(NSAttributedString(attachment: keycaps(Keycap.keys(k), ink: colour, visible: specAt < shown, font: font)))
                spec = nil
                continue
            }
            if spec != nil { spec?.append(c); continue }
            s.append(NSAttributedString(string: String(c), attributes: [.foregroundColor: i < shown ? colour : NSColor.clear]))
        }
        s.addAttributes([.font: font, .paragraphStyle: para], range: NSRange(location: 0, length: s.length))
        return s
    }

    /// The caps for one key, inline: centred on the capitals' middle, drawn when shown.
    private static func keycaps(_ keys: [Keycap.Key], ink: NSColor, visible: Bool, font: NSFont) -> NSTextAttachment {
        let h = capHeight, size = NSSize(width: Keycap.width(keys, height: h, gap: capGap), height: h)
        let a = NSTextAttachment()
        a.image = NSImage(size: size, flipped: false) { _ in
            if visible { Keycap.draw(keys, at: .zero, height: h, gap: capGap, ink: ink) }
            return true
        }
        a.bounds = NSRect(x: 0, y: ((font.capHeight - h) / 2).rounded(), width: size.width, height: h)
        return a
    }

    /// The outline, tail on the left, in a box whose bottom left is the tail tip:
    /// the body runs from x = `tail` to the right and from y = `drop` up; its
    /// bottom left corner is replaced by a curve that leaves the left side,
    /// sweeps down and out to the tip and hollows back under to the bottom,
    /// meeting both edges at a tangent.
    static func outline(in r: NSRect) -> NSBezierPath {
        let t = SpeechBubble.tail, d = SpeechBubble.drop
        let body = NSRect(x: r.minX + t, y: r.minY + d, width: r.width - t, height: r.height - d)
        let rad = min(body.height / 2, 16)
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

    /// Dots on the grid whose centres fall inside `path`: radius `r` on the
    /// outline, shrinking to none `fade` cells in. With `reach` set, only out
    /// to that far from `from`, shrinking over the last few cells: the halftone
    /// front of the bubble as it grows.
    static func dots(in path: NSBezierPath, r: CGFloat, fade: Int, from: NSPoint = .zero, reach: CGFloat = .infinity) -> NSBezierPath {
        let out = NSBezierPath(), g = pitch, b = path.bounds, front = 4 * g
        let ways: [(CGFloat, CGFloat)] = [(1, 0), (-1, 0), (0, 1), (0, -1), (0.7, 0.7), (-0.7, 0.7), (0.7, -0.7), (-0.7, -0.7)]
        var y = (b.minY / g).rounded(.down) * g + g / 2
        while y < b.maxY {
            var x = (b.minX / g).rounded(.down) * g + g / 2
            while x < b.maxX {
                defer { x += g }
                let f = reach.isInfinite ? 1 : min(1, max(0, (reach - hypot(x - from.x, y - from.y)) / front))
                guard f > 0.12, path.contains(NSPoint(x: x, y: y)) else { continue }
                // Cells to the outline, the nearest of eight ways.
                var n = 0
                while n < fade, ways.allSatisfy({ path.contains(NSPoint(x: x + $0.0 * g * CGFloat(n + 1), y: y + $0.1 * g * CGFloat(n + 1))) }) { n += 1 }
                let d = r * (max(0, 1 - CGFloat(n) / CGFloat(fade)) * f).squareRoot()
                guard d >= g * 0.08 else { continue }
                out.appendOval(in: NSRect(x: x - d, y: y - d, width: 2 * d, height: 2 * d))
            }
            y += g
        }
        return out
    }

    override func draw(_ dirtyRect: NSRect) {
        let m = BubbleView.margin, g = BubbleView.pitch
        let box = bounds.insetBy(dx: m, dy: m)
        let path = BubbleView.outline(in: NSRect(origin: .zero, size: box.size))
        path.transform(using: tailLeft ? AffineTransform(translationByX: box.minX, byY: box.minY)
            : AffineTransform(m11: -1, m12: 0, m21: 0, m22: 1, tX: box.maxX, tY: box.minY))

        // Screening in, the bubble grows out of the tail tip, over his head.
        let tip = NSPoint(x: tailLeft ? box.minX : box.maxX, y: box.minY)
        let reach = screen >= 1 ? .infinity : screen * (hypot(box.width, box.height) + 4 * g)
        // His ink in his dots: full size on the outline, none three cells in, so the words sit on clear ground.
        BubbleView.ink(white: white).setFill()
        BubbleView.dots(in: path, r: g * 0.4, fade: 3, from: tip, reach: reach).fill()
        drawNotes(tip: tip)
        guard screen >= 1 else { return }

        let p = SpeechBubble.padding, t = SpeechBubble.tail
        let textX = box.minX + (tailLeft ? t : 0) + p.width
        BubbleView.attributed(text, shown: shown, white: white).draw(
            with: NSRect(x: textX, y: box.minY + SpeechBubble.drop + p.height, width: box.width - t - 2 * p.width,
                         height: box.height - SpeechBubble.drop - 2 * p.height),
            options: [.usesLineFragmentOrigin, .usesFontLeading])
    }

    /// His notes over the tail tip, in his dots and ink, out on the side he faces.
    private func drawNotes(tip: NSPoint) {
        guard notes.alpha > 0, notes.eighths > 0 || notes.quarter > 0 else { return }
        let g = BubbleView.pitch, way: CGFloat = tailLeft ? 1 : -1, up = notes.lift * g
        BubbleView.ink(white: white).withAlphaComponent(notes.alpha).setFill()
        // Notes are drawn facing right; facing left they sit mirrored about the tip, the shapes kept.
        let k = BubbleView.noteSize
        let eighth = NSPoint(x: tip.x + way * 16 - (tailLeft ? 0 : 17 * k), y: tip.y + 8 + up)
        let quarter = NSPoint(x: tip.x + way * (22 + 24 * k), y: tip.y + 16 + up)
        if notes.eighths > 0 {
            BubbleView.dots(in: BubbleView.note(beamed: true, at: eighth, size: notes.eighths * k), r: g * 0.45, fade: 99).fill()
        }
        if notes.quarter > 0 {
            BubbleView.dots(in: BubbleView.note(beamed: false, at: quarter, size: notes.quarter * k), r: g * 0.45, fade: 99).fill()
        }
    }
}
