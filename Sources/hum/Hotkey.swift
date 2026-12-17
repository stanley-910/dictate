import AppKit
import Carbon.HIToolbox
import Foundation

/// A parsed hotkey: a set of modifiers plus either a key code or a lone modifier.
struct Hotkey {
    var modifiers: CGEventFlags = []
    var keyCode: CGKeyCode?
    /// Set when the hotkey is a single modifier key (e.g. "fn", "right_command").
    var loneModifierKeyCode: CGKeyCode?
    /// The modifiers that are the hotkey's own, so say nothing about the delivery.
    /// `tapped`: stopped by tapping the bird, with a lone modifier key perhaps still
    /// held from starting the take; held, it is the hotkey's own too.
    func ownFlags(tapped: Bool) -> CGEventFlags { tapped ? modifiers.union(loneModifierFlag) : modifiers }

    /// The flag the lone modifier sets when held, if it is one.
    var loneModifierFlag: CGEventFlags {
        switch loneModifierKeyCode.map(Int.init) {
        case kVK_Control, kVK_RightControl: .maskControl
        case kVK_Shift, kVK_RightShift: .maskShift
        case kVK_Option, kVK_RightOption: .maskAlternate
        case kVK_Command, kVK_RightCommand: .maskCommand
        case kVK_Function: .maskSecondaryFn
        default: []
        }
    }

    static func parse(_ spec: String) -> Hotkey? {
        var hk = Hotkey()
        let parts = spec.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        for part in parts {
            switch part {
            case "control", "ctrl": hk.modifiers.insert(.maskControl)
            case "option", "alt": hk.modifiers.insert(.maskAlternate)
            case "command", "cmd": hk.modifiers.insert(.maskCommand)
            case "shift": hk.modifiers.insert(.maskShift)
            default:
                if let code = Hotkey.keyCodes[part] {
                    hk.keyCode = code
                } else if let code = Hotkey.modifierKeyCodes[part] {
                    hk.loneModifierKeyCode = code
                } else {
                    return nil
                }
            }
        }
        if hk.keyCode == nil && hk.loneModifierKeyCode == nil { return nil }
        return hk
    }

    static let keyCodes: [String: CGKeyCode] = [
        "space": CGKeyCode(kVK_Space), "escape": CGKeyCode(kVK_Escape), "esc": CGKeyCode(kVK_Escape),
        "return": CGKeyCode(kVK_Return), "tab": CGKeyCode(kVK_Tab), "grave": CGKeyCode(kVK_ANSI_Grave),
        "f1": CGKeyCode(kVK_F1), "f2": CGKeyCode(kVK_F2), "f3": CGKeyCode(kVK_F3), "f4": CGKeyCode(kVK_F4),
        "f5": CGKeyCode(kVK_F5), "f6": CGKeyCode(kVK_F6), "f7": CGKeyCode(kVK_F7), "f8": CGKeyCode(kVK_F8),
        "f9": CGKeyCode(kVK_F9), "f10": CGKeyCode(kVK_F10), "f11": CGKeyCode(kVK_F11), "f12": CGKeyCode(kVK_F12),
        "f13": CGKeyCode(kVK_F13), "f14": CGKeyCode(kVK_F14), "f15": CGKeyCode(kVK_F15), "f16": CGKeyCode(kVK_F16),
        "f17": CGKeyCode(kVK_F17), "f18": CGKeyCode(kVK_F18), "f19": CGKeyCode(kVK_F19),
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
        "9": 25, "7": 26, "8": 28, "0": 29, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40,
        "n": 45, "m": 46, "slash": 44, "period": 47, "comma": 43, "semicolon": 41, "quote": 39,
    ]

    static let modifierKeyCodes: [String: CGKeyCode] = [
        "fn": CGKeyCode(kVK_Function),
        "right_command": CGKeyCode(kVK_RightCommand), "left_command": CGKeyCode(kVK_Command),
        "right_option": CGKeyCode(kVK_RightOption), "left_option": CGKeyCode(kVK_Option),
        "right_control": CGKeyCode(kVK_RightControl), "left_control": CGKeyCode(kVK_Control),
        "right_shift": CGKeyCode(kVK_RightShift), "left_shift": CGKeyCode(kVK_Shift),
    ]

    private static let relevant: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand, .maskShift]

    /// True when the event's modifier set equals ours (ignoring caps lock, fn, numpad bits).
    func modifiersMatch(_ flags: CGEventFlags) -> Bool {
        flags.intersection(Hotkey.relevant) == modifiers
    }
}

/// Installs a CGEventTap and reports hotkey presses and releases.
/// Requires Accessibility (an active tap can swallow the event so the
/// hotkey does not also reach the frontmost app).
final class HotkeyListener {
    /// Each carries the index into the hotkeys array. `released` is clean
    /// when nothing else was pressed meanwhile (always, for a key with a key
    /// code); `chorded` is a lone modifier's first other key or click.
    /// `controlDoubleTap`: `ControlTaps` saw two clean taps while
    /// `controlTapTake` was watching that take. `pasteLast`: `pasteLastKey` went down.
    /// `mute`: `muteKey` went down while `capturesEscape` (a take is running).
    enum Event: Equatable { case pressed(Int), released(Int, clean: Bool), chorded(Int), escape, controlDoubleTap(take: Int), pasteLast, mute }

    private let hotkeys: [Hotkey]
    private let handler: (Event) -> Void
    /// Asked on every press of a cancel key; when true the key is consumed and
    /// reported as `.escape` instead of reaching the frontmost app.
    var capturesEscape: () -> Bool = { false }
    /// The keys that cancel (`cancelKeys`), each with a key code; Escape by default.
    var cancelKeys: [Hotkey] = Hotkey.parse("escape").map { [$0] } ?? []
    /// Cancel keys swallowed on the way down, so their release is swallowed too.
    private var cancelDown: Set<CGKeyCode> = []
    /// Extra modifier flags to ignore when matching a hotkey, asked per event.
    /// Lets a delivery modifier be held while the stop key is pressed.
    var toleratedModifiers: () -> CGEventFlags = { [] }
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    /// The tap's own thread, so keys pass through while main is busy (opening
    /// a Bluetooth mic can hold it for 150 ms).
    private var runLoop: CFRunLoop?
    /// Modifier flags on the last key event the tap saw, i.e. what apps see
    /// after Karabiner and friends have remapped.
    private(set) var lastFlags: CGEventFlags = []
    /// Goes up with every key or click of the user's that reaches an app, so
    /// a caller can tell whether anything was typed since it last looked.
    private(set) var inputCount = 0
    /// The user pressed V with Command or Control held (the flags given).
    var onPasteKey: ((CGEventFlags) -> Void)?
    /// Every modifier the user presses or lets go, with the flags after it,
    /// on the tap's thread.
    var onFlagsChanged: ((CGEventFlags) -> Void)?
    /// Asked on each Control key event: the recording to watch for a double
    /// tap, or nil to watch nothing. Called on the tap's thread, so it must
    /// read only thread-safe state (`ControlTapGate`).
    var controlTapTake: () -> Int? = { nil }
    private var controlTaps = ControlTaps()
    /// Where Hum's own recording bird is, in global display coordinates (origin top
    /// left): a click there is on Hum, not part of a shortcut. Set on main, read on the tap's thread.
    var clickExempt: [CGRect] {
        get { exemptLock.lock(); defer { exemptLock.unlock() }; return exempt }
        set { exemptLock.lock(); exempt = newValue; exemptLock.unlock() }
    }
    private var exempt: [CGRect] = []
    private let exemptLock = NSLock()
    /// A key that pastes the last transcript again; swallowed.
    var pasteLastKey: Hotkey?
    private var pasteLastDown = false
    /// A key that mutes the take; swallowed only while a take runs, as a
    /// cancel key is, so it still reaches apps the rest of the time.
    var muteKey: Hotkey?
    private var muteDown = false
    private var lone: [LoneModifier]
    private var keyDown: [Bool]
    private var downAt: [Date?]
    /// How long each hotkey had been down at its last release or chord,
    /// timed here as the keys arrive: the handler may run late.
    private(set) var held: [TimeInterval]
    /// When the last hotkey press or release arrived at the tap.
    private(set) var lastEventAt = Date()
    /// When the user last pressed or let go of a modifier.
    private(set) var lastFlagsChangeAt: Date?
    /// The modifiers last let go, and when, timed here: main may see the
    /// change later than it happened.
    private(set) var lastLifted: (flags: CGEventFlags, at: Date)?

    init(hotkeys: [Hotkey], handler: @escaping (Event) -> Void) {
        self.hotkeys = hotkeys
        self.handler = handler
        lone = Array(repeating: LoneModifier(), count: hotkeys.count)
        keyDown = Array(repeating: false, count: hotkeys.count)
        downAt = Array(repeating: nil, count: hotkeys.count)
        held = Array(repeating: 0, count: hotkeys.count)
    }

    private func time(_ i: Int) {
        lastEventAt = Date()
        held[i] = downAt[i].map { Date().timeIntervalSince($0) } ?? 0
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoop {
            if let runLoopSource { CFRunLoopRemoveSource(runLoop, runLoopSource, .commonModes) }
            CFRunLoopStop(runLoop)
        }
        tap = nil
        runLoopSource = nil
        runLoop = nil
    }

    func start() throws {
        var mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        // Clicks end a lone modifier's tap (Command-click) and move the cursor.
        for type in [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown] { mask |= 1 << type.rawValue }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                let me = Unmanaged<HotkeyListener>.fromOpaque(refcon!).takeUnretainedValue()
                return me.handle(type: type, event: event)
            },
            userInfo: refcon)
        else {
            throw HumError.audio("could not create event tap; grant Accessibility to Hum")
        }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        let ready = DispatchSemaphore(value: 0)
        var loop: CFRunLoop?
        let thread = Thread {
            loop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(loop, source, .commonModes)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "hum.hotkey"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        runLoop = loop
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    /// Every event the tap sees; nil swallows it. Not private for tests,
    /// which feed it events made, never posted.
    func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        // Our own Cmd-V, pasting an earlier transcript while recording: not
        // the user's modifiers, not a key they pressed.
        if event.getIntegerValueField(.eventSourceUserData) == Paster.eventMarker {
            return Unmanaged.passUnretained(event)
        }
        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
            controlTaps.reset()
            // Tapping or dragging the bird while holding a push-to-talk key is not a
            // shortcut: it must not throw the take away. It is still input, though.
            let location = event.location
            if !clickExempt.contains(where: { $0.contains(location) }) { chord() }
            inputCount += 1
            return Unmanaged.passUnretained(event)
        }
        let code = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        let before = lastFlags
        lastFlags = event.flags
        if type == .keyDown { chord() }
        if type == .flagsChanged {
            lastFlagsChangeAt = Date()
            let lifted = before.subtracting(event.flags).intersection([.maskControl, .maskAlternate, .maskCommand, .maskShift])
            if !lifted.isEmpty { lastLifted = (lifted, Date()) }
            onFlagsChanged?(event.flags)
            if let control = ControlTaps.read(keyCode: Int(code), flags: event.flags), let take = controlTapTake() {
                // Timed as it reaches the tap (a userInteractive thread):
                // `event.timestamp`'s unit is not nanoseconds everywhere.
                let t = ProcessInfo.processInfo.systemUptime
                if controlTaps.control(control.side, isDown: control.isDown, alone: control.alone, at: t, take: take) {
                    handler(.controlDoubleTap(take: take))
                }
            } else {
                controlTaps.reset()
            }
        } else {
            // Any key, the hotkey and Escape included, breaks a double tap.
            controlTaps.reset()
        }

        if let key = pasteLastKey?.keyCode, code == key, type == .keyDown || type == .keyUp {
            if type == .keyDown, pasteLastKey?.modifiersMatch(event.flags) == true {
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { handler(.pasteLast) }
                pasteLastDown = true
                return nil
            }
            if type == .keyUp, pasteLastDown {
                pasteLastDown = false
                return nil
            }
        }

        if let key = muteKey?.keyCode, code == key, type == .keyDown || type == .keyUp {
            if type == .keyDown, muteKey?.modifiersMatch(event.flags) == true, capturesEscape() {
                if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { handler(.mute) }
                muteDown = true
                return nil
            }
            if type == .keyUp, muteDown {
                muteDown = false
                return nil
            }
        }

        if type == .keyUp, cancelDown.remove(code) != nil { return nil }
        if type == .keyDown, cancelKeys.contains(where: { $0.keyCode == code && $0.modifiersMatch(event.flags) }) {
            guard capturesEscape() else {
                inputCount += 1
                return Unmanaged.passUnretained(event)
            }
            if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { handler(.escape) }
            cancelDown.insert(code)
            return nil  // swallow down and up so the app underneath never sees it
        }

        for (i, hotkey) in hotkeys.enumerated() {
            if let lone = hotkey.loneModifierKeyCode {
                guard type == .flagsChanged, code == lone else { continue }
                switch self.lone[i].modifier(isDown: isModifierDown(code: lone, flags: event.flags)) {
                case .pressed:
                    downAt[i] = Date()
                    lastEventAt = Date()
                    handler(.pressed(i))
                case .released(let clean):
                    time(i)
                    handler(.released(i, clean: clean))
                case .chorded, nil: break
                }
                return Unmanaged.passUnretained(event)
            }

            guard let key = hotkey.keyCode, code == key,
                  hotkey.modifiersMatch(event.flags.subtracting(toleratedModifiers().subtracting(hotkey.modifiers))) || (type == .keyUp && keyDown[i])
            else { continue }
            switch type {
            case .keyDown:
                if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return nil }
                keyDown[i] = true
                downAt[i] = Date()
                lastEventAt = Date()
                handler(.pressed(i))
                return nil
            case .keyUp:
                keyDown[i] = false
                time(i)
                handler(.released(i, clean: true))
                return nil
            default:
                return Unmanaged.passUnretained(event)
            }
        }
        if type == .keyDown {
            inputCount += 1
            if code == CGKeyCode(kVK_ANSI_V), event.getIntegerValueField(.keyboardEventAutorepeat) == 0,
               !event.flags.isDisjoint(with: [.maskCommand, .maskControl]) {
                onPasteKey?(event.flags)
            }
        }
        return Unmanaged.passUnretained(event)
    }

    /// Another key or a click: a lone modifier held now is part of a shortcut.
    private func chord() {
        for i in lone.indices where lone[i].otherInput() != nil {
            time(i)
            handler(.chorded(i))
        }
    }

    private func isModifierDown(code: CGKeyCode, flags: CGEventFlags) -> Bool {
        switch Int(code) {
        case kVK_Function: return flags.contains(.maskSecondaryFn)
        case kVK_Command, kVK_RightCommand: return flags.contains(.maskCommand)
        case kVK_Option, kVK_RightOption: return flags.contains(.maskAlternate)
        case kVK_Control, kVK_RightControl: return flags.contains(.maskControl)
        case kVK_Shift, kVK_RightShift: return flags.contains(.maskShift)
        default: return false
        }
    }
}
