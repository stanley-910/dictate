import AppKit
import CoreImage
import SwiftUI

/// The tutorial, in the setup window after Done: real takes into the window,
/// the real pill pinned at its foot, each lesson moving on when you have done it.
@MainActor final class TutorialModel: ObservableObject {
    enum Lesson: Int, CaseIterable {
        /// Press to start, press to stop and paste.
        case toggle
        /// Hold while you talk, let go to paste.
        case hold
        /// Keep holding ⌃ past the stop to send.
        case send
        /// Swipe back over a slip; Escape to throw the take away is told here too.
        case rewind
        case finished
    }

    /// Where a live lesson stands.
    enum Phase: Equatable { case waiting, recording, transcribing, done }

    /// What the app reports while a lesson is open.
    enum Event: Equatable {
        case started
        /// `held`: the key was held down through the take and let go to stop it.
        case stopped(held: Bool)
        case cancelled
        case rewound
        /// The take's text arrived in the window.
        case pasted(String)
        /// It arrived and was sent: ⌃ was held on past the stop.
        case sent(String)
    }

    @Published private(set) var lesson: Lesson
    @Published private(set) var phase: Phase = .waiting
    /// What has landed in the window's text card this lesson.
    @Published var typed = ""
    /// The chat lessons' sent messages, oldest first.
    @Published private(set) var sent: [String] = []
    /// What sits in the chat's bar, not sent.
    @Published private(set) var bar = ""
    /// The send lesson: the last take pasted without sending.
    @Published private(set) var missedSend = false
    /// The rewind lesson: a rewind was made in the take now pasted.
    @Published private(set) var rewound = false
    let hotkey: String
    /// The key held past the stop to send, as a keycap; nil when none sends,
    /// and the send lesson is skipped.
    let sendKey: String?
    let cancelConfirmSeconds: Double
    var finish: () -> Void = {}
    /// The shortcut's key (its non-modifier part) is down now.
    @Published var keyDown = false
    /// The real pill is up over the slot (`Indicator.onShown`).
    @Published var pillLive = false
    /// The pill's slot in the window, top-left origin; the app pins the pill there.
    var slot: CGRect = .zero
    /// How long "Nice" shows before the next lesson opens.
    var praiseHold: TimeInterval = 1.4
    private var heldThisTake = false
    private var advance: DispatchWorkItem?

    init(lesson: Lesson = .toggle, hotkey: String = "control+space", sendKey: String? = "⌃", cancelConfirmSeconds: Double = 10) {
        self.lesson = lesson
        self.hotkey = hotkey
        self.sendKey = sendKey
        self.cancelConfirmSeconds = cancelConfirmSeconds
    }

    /// Every lesson listens to the hotkey.
    var live: Bool { lesson != .finished }
    /// The lessons this run teaches, in order.
    var lessons: [Lesson] { Lesson.allCases.filter { $0 != .finished && ($0 != .send || sendKey != nil) } }
    /// How long a sent message shows in the bar before it goes up into the chat.
    var sendHold: TimeInterval = 0.5

    func handle(_ event: Event) {
        guard live, phase != .done else { return }
        switch event {
        case .started:
            phase = .recording
            heldThisTake = false
            rewound = false
        case .stopped(let held):
            heldThisTake = held
            phase = .transcribing
        case .cancelled:
            phase = .waiting
        case .rewound:
            if lesson == .rewind { rewound = true }
        case .sent(let text) where lesson == .send:
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { phase = .waiting; return }
            // In the bar a moment, then up into the chat: the Return Hum pressed.
            bar = text
            missedSend = false
            DispatchQueue.main.asyncAfter(deadline: .now() + sendHold) { [weak self] in
                guard let self, self.lesson == .send else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    self.sent.append(text)
                    self.bar = ""
                    self.phase = .done
                }
                self.scheduleNext()
            }
        case .pasted(let text) where lesson == .send:
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            bar = text
            missedSend = !text.isEmpty
            phase = .waiting
        case .pasted(let text), .sent(let text):
            let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { phase = .waiting; return }
            if lesson == .rewind { sent.append(text) } else { typed = text }
            // Hold has to be held; rewind has to be rewound. Otherwise: once more.
            if (lesson == .hold && !heldThisTake) || (lesson == .rewind && !rewound) {
                phase = .waiting
                return
            }
            phase = .done
            if lesson != .rewind { scheduleNext() }
        }
    }

    private func scheduleNext() {
        advance?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.next() }
        advance = work
        DispatchQueue.main.asyncAfter(deadline: .now() + praiseHold, execute: work)
    }

    func next() {
        advance?.cancel()
        guard var n = Lesson(rawValue: lesson.rawValue + 1) else { return finish() }
        if n == .send && sendKey == nil { n = .rewind }
        withAnimation(.easeOut(duration: 0.15)) {
            lesson = n
            phase = .waiting
            typed = ""
            rewound = false
            bar = ""
            missedSend = false
            sent = []
        }
        if n == .finished { finish() }
    }

    // MARK: Words

    var keys: [String] { ShortcutRecorder.parts(hotkey) }

    var line: String {
        switch (lesson, phase) {
        case (.toggle, .waiting): "Press \(keyText) to start."
        case (.toggle, .recording): "Say a sentence, then press \(keyText) again."
        case (.hold, .waiting), (.hold, .recording):
            "Hold \(keyText) while you talk. Let go of both keys when you're done."
        case (.toggle, .transcribing), (.hold, .transcribing), (.rewind, .transcribing): "Writing it down…"
        case (.toggle, .done): "Nice. Your words land wherever you're typing."
        case (.hold, .done): "That's hold to talk."
        case (.send, .waiting):
            missedSend ? "That pasted without sending. This time keep holding \(sendText) after the second press."
                : "To send it too: press \(keyText) and say a message."
        case (.send, .recording): "Done? Press \(keyText) again, and keep holding \(sendText)."
        case (.send, .transcribing): "Keep holding \(sendText)…"
        case (.send, .done): "Sent, no Return needed."
        case (.rewind, .waiting):
            "Start recording and say something you'd take back."
        case (.rewind, .recording):
            rewound ? "Keep talking, then press \(keyText) to finish."
                : "Now swipe left on the waveform with two fingers to cut that back, then keep talking. Esc throws the whole take away."
        case (.rewind, .done): "Cut and carried on. That's all there is to it."
        case (.finished, _): ""
        }
    }

    private var keyText: String { ShortcutRecorder.display(hotkey) }
    private var sendText: String { sendKey ?? "⌃" }
}

// MARK: Views

struct TutorialView: View {
    @ObservedObject var model: TutorialModel
    let look: PillLook
    /// For renders: the pill the app pins over the slot while a take is live.
    var pinned: PillPreview.State? = nil
    @Environment(\.humTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            switch model.lesson {
            case .toggle, .hold: TutorialCard(text: model.typed).padding(.top, 52)
            case .send: TutorialChat(agent: "What should I change in the README?", sent: model.sent, bar: model.bar).padding(.top, 52)
            case .rewind: TutorialChat(agent: "What's the plan for today?", sent: model.sent, bar: model.bar).padding(.top, 52)
            case .finished: EmptyView()
            }
            if model.lesson != .finished {
                Spacer(minLength: 0)
                TutorialLine(text: model.line)
                // The real pill is pinned over this spot while a live lesson records.
                Group {
                    if let pinned { PillPreview(look: look, state: pinned) }
                    // The pill, off and greyed, where it comes alive: always there but
                    // while the real one is up over it, through every lesson.
                    else if !model.pillLive {
                        OffPill(look: look).transition(.opacity)
                    } else { Color.clear }
                }
                .animation(.easeOut(duration: 0.2), value: model.pillLive)
                .frame(maxWidth: .infinity)
                .frame(height: TutorialView.pillSlot)
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { model.slot = g.frame(in: .global) }
                        .onChange(of: g.frame(in: .global)) { _, f in model.slot = f }
                })
                TutorialKeys(model: model).padding(.bottom, 26)
            }
            TutorialFooter(model: model)
        }
    }

    static let pillSlot: CGFloat = 64
    /// The slot's centre above the window's bottom edge: footer, keys, half the slot.
    static let pillFromBottom: CGFloat = 70 + 48 + pillSlot / 2
}

/// The pill, off: the real pill's own surface, look, font and width, drawn once at
/// 0:00 with a silent waveform and greyed. Nothing moves; the real one comes alive over it.
struct OffPill: NSViewRepresentable {
    var look: PillLook

    func makeNSView(context: Context) -> OffPillView { OffPillView() }
    func updateNSView(_ view: OffPillView, context: Context) { view.show(look: look) }
}

final class OffPillView: NSView {
    private let wave = WaveView()
    private lazy var surface = PillSurface(frame: NSRect(origin: .zero, size: OffPillView.size), wave: wave, standIn: true)
    /// The live pill's size: its resting width as you left it, its height.
    static var size: NSSize { NSSize(width: PillWidth.saved, height: PillStyle.size.height) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerUsesCoreImageFilters = true
        // The live pill is dark glass on any desktop, in light mode too.
        appearance = NSAppearance(named: .darkAqua)
        addSubview(surface)
        let now = Date()
        wave.mode = .recording
        wave.takeStart = now
        wave.since = now
        wave.frozenNow = now
        wave.reset()
        wave.preview(levels: Array(repeating: 0, count: PillStyle.bars), level: 0, sweep: nil)
        // Grey, and dimmer: plainly off.
        alphaValue = 0.5
        layer?.filters = CIFilter(name: "CIColorControls", parameters: [kCIInputSaturationKey: 0]).map { [$0] }
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(look: PillLook) {
        surface.look = look
        surface.highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        wave.needsDisplay = true
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let s = OffPillView.size
        surface.frame = NSRect(x: ((bounds.width - s.width) / 2).rounded(), y: ((bounds.height - s.height) / 2).rounded(),
                               width: s.width, height: s.height)
    }

    // Clicks pass to the window: it is a picture of the pill.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The one line that says what to do, just above the waveform.
struct TutorialLine: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 420, minHeight: 34, alignment: .bottom)
            .padding(.horizontal, 28)
    }
}

/// The keys for the lesson, under the waveform.
struct TutorialKeys: View {
    @ObservedObject var model: TutorialModel

    var body: some View {
        HStack(spacing: 6) {
            switch model.lesson {
            case .toggle, .hold, .send, .rewind:
                // As the keys are now: modifiers from the keyboard, the rest from the shortcut.
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                    let flags = NSEvent.modifierFlags
                    HStack(spacing: 6) {
                        ForEach(model.keys, id: \.self) { TutorialKey(label: $0, down: TutorialKeys.isDown($0, flags: flags, keyDown: model.keyDown)) }
                    }
                }
                if model.lesson == .hold { Text("hold").font(.system(size: 12)).foregroundStyle(.secondary) }
            case .finished: EmptyView()
            }
        }
        .frame(minHeight: 28)
    }

    static func isDown(_ label: String, flags: NSEvent.ModifierFlags, keyDown: Bool) -> Bool {
        switch label {
        case "⌃": flags.contains(.control)
        case "⌥": flags.contains(.option)
        case "⇧": flags.contains(.shift)
        case "⌘": flags.contains(.command)
        case "fn": flags.contains(.function)
        default: keyDown
        }
    }
}

/// A key as the design draws one; down, it lights white.
struct TutorialKey: View {
    let label: String
    var down = false
    @Environment(\.humTheme) private var theme

    var body: some View {
        Text(label)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(down ? Color.black : Color.primary)
            .padding(.horizontal, 7)
            .frame(minWidth: 24, minHeight: 22)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(down ? Color.white : theme.key))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(down ? theme.strong : .clear, lineWidth: 0.5))
            .shadow(color: down ? .white.opacity(0.5) : .clear, radius: 4)
    }
}

/// Where the first lessons' words land: a plain card the paste goes into.
struct TutorialCard: View {
    let text: String
    @Environment(\.humTheme) private var theme

    var body: some View {
        Text(text.isEmpty ? "Your words land here." : text)
            .font(.system(size: 15))
            .foregroundStyle(text.isEmpty ? .tertiary : .primary)
            .frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.inset))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(theme.border, lineWidth: 0.5))
            .padding(.horizontal, 28)
    }
}

/// A made-up chat with an agent: its question, what you sent, and the bar you type in.
struct TutorialChat: View {
    let agent: String
    let sent: [String]
    let bar: String
    @Environment(\.humTheme) private var theme

    var body: some View {
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                bubble(agent, mine: false)
                ForEach(Array(sent.enumerated()), id: \.offset) { bubble($0.element, mine: true) }
            }
            .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
            HStack(spacing: 8) {
                Text(bar.isEmpty ? "Message the agent" : bar)
                    .font(.system(size: 13))
                    .foregroundStyle(bar.isEmpty ? .tertiary : .primary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(bar.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(theme.picked))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 38)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.inset))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(theme.border, lineWidth: 0.5))
        }
        .padding(.horizontal, 28)
    }

    private func bubble(_ text: String, mine: Bool) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(mine ? theme.pickedText : Color.primary)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(mine ? theme.picked : theme.selected))
            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }
}

struct TutorialFooter: View {
    @ObservedObject var model: TutorialModel
    @Environment(\.humTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(model.lessons, id: \.self) { l in
                    Circle().fill(l == model.lesson ? theme.picked : theme.off).frame(width: 6, height: 6)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Lesson \((model.lessons.firstIndex(of: model.lesson) ?? 0) + 1) of \(model.lessons.count)")
            Spacer()
            if model.lesson != .rewind || model.phase != .done {
                Button("Skip Tutorial") { model.finish() }.buttonStyle(SetupButtonStyle(primary: false))
            }
            if model.lesson == .rewind && model.phase == .done {
                Button("Start Dictating") { model.finish() }
                    .buttonStyle(SetupButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
        .overlay(alignment: .top) { Rectangle().fill(theme.border).frame(height: 0.5) }
    }
}
