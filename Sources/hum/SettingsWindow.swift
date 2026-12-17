import AppKit
import Combine
import SwiftUI

/// Menu bar › Settings…: one window for everything in the config file a
/// person would change, in the system's grouped-form style. While it is
/// open Hum shows in the Dock (with the icon Appearance picks), as a normal
/// app with a window does.
final class SettingsWindow: NSObject, NSWindowDelegate {
    let model: SettingsModel
    private var window: NSWindow?

    init(actions: SettingsModel.Actions) {
        model = SettingsModel(actions: actions)
    }

    func show(_ page: SettingsModel.Page? = nil) {
        model.reload()
        if let page { model.page = page }
        if window == nil { build() }
        applyAppearance()
        NSApp.setActivationPolicy(.regular)
        applyIcon()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    var isOpen: Bool { window?.isVisible == true }

    /// The config file changed: show it, and follow a new theme or icon.
    func configChanged() {
        guard window != nil else { return syncBundleIcon() }
        model.reload()
        applyAppearance()
        applyIcon()
    }

    /// From launch: the icon follows the theme while Settings is closed too.
    func watchIcon() {
        syncBundleIcon()
        launchAppearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { self?.applyIcon() }
        }
    }
    private var launchAppearanceObservation: NSKeyValueObservation?

    private func build() {
        let host = NSHostingController(rootView: SettingsView(model: model))
        let w = NSWindow(contentViewController: host)
        w.title = "Hum Settings"
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.toolbarStyle = .unified
        w.isReleasedWhenClosed = false
        w.setContentSize(NSSize(width: 820, height: 620))
        w.minSize = NSSize(width: 700, height: 460)
        w.center()
        w.setFrameAutosaveName("HumSettings")
        w.delegate = self
        window = w
        // The Dock icon follows the system's light and dark when Appearance says to.
        // A theme or icon picked here applies at once, not at the daemon's next reload.
        configObservation = model.$config.receive(on: DispatchQueue.main).sink { [weak self] _ in
            self?.applyAppearance()
            self?.applyIcon()
        }
    }
    private var configObservation: AnyCancellable?

    private func applyAppearance() {
        window?.appearance = switch model.config.appearance {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    /// The Dock icon: paper or night, or whichever matches the window's look.
    private func applyIcon() {
        if isOpen {
            let name = night ? "AppIconNight" : "AppIcon"
            NSApp.applicationIconImage = Bundle.main.image(forResource: name) ?? NSApp.applicationIconImage
        }
        syncBundleIcon()
    }

    /// Night or paper, from App icon and, for System, the look Settings would have.
    private var night: Bool {
        SettingsWindow.wantsNight(icon: model.config.appIcon, appearance: model.config.appearance,
                                  systemDark: NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
    }

    static func wantsNight(icon: Config.AppIconChoice, appearance: Config.Appearance, systemDark: Bool) -> Bool {
        switch icon {
        case .paper: return false
        case .night: return true
        case .system:
            switch appearance {
            case .light: return false
            case .dark: return true
            case .system: return systemDark
            }
        }
    }

    /// With Settings closed Hum has no Dock icon of its own: a Dock tile kept
    /// for it, Finder and Launchpad show the app file's icon, which is paper.
    /// So night goes on the file as a custom icon, and comes off for paper.
    private func syncBundleIcon() {
        let app = Bundle.main.bundlePath
        guard app.hasSuffix(".app") else { return }
        let custom = FileManager.default.fileExists(atPath: app + "/Icon\r")
        let night = self.night
        guard night != custom else { return }
        let image = night ? Bundle.main.image(forResource: "AppIconNight") : nil
        if NSWorkspace.shared.setIcon(image, forFile: app, options: []) {
            NSWorkspace.shared.noteFileSystemChanged(app)
            log("app icon set to \(night ? "night" : "paper")")
        }
    }

    func windowWillClose(_ notification: Notification) {
        model.actions.suspendHotkeys(false)
        // Back to a menu bar app: no Dock icon.
        NSApp.setActivationPolicy(.accessory)
    }
}

// MARK: Layout

/// A page's title, as the first thing in its form: it scrolls away with
/// the page rather than staying pinned above it.
/// A section header styled outright. The first section under a `PageTitle`
/// would otherwise get the small grey caption style, unlike the rest.
struct SectionHeader: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary).textCase(nil)
    }
}

struct PageTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Section {
        } header: {
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.primary)
                .textCase(nil)
                .padding(.top, 16)
                .padding(.bottom, 14)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @Environment(\.humTheme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model)
                .frame(width: 210)
                .background(theme.sidebar)
            Rectangle().fill(theme.border).frame(width: 0.5)
            VStack(alignment: .leading, spacing: 0) {
                if let problem = model.problem {
                    Text(problem).font(.callout).foregroundStyle(.red).padding(.horizontal, 28).padding(.top, 36)
                }
                Group {
                    switch model.page {
                    case .general: GeneralPage(model: model)
                    case .appearance: AppearancePage(model: model)
                    case .shortcuts: ShortcutsPage(model: model)
                    case .transcription: TranscriptionPage(model: model)
                    case .dictionary: DictionaryPage(model: model)
                    case .recordings: RecordingsPage(model: model)
                    case .updates: UpdatesPage(model: model)
                    }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(theme.window)
        }
        .toggleStyle(FlipToggleStyle())
        .tint(theme.on)
        .ignoresSafeArea()
    }
}

/// The design's sidebar: its own line icons, and a grey wash for the page you are on.
struct Sidebar: View {
    @ObservedObject var model: SettingsModel
    @Environment(\.humTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsModel.Page.allCases) { page in
                Button { model.page = page } label: {
                    HStack(spacing: 9) {
                        PageIcon(page: page)
                        Text(page.title)
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 4).fill(model.page == page ? theme.selected : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .accessibilityAddTraits(model.page == page ? .isSelected : [])
            }
            Spacer(minLength: 0)
            SidebarFooter().padding(.horizontal, -10).padding(.bottom, -14)
        }
        .padding(.horizontal, 10)
        .padding(.top, 44)
        .padding(.bottom, 14)
    }
}

/// The name and version, the copyright, and the bird.
struct SidebarFooter: View {
    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("Hum").font(.system(size: 12, weight: .semibold))
                    Text(Update.currentVersion?.description ?? Update.current)
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Text("© 2026 Stanley Wang").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }
            Spacer(minLength: 0)
            Image(nsImage: MenuBarIcon.bird)
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(height: 24)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// A row title with a line of explanation under it.
struct Described: View {
    let title: String
    let detail: String
    init(_ title: String, _ detail: String = "") { self.title = title; self.detail = detail }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if !detail.isEmpty {
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: General

struct GeneralPage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            PageTitle(model.page.title)
            Section {
                Picker("Input", selection: Binding(get: { model.actions.selectedMicrophone() ?? "" },
                                                   set: { model.actions.pickMicrophone($0.isEmpty ? nil : $0); model.objectWillChange.send() })) {
                    Text("System Default").tag("")
                    Divider()
                    ForEach(model.devices, id: \.uid) { Text($0.name).tag($0.uid) }
                }
                Toggle(isOn: model.toggle(\.preferBuiltInMic, "preferBuiltInMic")) {
                    Described("Prefer the built-in microphone", "Keeps Bluetooth headphones in high-quality playback mode.")
                }
            } header: {
                SectionHeader("Microphone")
            }
            Section("Sound") {
                Toggle("Play sounds", isOn: model.toggle(\.sounds, "sounds"))
                Toggle("Mute speakers while recording", isOn: model.toggle(\.muteSpeakersWhileRecording, "muteSpeakersWhileRecording"))
            }
            Section("While recording") {
                Picker(selection: Binding(get: { RecordingLook(model.config) }, set: { $0.save(to: model) })) {
                    Text("Bird").tag(RecordingLook.bird)
                    Text("Pill").tag(RecordingLook.pill)
                    Text("Nothing").tag(RecordingLook.nothing)
                } label: {
                    Described("Show", "The bird: tap it to stop, scroll on it to rewind. The pill: a small bar with the waveform.")
                }
                Picker(selection: model.binding(\.indicatorPosition) { model.set("indicatorPosition", $0.rawValue) }) {
                    Text("Bottom").tag(Config.IndicatorPosition.bottom)
                    Text("Top").tag(Config.IndicatorPosition.top)
                    Text("Top Left").tag(Config.IndicatorPosition.topLeft)
                    Text("Top Right").tag(Config.IndicatorPosition.topRight)
                    Text("Bottom Left").tag(Config.IndicatorPosition.bottomLeft)
                    Text("Bottom Right").tag(Config.IndicatorPosition.bottomRight)
                } label: {
                    Described("Pill position", "Or drag the pill anywhere; it stays where you leave it.")
                }
                .disabled(RecordingLook(model.config) != .pill)
                Toggle(isOn: model.toggle(\.pillKeyHints, "pillKeyHints")) {
                    Described("Show key hints", "The keys that transcribe and cancel, by the bird or the pill.")
                }
                .disabled(RecordingLook(model.config) == .nothing)
            }
            Section("Advanced") {
                LabeledContent("Config file") {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Config.path.resolvingSymlinksInPath()]) }
                    Button("Open") { NSWorkspace.shared.open(Config.path.resolvingSymlinksInPath()) }
                }
            }
            Section("About") {
                Text("An offline dictation app.")
                Link("Source code", destination: URL(string: "https://github.com/\(Update.repo)")!)
            }
        }
        .onAppear { model.devices = AudioDevices.inputDevices() }
    }
}

// MARK: Appearance

struct AppearancePage: View {
    @ObservedObject var model: SettingsModel

    /// With the bird, the pill's own shape and glass do not show.
    private var pillOnly: Bool { RecordingLook(model.config) != .pill }

    var body: some View {
        let look = model.look
        Form {
            PageTitle(model.page.title)
            Section {
                LabeledContent("Appearance") {
                    Segments(selection: model.binding(\.appearance) { model.set("appearance", $0.rawValue) },
                             options: [(.system, "System"), (.light, "Light"), (.dark, "Dark")])
                }
                Picker(selection: model.binding(\.appIcon) { model.set("appIcon", $0.rawValue) }) {
                    Text("Match Appearance").tag(Config.AppIconChoice.system)
                    Text("Paper").tag(Config.AppIconChoice.paper)
                    Text("Night").tag(Config.AppIconChoice.night)
                } label: {
                    Described("App icon", "Shown in the Dock while Settings is open.")
                }
                Picker(selection: model.binding(\.menuBarIcon) { model.set("menuBarIcon", $0.rawValue) }) {
                    Text("Bird").tag(Config.MenuBarIconChoice.bird)
                    Text("Waveform").tag(Config.MenuBarIconChoice.waveform)
                    Text("Dot").tag(Config.MenuBarIconChoice.dot)
                    Text("Hidden").tag(Config.MenuBarIconChoice.hidden)
                } label: {
                    Described("Menu bar icon", "Hidden: open Hum again to get back to Settings.")
                }
            } header: {
                SectionHeader("Theme")
            }
            Section {
                Picker(selection: model.binding(\.birdSide) { model.set("birdSide", $0.rawValue) }) {
                    Text("Above Waveform").tag(Config.BirdSide.above)
                    Text("Below Waveform").tag(Config.BirdSide.below)
                } label: {
                    Described("Bird", "Flips when there is no room, near the top or bottom of the screen.")
                }
                .disabled(RecordingLook(model.config) != .bird)
                Picker(selection: model.binding(\.birdClock) { model.set("birdClock", $0.rawValue) }) {
                    Text("On Hover").tag(Config.BirdClock.hover)
                    Text("Always").tag(Config.BirdClock.always)
                } label: {
                    Described("Bird's timer", "Behind the bird, by its tail, when you point at it or all the time.")
                }
                .disabled(RecordingLook(model.config) != .bird)
                Toggle(isOn: Binding(get: { model.config.birdMatchesBackground },
                                     set: { on in model.set("birdMatchesBackground", on); if on { BirdBackdrop.ask() } })) {
                    Described("Match the background", BirdBackdrop.allowed || !model.config.birdMatchesBackground
                              ? "Black or white for what's under the bird and its waveform, with a soft cloud behind them where it's busy. Needs Screen Recording; Hum only looks at the small patch round them."
                              : "Screen Recording is off for Hum, so the bird follows light and dark mode. Turn it on in System Settings › Privacy & Security › Screen Recording.")
                }
                .disabled(RecordingLook(model.config) != .bird)
            } header: {
                Text("Bird")
            } footer: {
                if RecordingLook(model.config) != .bird {
                    Text("Shown while recording when General › While recording › Show is Bird.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                VStack(spacing: 10) {
                    PillPreview(look: look, state: model.previewState, typeface: PillStyle.Typeface(model.previewConfig))
                        .frame(height: 96)
                        .help("Hover to play")
                    Segments(selection: $model.previewState, options: PillPreview.State.allCases.map { ($0, $0.title) })
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .listRowBackground(Color.primary.opacity(0.03))
                LabeledContent("Waveform") {
                    Segments(selection: model.binding(\.pillWave) { model.set("pillWave", $0.rawValue) },
                             options: PillLook.Wave.allCases.map { ($0, $0.title) })
                }
                LabeledContent("Corners") {
                    Segments(selection: model.binding(\.pillCorners) { model.set("pillCorners", $0.rawValue) },
                             options: PillLook.Corners.allCases.map { ($0, $0.title) })
                }
                .disabled(pillOnly)
                LabeledContent {
                    FontPopUp(value: model.config.pillFont) { model.set("pillFont", $0) }
                        .fixedSize()
                } label: {
                    Described("Font", "For the pill and the key hints. Any font in Font Book, or a font file.")
                }
                LabeledContent("Size") {
                    // The preview follows each stop; the file is written as it is let go.
                    StopField(value: model.draftFontSize ?? model.config.pillFontSize,
                              spec: StopField.Spec(stops: [9, 9.5, 10, 10.5, 11, 11.5, 12, 12.5, 13, 14, 15, 16]) { String(format: "%g pt", $0) },
                              onChange: { model.draftFontSize = $0 }, live: true, onCommit: { model.commitFontSize() })
                    .titleAligned()
                }
                Toggle(isOn: model.toggle(\.pillTransparent, "pillTransparent")) {
                    Described("Transparency", "Lets what is behind the pill show through.")
                }
                .disabled(pillOnly)
                if look.transparent && !pillOnly {
                    LabeledContent("Amount") {
                        HStack {
                            Slider(value: Binding(get: { look.transparency }, set: { model.dragTransparency($0) }),
                                   in: PillLook.transparencyRange,
                                   onEditingChanged: { editing in if !editing { model.commitTransparency() } })
                            StopField(value: look.transparency, spec: StopField.Spec(stops: [5, 10, 15, 20, 25, 30, 40, 50, 60, 70, 80], integer: true) {
                                "\(Int($0))%"
                            }, onChange: { model.dragTransparency($0) }, live: true, onCommit: { model.commitTransparency() })
                            .titleAligned()
                        }
                    }
                }
            } header: {
                Text("Pill")
            }
            Section {
                PillColorWell(title: "Background", key: \.background, look: look, model: model)
                    .disabled(pillOnly)
                PillColorWell(title: "Waveform", key: \.waveform, look: look, model: model)
                    .disabled(pillOnly)
                PillColorWell(title: "Recording light", key: \.recording, look: look, model: model)
                    .disabled(pillOnly)
                PillColorWell(title: "Transcribing light", key: \.transcribing, look: look, model: model)
                    .disabled(pillOnly)
                PillColorWell(title: "Copied light", key: \.copied, look: look, model: model)
                    .disabled(pillOnly)
                PillColorWell(title: "Cancel armed", key: \.cancelArmed, look: look, model: model)
                    .disabled(pillOnly)
                PillColorWell(title: "Send armed", key: \.sendArmed, look: look, model: model)
                    .disabled(pillOnly)
            } header: {
                HStack {
                    Text("Colours")
                    Spacer()
                    Button("Reset to Default") { model.resetColors() }
                        .controlSize(.small)
                        .disabled(look.colors == PillLook.Colors() || pillOnly)
                }
            }
        }
    }
}

// MARK: Shortcuts

struct ShortcutsPage: View {
    @ObservedObject var model: SettingsModel

    static let symbols = ["control": "⌃", "option": "⌥", "command": "⌘", "shift": "⇧"]

    /// What holding Record does when push to talk has no key of its own:
    /// as `Trigger` has it, a lone modifier and a 0 s threshold never hold.
    static func sharedHold(_ c: Config, hold: String) -> (detail: String, placeholder: String) {
        if c.mode == .hold { return ("Record already talks while you hold it.", "Hold Record") }
        let lone = Hotkey.parse(c.hotkey)?.loneModifierKeyCode != nil
        if lone || c.holdToTalkAfterSeconds <= 0 { return ("Hold to talk, let go to paste.", "Set shortcut") }
        return ("Hold Record past \(hold) s, let go to paste.", "Hold Record")
    }

    /// A modifier held as it stops, picked from a menu on its keycap.
    private func held(_ title: String, _ detail: String, _ delivery: Config.Delivery) -> some View {
        let current = model.modifier(for: delivery)
        return LabeledContent {
            KeycapMenu(items: SettingsModel.modifierNames.map { name in
                ("\(ShortcutsPage.symbols[name] ?? "") \(name.capitalized)", { model.setModifier(name, for: delivery) })
            } + [nil, ("None", { model.setModifier(nil, for: delivery) })]) {
                if let current { Keycaps(keys: [ShortcutsPage.symbols[current] ?? current], how: "hold") }
                else { Text("None").foregroundStyle(.secondary) }
            }
        } label: {
            Described(title, detail)
        }
    }

    /// How long Send's or Copy's modifier must stay down past the stop when
    /// it is also part of Record's key; shown only then, under its row.
    @ViewBuilder private func holdTime(for delivery: Config.Delivery) -> some View {
        if let name = model.overlapping(delivery) {
            let c = model.config
            LabeledContent {
                StopField(value: c.ownModifierGraceSeconds,
                          spec: StopField.seconds([0.15, 0.2, 0.25, 0.3, 0.35, 0.4, 0.45, 0.5, 0.55, 0.6], digits: 2)) {
                    model.set("ownModifierGraceSeconds", ($0 * 100).rounded() / 100)
                }
                .titleAligned()
            } label: {
                let key = ShortcutsPage.symbols[name] ?? name
                let does = delivery == .send ? "sends" : "copies"
                Described("\(key) is also in Record",
                          "\(key) \(does) only if still down this long after you stop. Shorter is quicker; longer keeps a slow release from counting.")
                    .padding(.leading, 16)
            }
        }
    }

    private func iconButton(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 20, height: 20) }
            .buttonStyle(.borderless).foregroundStyle(.secondary).help(help)
    }

    var body: some View {
        let c = model.config
        let shared = ShortcutsPage.sharedHold(c, hold: String(format: "%g", c.holdToTalkAfterSeconds))
        // Control alone as a hotkey: its taps start and stop, so they cannot also cancel.
        let controlIsStart = c.doubleTapControlCancels
            && !HumApp.controlTapsAllowed(c, hotkeys: [c.hotkey, c.holdHotkey].compactMap { $0.flatMap(Hotkey.parse) })
        Form {
            PageTitle(model.page.title)
            Section {
                LabeledContent {
                    ShortcutField(spec: c.hotkey, isTaken: { model.owner(of: $0, own: ("Record", c.hotkey)) },
                                  onChange: { if let s = $0 { model.set("hotkey", s) } },
                                  onRecording: model.actions.suspendHotkeys).titleAligned()
                } label: {
                    Described("Record", c.mode == .hold ? "Hold to talk, let go to paste." : "Press to start, again to paste.")
                }
                LabeledContent {
                    HStack(spacing: 4) {
                        ShortcutField(spec: c.holdHotkey, placeholder: shared.placeholder,
                                      isTaken: { model.owner(of: $0, own: ("Push to talk", c.holdHotkey)) },
                                      onChange: { model.set("holdHotkey", $0) }, onRecording: model.actions.suspendHotkeys).titleAligned()
                        if c.holdHotkey != nil {
                            iconButton("xmark", "Clear") { model.set("holdHotkey", nil as String?) }
                        }
                    }
                } label: {
                    Described("Push to talk", c.holdHotkey != nil ? "Hold to talk, let go to paste." : shared.detail)
                }
                held("Send", "Hold as you stop: paste, then Return.", .send)
                holdTime(for: .send)
                held("Copy only", "Hold as you stop: copy, no paste.", .copy)
                holdTime(for: .copy)
                LabeledContent {
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(Array(c.cancelKeys.enumerated()), id: \.offset) { i, spec in
                            ShortcutField(spec: spec, forCancel: true, isTaken: { model.owner(of: $0, own: ("Cancel", spec)) },
                                          onChange: { model.setCancelKey($0, at: i) },
                                          onRecording: model.actions.suspendHotkeys)
                                .titleAligned().help("Click to change; Delete removes it")
                        }
                        if model.addingCancelKey {
                            ShortcutField(spec: nil, placeholder: "", forCancel: true, autoStart: true,
                                          isTaken: { model.owner(of: $0, own: ("Cancel", nil)) },
                                          onChange: { model.setCancelKey($0, at: nil) },
                                          onRecording: { on in
                                              model.actions.suspendHotkeys(on)
                                              if !on { model.addingCancelKey = false }
                                          })
                                .titleAligned()
                        }
                        if c.doubleTapControlCancels {
                            KeycapMenu(items: [("Remove", { model.set("doubleTapControlCancels", false) })]) {
                                VStack(alignment: .trailing, spacing: 1) {
                                    Keycaps(keys: ["⌃"], how: "twice", dim: controlIsStart)
                                    Text("no confirm").font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            .disabled(controlIsStart)
                        }
                        KeycapMenu(items: [("Shortcut…", { model.addingCancelKey = true })]
                                   + (c.doubleTapControlCancels ? [] : [("⌃ Control twice", { model.set("doubleTapControlCancels", true) })])) {
                            Image(systemName: "plus").frame(width: 20, height: 20).foregroundStyle(.secondary)
                        }
                        .help("Add a cancel key")
                    }
                } label: {
                    Described("Cancel", controlIsStart ? "Throws the take away. ⌃ twice is off while Record is ⌃ alone."
                              : "Throws the take away.")
                }
                LabeledContent {
                    StopField(value: c.cancelConfirmAfterSeconds, spec: StopField.seconds([0, 5, 10, 15, 20, 30, 45, 60], zero: "Never")) {
                        model.set("cancelConfirmAfterSeconds", ($0 * 10).rounded() / 10)
                    }
                    .titleAligned()
                } label: {
                    Described("Confirm after", "Past this, press a cancel key twice.")
                }
                LabeledContent {
                    HStack(spacing: 4) {
                        ShortcutField(spec: c.muteHotkey, keyOnly: true, isTaken: { model.owner(of: $0, own: ("Mute", c.muteHotkey)) },
                                      onChange: { model.set("muteHotkey", $0) },
                                      onRecording: model.actions.suspendHotkeys).titleAligned()
                        if c.muteHotkey != nil {
                            iconButton("xmark", "Clear") { model.set("muteHotkey", nil as String?) }
                        }
                    }
                } label: {
                    Described("Mute", "Pauses the mic mid-take.")
                }
                LabeledContent {
                    HStack(spacing: 4) {
                        ShortcutField(spec: c.pasteLastHotkey, keyOnly: true, isTaken: { model.owner(of: $0, own: ("Paste last transcript", c.pasteLastHotkey)) },
                                      onChange: { model.set("pasteLastHotkey", $0) },
                                      onRecording: model.actions.suspendHotkeys).titleAligned()
                        if c.pasteLastHotkey != nil {
                            iconButton("xmark", "Clear") { model.set("pasteLastHotkey", nil as String?) }
                        }
                    }
                } label: {
                    Described("Paste last transcript")
                }
            }
        }
    }
}

// MARK: Transcription

struct TranscriptionPage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        let c = model.config
        let models = model.models
        Form {
            PageTitle(model.page.title)
            Section {
                if models.isEmpty {
                    Text("No model downloaded.").foregroundStyle(.secondary)
                }
                ForEach(models) { m in
                    let current = m.url.standardizedFileURL == model.currentModel
                    HStack {
                        Button { model.pickModel(m) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: current ? "largecircle.fill.circle" : "circle")
                                    .foregroundStyle(current ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                Text(m.name).fontWeight(current ? .semibold : .regular)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        if !current {
                            Button { model.confirmRemove = m } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless).foregroundStyle(.secondary).help("Move to Trash")
                        }
                    }
                    if current && m.takesStyle {
                        Picker(selection: model.binding(\.transcriptStyle) { model.set("transcriptStyle", $0.rawValue) }) {
                            Text("Model default").tag(Config.TranscriptStyleName.default)
                            Text("Remove").tag(Config.TranscriptStyleName.clean)
                            Text("Keep").tag(Config.TranscriptStyleName.verbatim)
                        } label: {
                            Described("Fillers", "\u{201C}um\u{201D}, \u{201C}uh\u{201D} and the like.")
                        }
                        .padding(.leading, 24)
                    }
                }
                if model.showDownloads {
                    let more = model.downloadable
                    if more.isEmpty {
                        Text(ModelCatalog.scripts == nil ? "Run hum setup in Terminal to download models." : "Every model is downloaded.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(more) { entry in
                        HStack(spacing: 12) {
                            Described(entry.name, entry.summary)
                            Spacer()
                            if let done = model.downloading[entry.id] {
                                ProgressView(value: done).frame(width: 90)
                                Text("\(Int(done * 100))%").monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                                Button("Cancel") { model.cancelDownload(entry) }
                            } else {
                                Text(entry.size).foregroundStyle(.secondary)
                                Button("Download") { model.download(entry) }
                            }
                        }
                    }
                    if let error = model.downloadError {
                        Text(error).foregroundStyle(.red).font(.callout)
                    }
                }
                HStack {
                    Spacer()
                    Button(model.showDownloads ? "Done" : "Download Models…") { model.showDownloads.toggle() }
                }
            } header: {
                SectionHeader("Model")
            }
            Section("Text formatting") {
                Toggle(isOn: model.toggle(\.writingMode, "writingMode")) {
                    Described("Writing mode", "For prose: the neatest text over the fastest. Code notation, units, lists and the built-in sound-alikes are off, and the recording is split early only at long pauses.")
                }
                LabeledContent("Casing") {
                    Segments(selection: Binding(get: { model.casing }, set: { model.setCasing($0) }),
                             options: [(.model, "Model default"), (.sentence, "Sentence case"), (.lower, "lowercase")])
                }
                Toggle("End with a period", isOn: Binding(get: { model.endPeriod }, set: { model.setEndPeriod($0) }))
                Toggle("Oxford comma", isOn: model.toggle(\.oxfordComma, "oxfordComma"))
                Toggle(isOn: model.toggle(\.codeNotation, "codeNotation")) {
                    Described("Code notation", "\u{201C}snake case user id\u{201D} becomes user_id.")
                }
                .disabled(c.writingMode)
                Toggle(isOn: model.toggle(\.units, "units")) {
                    Described("Units and numbers", "\u{201C}5 megabytes\u{201D} becomes 5 MB.")
                }
                .disabled(c.writingMode)
                Toggle(isOn: model.toggle(\.quotes, "quotes")) {
                    Described("Quotes", "\u{201C}quote hi unquote\u{201D} becomes \u{201C}hi\u{201D}.")
                }
            }
            Section("Clipboard") {
                Toggle(isOn: model.toggle(\.restoreClipboard, "restoreClipboard")) {
                    Described("Put the clipboard back", "Brings back what you had copied. Wait longer so a clipboard manager keeps the transcript.")
                }
                if c.restoreClipboard {
                    LabeledContent("Wait before restoring") {
                        StopField(value: c.restoreClipboardAfterSeconds, spec: StopField.seconds([0.25, 0.5, 1, 1.5, 2, 3, 5, 10])) {
                            model.set("restoreClipboardAfterSeconds", ($0 * 100).rounded() / 100)
                        }
                        .titleAligned()
                    }
                }
            }
        }
        .alert(item: $model.confirmRemove) { m in
            Alert(title: Text("Move \(m.name) to the Trash?"),
                  message: Text("You can put it back from the Trash, or download it again with hum setup."),
                  primaryButton: .destructive(Text("Move to Trash")) {
                      NSWorkspace.shared.recycle([m.url]) { _, _ in DispatchQueue.main.async { model.reload() } }
                  },
                  secondaryButton: .cancel())
        }
    }
}

// MARK: Dictionary

struct DictionaryPage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        ScrollViewReader { proxy in
            page
                .onAppear { scroll(proxy) }
                .onChange(of: model.scrollTarget) { _ in scroll(proxy) }
        }
    }

    /// Menu bar › Cheat Sheet… lands on it, not on the words above.
    private func scroll(_ proxy: ScrollViewProxy) {
        guard let target = model.scrollTarget else { return }
        DispatchQueue.main.async {
            withAnimation { proxy.scrollTo(target, anchor: .top) }
            model.scrollTarget = nil
        }
    }

    private var page: some View {
        let c = model.config
        return Form {
            PageTitle(model.page.title)
            Section {
                if c.dictionary.isEmpty {
                    Text("Names and terms Hum should spell your way.").foregroundStyle(.secondary)
                } else {
                    FlowLayout(spacing: 6) {
                        ForEach(c.dictionary, id: \.self) { w in
                            HStack(spacing: 4) {
                                Text(w)
                                Button { model.removeWord(w) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove \(w)")
                            }
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Color.secondary.opacity(0.12)))
                        }
                    }
                }
                WordEntry(model: model, drafts: model.drafts)
                LabeledContent {
                    HStack {
                        Text("Loose").font(.caption).foregroundStyle(.secondary)
                        Slider(value: Binding(get: { model.thresholdDraft ?? c.dictionaryThreshold }, set: { model.thresholdDraft = $0 }), in: 0.5...1,
                               onEditingChanged: { editing in
                                   if !editing, let t = model.thresholdDraft { model.set("dictionaryThreshold", (t * 100).rounded() / 100); model.thresholdDraft = nil }
                               })
                        Text("Exact").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: 260)
                } label: {
                    Described("Match close spellings", "Loose catches more, like \u{201C}kubernetis\u{201D}, but may change a word you meant.")
                }
            } header: {
                SectionHeader("Words")
            }
            Section("Replacements") {
                VStack(spacing: 0) {
                    TableRow { Text("Recognizes").font(.caption).foregroundStyle(.secondary) }
                        right: { Text("Replace with").font(.caption).foregroundStyle(.secondary) }
                        action: { EmptyView() }
                    ForEach(Array(c.replacements.enumerated()), id: \.offset) { i, r in
                        TableRow { Text(r.from) }
                            right: { Text(r.to.isEmpty ? "(nothing)" : r.to).foregroundStyle(r.to.isEmpty ? .secondary : .primary) }
                            action: {
                                Button { model.removeReplacement(at: i) } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove")
                            }
                    }
                    ReplacementEntry(model: model, drafts: model.drafts)
                }
            }
            Section {
                VStack(spacing: 0) {
                    TableRow { Text("Say").font(.caption).foregroundStyle(.secondary) }
                        right: { Text("Get").font(.caption).foregroundStyle(.secondary) }
                        action: { EmptyView() }
                    ForEach(model.cheatSheet, id: \.self) { p in
                        TableRow { Text(p).foregroundStyle(.secondary) }
                            right: {
                                // Click to copy, as the built-in rows' Copy button does.
                                Button { Paster.copy(model.result(p)) } label: { Text(model.result(p)) }
                                    .buttonStyle(.plain).help("Copy")
                            }
                            action: {
                                Button { model.removePhrase(p) } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless).foregroundStyle(.secondary).help("Remove")
                            }
                    }
                    PhraseEntry(model: model, drafts: model.drafts)
                }
            } header: {
                Text("Cheat sheet").id("cheat")
            } footer: {
                Text("What you can say. The right side follows your current settings.").font(.callout).foregroundStyle(.secondary)
            }
            Section {
                VStack(spacing: 0) {
                    ForEach(model.shorthands, id: \.0) { group, rows in
                        Text(group).font(.caption).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8).padding(.bottom, 2)
                        ForEach(rows, id: \.0) { said, result in
                            TableRow { Text(said).foregroundStyle(.secondary) }
                                right: { Text(result.replacingOccurrences(of: "\n", with: "↵")).textSelection(.enabled) }
                                action: {
                                    Button { Paster.copy(result) } label: { Image(systemName: "doc.on.doc") }
                                        .buttonStyle(.borderless).foregroundStyle(.secondary).help("Copy")
                                }
                        }
                    }
                }
            } header: {
                Text("Built in")
            }
        }
    }
}

// The Dictionary page's fields, each watching only what is typed into it.

struct WordEntry: View {
    let model: SettingsModel
    @ObservedObject var drafts: Drafts

    var body: some View {
        HStack {
            // No label, so the field fills the row with its text from the left, as
            // the replacement rows do: a grouped form sets a labelled field's text
            // against the right edge, where a space typed at the end does not show
            // until the next letter.
            TextField("New word", text: $drafts.word, prompt: Text("Add a word"))
                .labelsHidden()
                .multilineTextAlignment(.leading)
                .onSubmit(add)
            Button("Add", action: add).disabled(drafts.word.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func add() { model.addWord(drafts.word); drafts.word = "" }
}

struct ReplacementEntry: View {
    let model: SettingsModel
    @ObservedObject var drafts: Drafts

    var body: some View {
        TableRow {
            TextField("Recognizes", text: $drafts.replaceFrom, prompt: Text("Recognizes…")).labelsHidden().textFieldStyle(.plain)
        } right: {
            TextField("Replace with", text: $drafts.replaceTo, prompt: Text("Replace with…")).labelsHidden().textFieldStyle(.plain)
                .onSubmit(add)
        } action: {
            Button(action: add) { Image(systemName: "plus") }
                .buttonStyle(.borderless).disabled(drafts.replaceFrom.trimmingCharacters(in: .whitespaces).isEmpty).help("Add")
        }
    }

    private func add() {
        model.addReplacement(from: drafts.replaceFrom, to: drafts.replaceTo)
        drafts.replaceFrom = ""
        drafts.replaceTo = ""
    }
}

struct PhraseEntry: View {
    /// Watched too: its preview follows the settings as they change.
    @ObservedObject var model: SettingsModel
    @ObservedObject var drafts: Drafts

    var body: some View {
        TableRow {
            TextField("Phrase", text: $drafts.phrase, prompt: Text("Add a phrase…")).labelsHidden().textFieldStyle(.plain)
                .onSubmit(add)
        } right: {
            Text(drafts.phrase.isEmpty ? "" : model.result(drafts.phrase)).foregroundStyle(.secondary)
        } action: {
            Button(action: add) { Image(systemName: "plus") }
                .buttonStyle(.borderless).disabled(drafts.phrase.trimmingCharacters(in: .whitespaces).isEmpty).help("Add")
        }
    }

    private func add() { model.addPhrase(drafts.phrase); drafts.phrase = "" }
}

/// One row of a two-column table: equal columns split by a hairline that runs
/// the row's full height, and a narrow slot for its button.
struct TableRow<Left: View, Right: View, Action: View>: View {
    @ViewBuilder var left: Left
    @ViewBuilder var right: Right
    @ViewBuilder var action: Action
    @Environment(\.humTheme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            left.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5).padding(.trailing, 10)
            Rectangle().fill(theme.border).frame(width: 0.5)
            right.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 5).padding(.leading, 10)
            // Always its width, even empty (a header): a frame on EmptyView
            // takes no space, which would shift the header's divider.
            ZStack(alignment: .trailing) { Color.clear; action }.frame(width: 28)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Lays chips out in rows, wrapping to the width.
struct FlowLayout: SwiftUI.Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 400
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width { x = 0; y += row + spacing; row = 0 }
            x += s.width + spacing
            row = max(row, s.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            row = max(row, s.height)
        }
    }
}

// MARK: Recordings

struct RecordingsPage: View {
    @ObservedObject var model: SettingsModel

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.doesRelativeDateFormatting = true
        f.dateStyle = .short
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        let c = model.config
        Form {
            PageTitle(model.page.title)
            Section {
                LabeledContent("Recordings to keep") {
                    StopField(value: Double(c.keepRecordings), spec: StopField.Spec(stops: [0, 1, 5, 10, 20, 50, 100], integer: true) {
                        $0 == 0 ? "None" : $0 == 1 ? "Last take" : "Last \(Int($0))"
                    }) { model.set("keepRecordings", $0.rounded()) }
                    .titleAligned()
                }
                Toggle(isOn: model.toggle(\.history, "history")) {
                    Described("Keep transcript history", "Stays on this Mac.")
                }
            } header: {
                SectionHeader("Keep")
            }
            Section {
                if model.takes.isEmpty {
                    Text("No recordings kept.").foregroundStyle(.secondary)
                }
                ForEach(model.takes, id: \.id) { take in
                    let length = Int(take.seconds.rounded())
                    HStack(spacing: 12) {
                        Text(take.date.map(RecordingsPage.time.string(from:)) ?? take.id)
                            .foregroundStyle(.secondary).frame(width: 120, alignment: .leading)
                        Text("\(length / 60):\(String(format: "%02d", length % 60))").monospacedDigit().foregroundStyle(.secondary)
                        Text(take.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "").lineLimit(1).truncationMode(.tail)
                        Spacer()
                        Button { if let t = take.text { Paster.copy(t) } } label: { Image(systemName: "doc.on.doc") }
                            .buttonStyle(.borderless).help("Copy").disabled(take.text?.isEmpty ?? true)
                        Button { model.actions.retranscribe(take) } label: { Image(systemName: "arrow.clockwise") }
                            .buttonStyle(.borderless).help("Transcribe Again")
                    }
                }
            } header: {
                HStack {
                    Text("Recent")
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.open(Recovery.recordings) }.controlSize(.small)
                    Button("Open Recordings…") { model.actions.openRecordings() }.controlSize(.small)
                }
            }
        }
        .onAppear { model.takes = Recovery.recent() }
    }
}

// MARK: Updates

struct UpdatesPage: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        let available = model.actions.updateAvailable()
        Form {
            PageTitle(model.page.title)
            Section {
                LabeledContent {
                    if let available {
                        Button("Update to \(available.version)…") { Update.openTerminal() }
                    } else {
                        Button(model.checking ? "Checking…" : "Check Now") { check() }.disabled(model.checking || !model.config.checkForUpdates)
                    }
                } label: {
                    Described("Hum \(Update.currentVersion?.description ?? Update.current)",
                              available.map { "\($0.version) is out." } ?? (model.updateStatus.isEmpty ? "Checks once a day." : model.updateStatus))
                }
                Toggle(isOn: model.toggle(\.checkForUpdates, "checkForUpdates")) {
                    Described("Check for updates automatically", "Once a day, one request to GitHub for the latest release number. Nothing else is sent.")
                }
            }
            Section {
                Link("All Release Notes", destination: URL(string: "https://github.com/\(Update.repo)/releases")!)
            }
        }
    }

    private func check() {
        model.checking = true
        model.actions.checkForUpdates { release in
            model.checking = false
            if let release, Update.isNewer(release, than: Update.currentVersion) {
                model.updateStatus = "\(release.version) is out."
            } else if release != nil {
                model.updateStatus = "Up to date."
            } else {
                model.updateStatus = "Could not reach GitHub."
            }
        }
    }
}

/// What shows while you record: one choice over `indicator` and `pillBird`.
enum RecordingLook: Hashable {
    case bird, pill, nothing

    init(_ c: Config) { self = !c.indicator ? .nothing : c.pillBird ? .bird : .pill }

    func save(to model: SettingsModel) {
        model.set("indicator", self != .nothing)
        if self != .nothing { model.set("pillBird", self == .bird) }
    }
}
