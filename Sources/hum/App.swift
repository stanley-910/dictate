import AppKit
import Carbon.HIToolbox
import Foundation

/// The daemon: hotkey -> record -> transcribe -> paste, with a menu bar dot.
final class HumApp: NSObject, NSApplicationDelegate, NSMenuDelegate, NSPopoverDelegate {
    enum State { case idle, recording, transcribing }

    private var config: Config
    private let dictation: Dictation
    private let indicator = Indicator()
    private var listener: HotkeyListener?
    private var statusItem: NSStatusItem?
    private lazy var updates = UpdateChecker { [weak self] in self?.config.checkForUpdates ?? false }
    private let updateItem = NSMenuItem(title: "Check for Updates…", action: nil, keyEquivalent: "")
    private var updatePopover: NSPopover?
    /// The glyph and colour last set, so the update badge can be added to it.
    private var iconState: MenuBarIcon.State = .idle
    /// The heart and the update dot, over the template bird.
    private let iconOverlay = NSImageView()
    private let micMenu = NSMenu(title: "Microphone")
    private let styleMenu = NSMenu(title: "Style")
    private let appearanceMenu = NSMenu(title: "Appearance")
    private let accessibilityMenu = NSMenu(title: "Accessibility")
    private let setupWindow = SetupWindow()
    private let mainMenu = NSMenu()
    private let statusLine = MenuStatusView()
    private let fillersItem = NSMenuItem(title: "Remove Fillers", action: nil, keyEquivalent: "")
    private var muteItem: NSMenuItem?
    private lazy var settingsWindow = SettingsWindow(actions: SettingsModel.Actions(
        pickMicrophone: { uid in
            AudioDevices.selectedUID = uid
            log("microphone: \(uid ?? "system default")")
        },
        suspendHotkeys: { [weak self] off in self?.hotkeysSuspended(off) },
        retranscribe: { [weak self] take in self?.retranscribe(take) },
        openRecordings: { [weak self] in self?.showRecordingsWindow() },
        updateAvailable: { [weak self] in self?.updates.available },
        checkForUpdates: { [weak self] done in
            self?.updates.check(atLaunch: false) { release in
                DispatchQueue.main.async {
                    self?.refreshUpdateBadge()
                    done(release)
                }
            }
        }))
    /// Written on main; the tap's thread reads it too.
    private var recording = false {
        didSet { if !recording { controlTapGate.disarm() } }
    }
    /// Stopped recordings still decoding. A new recording can start meanwhile;
    /// their text is delivered in the order they stopped.
    private var deliveries = DeliveryQueue<Job, Result<Transcript, Error>>()
    private var state: State {
        recording ? .recording
            : deliveries.isEmpty && ready.isEmpty && pendingSend == nil && landing.isEmpty ? .idle : .transcribing
    }
    /// Pastes and sends handed to `Paster` whose last key has not gone yet:
    /// the pill stays busy until it has, so it never says done too soon.
    private var landing: Set<Int> = []
    private var landingID = 0
    /// The pending hide of an outcome; a newer take or outcome cancels it.
    private var hideWork: DispatchWorkItem?
    /// Decoded, in order, waiting on `HeldModifiers.wait` to be delivered.
    private var ready: [(Job, Result<Transcript, Error>)] = []
    /// The flush `HeldModifiers.wait` put off; a release runs it sooner.
    private var flushWork: DispatchWorkItem?

    private enum Job {
        /// A recording just stopped, with the modifiers held and the app
        /// frontmost as it stopped. `ownFlags`: delivery modifiers that are
        /// part of the stop key, which count only if held on past the stop.
        case dictation(stopFlags: CGEventFlags, ownFlags: CGEventFlags, stoppedAt: Date,
                       target: NSRunningApplication?, pastedByHand: Int, timing: StopTiming)
        /// A saved recording decoded again from the menu; its text is copied.
        case saved(Recovery.Take)
    }

    /// When each step after a stop key happened, for the log line and the
    /// history's latency: what was measured, never what was said.
    private final class StopTiming {
        let key: Date
        var steps = ""
        var decoded: Date?
        var onMain: Date?
        var micReadyMs: Int?
        /// How long the take had been quiet when the stop key came.
        var quietMs: Int?
        var cold: Bool?
        init(key: Date) { self.key = key }

        func ms(_ d: Date) -> Int { Int(d.timeIntervalSince(key) * 1000) }

        /// One line: the steps, the paste key, the Return and the last
        /// delivery modifier let go, in ms after the stop key.
        func line(_ what: String, pasted: Date?, returned: Date?, released: Date?) -> String {
            var parts = [steps]
            if let decoded { parts.append("decoded +\(ms(decoded))") }
            if let onMain { parts.append("on main +\(ms(onMain))") }
            if let pasted { parts.append("\(what) +\(ms(pasted))") }
            if let returned { parts.append("return +\(ms(returned))") }
            if let released, released > key { parts.append("modifier up +\(ms(released))") }
            var tail: [String] = []
            if let cold { tail.append(cold ? "model cold" : "model warm") }
            if let micReadyMs { tail.append("mic ready \(micReadyMs) ms after the start key") }
            if let quietMs { tail.append("quiet \(quietMs) ms before the stop key") }
            return "stop key to \(what), ms: " + parts.filter { !$0.isEmpty }.joined(separator: ", ")
                + (tail.isEmpty ? "" : "; " + tail.joined(separator: ", "))
        }
    }

    /// A dictation pasted before its stop key's own modifier had decided
    /// between paste and send (`SendGate`): only its Return is open, and
    /// later text waits behind it.
    private struct PendingSend {
        var gate: SendGate
        let own: CGEventFlags
        let target: pid_t
        /// The listener's input count after the paste.
        let typed: Int
        /// Logs and records it, with when the paste and the Return went (nil: none) and why not.
        let finish: (_ pasted: Date, _ returned: Date?, _ withdrawn: SendGate.Withdrawn?) -> Void
    }
    private var pendingSend: PendingSend?
    private var sendTimer: Timer?
    /// Modifiers as the last flags change left them, and when a delivery
    /// modifier was last let go.
    private var lastModifierFlags: CGEventFlags = []
    private var modifierUpAt: Date?
    /// Counts recordings, so a double tap of Control never spans two.
    private var takeNumber = 0
    /// The tutorial lesson this take is for (nil: an ordinary take), and the one
    /// whose text is on its way, which goes to it rather than being pasted.
    private var tutorialRun: TutorialModel?
    private var tutorialDelivery: TutorialModel?
    /// The stop was letting go of a held key: push to talk.
    private var stopHeld = false
    /// A send decided before its text was ready, handed to `Paster` and not
    /// yet through its Return: the pill keeps showing it as a send.
    private var sendLanding = false
    /// `doubleTapControlCancels`, off when a hotkey is a lone Control. Main only.
    private var controlTapsOn = false
    /// The toggle take Control taps may cancel, shared with the tap's thread.
    private let controlTapGate = ControlTapGate()
    /// When the key that started the recording arrived.
    private var startKeyAt: Date?
    /// The text last delivered, for `pasteLastHotkey`.
    private var lastDelivered: String?
    private var maxTimer: Timer?
    private var warnTimer: Timer?
    /// Inside `maximumWarnSeconds` of the safety stop.
    private var nearMaximum = false { didSet { if nearMaximum != oldValue { iconFlagsChanged() } } }
    private var watcher: ConfigWatcher?
    private var reloadPending = false
    private var configModified: Date?
    /// Index of the hotkey that started the current recording.
    private var activeHotkey = 0
    /// The bound hotkeys, as the listener has them.
    private var hotkeys: [Hotkey] = []
    /// When each hotkey last went down, by index.
    /// The recording was started by a press (not a lone key's release), so
    /// holding that press past `holdToTalkAfterSeconds` makes it push-to-talk.
    private var pressStarted = false
    /// The last delivery found no speech (`.nothing`) or was copied because
    /// focus moved (`.copied`): the pill shows it before hiding.
    private var lastOutcome: Indicator.Mode?
    /// `config.deliveryModifierFlags`, kept apart for the tap's thread.
    private var deliveryFlags: CGEventFlags = []

    init(config: Config) {
        self.config = config
        self.dictation = Dictation(config: config.withMenuPicks)
        self.deliveryFlags = config.deliveryModifierFlags
        super.init()
        dictation.recorder.onLevel = levelHandler()
        PillStyle.typeface = .init(config)
        indicator.look = PillLook(config)
        indicator.keyHints = config.pillKeyHints ? KeyHints.hints(config) : []
        indicator.birdEnabled = config.pillBird
        indicator.birdMatchesBackground = config.birdMatchesBackground
        indicator.birdClockAlways = config.birdClock == .always
        Indicator.birdAbove = config.birdSide == .above
        indicator.onRewind = { [weak self] cut, end, kept in self?.rewind(from: cut, to: end, keeping: kept) }
        indicator.onMode = { [weak self] mode in self?.pillModeChanged(mode) }
        indicator.transcript = { [dictation] end, completion in dictation.preview(upTo: end, completion: completion) }
        // Tapping the bird stops the take, as the hotkey does.
        indicator.onBirdTap = { [weak self] in
            guard let self, self.recording else { return }
            log("stopped by tapping the bird")
            // Timed from the tap, not from the hotkey that started the take.
            self.stopAndTranscribe(at: Date())
        }
        indicator.onBirdFrame = { [weak self] frames in
            // Global display coordinates have their origin at the top left of the main screen.
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            self?.listener?.clickExempt = frames.map { CGRect(x: $0.minX, y: top - $0.maxY, width: $0.width, height: $0.height) }
        }
        dictation.recorder.onInputIssue = { [weak self] reason in self?.inputIssue(reason) }
    }

    /// The mic went silent, switched or vanished (nil: sound flows again).
    private func inputIssue(_ reason: String?) {
        guard recording else { return }
        if let reason {
            log("input issue: \(reason)")
            indicator.note = Self.inputNote(reason)
            indicator.mode = .micIssue
        } else {
            indicator.note = nil
            indicator.mode = takeMode
        }
    }

    /// A take could not start: the bird or pill says why for a moment, unless
    /// an earlier take is still showing.
    private func noMicrophone(_ error: Error) {
        guard state == .idle else { return }
        hideWork?.cancel()
        indicator.note = Self.startFailureNote(error)
        indicator.show(.noMic)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.hideWork = nil
            guard self.state == .idle else { return }
            self.indicator.hide()
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.noMicHold, execute: work)
    }

    /// How long the no-microphone note stays: long enough to read.
    static let noMicHold: TimeInterval = 1.6

    /// The words for a take that could not start: nil for no microphone
    /// (`PillClock.noMic`), else that the mic would not open.
    static func startFailureNote(_ error: Error) -> String? {
        if case HumError.noMicrophone = error { return nil }
        return "Mic unavailable"
    }

    /// The pill's words for `Recorder.onInputIssue`'s reason; nil keeps its own ("No input").
    static func inputNote(_ reason: String) -> String? {
        if reason.hasPrefix("switched to ") { return "Using " + reason.dropFirst("switched to ".count) }
        if reason == "gone" { return "Mic gone" }
        return nil
    }

    /// `hum settings [PAGE]` asks the running app to open Settings, at that page.
    static func showSettings(_ page: String?) -> Notification.Name {
        Notification.Name("cc.stanleywang.hum.showSettings" + (page.map { "." + $0 } ?? ""))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        settingsWindow.watchIcon()
        // Reduce Motion turned on or off mid-take: the menu bar icon starts or stops moving.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
                                                          object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.iconWaveStale = true
            self.setIcon(self.iconState)
        }
        for page in [nil] + SettingsModel.Page.allCases.map(Optional.some) {
            DistributedNotificationCenter.default().addObserver(forName: Self.showSettings(page?.rawValue), object: nil, queue: .main) { [weak self] _ in
                self?.settingsWindow.show(page)
            }
        }
        setupStatusItem()
        setupMainMenu()
        Recovery.migrate()
        if let take = Recovery.interrupted() {
            log("recording \(take.id) was interrupted (\(Int(take.seconds)) s kept); it is in Recordings")
        }
        if FileManager.default.fileExists(atPath: Config.setupDue.path) { showSetup() } else { requestPermissions() }
        startListening()
        ClipboardHistory.shared.start()
        configModified = Config.modified
        ClipboardHistory.shared.budgetMiB = config.clipboardRichMiB
        watcher = ConfigWatcher { [weak self] in self?.reloadIfChanged() }
        // One timer for both polls: the clipboard every 0.5 s, secure input every 1 s.
        var alternate = false
        secureTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            ClipboardHistory.shared.check()
            alternate.toggle()
            if alternate { self?.checkSecureInput() }
        }
        secureTimer?.tolerance = 0.04
        updates.onAvailable = { [weak self] _, _ in
            self?.refreshUpdateBadge()
            self?.showUpdatePopoverWhenIdle()
        }
        updates.start()
    }

    // MARK: updates

    /// The menu item and the dot on the icon follow `updates.available`.
    private func refreshUpdateBadge() {
        if let release = updates.available {
            updateItem.title = "Update to \(release.version)…"
        } else {
            updateItem.title = "Check for Updates…"
        }
        setIcon(iconState)
    }

    /// Never over a recording or a decode: waits until hum is idle.
    private func showUpdatePopoverWhenIdle(tries: Int = 0) {
        guard updates.available != nil, updatePopover == nil else { return }
        // Nothing to hang it from with the icon hidden: Settings › Updates has it.
        guard config.menuBarIcon != .hidden else { return }
        guard state == .idle else {
            if tries < 120 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                    self?.showUpdatePopoverWhenIdle(tries: tries + 1)
                }
            }
            return
        }
        showUpdatePopover()
    }

    private func showUpdatePopover() {
        guard let release = updates.available, let button = statusItem?.button else { return }
        updatePopover?.close()
        let content = UpdatePopover(release: release)
        let popover = NSPopover()
        popover.contentViewController = content
        popover.behavior = .transient
        popover.delegate = self
        content.onUpdate = { [weak self] in
            log("update: opening a terminal to update to \(release.tag)")
            Update.openTerminal()
            self?.updatePopover?.close()
        }
        content.onNotes = { [weak self] in
            NSWorkspace.shared.open(release.url)
            self?.updatePopover?.close()
        }
        content.onLater = { [weak self] in self?.updatePopover?.close() }
        updatePopover = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    func popoverDidClose(_ notification: Notification) {
        updatePopover = nil
    }

    @objc private func updatePicked() {
        if updates.available != nil {
            // After the menu has closed, or the popover closes with it.
            DispatchQueue.main.async { [weak self] in self?.showUpdatePopover() }
            return
        }
        updates.check(atLaunch: false) { [weak self] release in
            guard let self else { return }
            if self.updates.available != nil {
                self.showUpdatePopover()
                return
            }
            let alert = NSAlert()
            if let release {
                alert.messageText = "Hum is up to date"
                alert.informativeText = "\(Update.currentVersion.map { "\($0)" } ?? Update.current) is the latest; the newest release is \(release.version)."
            } else if !self.config.checkForUpdates {
                alert.messageText = "Update checks are off"
                alert.informativeText = "checkForUpdates is false in the config file."
            } else {
                alert.messageText = "Could not check for updates"
                alert.informativeText = "GitHub could not be reached. You can update any time with: hum update"
            }
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    /// Secure input (a password field, Terminal's Secure Keyboard Entry) is
    /// on: keys never reach the event tap, so the hotkey is dead until it is
    /// off. The idle dot dims so that is not a mystery.
    private var secureInput = false
    private var secureTimer: Timer?

    private func checkSecureInput() {
        let on = IsSecureEventInputEnabled()
        guard on != secureInput else { return }
        secureInput = on
        if on {
            let holder = (CGSessionCopyCurrentDictionary() as? [String: Any]).flatMap(Self.secureInputHolder)
                .flatMap { NSRunningApplication(processIdentifier: $0)?.localizedName }
            log("secure input on\(holder.map { " (\($0))" } ?? ""); the hotkey is blocked until it is off")
        } else {
            log("secure input off")
        }
        statusItem?.button?.toolTip = on ? "Secure input on" : nil
        if state == .idle, listener != nil { setIdleIcon() }
    }

    /// The process holding secure input, from the session dictionary
    /// (an undocumented key; nil when absent).
    static func secureInputHolder(_ session: [String: Any]) -> pid_t? {
        (session["kCGSSessionSecureInputPID"] as? NSNumber).map { pid_t($0.int32Value) }
    }

    private func setIdleIcon() {
        setIcon(secureInput ? .dim : .idle)
    }

    /// Hotkeys from config; index 0 follows `mode`, index 1 is always hold.
    private func parsedHotkeys() -> [Hotkey]? {
        guard let main = Hotkey.parse(config.hotkey) else {
            log("bad hotkey: \(config.hotkey)")
            return nil
        }
        var keys = [main]
        if let spec = config.holdHotkey {
            if let hold = Hotkey.parse(spec) { keys.append(hold) } else { log("bad holdHotkey: \(spec)") }
        }
        return keys
    }

    /// Re-reads the config when the file changes. Hotkeys rebind; everything
    /// else is read at the next use. A change while recording or decoding
    /// waits for idle (`showState`).
    private func reloadIfChanged() {
        let now = Config.modified
        reloadPending = state != .idle
        guard !reloadPending, now != configModified else { return }
        configModified = now
        let old = config
        config = Config.load()
        ClipboardHistory.shared.budgetMiB = config.clipboardRichMiB
        dictation.config = config.withMenuPicks
        deliveryFlags = config.deliveryModifierFlags
        controlTapsOn = Self.controlTapsAllowed(config, hotkeys: hotkeys)
        dictation.recorder.onLevel = levelHandler()
        PillStyle.typeface = .init(config)
        indicator.look = PillLook(config)
        indicator.keyHints = config.pillKeyHints ? KeyHints.hints(config) : []
        indicator.birdEnabled = config.pillBird
        indicator.birdMatchesBackground = config.birdMatchesBackground
        indicator.birdClockAlways = config.birdClock == .always
        Indicator.birdAbove = config.birdSide == .above
        settingsWindow.configChanged()
        if config.menuBarIcon != old.menuBarIcon { setIcon(iconState) }
        if config.hotkey != old.hotkey || config.holdHotkey != old.holdHotkey || config.mode != old.mode
            || config.pasteLastHotkey != old.pasteLastHotkey || config.cancelKeys != old.cancelKeys {
            listener?.stop()
            listener = nil
            startListening()
        } else {
            log("config reloaded")
        }
    }

    /// Installs the event tap, retrying until Accessibility is granted so the
    /// first-run flow is: launch, approve the prompt, start dictating.
    private func startListening() {
        guard let hotkeys = parsedHotkeys() else { return }
        self.hotkeys = hotkeys
        controlTapsOn = Self.controlTapsAllowed(config, hotkeys: hotkeys)
        let l = HotkeyListener(hotkeys: hotkeys) { [weak self] event in
            DispatchQueue.main.async { self?.handle(event) }
        }
        // On the tap's thread: only the locked gate, never main's state.
        l.controlTapTake = { [controlTapGate] in controlTapGate.armed }
        l.onFlagsChanged = { [weak self] flags in
            let at = Date()
            DispatchQueue.main.async { self?.modifiersChanged(flags, at: at) }
        }
        if let spec = config.muteHotkey {
            if let key = Hotkey.parse(spec), key.keyCode != nil, !hotkeys.contains(where: { $0.keyCode == key.keyCode && $0.modifiers == key.modifiers }) {
                l.muteKey = key
            } else {
                log("bad muteHotkey: \(spec) (needs a key, not a lone modifier, and not the dictation hotkey)")
            }
        }
        if let spec = config.pasteLastHotkey {
            if let key = Hotkey.parse(spec), key.keyCode != nil, !hotkeys.contains(where: { $0.keyCode == key.keyCode && $0.modifiers == key.modifiers }) {
                l.pasteLastKey = key
            } else {
                log("bad pasteLastHotkey: \(spec) (needs a key, not a lone modifier, and not the dictation hotkey)")
            }
        }
        l.cancelKeys = config.cancelKeys.compactMap { spec in
            guard let key = Hotkey.parse(spec), key.keyCode != nil,
                  !hotkeys.contains(where: { $0.keyCode == key.keyCode && $0.modifiers == key.modifiers }) else {
                log("bad cancel key: \(spec) (needs a key, not a lone modifier, and not the dictation hotkey)")
                return nil
            }
            return key
        }
        l.onPasteKey = { [weak self] flags in
            DispatchQueue.main.async {
                guard self?.recording == true else { return }
                // Ctrl-V pastes only in a terminal (an image into Claude Code).
                let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
                guard flags.contains(.maskCommand) || PasteTarget.terminals.contains(front) else { return }
                ClipboardHistory.shared.pastedByUser()
            }
        }
        l.capturesEscape = { [weak self] in
            // Read on the tap's thread; `recording` is only written on main, and a
            // stale read here costs at most one Escape passing through.
            self?.recording == true
        }
        l.toleratedModifiers = { [weak self] in
            guard let self, self.recording else { return [] }
            return self.deliveryFlags
        }
        do {
            try l.start()
        } catch {
            if !warnedAboutAccessibility {
                log("waiting for Accessibility: System Settings > Privacy & Security > Accessibility > Hum")
                warnedAboutAccessibility = true
            }
            setIcon(.dim)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self, self.listener == nil else { return }
                self.startListening()
            }
            return
        }
        listener = l
        setIdleIcon()
        let hold = config.holdHotkey.map { ", hold \($0)" } ?? ""
        log("ready: \(config.hotkey) (\(config.mode.rawValue))\(hold), model \(config.modelURL.lastPathComponent)")
    }
    private var warnedAboutAccessibility = false

    /// A new install's setup window: permissions and what is kept. It opens at
    /// each launch, at the step last reached, until Done.
    private func showSetup() {
        let marker = Config.setupDue
        let saved = (try? String(contentsOf: marker, encoding: .utf8)).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let step = saved.flatMap(SetupModel.Step.init(rawValue:)) ?? .welcome
        setupWindow.onStep = { try? Data(String($0.rawValue).utf8).write(to: marker, options: .atomic) }
        setupWindow.onFinish = {
            try? FileManager.default.removeItem(at: marker)
            log("setup finished")
        }
        setupWindow.onClose = { [weak self] in
            if self?.settingsWindow.isOpen != true { NSApp.setActivationPolicy(.accessory) }
        }
        log("setup opened at \(step)")
        MainActor.assumeIsolated { setupWindow.show(settings: settingsWindow.model, at: step) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        dictation.shutdown()
    }

    // MARK: hotkey state machine

    private func handle(_ event: HotkeyListener.Event) {
        switch event {
        case .escape:
            if recording { escapePressed() }
        case .pressed(let i):
            if i == 0 { MainActor.assumeIsolated { setupWindow.shownTutorial?.keyDown = true } }
            act(.press, key: i)
        case .released(let i, let clean):
            if i == 0 { MainActor.assumeIsolated { setupWindow.shownTutorial?.keyDown = false } }
            act(.release(clean: clean), key: i)
        case .chorded(let i):
            act(.chord, key: i)
        case .controlDoubleTap(let take):
            // Late on main, it may belong to a take already over.
            guard recording, take == takeNumber, controlTapGate.claim(take) else { return }
            log("Control tapped twice")
            cancel()
        case .pasteLast:
            pasteLast()
        case .mute:
            if recording { toggleMute() }
        }
    }

    /// The double tap needs Control free: not when a hotkey is a lone Control key.
    static func controlTapsAllowed(_ config: Config, hotkeys: [Hotkey]) -> Bool {
        let controls: Set<CGKeyCode> = [CGKeyCode(kVK_Control), CGKeyCode(kVK_RightControl)]
        return config.doubleTapControlCancels && !hotkeys.contains { $0.loneModifierKeyCode.map(controls.contains) ?? false }
    }

    /// `pasteLastHotkey`: the last transcript delivered (or saved) pasted at
    /// the cursor again, whatever modifiers are held: never sent.
    private func pasteLast() {
        guard let text = lastDelivered ?? Recovery.lastText, !text.isEmpty else { return beep() }
        // A Return still pending would follow this paste: it is input, so no send.
        if pendingSend != nil {
            pendingSend?.gate.withdraw(.input)
            advanceSend()
        }
        Paster.paste([.text(text)], restoreClipboard: config.restoreClipboard, restoreAfter: config.restoreClipboardAfterSeconds)
        log("pasted the last transcript again")
    }

    /// A modifier went down or up (`at`: when the tap saw it). Letting go
    /// of a stop key's own modifier settles a pending send or a held
    /// delivery now rather than at the end of the grace.
    private func modifiersChanged(_ flags: CGEventFlags, at: Date) {
        if !lastModifierFlags.subtracting(flags).intersection(deliveryFlags).isEmpty { modifierUpAt = at }
        lastModifierFlags = flags
        if var p = pendingSend {
            if p.own.isDisjoint(with: flags) { p.gate.released(at: at.timeIntervalSinceReferenceDate) }
            pendingSend = p
            advanceSend()
        } else if flushWork != nil {
            flushReady()
            showState()
        } else if state == .transcribing {
            // A decode still running: the pill follows whether a send is coming.
            showState()
        }
    }

    /// Earlier recordings still decoding do not hold up the next one: a
    /// press starts it whatever is in flight.
    private func act(_ event: Trigger.Event, key i: Int) {
        guard i < hotkeys.count else { return }
        let key = Trigger.Key(mode: i == 0 ? config.mode : .hold, lone: hotkeys[i].loneModifierKeyCode != nil,
                              holdAfterSeconds: config.holdToTalkAfterSeconds)
        // Timed at the tap: by now starting the recording has taken its while.
        let held = event == .press ? 0 : listener.map { i < $0.held.count ? $0.held[i] : 0 } ?? 0
        var now = Trigger.State(recording: recording, ownsRecording: activeHotkey == i, heldSeconds: held,
                                pressStarted: pressStarted)
        if case .release = event, recording, pressStarted { now.heardSpeech = dictation.heardSpeech }
        let action = Trigger.action(event, key: key, state: now)
        switch action {
        case .start:
            activeHotkey = i
            // The hints name the key that started it: push to talk stops on letting go.
            if config.pillKeyHints { indicator.keyHints = KeyHints.hints(config, pushToTalk: i > 0) }
            pressStarted = event == .press
            startRecording()
        case .stop:
            if case .release = event { stopHeld = true }
            stopAndTranscribe()
        case .discard:
            discard()
        case .none:
            break
        }
        if controlTapsOn, recording, ControlTaps.arms(after: event, key: key, state: now, action: action) {
            controlTapGate.arm(takeNumber)
        }
    }

    private func startRecording() {
        let t0 = Date()
        startKeyAt = listener?.lastEventAt
        do {
            try dictation.start()
        } catch {
            log("\(error)")
            beep()
            noMicrophone(error)
            return
        }
        let ms = Int(Date().timeIntervalSince(t0) * 1000)
        if ms >= 100 { log("recording took \(ms) ms to start") }
        takeNumber += 1
        recording = true
        // An outcome from the take before is not this one's.
        lastOutcome = nil
        hideWork?.cancel()
        // An earlier dictation's Return must not land in this one.
        if pendingSend != nil {
            pendingSend?.gate.withdraw(.recording)
            advanceSend()
        }
        _ = ClipboardHistory.shared.takePastedByHand()
        muted = false
        setIcon(.recording)
        let cancelAfter = config.cancelConfirmAfterSeconds
        tutorialRun = MainActor.assumeIsolated { setupWindow.tutorialTake(cancelConfirmSeconds: cancelAfter) }
        // A tutorial take: the plain pill, never the bird, centred in the window's slot.
        indicator.pinned = tutorialRun == nil ? nil
            : MainActor.assumeIsolated { setupWindow.pillSpot } ?? NSPoint(x: NSScreen.main?.frame.midX ?? 0, y: NSScreen.main?.frame.midY ?? 0)
        if let t = tutorialRun { MainActor.assumeIsolated { t.handle(.started) } }
        // While the real pill is up the tutorial's still one steps aside, and comes back as it goes.
        indicator.onShown = tutorialRun.map { t in { shown in MainActor.assumeIsolated { t.pillLive = shown } } }
        // The tutorial shows the keys under the pill; the hints would cover them.
        if tutorialRun != nil { indicator.keyHints = [] }
        else if config.pillKeyHints { indicator.keyHints = KeyHints.hints(config, pushToTalk: activeHotkey > 0) }
        if config.indicator || tutorialRun != nil {
            indicator.position = config.indicatorPosition
            indicator.margin = config.indicatorMargin
            indicator.show(.recording)
            indicator.recorded = { [recorder = dictation.recorder] in recorder.recorded(from: 0) }
        }
        playSound(config.soundPack.start)
        dictation.muteSpeakersIfConfigured()
        stopTimers()
        maxTimer = Self.commonTimer(config.maximumSeconds) { [weak self] in
            guard let self else { return }
            log("reached maximumSeconds (\(Int(self.config.maximumSeconds)) s); stopping")
            self.stopAndTranscribe()
        }
        let warnAt = config.maximumSeconds - config.maximumWarnSeconds
        if config.maximumWarnSeconds > 0, warnAt > 0 {
            warnTimer = Self.commonTimer(warnAt) { [weak self] in
                guard let self, self.recording else { return }
                log("\(Int(self.config.maximumWarnSeconds)) s to maximumSeconds")
                self.nearMaximum = true
                self.playSound(self.config.soundPack.warn)
                self.indicator.endsAt = (self.dictation.recorder.startedAt ?? Date()).addingTimeInterval(self.config.maximumSeconds)
                if !self.cancelArmed {
                    self.setIcon(.recording)
                    self.indicator.mode = .ending
                }
            }
        }
    }

    private func stopTimers() {
        maxTimer?.invalidate()
        warnTimer?.invalidate()
        nearMaximum = false
        indicator.endsAt = nil
    }

    /// A one-shot timer that fires in every run loop mode, so a menu or a modal
    /// panel being open cannot hold up a recording's deadline.
    private static func commonTimer(_ seconds: TimeInterval, _ fire: @escaping () -> Void) -> Timer {
        let t = Timer(timeInterval: seconds, repeats: false) { _ in fire() }
        RunLoop.main.add(t, forMode: .common)
        return t
    }

    /// Short recordings cancel on one Escape; long ones arm on the first press
    /// and cancel on a second within `confirmWindow`.
    private var cancelArmed = false { didSet { if cancelArmed != oldValue { iconFlagsChanged() } } }

    /// The dot and the waveform's light show a cancel armed and the limit near.
    private func iconFlagsChanged() {
        if config.menuBarIcon != .bird, statusItem != nil { setIcon(iconState) }
    }
    private var cancelArmTimer: Timer?

    /// `muteHotkey` pressed during this take: the mic's sound is dropped
    /// until it is pressed again. A new take starts unmuted.
    private var muted = false

    /// What the indicator shows while a take runs with nothing else to say.
    private var takeMode: Indicator.Mode { cancelArmed ? .armed : nearMaximum ? .ending : muted ? .muted : .recording }

    private func toggleMute() {
        muted.toggle()
        dictation.recorder.muted = muted
        log(muted ? "muted" : "unmuted")
        // An armed cancel, the limit near or a mic issue keeps its own say.
        if [.recording, .muted].contains(indicator.mode) { indicator.mode = takeMode }
        if muted { heartLevel = 0; pulseHeart(0) }
    }
    private let confirmWindow: TimeInterval = 2

    private func escapePressed() {
        let needsConfirm = config.cancelConfirmAfterSeconds > 0
            && dictation.recorder.duration >= config.cancelConfirmAfterSeconds
        if !needsConfirm || cancelArmed {
            cancel()
            return
        }
        cancelArmed = true
        setIcon(.recording)
        indicator.mode = .armed
        playSound(config.soundPack.arm)
        cancelArmTimer?.invalidate()
        cancelArmTimer = Self.commonTimer(confirmWindow) { [weak self] in
            guard let self, self.recording else { return }
            self.cancelArmed = false
            self.setIcon(.recording)
            self.indicator.mode = self.takeMode
        }
    }

    private func disarmCancel() {
        cancelArmed = false
        cancelArmTimer?.invalidate()
    }

    /// Tells the take's lesson how it ended, and lets the pill go from the window.
    private func endTutorialTake(_ event: TutorialModel.Event) {
        guard let t = tutorialRun else { return }
        tutorialRun = nil
        MainActor.assumeIsolated { t.handle(event) }
    }

    /// The pill's rewind let go: takes back that stretch of the recording.
    private func rewind(from cut: Int, to end: Int, keeping kept: [Rewind.Word]?) {
        guard recording else { return }
        dictation.rewind(from: cut, to: end, keeping: kept)
        if let t = tutorialRun { MainActor.assumeIsolated { t.handle(.rewound) } }
        log(String(format: "rewound %.1f s, to %.1f s", Double(end - cut) / Recorder.targetRate, Double(cut) / Recorder.targetRate))
    }

    private func cancel() {
        indicator.endRewind(apply: false)
        disarmCancel()
        stopTimers()
        _ = dictation.stop()
        recording = false
        endTutorialTake(.cancelled)
        // Only when nothing else is left: an earlier take still decoding keeps the bird.
        if state == .idle { indicator.cancelled() }
        showState()
        playSound(config.soundPack.cancel)
        log("cancelled")
    }

    /// A hold key that turned out to be part of a shortcut (Right-Command+C):
    /// gone without a sound or a saved recording.
    private func discard() {
        indicator.endRewind(apply: false)
        disarmCancel()
        stopTimers()
        _ = dictation.stop(discard: true)
        recording = false
        endTutorialTake(.cancelled)
        showState()
        log("discarded: the hotkey was part of a shortcut")
    }

    /// `at`: when the stop was asked for; the hotkey's last event if not given.
    private func stopAndTranscribe(at: Date? = nil) {
        guard recording else { return }
        let key = at ?? listener?.lastEventAt ?? Date()
        let entered = Date()
        // A rewind still open counts: stopping is letting it go.
        indicator.endRewind(apply: true)
        disarmCancel()
        stopTimers()
        let (pcm, seconds) = dictation.stop()
        let micClosed = Date()
        recording = false
        let stopFlags = listener?.lastFlags ?? []
        let held = stopHeld
        stopHeld = false
        if dictation.isTooShort(seconds) {
            endTutorialTake(.cancelled)
            showState()
            return
        }
        tutorialDelivery = tutorialRun
        endTutorialTake(.stopped(held: held))
        let target = NSWorkspace.shared.frontmostApplication
        // A lone modifier that started the take is the hotkey's own too: held while the
        // bird is tapped, it says nothing about the delivery.
        let ownFlags = activeHotkey < hotkeys.count
            ? hotkeys[activeHotkey].ownFlags(tapped: at != nil).intersection(deliveryFlags) : []
        let timing = StopTiming(key: key)
        timing.steps = "handled +\(timing.ms(entered)), mic closed +\(timing.ms(micClosed))"
        if let start = startKeyAt, let ready = dictation.recorder.firstAudioAt, ready >= start {
            timing.micReadyMs = Int(ready.timeIntervalSince(start) * 1000)
        }
        let ticket = deliveries.add(.dictation(stopFlags: stopFlags, ownFlags: ownFlags, stoppedAt: Date(), target: target,
                                                      pastedByHand: ClipboardHistory.shared.takePastedByHand(), timing: timing))
        if !ownFlags.isEmpty {
            // The own modifier counts from the end of the grace: look again then (`sendAhead`).
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0, config.ownModifierGraceSeconds) + 0.01) { [weak self] in
                guard let self, self.state == .transcribing else { return }
                self.showState()
            }
        }
        let ms = { (a: Date, b: Date) in Int(b.timeIntervalSince(a) * 1000) }
        let input = dictation.inputName
        // The decode starts before the pill and the sound: neither holds it up.
        defer {
            let t0 = Date()
            showState()
            let t1 = Date()
            playSound(config.soundPack.stop)
            let shown = ms(t0, t1), played = ms(t1, Date())
            if shown + played >= 50 { log("after stop the pill took \(shown) ms and the stop sound \(played) ms") }
        }
        if config.logsTimingDetails {
            // Beside the decode, never in its way: set on main well before the text lands.
            DispatchQueue.global(qos: .utility).async {
                let quiet = Int(Silence.quietAtEnd(pcm, rate: Int(Recorder.targetRate)) * 1000)
                DispatchQueue.main.async { timing.quietMs = quiet }
            }
        }
        dictation.text(from: pcm, recording: true) { [weak self] result in
            var result = result
            // Off main, and only when needed: a long recording takes a moment.
            if case .success(var t) = result, t.text.isEmpty {
                t.silent = Dictation.isSilent(pcm)
                result = .success(t)
                log("no speech in \(String(format: "%.1f", seconds)) s from \(input) (\(t.silent ? "silent" : "too quiet")); \(Dictation.levels(pcm))")
            }
            timing.decoded = Date()
            if case .success(let t) = result { timing.cold = t.cold }
            DispatchQueue.main.async {
                // The delivery logs the timings once the text has actually landed.
                timing.onMain = Date()
                self?.finished(ticket, result)
            }
        }
    }

    /// The icon and pill for the state after a stop, cancel or delivery. A
    /// recording keeps its own colours, set where they change.
    private func showState() {
        switch state {
        case .recording:
            break
        case .transcribing:
            setIcon(.transcribing)
            // Only a Return left to decide: say so rather than look busy.
            let onlySend = (pendingSend != nil || sendLanding) && deliveries.isEmpty && ready.isEmpty
            indicator.mode = onlySend || sendAhead ? .sendArmed : .transcribing
        case .idle:
            if reloadPending { reloadIfChanged() }
            setIdleIcon()
            // A second look at idle (a send's own step ends on one) keeps a
            // green still holding rather than cutting it short.
            let holding = hideWork.map { !$0.isCancelled } ?? false
            guard let note = lastOutcome else {
                if Indicator.hidesAtIdle(outcome: nil, holding: holding) { indicator.hide() }
                return
            }
            hideWork?.cancel()
            lastOutcome = nil
            indicator.mode = note
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.hideWork = nil
                guard self.state == .idle else { return }
                self.indicator.hide()
            }
            hideWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (note == .pasted || note == .sent ? Indicator.pastedHold : 0.8), execute: work)
        }
    }

    /// A paste or send handed to `Paster`, not landed yet. If its callback
    /// never comes, the pill is let go after a few seconds anyway.
    private func startLanding() -> Int {
        landingID += 1
        let id = landingID
        landing.insert(id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.landing.remove(id) != nil else { return }
            log("paste \(id) never reported landing")
            self.sendLanding = false
            self.showState()
        }
        return id
    }

    /// The text went: green for `take`, unless another has started since.
    private func land(_ outcome: Indicator.Mode, take: Int, id: Int? = nil) {
        if let id { guard landing.remove(id) != nil else { return } }
        if takeNumber == take && !recording { lastOutcome = outcome }
        showState()
    }

    /// Whether the text that lands next is already headed for a send: its
    /// modifier is held (the stop key's own, past the grace) and its app is
    /// still in front. The pill says so while the decode runs, so a send
    /// looks the same however long the decode takes. Letting go takes it back.
    private var sendAhead: Bool {
        guard pendingSend == nil, !recording,
              case .dictation(let stopFlags, let own, let stoppedAt, let target, _, _)? = ready.first?.0 ?? deliveries.first,
              let pid = target?.processIdentifier, pid == NSWorkspace.shared.frontmostApplication?.processIdentifier
        else { return false }
        let flags = HeldModifiers.decided(stop: stopFlags, now: currentFlags, own: own,
                                          sinceStop: Date().timeIntervalSince(stoppedAt),
                                          grace: max(0, config.ownModifierGraceSeconds))
        return config.delivery(config.delivery(for: flags), for: target?.bundleIdentifier) == .send
    }

    private func finished(_ ticket: Int, _ result: Result<Transcript, Error>) {
        ready += deliveries.finish(ticket, result)
        flushReady()
        showState()
    }

    /// Delivers what is ready, in order, holding back while the first is a
    /// dictation whose stop key's own modifier may just be lifting. When
    /// that modifier only picks between paste and send, the text is pasted
    /// now and only the Return waits (`SendGate`). Nothing passes a send
    /// still open.
    private func flushReady() {
        flushWork?.cancel()
        flushWork = nil
        while pendingSend == nil, let (job, result) = ready.first {
            let grace = max(0, config.ownModifierGraceSeconds)
            if case .dictation(let stopFlags, let own, let stoppedAt, let target, _, _) = job,
               let wait = HeldModifiers.wait(own: own, now: currentFlags, sinceStop: Date().timeIntervalSince(stoppedAt), grace: grace) {
                if case .success(let transcript) = result,
                   canPasteEarly(transcript, stopFlags: stopFlags, own: own, target: target) {
                    ready.removeFirst()
                    deliver(job, result, gate: SendGate(stoppedAt: stoppedAt.timeIntervalSinceReferenceDate, grace: grace))
                    continue
                }
                let work = DispatchWorkItem { [weak self] in
                    self?.flushReady()
                    self?.showState()
                }
                flushWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
                return
            }
            ready.removeFirst()
            deliver(job, result)
        }
    }

    /// `SendGate.canPasteEarly` for a dictation decoded inside its grace.
    private func canPasteEarly(_ transcript: Transcript, stopFlags: CGEventFlags, own: CGEventFlags,
                               target: NSRunningApplication?) -> Bool {
        let others = stopFlags.union(currentFlags).subtracting(own)
        // An app whose profile forbids sending has no choice to make.
        let app = target?.bundleIdentifier
        return SendGate.canPasteEarly(
            text: transcript.text, recording: recording, pasterIdle: Paster.isIdle,
            stoppedIn: target?.processIdentifier, frontNow: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            without: config.delivery(config.delivery(for: others), for: app),
            with: config.delivery(config.delivery(for: others.union(own)), for: app))
    }

    /// Moves the open send along: a Return when its time comes, or settled
    /// as a paste once anything says the user is no longer about to send.
    private func advanceSend() {
        guard var p = pendingSend else { return }
        sendTimer?.invalidate()
        sendTimer = nil
        if recording { p.gate.withdraw(.recording) }
        if (listener?.inputCount ?? 0) != p.typed { p.gate.withdraw(.input) }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != p.target { p.gate.withdraw(.focus) }
        let now = Date().timeIntervalSinceReferenceDate
        let held = !p.own.isDisjoint(with: currentFlags)
        // Let go while main was busy: when it happened, as the tap timed it.
        if !held, let lift = listener?.lastLifted, !lift.flags.isDisjoint(with: p.own) {
            p.gate.released(at: lift.at.timeIntervalSinceReferenceDate)
        }
        let step = p.gate.step(now: now, held: held)
        pendingSend = p
        switch step {
        case .wait(let until):
            // Without a time, the paste callback moves it on.
            guard let until else { return }
            let timer = Timer(timeInterval: max(0, until - now), repeats: false) { [weak self] _ in self?.advanceSend() }
            RunLoop.main.add(timer, forMode: .common)
            sendTimer = timer
            return
        case .paste(let why):
            // Settled before the paste went (a new recording): its callback no longer waits on it.
            pendingSend = nil
            p.finish(p.gate.pastedAt.map(Date.init(timeIntervalSinceReferenceDate:)) ?? Date(), nil, why)
        case .send:
            pendingSend = nil
            p.finish(p.gate.pastedAt.map(Date.init(timeIntervalSinceReferenceDate:)) ?? Date(), Paster.pressReturn(), nil)
        }
        flushReady()
        showState()
    }

    /// Modifiers held right now, as the session and the tap see them.
    private var currentFlags: CGEventFlags {
        CGEventSource.flagsState(.combinedSessionState).union(listener?.lastFlags ?? [])
    }

    /// The last text pasted, where, and the listener's input count then.
    private var lastPaste: (pid: pid_t, text: String, typed: Int)?

    /// `gate`: paste now and leave the Return to `SendGate` (`flushReady`).
    private func deliver(_ job: Job, _ result: Result<Transcript, Error>, gate: SendGate? = nil) {
        lastOutcome = nil
        switch (job, result) {
        case (.dictation(let stopFlags, let ownFlags, _, let target, let pastedByHand, let timing), .success(let decoded)):
            // The app's profile, if it has one: its own rules, spacing and sends.
            let app = target?.bundleIdentifier
            let cfg = config.withMenuPicks.forApp(app)
            // From the global config: `reprocess` adds the profile itself, so its
            // replacements and dictionary run once, not twice.
            let transcript = config.withMenuPicks.reprocess(decoded, for: app)
            var text = transcript.text
            if text.isEmpty, let t = tutorialDelivery {
                tutorialDelivery = nil
                MainActor.assumeIsolated { t.handle(.pasted("")) }
            }
            if text.isEmpty {
                // Silence, or speech too quiet for the gate: say so rather
                // than leave the user waiting for text that is not coming.
                playSound(config.soundPack.nothing)
                lastOutcome = recording ? nil : decoded.silent ? .silent : .nothing
                log(timing.line("no speech", pasted: Date(), returned: nil, released: nil))
                return
            }
            // While the next recording runs, the modifiers held are its own
            // (a hold key, a delivery pick for it): only the stop's count.
            let held = HeldModifiers.forDelivery(stop: stopFlags, now: currentFlags, own: ownFlags, nextRecording: recording)
            let chosen = gate == nil ? cfg.delivery(config.delivery(for: held), for: app) : .paste
            // A tutorial take: into the window's lesson, not pasted anywhere. It is a
            // send if it would have been one: ⌃ (the stop key's own) held on past the stop.
            if let t = tutorialDelivery {
                tutorialDelivery = nil
                let sends = chosen == .send || (gate != nil && !ownFlags.isDisjoint(with: currentFlags))
                MainActor.assumeIsolated { t.handle(sends ? .sent(text) : .pasted(text)) }
                land(sends ? .sent : .pasted, take: takeNumber, id: startLanding())
                log(sends ? "tutorial take sent" : "tutorial take landed")
                return
            }
            let front = NSWorkspace.shared.frontmostApplication
            let delivery = PasteTarget.delivery(chosen, stoppedIn: target?.processIdentifier, frontNow: front?.processIdentifier)
            /// Into the history once it has landed: `at` is when the paste
            /// key (or the copy) went, so `latencyMs` is the wait the user had.
            func record(_ delivery: String, final: String? = nil, at: Date) {
                guard config.history else { return }
                var entry = History.Entry(transcript, source: "hotkey", delivery: delivery, final: final, config: config)
                entry.app = target?.bundleIdentifier
                entry.appName = target?.localizedName
                entry.latencyMs = timing.ms(at)
                History.record(entry)
                History.checkLatency(budgetMs: config.latencyBudgetMs)
            }
            if delivery != chosen {
                // Focus is not moved back: the user went somewhere on purpose.
                // The clipboard holds one thing: the text, without any images.
                text = ClipboardHistory.text(ClipboardHistory.shared.fill(text, order: config.pasteOrder, pastedByHand: pastedByHand))
                if text.isEmpty { return }
                if cfg.trailingSpace { text += " " }
                Paster.copy(text)
                let copiedAt = Date()
                lastDelivered = text
                lastOutcome = recording ? nil : .copied
                record("copied", at: copiedAt)
                playSound(config.soundPack.copied)
                log("copied: recorded for \(target?.localizedName ?? "?"), \(front?.localizedName ?? "?") is frontmost now")
                log(timing.line("copy", pasted: copiedAt, returned: nil, released: modifierUpAt))
                return
            }
            let typed = listener?.inputCount ?? 0
            if delivery != .copy, cfg.cursorContext {
                // Where the app does not say (most terminals), what we pasted
                // there last is still before the cursor if nothing was typed
                // or clicked since.
                let t0 = Date()
                let read = CursorText.beforeCursor()
                let ms = Int(Date().timeIntervalSince(t0) * 1000)
                if ms >= 50 { log("reading the text before the cursor took \(ms) ms in \(front?.localizedName ?? "?")") }
                let before = read
                    ?? lastPaste.flatMap { $0.pid == front?.processIdentifier && $0.typed == typed ? $0.text : nil }
                text = CursorText.fit(text, after: before, terms: cfg.dictionary, isWord: CursorText.isKnownWord)
            }
            let final = text
            // After the fit, so a pasted copy keeps its own casing.
            var parts = ClipboardHistory.shared.fill(text, order: config.pasteOrder, pastedByHand: pastedByHand)
            if parts.isEmpty { return }
            if cfg.trailingSpace {
                if case .text(let last) = parts[parts.count - 1] { parts[parts.count - 1] = .text(last + " ") }
            }
            lastPaste = nil
            lastDelivered = ClipboardHistory.text(parts)
            // Paste and send end on a beat of green, so the pill does not just vanish.
            // Green only once it has landed (`land`), and only for this take.
            let take = takeNumber
            // A terminal pastes text on Cmd-V; the programs in it take an image on Ctrl-V.
            let richKey: CGEventFlags = PasteTarget.terminals.contains(front?.bundleIdentifier ?? "") ? .maskControl : .maskCommand
            if case .text(let last) = parts[parts.count - 1], delivery == .paste, let pid = front?.processIdentifier {
                lastPaste = (pid, last, typed)
            }
            switch delivery {
            case .paste where gate != nil:
                guard let gate, let pid = target?.processIdentifier else { return }
                pendingSend = PendingSend(gate: gate, own: ownFlags, target: pid, typed: typed) { [weak self] pastedAt, returned, withdrawn in
                    guard let self else { return }
                    // After a Return the text before the cursor is a new line.
                    if returned != nil { self.lastPaste = nil }
                    // The send's sweep already showed it going: its end lights the border, not a second fill.
                    self.land(returned != nil ? .sent : .pasted, take: take)
                    record(returned == nil ? "paste" : "send", final: final, at: pastedAt)
                    if let withdrawn { log("pasted; not sent: \(withdrawn.rawValue)") } else { log("sent") }
                    log(timing.line("paste", pasted: pastedAt, returned: returned, released: self.modifierUpAt))
                }
                Paster.paste(parts, restoreClipboard: config.restoreClipboard, restoreAfter: config.restoreClipboardAfterSeconds,
                             richKey: richKey, pasted: { [weak self] at in
                    guard let self, self.pendingSend != nil else { return }
                    if take == self.takeNumber { self.indicator.pastedAhead(at: at) }
                    self.pendingSend?.gate.pasted(at: at.timeIntervalSinceReferenceDate)
                    self.advanceSend()
                })
                // The pill shows the Return that will follow if Control stays down.
                showState()
            case .paste:
                let id = startLanding()
                Paster.paste(parts, restoreClipboard: config.restoreClipboard, restoreAfter: config.restoreClipboardAfterSeconds,
                             richKey: richKey, pasted: { [weak self] at in
                    self?.land(.pasted, take: take, id: id)
                    record("paste", final: final, at: at)
                    log(timing.line("paste", pasted: at, returned: nil, released: self?.modifierUpAt))
                })
            case .copy:
                Paster.copy(ClipboardHistory.text(parts))
                let at = Date()
                record("copy", final: final, at: at)
                log("copied")
                log(timing.line("copy", pasted: at, returned: nil, released: modifierUpAt))
            case .send:
                let id = startLanding()
                sendLanding = true
                var pastedAt: Date?
                Paster.paste(parts, restoreClipboard: config.restoreClipboard, restoreAfter: config.restoreClipboardAfterSeconds,
                             thenReturn: true, richKey: richKey, pasted: { [weak self] at in
                    pastedAt = at
                    if take == self?.takeNumber { self?.indicator.pastedAhead(at: at) }
                    record("send", final: final, at: at)
                }, returned: { [weak self] at in
                    self?.sendLanding = false
                    self?.land(.sent, take: take, id: id)
                    log("sent")
                    log(timing.line("paste", pasted: pastedAt, returned: at, released: self?.modifierUpAt))
                })
            }
        case (.saved(let take), .success(let transcript)):
            let text = transcript.text
            if text.isEmpty {
                playSound(config.soundPack.nothing)
                log("no speech in recording \(take.id)")
                return
            }
            take.saveText(text, heard: transcript.raw, newest: take.id == Recovery.recent().first?.id)
            if config.history {
                var t = transcript
                t.recording = take.id
                History.record(History.Entry(t, source: "retranscribe", delivery: "copy", config: config))
            }
            Paster.copy(text)
            playSound(config.soundPack.stop)
            log("copied recording \(take.id)")
            if let window = recordingsWindow {
                // Reload once the new text and history line are on disk.
                DispatchQueue.global(qos: .userInitiated).async {
                    Recovery.flush()
                    History.flush()
                    DispatchQueue.main.async { window.reload() }
                }
            }
        case (_, .failure(let error)):
            if let t = tutorialDelivery { tutorialDelivery = nil; MainActor.assumeIsolated { t.handle(.pasted("")) } }
            log("transcribe failed: \(error)")
            beep()
        }
    }

    // MARK: UI

    /// A click on Hum in the Dock, or opening the app again, opens Settings:
    /// with it closed there is nothing else to show.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Setup not finished (the installer opens Hum as it ends): its window, not Settings.
        if setupWindow.isOpen || FileManager.default.fileExists(atPath: Config.setupDue.path) {
            if !setupWindow.isOpen { showSetup() } else { MainActor.assumeIsolated { NSApp.activate(ignoringOtherApps: true) } }
            return true
        }
        // With the menu bar icon hidden this is the way back to Settings: always shown.
        if !flag || config.menuBarIcon == .hidden { settingsWindow.show() }
        return true
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = mainMenu
        menu.delegate = self
        func add(_ title: String, _ icon: LineIcon?, _ action: Selector?, key: String = "", submenu: NSMenu? = nil) -> NSMenuItem {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
            entry.target = action == nil ? nil : self
            entry.image = icon?.image
            if let submenu {
                submenu.delegate = self
                entry.submenu = submenu
            }
            menu.addItem(entry)
            return entry
        }
        let status = NSMenuItem()
        statusLine.follow({ [weak self] in
            guard let self else { return .ready }
            return MenuStatus.of(self.state, loaded: self.dictation.transcriber.isLoaded)
        }, level: { [weak self] in self?.heartLevel ?? 0 })
        status.view = statusLine
        menu.addItem(status)
        updateItem.action = #selector(updatePicked)
        updateItem.target = self
        updateItem.image = LineIcon.update.image
        menu.addItem(updateItem)
        menu.addItem(NSMenuItem.separator())
        _ = add("Microphone", .microphone, nil, submenu: micMenu)
        _ = add("Style", .style, nil, submenu: styleMenu)
        _ = add("Appearance", .appearance, nil, submenu: appearanceMenu)
        _ = add("Accessibility", .accessibility, nil, submenu: accessibilityMenu)
        fillersItem.action = #selector(toggleFillers)
        fillersItem.target = self
        fillersItem.image = LineIcon.fillers.image
        menu.addItem(fillersItem)
        muteItem = add("Mute Sounds", .mute, #selector(toggleMute(_:)))
        // A mute left in the old menu-only switch becomes Play sounds off.
        if Config.takeOldMute(), config.sounds { settingsWindow.model.set("sounds", false) }
        menu.addItem(NSMenuItem.separator())
        _ = add("Recordings…", .recordings, #selector(showRecordingsWindow), key: "r")
        _ = add("Dictionary…", .dictionary, #selector(showDictionary), key: "d")
        _ = add("Cheat Sheet…", .cheatSheet, #selector(showCheatSheet))
        _ = add("Tutorial…", .tutorial, #selector(showTutorial))
        _ = add("Copy Last Transcript", .copy, #selector(copyLastTranscript))
        menu.addItem(NSMenuItem.separator())
        _ = add("Settings…", .settings, #selector(showSettings), key: ",")
        _ = add("Keyboard Shortcuts", .shortcuts, #selector(showShortcuts))
        menu.addItem(NSMenuItem.separator())
        let quit = NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.image = LineIcon.quit.image
        menu.addItem(quit)
        updateMainMenu()
        item.menu = menu
        statusItem = item
        setIcon(.idle)
    }

    /// Never shown (the app has no Dock icon or menu bar of its own), but key
    /// equivalents route through it: without Edit, Cmd-V does nothing in the
    /// Dictionary window.
    private func setupMainMenu() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        editItem.submenu = edit
        let main = NSMenu()
        // The app menu while a window of Hum's is in front: ⌘Q quits from there too.
        let app = NSMenu(title: "Hum")
        app.addItem(withTitle: "Quit Hum", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem(title: "Hum", action: nil, keyEquivalent: "")
        appItem.submenu = app
        main.addItem(appItem)
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    @objc private func copyLastTranscript() {
        guard let text = Recovery.lastText else { return beep() }
        Paster.copy(text)
    }

    private func retranscribe(_ take: Recovery.Take) {
        guard !recording else { return beep() }
        let pcm: [Float]
        do { pcm = try Wav.readMono16k(take.audioURL) } catch {
            log("could not read recording \(take.id): \(error)")
            return beep()
        }
        let ticket = deliveries.add(.saved(take))
        showState()
        dictation.text(from: pcm) { [weak self] result in
            DispatchQueue.main.async { self?.finished(ticket, result) }
        }
    }

    @objc private func showSettings() {
        settingsWindow.show()
    }

    /// Recording a shortcut in Settings: the hotkeys stand down so pressing one records it.
    /// Never during a take: its stop key, Escape and double Control must keep working.
    private func hotkeysSuspended(_ off: Bool) {
        if off {
            guard !recording else { return log("shortcut field clicked while recording; the hotkeys stay on") }
            listener?.stop()
            listener = nil
            log("hotkeys paused while a shortcut field waits for keys")
        } else if listener == nil {
            startListening()
        }
    }

    @objc private func showDictionary() {
        settingsWindow.show(.dictionary)
    }

    /// Recent recordings with their text, playback and Teach Hum.
    private var recordingsWindow: RecordingsWindow?

    @objc private func showRecordingsWindow() {
        if recordingsWindow == nil {
            recordingsWindow = RecordingsWindow(
                config: { [weak self] in self?.config ?? Config() },
                retry: { [weak self] take in self?.retranscribe(take) },
                paste: { [weak self] text in
                    // Paste only: never a Return, whatever is held.
                    guard let self else { return }
                    Paster.paste([.text(text)], restoreClipboard: self.config.restoreClipboard,
                                 restoreAfter: self.config.restoreClipboardAfterSeconds)
                })
        }
        recordingsWindow?.show()
    }

    /// Levels go to the pill, if shown, and to the menu bar heart.
    private func levelHandler() -> (Float, Int) -> Void {
        let pill = config.indicator ? indicator : nil
        return { [weak self] level, _ in
            // The pill's wave and timer belong to main, as the heart does.
            DispatchQueue.main.async {
                pill?.push(level: level)
                self?.pulseHeart(level)
            }
        }
    }

    /// How loud the voice is now, decaying between levels, as a step of `MenuBarIcon.pulseSteps`.
    private var heartLevel: Float = 0
    private var heartStep = 0

    private func pulseHeart(_ level: Float) {
        guard iconState == .recording, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        heartLevel = max(WaveView.normalize(level), heartLevel * 0.8)
        let step = MenuBarIcon.pulseStep(heartLevel)
        guard step != heartStep else { return }
        heartStep = step
        // The bird's heart only: the dot and waveform icons read `heartLevel` themselves.
        guard config.menuBarIcon == .bird else { return }
        // Only the heart changed: swap its image, leave the button as it is.
        let overlay = MenuBarIcon.overlay(.recording, update: updates.available != nil, pulse: step, frame: birdFrame)
        iconOverlay.image = overlay
        iconOverlay.isHidden = overlay == nil
    }

    // MARK: flight

    /// The wings, beating with the voice while recording and steadily while
    /// transcribing; after either they finish the stroke and land.
    private var flight = BirdFlight.Driver()
    private var flightTimer: Timer?
    private var birdFrame = MenuBarIcon.Frame()

    private func flightMode(_ state: MenuBarIcon.State) -> BirdFlight.Driver.Mode {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return .idle }
        return state == .recording ? .listening : state == .transcribing ? .transcribing : .idle
    }

    /// Starts the wings when `state` moves them; the timer stops itself once they land.
    private func startFlight(_ state: MenuBarIcon.State) {
        guard flightTimer == nil, flightMode(state) != .idle else { return }
        let timer = Timer(timeInterval: 1 / BirdFlight.fps, repeats: true) { [weak self] _ in self?.flapStep() }
        // Common modes: it keeps beating while the menu is open.
        RunLoop.main.add(timer, forMode: .common)
        flightTimer = timer
    }

    private func flapStep() {
        flight.step(1 / BirdFlight.fps, level: Double(heartLevel), mode: flightMode(iconState))
        let frame = MenuBarIcon.frame(phi: flight.phi, amp: flight.shownAmp)
        if flight.resting { flightTimer?.invalidate(); flightTimer = nil }
        guard frame != birdFrame, let button = statusItem?.button else { return }
        birdFrame = frame
        button.image = MenuBarIcon.bird(frame)
        let overlay = MenuBarIcon.overlay(iconState, update: updates.available != nil, pulse: heartStep, frame: frame)
        iconOverlay.image = overlay
        iconOverlay.isHidden = overlay == nil
    }

    private func setIcon(_ state: MenuBarIcon.State) {
        if state != .recording { heartLevel = 0; heartStep = 0 }
        iconState = state
        let style = config.menuBarIcon
        // Hidden: open Hum again (the Dock or Finder) to reach Settings.
        statusItem?.isVisible = style != .hidden
        if style != shownIconStyle { iconWaveStale = true; shownIconStyle = style }
        guard style == .bird else {
            // The bird lands where it is: back to its resting pose next time it shows.
            flightTimer?.invalidate()
            flightTimer = nil
            flight = BirdFlight.Driver()
            birdFrame = MenuBarIcon.Frame()
            iconOverlay.isHidden = true
            return setPlainIcon(state, style: style)
        }
        iconWaveTimer?.invalidate()
        iconWaveTimer = nil
        startFlight(state)
        guard let button = statusItem?.button else { return }
        button.title = ""
        button.image = MenuBarIcon.bird(birdFrame)
        button.imagePosition = .imageOnly
        // Dimmed while a stop could not paste, as the old hollow ring was.
        button.appearsDisabled = state == .dim
        if iconOverlay.superview == nil {
            iconOverlay.imageScaling = .scaleNone
            iconOverlay.imageAlignment = .alignCenter
            iconOverlay.frame = button.bounds
            iconOverlay.autoresizingMask = [.width, .height]
            iconOverlay.unregisterDraggedTypes()
            button.addSubview(iconOverlay)
        }
        // The dot beside the bird while an update is waiting, seen without opening the menu.
        let overlay = MenuBarIcon.overlay(state, update: updates.available != nil, pulse: heartStep, frame: birdFrame)
        iconOverlay.image = overlay
        iconOverlay.isHidden = overlay == nil
        button.setAccessibilityLabel(["Hum", state == .recording ? "recording" : state == .transcribing ? "transcribing" : nil,
                                      updates.available != nil ? "update available" : nil].compactMap { $0 }.joined(separator: ", "))
        statusItem?.length = NSStatusItem.squareLength
    }

    // MARK: other menu bar icons

    /// The pill's mode (nil: not shown), for the classic dot's landing colour.
    private var pillMode: Indicator.Mode?
    /// The icon style last drawn; a new one redraws the waveform from scratch.
    private var shownIconStyle: Config.MenuBarIconChoice?
    private var iconWaveStale = true

    /// The mode the dot and the waveform's light show: while recording, from the app's
    /// own cancel and limit state (the pill may be off); otherwise the pill's landing.
    private var iconMode: Indicator.Mode? {
        guard iconState == .recording else { return pillMode }
        return cancelArmed ? .armed : nearMaximum ? .ending : .recording
    }
    private var iconWaveTimer: Timer?
    private var iconWave = MiniWave.rest
    private var iconWavePhase: CGFloat = 0

    /// The classic dot or the small waveform, for `menuBarIcon`.
    private func setPlainIcon(_ state: MenuBarIcon.State, style: Config.MenuBarIconChoice) {
        guard let button = statusItem?.button, style != .hidden else { iconWaveTimer?.invalidate(); iconWaveTimer = nil; return }
        button.title = ""
        button.imagePosition = .imageOnly
        button.appearsDisabled = false
        let dot = MenuBarIcon.dot(state, mode: iconMode)
        if style == .dot {
            iconWaveTimer?.invalidate()
            iconWaveTimer = nil
            button.image = MenuBarIcon.dot(dot)
            statusItem?.length = NSStatusItem.squareLength
        } else {
            drawIconWave()
            // Moving while it records or decodes, as the menu's top line does.
            let moving = (state == .recording || state == .transcribing) && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if moving, iconWaveTimer == nil {
                let t = Timer(timeInterval: 1.0 / 20, repeats: true) { [weak self] _ in self?.drawIconWave() }
                RunLoop.main.add(t, forMode: .common)
                iconWaveTimer = t
            } else if !moving {
                iconWaveTimer?.invalidate()
                iconWaveTimer = nil
            }
            statusItem?.length = NSStatusItem.variableLength
        }
        button.setAccessibilityLabel(["Hum", state == .recording ? "recording" : state == .transcribing ? "transcribing" : nil,
                                      updates.available != nil ? "update available" : nil].compactMap { $0 }.joined(separator: ", "))
    }

    private func drawIconWave() {
        guard let button = statusItem?.button else { return }
        let status: MenuStatus = switch iconState {
        case .recording: .recording
        case .transcribing: .transcribing
        case .idle: .ready
        case .dim: .inactive
        }
        if iconWaveTimer != nil { iconWavePhase += 0.35 }
        let next = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && status != .inactive ? MiniWave.rest
            : MiniWave.heights(status, phase: iconWavePhase, level: heartLevel, previous: iconWave)
        let dot = MenuBarIcon.dot(iconState, mode: iconMode)
        let light = dot == .idle || dot == .dim ? nil : MenuBarIcon.color(dot)
        if next == iconWave, !iconWaveStale, iconWaveLight == light { return }
        iconWaveStale = false
        iconWave = next
        iconWaveLight = light
        button.image = MenuBarIcon.waveform(next, light: light)
    }
    private var iconWaveLight: NSColor?

    /// The pill's mode changed: the classic dot and the waveform's light follow it.
    private func pillModeChanged(_ mode: Indicator.Mode?) {
        pillMode = mode
        if config.menuBarIcon != .bird { setIcon(iconState) }
    }

    private func beep() { NSSound.beep() }

    private func playSound(_ name: String?) {
        if config.sounds { Sounds.play(name) }
    }

    // MARK: menus

    func menuNeedsUpdate(_ menu: NSMenu) {
        switch menu {
        case micMenu: updateMicrophoneMenu()
        case styleMenu: updateStyleMenu()
        case appearanceMenu: updateAppearanceMenu()
        case accessibilityMenu: updateAccessibilityMenu()
        case mainMenu: updateMainMenu()
        default: break
        }
    }

    /// The top line, the update item and Remove Fillers, as they are when the menu opens.
    private func updateMainMenu() {
        statusLine.show(MenuStatus.of(state, loaded: dictation.transcriber.isLoaded))
        updateItem.isHidden = updates.available == nil
        let settings = settingsWindow.model
        settings.reload()
        fillersItem.isHidden = !SettingsModel.Model(url: settings.currentModel).takesStyle
        // From the file as it is now: the app's own copy waits for idle to reload.
        fillersItem.state = switch settings.config.transcriptStyle {
        case .clean: .on
        case .verbatim: .off
        case .default: .mixed
        }
        // The same switch as Settings > Sound > Play sounds.
        muteItem?.state = settings.config.sounds ? .off : .on
        MenuChecks.apply(mainMenu)
    }

    /// Casing and punctuation, the same choices as Settings › Transcription.
    private func updateStyleMenu() {
        styleMenu.removeAllItems()
        let settings = settingsWindow.model
        settings.reload()
        styleMenu.addItem(NSMenuItem.sectionHeader(title: "Casing"))
        for (title, casing) in [("Model default", Config.Casing.model), ("Sentence case", .sentence), ("lowercase", .lower)] {
            let item = NSMenuItem(title: title, action: #selector(pickCasing(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = casing.rawValue
            item.state = settings.casing == casing ? .on : .off
            styleMenu.addItem(item)
        }
        styleMenu.addItem(NSMenuItem.separator())
        let period = NSMenuItem(title: "End with a Period", action: #selector(toggleEndPeriod), keyEquivalent: "")
        period.target = self
        period.state = settings.endPeriod ? .on : .off
        styleMenu.addItem(period)
        let oxford = NSMenuItem(title: "Oxford Comma", action: #selector(toggleOxfordComma), keyEquivalent: "")
        oxford.target = self
        oxford.state = settings.config.oxfordComma ? .on : .off
        styleMenu.addItem(oxford)
        styleMenu.addItem(NSMenuItem.separator())
        let writing = NSMenuItem(title: "Writing Mode", action: #selector(toggleWritingMode), keyEquivalent: "")
        writing.target = self
        writing.state = settings.config.writingMode ? .on : .off
        styleMenu.addItem(writing)
        MenuChecks.apply(styleMenu)
    }

    /// The waveform's style, the same choice as Settings › Appearance › Waveform, each
    /// with a small picture of it drawn by the waveform itself.
    private func updateAppearanceMenu() {
        appearanceMenu.removeAllItems()
        let settings = settingsWindow.model
        settings.reload()
        appearanceMenu.addItem(NSMenuItem.sectionHeader(title: "Waveform"))
        for wave in PillLook.Wave.allCases {
            let item = NSMenuItem(title: wave.title, action: #selector(pickWave(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = wave.rawValue
            item.image = WaveView.menuIcon(wave)
            item.state = settings.config.pillWave == wave ? .on : .off
            appearanceMenu.addItem(item)
        }
        MenuChecks.apply(appearanceMenu)
    }

    @objc private func pickWave(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        settingsWindow.model.set("pillWave", raw)
    }

    /// Match the Background, as in Settings › Appearance › Bird: only with the bird on.
    private func updateAccessibilityMenu() {
        accessibilityMenu.removeAllItems()
        accessibilityMenu.autoenablesItems = false
        let settings = settingsWindow.model
        settings.reload()
        accessibilityMenu.addItem(NSMenuItem.sectionHeader(title: "Visibility"))
        let match = NSMenuItem(title: "Match the Background", action: #selector(toggleMatchBackground), keyEquivalent: "")
        match.target = self
        match.state = settings.config.birdMatchesBackground ? .on : .off
        match.isEnabled = settings.config.pillBird && settings.config.indicator
        accessibilityMenu.addItem(match)
        MenuChecks.apply(accessibilityMenu)
    }

    @objc private func toggleMatchBackground() {
        let settings = settingsWindow.model
        let on = !settings.config.birdMatchesBackground
        settings.set("birdMatchesBackground", on)
        // As the Settings toggle does: Screen Recording is asked for only from here.
        if on { BirdBackdrop.ask() }
    }

    @objc private func pickCasing(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let casing = Config.Casing(rawValue: raw) else { return }
        settingsWindow.model.setCasing(casing)
    }

    @objc private func toggleEndPeriod() {
        let settings = settingsWindow.model
        settings.setEndPeriod(!settings.endPeriod)
    }

    @objc private func toggleWritingMode() {
        let settings = settingsWindow.model
        settings.set("writingMode", !settings.config.writingMode)
    }

    @objc private func toggleOxfordComma() {
        let settings = settingsWindow.model
        settings.set("oxfordComma", !settings.config.oxfordComma)
    }

    /// From the model's own default, the first pick removes them.
    @objc private func toggleFillers() {
        let settings = settingsWindow.model
        settings.set("transcriptStyle", settings.config.transcriptStyle == .clean ? "verbatim" : "clean")
    }

    @objc private func showCheatSheet() {
        settingsWindow.model.scrollTarget = "cheat"
        settingsWindow.show(.dictionary)
    }

    /// The tutorial again, from its first lesson.
    @objc private func showTutorial() {
        setupWindow.onStep = { _ in }
        setupWindow.onFinish = { log("tutorial finished") }
        setupWindow.onClose = { [weak self] in
            if self?.settingsWindow.isOpen != true { NSApp.setActivationPolicy(.accessory) }
        }
        log("tutorial opened")
        let cancelAfter = config.cancelConfirmAfterSeconds
        MainActor.assumeIsolated { setupWindow.showTutorial(settings: settingsWindow.model, cancelConfirmSeconds: cancelAfter) }
    }

    @objc private func showShortcuts() {
        settingsWindow.show(.shortcuts)
    }

    @objc private func toggleMute(_ sender: NSMenuItem) {
        // Writes Play sounds, so the menu and Settings never disagree.
        let play = !settingsWindow.model.config.sounds
        log(play ? "sounds unmuted" : "sounds muted")
        settingsWindow.model.set("sounds", play)
    }

    /// Rebuilt each time the submenu opens so newly plugged devices show up.
    private func updateMicrophoneMenu() {
        let menu = micMenu
        menu.removeAllItems()
        let picked = AudioDevices.selectedUID ?? config.microphone
        let effective = AudioDevices.resolve(configured: config.microphone)
        menu.addItem(NSMenuItem.sectionHeader(title: "Microphone"))
        let defaultItem = NSMenuItem(title: "System Default", action: #selector(pickMicrophone(_:)), keyEquivalent: "")
        defaultItem.target = self
        defaultItem.state = picked == nil ? .on : .off
        defaultItem.image = LineIcon.microphone.image
        menu.addItem(defaultItem)
        for device in AudioDevices.inputDevices() {
            let item = NSMenuItem(title: device.name, action: #selector(pickMicrophone(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = device.uid
            item.state = (picked != nil && device == effective) ? .on : .off
            item.image = LineIcon.forDevice(device).image
            menu.addItem(item)
        }
        menu.addItem(NSMenuItem.separator())
        let builtIn = NSMenuItem(title: "Prefer Built-in Microphone", action: #selector(togglePreferBuiltIn), keyEquivalent: "")
        builtIn.target = self
        builtIn.state = settingsWindow.model.config.preferBuiltInMic ? .on : .off
        builtIn.image = LineIcon.laptop.image
        menu.addItem(builtIn)
        MenuChecks.apply(menu)
    }

    @objc private func togglePreferBuiltIn() {
        let settings = settingsWindow.model
        settings.set("preferBuiltInMic", !settings.config.preferBuiltInMic)
    }

    @objc private func pickMicrophone(_ sender: NSMenuItem) {
        AudioDevices.selectedUID = sender.representedObject as? String
        log("microphone: \(MenuChecks.base(sender.title))")
    }

    private func requestPermissions() {
        let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(opts) {
            log("Accessibility not granted yet; approve Hum in System Settings > Privacy & Security > Accessibility")
        }
        AVCaptureDevice.requestAccess(for: .audio) { ok in
            if !ok { log("microphone access denied") }
        }
    }
}

import AVFoundation

/// The menu's top line: Hum, and whether the model is loaded or busy.
enum MenuStatus: Equatable {
    case ready, inactive, recording, transcribing

    static func of(_ state: HumApp.State, loaded: Bool) -> MenuStatus {
        switch state {
        case .recording: .recording
        case .transcribing: .transcribing
        case .idle: loaded ? .ready : .inactive
        }
    }

    var title: String {
        switch self {
        case .ready: "Ready"
        case .inactive: "Inactive"
        case .recording: "Recording"
        case .transcribing: "Transcribing"
        }
    }

    var color: NSColor {
        switch self {
        case .ready: NSColor(srgbRed: 0x5E / 255, green: 0xDC / 255, blue: 0x8A / 255, alpha: 1)
        case .inactive: .tertiaryLabelColor
        case .recording: PillStyle.coral
        case .transcribing: .systemBlue
        }
    }
}

/// "Hum" in bold on the left, a coloured dot and the status on the right.
final class MenuStatusView: NSView {
    private let name = NSTextField(labelWithString: "Hum")
    let wave = MiniWave()
    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 160, height: 24))
        autoresizingMask = [.width]
        name.font = .boldSystemFont(ofSize: 13)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        for view in [name, wave, label] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            name.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            name.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            wave.trailingAnchor.constraint(equalTo: label.leadingAnchor, constant: -7),
            wave.centerYAnchor.constraint(equalTo: centerYAnchor),
            name.trailingAnchor.constraint(lessThanOrEqualTo: wave.leadingAnchor, constant: -12),
        ])
        if let version = Update.currentVersion { toolTip = "Hum \(version)" }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Follows `status` while the menu is open, so a recording that starts
    /// or a decode that ends shows without reopening it.
    func follow(_ status: @escaping () -> MenuStatus, level: @escaping () -> Float) {
        wave.status = status
        wave.level = level
        self.status = status
    }

    private var status: (() -> MenuStatus)?
    private var timer: Timer?

    /// The label follows the state only while the menu is open.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = nil
        guard window != nil, let status else { return }
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.show(status()) }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func show(_ status: MenuStatus) {
        guard label.stringValue != status.title else { return }
        label.stringValue = status.title
        setAccessibilityLabel("Hum, \(status.title)")
    }
}

/// Checkmarks at the right end of each item, as the design has them,
/// instead of in a column of their own on the left. `state` stays the
/// truth; the column is hidden and the mark drawn into the title.
enum MenuChecks {
    static func mark(_ state: NSControl.StateValue) -> String? {
        switch state {
        case .on: "✓"
        case .mixed: "–"
        default: nil
        }
    }

    static func apply(_ menu: NSMenu) {
        menu.showsStateColumn = false
        for item in menu.items where !item.isSeparatorItem && !item.isSectionHeader && item.view == nil {
            item.attributedTitle = nil
            item.title = base(item.title)
            // A badge sits in the column the shortcuts and chevrons use.
            item.badge = mark(item.state).map { NSMenuItemBadge(string: $0) }
            // The menu bar's menu draws a state's mark on the left even with
            // the column hidden: the badge shows it now, so the state goes.
            item.state = .off
        }
    }

    /// A title without the mark `apply` added.
    static func base(_ title: String) -> String {
        title.components(separatedBy: "\t")[0]
    }
}

