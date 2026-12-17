import AppKit
import AVFoundation
import ApplicationServices
import SwiftUI

/// What Hum asks macOS for, in the order setup asks.
enum Permission: String, CaseIterable, Identifiable {
    case microphone, accessibility, screenRecording

    var id: String { rawValue }
    var required: Bool { self != .screenRecording }

    var title: String {
        switch self {
        case .microphone: "Microphone"
        case .accessibility: "Accessibility"
        case .screenRecording: "Screen Recording"
        }
    }

    var detail: String {
        switch self {
        case .microphone: "To hear you while you dictate."
        case .accessibility: "To notice your shortcut, and to type your words where the cursor is."
        case .screenRecording: "For looks only. The recording bird and its waveform turn black or white to stand out from what's behind them; without it they can get lost on busy screens. Not needed with the pill. Hum looks at a small patch around the bird about once a second, and never saves or sends a picture."
        }
    }

    /// Its list in System Settings › Privacy & Security.
    var pane: URL {
        let anchor = switch self {
        case .microphone: "Privacy_Microphone"
        case .accessibility: "Privacy_Accessibility"
        case .screenRecording: "Privacy_ScreenCapture"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
    }

    enum State: Equatable { case allowed, notAsked, denied }

    /// As macOS has it now. The microphone alone can be asked in place; the
    /// other two are switched on in System Settings.
    static var check: (Permission) -> State = { p in
        switch p {
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: .allowed
            case .notDetermined: .notAsked
            default: .denied
            }
        case .accessibility: AXIsProcessTrusted() ? .allowed : .notAsked
        case .screenRecording: CGPreflightScreenCaptureAccess() ? .allowed : .notAsked
        }
    }
}

/// The first-run window: welcome, permissions, privacy choices, done.
@MainActor final class SetupModel: ObservableObject {
    enum Step: Int, CaseIterable { case welcome, permissions, privacy, done }

    @Published var step: Step
    @Published private(set) var states: [Permission: Permission.State] = [:]
    /// Sent to System Settings: shows how to switch Hum on there.
    @Published var sent: Set<Permission> = []
    let settings: SettingsModel
    /// After Done, once the shortcut is pressed there.
    @Published var tutorial: TutorialModel?
    var finish: () -> Void = {}
    /// Each step reached, to reopen there if Hum quits first.
    var reached: (Step) -> Void = { _ in }
    private var poll: Timer?

    init(step: Step = .welcome, settings: SettingsModel) {
        self.step = step
        self.settings = settings
        refresh()
    }

    func refresh() {
        var next: [Permission: Permission.State] = [:]
        for p in Permission.allCases { next[p] = Permission.check(p) }
        if next != states { states = next }
    }

    func state(_ p: Permission) -> Permission.State { states[p] ?? .notAsked }
    var requiredAllowed: Bool { Permission.allCases.filter(\.required).allSatisfy { state($0) == .allowed } }

    /// macOS reports a switch flipped in System Settings only when asked, so
    /// look once a second while the window is open.
    func startPolling() {
        poll?.invalidate()
        poll = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }
    func stopPolling() { poll?.invalidate(); poll = nil }

    func ask(_ p: Permission) {
        switch p {
        case .microphone where state(p) == .notAsked:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                DispatchQueue.main.async { self?.refresh() }
            }
            return
        case .screenRecording:
            // Asking ScreenCaptureKit puts Hum in the list; it opens the list itself.
            BirdBackdrop.ask()
        default:
            NSWorkspace.shared.open(p.pane)
        }
        // For the + button's file dialog: ⌘⇧G, then paste.
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(Bundle.main.bundlePath, forType: .string)
        sent.insert(p)
        log("setup: sent to System Settings for \(p.title)")
    }

    func next() {
        guard let n = Step(rawValue: step.rawValue + 1) else { return finish() }
        withAnimation(.easeOut(duration: 0.15)) { step = n }
        reached(n)
    }
    func back() {
        guard let b = Step(rawValue: step.rawValue - 1) else { return }
        withAnimation(.easeOut(duration: 0.15)) { step = b }
    }
}

final class SetupWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var model: SetupModel?
    var onClose: () -> Void = {}
    var onFinish: () -> Void = {}
    var onStep: (SetupModel.Step) -> Void = { _ in }

    var isOpen: Bool { window?.isVisible == true }

    /// The tutorial's live lesson, if the window is in front on one.
    @MainActor var liveTutorial: TutorialModel? {
        guard let window, window.isVisible, NSApp.isActive, let t = model?.tutorial, t.live else { return nil }
        return t
    }

    /// A shortcut press in front on Done opens the tutorial; on a live lesson it
    /// is that lesson's take. nil: the take is an ordinary one.
    @MainActor func tutorialTake(cancelConfirmSeconds: Double) -> TutorialModel? {
        guard let window, window.isVisible, NSApp.isActive, let model else { return nil }
        if model.tutorial == nil, model.step == .done {
            let t = TutorialModel(hotkey: model.settings.config.hotkey, sendKey: model.settings.config.sendKeycap,
                                  cancelConfirmSeconds: cancelConfirmSeconds)
            t.finish = { [weak model] in model?.finish() }
            withAnimation(.easeOut(duration: 0.15)) { model.tutorial = t }
            onTutorial()
        }
        return liveTutorial
    }

    /// Opened the tutorial.
    var onTutorial: () -> Void = {}

    /// The tutorial showing in the window, live lesson or not.
    @MainActor var shownTutorial: TutorialModel? { window == nil ? nil : model?.tutorial }

    /// The tutorial from its first lesson, setup's steps skipped: from the menu.
    @MainActor func showTutorial(settings: SettingsModel, cancelConfirmSeconds: Double) {
        show(settings: settings, at: .done)
        guard let model else { return }
        let t = TutorialModel(hotkey: model.settings.config.hotkey, sendKey: model.settings.config.sendKeycap,
                              cancelConfirmSeconds: cancelConfirmSeconds)
        t.finish = { [weak model] in model?.finish() }
        model.tutorial = t
    }

    /// Where on screen the pill's centre goes: the slot at the window's foot,
    /// centred across it. Before the slot is laid out (the press that opens the
    /// tutorial), where it will be.
    @MainActor var pillSpot: NSPoint? {
        guard let window else { return nil }
        let f = window.frame
        if let t = model?.tutorial, let content = window.contentView, t.slot != .zero {
            return NSPoint(x: f.midX, y: f.minY + content.bounds.height - t.slot.midY)
        }
        return NSPoint(x: f.midX, y: f.minY + TutorialView.pillFromBottom)
    }

    @MainActor func show(settings: SettingsModel, at step: SetupModel.Step = .welcome) {
        if window == nil {
            let m = SetupModel(step: step, settings: settings)
            m.finish = { [weak self] in self?.onFinish(); self?.window?.close() }
            m.reached = { [weak self] in self?.onStep($0) }
            model = m
            let w = NSWindow(contentViewController: NSHostingController(rootView: SetupView(model: m)))
            w.title = "Welcome to Hum"
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.setContentSize(SetupView.size)
            w.center()
            w.delegate = self
            window = w
        }
        model?.startPolling()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        MainActor.assumeIsolated { model?.stopPolling() }
        window = nil
        model = nil
        onClose()
    }
}

// MARK: Views

struct SetupView: View {
    static let size = NSSize(width: 560, height: 620)
    @ObservedObject var model: SetupModel
    @Environment(\.humTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            if let t = model.tutorial {
                TutorialView(model: t, look: PillLook(model.settings.config))
                    .transition(.opacity)
            } else {
            Group {
                switch model.step {
                case .welcome: SetupWelcome()
                case .permissions: SetupPermissions(model: model)
                case .privacy: SetupPrivacy(settings: model.settings)
                case .done: SetupDone(hotkey: model.settings.config.hotkey)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .transition(.opacity)
            SetupFooter(model: model)
            }
        }
        .frame(minWidth: Self.size.width, maxWidth: .infinity, minHeight: Self.size.height, maxHeight: .infinity)
        .background(theme.window)
        .toggleStyle(FlipToggleStyle())
        .tint(theme.on)
        // No blue ring round the focused button: Return still presses the default one.
        .focusEffectDisabled()
        .ignoresSafeArea()
    }
}

/// Where you are, and the way on.
struct SetupFooter: View {
    @ObservedObject var model: SetupModel
    @Environment(\.humTheme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(SetupModel.Step.allCases, id: \.self) { s in
                    Circle().fill(s == model.step ? theme.picked : theme.off).frame(width: 6, height: 6)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Step \(model.step.rawValue + 1) of \(SetupModel.Step.allCases.count)")
            Spacer()
            if model.step != .welcome && model.step != .done {
                Button("Back") { model.back() }.buttonStyle(SetupButtonStyle(primary: false))
            }
            Button(title) { model.next() }
                .buttonStyle(SetupButtonStyle(primary: true))
                .keyboardShortcut(.defaultAction)
                .disabled(model.step == .permissions && !model.requiredAllowed)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
        .overlay(alignment: .top) { Rectangle().fill(theme.border).frame(height: 0.5) }
    }

    private var title: String {
        switch model.step {
        case .welcome: "Get Started"
        case .permissions, .privacy: "Continue"
        case .done: "Start Dictating"
        }
    }
}

/// Graphite, as the design's picked segment; plain text for the other.
struct SetupButtonStyle: ButtonStyle {
    let primary: Bool
    @Environment(\.humTheme) private var theme
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: primary ? .medium : .regular))
            .foregroundStyle(primary ? theme.pickedText : Color.primary)
            .padding(.horizontal, 14)
            .frame(minHeight: 28)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(primary ? theme.picked : theme.selected))
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.35)
            .contentShape(Rectangle())
    }
}

/// Gaz, large, over a title and a line.
struct SetupHero: View {
    let title: String
    let line: String
    var flying = false

    var body: some View {
        VStack(spacing: 14) {
            Group {
                if flying { FlyingGaz() } else { GazImage(image: MenuBarIcon.bird) }
            }
            .frame(height: 72)
            .accessibilityHidden(true)
            Text(title).font(.system(size: 20, weight: .semibold))
            Text(line)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 360)
        }
    }
}

struct SetupWelcome: View {
    var body: some View {
        VStack {
            Spacer()
            SetupHero(title: "Welcome to Hum",
                      line: "Talk, and your words appear wherever you type. Everything runs on this Mac.")
            Spacer()
        }
    }
}

struct SetupPermissions: View {
    @ObservedObject var model: SetupModel

    var body: some View {
        Form {
            PageTitle("Permissions")
            Section {
                row(.microphone)
                row(.accessibility)
            } header: {
                VStack(alignment: .leading, spacing: 22) {
                    Text("Your privacy matters: nothing you say leaves this Mac. Hum needs the first two to work; the last is optional.")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .textCase(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, -16)
                    SectionHeader("Needed")
                }
            }
            Section {
                row(.screenRecording)
            } header: { SectionHeader("Optional") }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder private func row(_ p: Permission) -> some View {
        let state = model.state(p)
        LabeledContent {
            if state == .allowed {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .labelStyle(AllowedLabel())
            } else {
                Button(p == .microphone && state == .notAsked ? "Allow" : "Open Settings") { model.ask(p) }
                    .buttonStyle(SetupButtonStyle(primary: true))
            }
        } label: {
            Described(p.title, p.detail)
        }
        if state != .allowed && (model.sent.contains(p) || state == .denied) {
            SwitchOnHint(permission: p)
        }
    }
}

struct AllowedLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.foregroundStyle(.green)
            configuration.title.foregroundStyle(.secondary)
        }
        .font(.system(size: 13))
    }
}

/// After System Settings opens: switch Hum on there, or put it in the list.
struct SwitchOnHint: View {
    let permission: Permission

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            // Gaz stands in for Hum.app: dropping him on the list adds the app,
            // as picking it with + would.
            Image(nsImage: MenuBarIcon.bird)
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 36, height: 32)
                .foregroundStyle(.primary)
                .onDrag { NSItemProvider(object: Bundle.main.bundleURL as NSURL) }
                .help("Drag into the list in System Settings")
                .accessibilityLabel("Hum app, drag into the list")
            Described("Switch on Hum in the list",
                      permission == .microphone
                        ? "Then come back here."
                        : "Not listed? Drag Gaz into it, or click +, press ⌘⇧G and paste: the path is copied.")
        }
        .padding(.leading, 2)
    }
}

struct SetupPrivacy: View {
    @ObservedObject var settings: SettingsModel

    var body: some View {
        let c = settings.config
        Form {
            PageTitle("Your Data")
            Section {
                Toggle(isOn: settings.toggle(\.checkForUpdates, "checkForUpdates")) {
                    Described("Check for updates", "Once a day, Hum looks for a newer release. This is the only network call Hum makes.")
                }
            }
            Section {
                Toggle(isOn: Binding(get: { c.keepRecordings > 0 }, set: { settings.set("keepRecordings", $0 ? 1.0 : 0.0) })) {
                    Described("Keep your last take", "So you can teach Hum a word it got wrong, or get the take back and transcribe it again after a cancel, a crash or an accidental quit. The next take replaces it.")
                }
            } header: {
                SectionHeader("Saved on this Mac")
            } footer: {
                Text("Change what's kept any time in Settings.").font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

struct SetupDone: View {
    let hotkey: String

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            SetupHero(title: "You're all set", line: "Press your shortcut to try it here.", flying: true)
            Keycaps(keys: ShortcutRecorder.parts(hotkey))
            Spacer()
        }
    }
}

/// The bird icon drawn large in the text colour.
struct GazImage: View {
    let image: NSImage
    var body: some View {
        Image(nsImage: image)
            .renderingMode(.template)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .foregroundStyle(.primary)
    }
}

/// Gaz flying as the recording bird does: the same held poses, the slow steady
/// stroke of a quiet take with its rise and fall, no sway, drawn
/// at 24 frames a second. No heart. Still under Reduce Motion.
struct FlyingGaz: View {
    @Environment(\.accessibilityReduceMotion) private var still
    /// The recording bird's stroke when nobody is talking (`BirdFlight.Driver`, flying).
    static let beatHz = 0.85, amp = 0.6, fps = 24.0

    var body: some View {
        if still { frame(at: 0) } else {
            TimelineView(.animation(minimumInterval: 1 / Self.fps)) { context in
                frame(at: context.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    private func frame(at t: Double) -> some View {
        let f = Self.pose(at: t, still: still)
        return GazImage(image: MenuBarIcon.bird(f.frame)).offset(y: f.bob)
    }

    /// The pose and bob (points, down positive) at time `t` in seconds, held
    /// for a whole frame. He does not tilt.
    static func pose(at t: Double, still: Bool) -> (frame: MenuBarIcon.Frame, bob: Double) {
        if still { return (MenuBarIcon.Frame(), 0) }
        // On the frame: tilt and bob step with the wings, not between them.
        let t = (t * fps).rounded(.down) / fps
        let phi = (t * beatHz * 2 * .pi).truncatingRemainder(dividingBy: 2 * .pi)
        // A small bob: the recording bird's rise and fall and downstroke lift, at two fifths.
        let bob = -(1.0 * sin(t * 2 * .pi / 1.7) + 0.6 * amp * sin(phi))
        return (MenuBarIcon.frame(phi: phi, amp: amp), bob)
    }
}
