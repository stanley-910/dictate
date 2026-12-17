import AppKit
import Foundation
import TranscribeCpp

/// User configuration, read from ~/.config/hum/config.json.
/// Every field has a default so an empty file is valid.
struct Config: Codable {
    enum Mode: String, Codable { case toggle, hold }

    /// "control+space", "option+space", "fn", "right_command", etc.
    var hotkey: String = "control+space"
    var mode: Mode = .toggle
    /// Optional second hotkey that always records while held (push-to-talk).
    var holdHotkey: String? = nil
    /// The toggle hotkey held at least this long (seconds) stops on release,
    /// push-to-talk; a shorter tap toggles. 0 = always toggle.
    var holdToTalkAfterSeconds: Double = 0.4
    /// Path to the GGUF. "~" is expanded.
    var model: String = Config.defaultModel
    static let defaultModel = "~/.local/share/hum/models/cohere-transcribe-2.0-Q8_0.gguf"
    /// The default before Transcribe 2.
    static let previousDefaultModel = "~/.local/share/hum/models/cohere-transcribe-03-2026-Q8_0.gguf"
    /// Where models lived before the rename to Hum.
    static let oldDataFolder = "/.local/share/dictate/"
    /// BCP-47 language hint passed to the model; nil = auto.
    var language: String? = "en"
    /// "verbatim" keeps fillers, repetitions and false starts; "clean"
    /// drops them. Only models that support it (Cohere Transcribe 2) read it.
    var transcriptStyle: TranscriptStyleName = .clean
    /// Seconds of inactivity before the model is dropped from memory. 0 = never.
    var unloadAfterSeconds: Double = 300
    /// Input device UID or name. The menu bar pick overrides this; nil = system default.
    var microphone: String? = nil
    /// With no microphone picked, record from the built-in mic rather than a
    /// Bluetooth headset that is also playing the sound, so the headset's
    /// playback does not drop to call quality while recording.
    var preferBuiltInMic: Bool = false
    /// Play a sound on start/stop/cancel/arm.
    var sounds: Bool = true
    /// Sound names from /System/Library/Sounds (without extension) or file paths.
    var soundPack: SoundPack = SoundPack()
    /// Action per modifier held while the transcript is delivered:
    /// "paste", "copy" (clipboard only) or "send" (paste, then Return).
    /// Control sends by default: it is already under the finger from
    /// control+space, so keeping it held past the stop presses Return.
    var modifiers: [String: Delivery] = ["shift": .copy, "control": .send]
    /// How long a delivery modifier that is part of the hotkey ("control"
    /// with control+space) must stay down after the stop to count.
    var ownModifierGraceSeconds: Double = 0.4
    /// Two quick taps of the same Control key alone while recording cancel
    /// it at once, like Escape (no confirmation, however long).
    var doubleTapControlCancels: Bool = true
    /// A hotkey that pastes the last transcript again (never sends); nil = none.
    var pasteLastHotkey: String? = nil
    /// While recording, a key that mutes the mic and unmutes it again: the
    /// take goes on, and nothing said while muted is kept. nil = none.
    var muteHotkey: String? = nil
    /// Put the previous clipboard back after pasting.
    var restoreClipboard: Bool = true
    /// Memory the clipboard history may hold in images and files, in MiB
    /// (at most 1280); the oldest go first. Text copies are always kept.
    var clipboardRichMiB = 192
    /// How long the transcript stays on the clipboard before the previous
    /// contents come back. Raise it so a clipboard history manager records it.
    var restoreClipboardAfterSeconds: Double = 1.5
    /// "model" keeps the model's casing, "lower" lowercases everything
    /// (dictionary terms keep theirs), "sentence" only uppercases the first letter.
    var casing: Casing = .model
    /// false drops the period that ends the transcript; periods inside it stay.
    var endPeriod: Bool = true
    /// Mute the speakers while recording so playback stays out of the mic; restored afterwards.
    var muteSpeakersWhileRecording: Bool = false
    /// Show the floating waveform pill while recording.
    var indicator: Bool = true
    /// Where the indicator sits: bottom, top, top-left, top-right, bottom-left,
    /// bottom-right. Dragging it overrides this until the value changes.
    var indicatorPosition: IndicatorPosition = .bottom
    /// Gap between the indicator and the screen edge, in points.
    var indicatorMargin: Double = 14
    /// A small capsule by the pill while recording, naming the keys that
    /// copy, send and cancel.
    var pillKeyHints: Bool = true
    /// The hummingbird stands in for the pill while recording and decoding:
    /// tap it to stop, scroll on it to rewind, drag it to move it.
    var pillBird: Bool = true
    /// The bird is black or white for what is under it, looked at about once a
    /// second (needs Screen Recording); off: white in dark mode, black in light.
    var birdMatchesBackground: Bool = true
    /// The take's time under the bird: on hover, or always.
    var birdClock: BirdClock = .hover
    /// The bird over its waveform, or under it (where there is room).
    var birdSide: BirdSide = .above
    /// The menu bar icon: the bird, a waveform, the classic dot, or hidden (open
    /// Hum again to reach Settings).
    var menuBarIcon: MenuBarIconChoice = .waveform
    /// The pill's waveform: bars, halftone, silk, weave, steps, waterfall or mosaic.
    var pillWave: PillLook.Wave = .mosaic
    /// The pill's corners: capsule, rounded or square.
    var pillCorners: PillLook.Corners = .capsule
    /// Whether the desktop shows through the pill, and how much (5-80 percent).
    var pillTransparent: Bool = true
    var pillTransparency: Double = 30
    /// Colours for the pill, each an sRGB hex; unset ones keep their default.
    var pillColors: PillLook.Colors = PillLook.Colors()
    /// The font family for the pill's words, the bird's and the key hints, as
    /// Font Book names it, or a font file's path; nil: the system font, written
    /// `"system"` in the file (`Config.systemFont`). Charter by default.
    var pillFont: String? = "Charter"
    static let systemFont = "system"
    /// The pill's text size in points, 9-16; the key hints follow it.
    var pillFontSize: Double = 11.5
    /// Light or dark for the Settings window: system, light or dark.
    var appearance: Appearance = .system
    /// The app icon: paper (light), night (dark) or system (follows the appearance).
    var appIcon: AppIconChoice = .system
    /// Add a trailing space after pasted text.
    var trailingSpace: Bool = false
    /// Read the text before the cursor (Accessibility) to put a space before
    /// the transcript when it would run into a word, and lowercase its first
    /// word mid-sentence. Apps that do not expose it get the text unchanged.
    var cursorContext: Bool = true
    /// Cancel recordings shorter than this (seconds) instead of transcribing.
    var minimumSeconds: Double = 0.3
    /// Longest recording before it stops and transcribes on its own (seconds).
    /// A safety stop for a recording left running; pieces decode as they
    /// arrive, so length costs little.
    var maximumSeconds: Double = 600
    /// Seconds before `maximumSeconds` that a sound plays and the indicator
    /// turns purple, so the stop is not a surprise. 0 = no warning.
    var maximumWarnSeconds: Double = 30
    /// Recordings kept in ~/.local/state/hum/recordings, with their text,
    /// to transcribe or copy again from the menu. 0 = keep none.
    var keepRecordings: Int = 5
    /// Each dictation's model text, text after the rules, and where it went,
    /// one JSON line each in ~/.local/state/hum/history.jsonl.
    var history: Bool = true
    /// The median stop-key-to-paste time (ms) over the last 20 dictations
    /// that is too slow: past it the log says so and `hum stats` fails.
    /// 0 = no check.
    var latencyBudgetMs: Int = 1000
    /// Extra numbers in the log for tuning: how long the take had been quiet
    /// when the stop key came, and what was left to decode at the stop and
    /// why. Off unless asked for.
    var logTimingDetails = false
    /// The old name of `logTimingDetails`; either turns it on.
    var logQuietBeforeStop = false
    var logsTimingDetails: Bool { logTimingDetails || logQuietBeforeStop }
    /// Ask GitHub for the latest release on launch and once a day (the only
    /// network call hum makes; nothing about you is sent).
    var checkForUpdates: Bool = true
    /// Recordings are transcribed in pieces no longer than this (seconds, after
    /// `maxPauseSeconds` shortens pauses), cut at the quietest moment in the
    /// last part of each piece. The model drifts and repeats itself on longer
    /// single passes. 0 = never split.
    var chunkSeconds: Double = 30
    /// Once a piece is this long (seconds of recording), it also ends at the
    /// next pause of 0.3 s, so pieces decode while you talk and the wait
    /// after stop stays short however long the recording. 0 = only
    /// `chunkSeconds` cuts.
    var eagerCutSeconds: Double = 8
    /// Quiet stretches longer than this (seconds) are shortened to it before
    /// decoding; the model spends as long on silence as on speech. 0 = keep all.
    var maxPauseSeconds: Double = 0.6
    /// Keys that throw a recording away (any key or combo, not a lone modifier).
    var cancelKeys: [String] = ["escape"]
    /// Recordings at least this long need a cancel key twice. 0 = always once.
    /// Control twice (`doubleTapControlCancels`) never asks.
    var cancelConfirmAfterSeconds: Double = 10
    /// Correct spellings of names and jargon. Matched fuzzily against the
    /// transcript after recognition; "neo vim" -> "Neovim" needs no rule.
    var dictionary: [String] = []
    /// Minimum similarity (0...1) for a dictionary match. Lower = more aggressive.
    var dictionaryThreshold: Double = 0.8
    /// Ordered, case-insensitive whole-word replacements applied after the dictionary.
    var replacements: [Replacement] = []
    /// Write spoken code talk as typed: "O of n log n" -> "O(n log n)", and a
    /// letter named after a type word ("the string s") in backticks.
    var codeNotation: Bool = true
    /// Put every expression `codeNotation` writes in backticks ("`4 - 52`",
    /// "`O(n)`"), not only those with a declared variable, for Markdown.
    var codeSpans: Bool = false
    /// Spoken layout: "bullet ... bullet ..." -> "- " items, "number 1 ...
    /// number 2 ..." -> "1. " items, "new line", "new paragraph".
    var layout: Bool = true
    /// "5 megabytes" -> "5 MB", "200 milliseconds" -> "200 ms", "3
    /// gigahertz" -> "3 GHz", "five percent" -> "5%" after a number; minutes
    /// and seconds stay words.
    var units: Bool = true
    /// "a dual right problem" -> "a dual write problem", "clear the cash" ->
    /// "clear the cache", from the words around them.
    var homophones: Bool = true
    /// "home slash developer slash hum" -> "~/Developer/hum", with
    /// each folder spelled as it is on disk.
    var paths: Bool = true
    /// "quote blank slate unquote" -> `"blank slate"`; also "end quote",
    /// "close quote". A "quote" with no end word stays a word.
    var quotes: Bool = true
    /// "three things colon first" -> "three things: first", "semicolon" -> ";".
    var punctuation: Bool = true
    /// The serial comma before the last "and" or "or" of a list:
    /// "apples, pears and plums" -> "apples, pears, and plums".
    var oxfordComma: Bool = true
    /// Writing Mode: for prose, the neatest text over the fastest. Off go the
    /// rules that rewrite words (code notation, paths, units, lists, the built-in
    /// sound-alikes, spoken "paste") and the speed tricks on the audio (early
    /// cuts at short pauses, shortened pauses): pieces are cut only at a long
    /// pause, and each cut's sentence break is checked against a decode that
    /// heard both sides. Casing, punctuation, your dictionary, replacements and
    /// sound-alikes, "new line" and "new paragraph" stay.
    var writingMode: Bool = false
    /// Your own sound-alike words: `heard` becomes `meant` when a `near`
    /// word is in the sentence, and never when an `unless` word is.
    var homophonePairs: [HomophonePair] = []
    /// Which copy each spoken "paste" inserts: "recent" (the newest first,
    /// then the one before) or "oldest" (the oldest of the last N copies
    /// first, for N commands).
    var pasteOrder: ClipboardHistory.Order = .recent
    /// Spoken phrases listed in menu bar > Cheat Sheet with what the
    /// replacements turn them into, e.g. "wink smile face" -> ";)".
    var cheatSheet: [String] = []
    /// Overrides per app, keyed by bundle ID (see `Profile`); empty = none.
    var profiles: [String: Profile] = [:]

    struct SoundPack: Codable {
        var start: String? = "Tink"
        var stop: String? = "Pop"
        var cancel: String? = "Bottle"
        var arm: String? = "Morse"
        /// `maximumWarnSeconds` before the safety stop.
        var warn: String? = "Funk"
        /// The transcript was copied, not pasted: another app is frontmost now.
        var copied: String? = "Glass"
        /// The recording held no speech, so nothing was pasted.
        var nothing: String? = "Submarine"

        init() {}

        /// Missing names keep their defaults; null silences one.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = SoundPack()
            func name(_ key: CodingKeys, _ fallback: String?) throws -> String? {
                c.contains(key) ? try c.decode(String?.self, forKey: key) : fallback
            }
            start = try name(.start, d.start)
            stop = try name(.stop, d.stop)
            cancel = try name(.cancel, d.cancel)
            arm = try name(.arm, d.arm)
            warn = try name(.warn, d.warn)
            copied = try name(.copied, d.copied)
            nothing = try name(.nothing, d.nothing)
        }
    }

    enum Delivery: String, Codable { case paste, copy, send }
    enum Casing: String, Codable { case model, lower, sentence }
    enum TranscriptStyleName: String, Codable {
        case `default`, verbatim, clean
        var option: TranscriptStyle {
            switch self {
            case .default: .default
            case .verbatim: .verbatim
            case .clean: .clean
            }
        }
    }

    /// Menu presets over `casing` and `endPeriod`.
    enum Style: String, CaseIterable {
        case formal, casual
        case veryCasual = "very-casual"

        var title: String {
            switch self {
            case .formal: "Formal"
            case .casual: "Casual"
            case .veryCasual: "Very Casual"
            }
        }
        var casing: Casing { self == .veryCasual ? .lower : .model }
        var endPeriod: Bool { self == .formal }
    }

    /// The preset matching `casing` and `endPeriod`, if any.
    var style: Style? {
        Style.allCases.first { $0.casing == casing && $0.endPeriod == endPeriod }
    }
    enum Appearance: String, Codable, CaseIterable { case system, light, dark }
    enum AppIconChoice: String, Codable, CaseIterable { case system, paper, night }
    enum BirdClock: String, Codable, CaseIterable { case hover, always }
    enum BirdSide: String, Codable, CaseIterable { case above, below }
    enum MenuBarIconChoice: String, Codable, CaseIterable { case bird, waveform, dot, hidden }
    enum IndicatorPosition: String, Codable {
        case bottom, top
        case topLeft = "top-left", topRight = "top-right"
        case bottomLeft = "bottom-left", bottomRight = "bottom-right"
    }

    /// The modifier held past the stop to send, as a keycap ("⌃"); nil when none sends.
    var sendKeycap: String? {
        ["control", "option", "command", "shift"].first { modifiers[$0] == .send }.map(ShortcutRecorder.display)
    }

    /// Flags for every modifier named in `modifiers`.
    var deliveryModifierFlags: CGEventFlags {
        var f: CGEventFlags = []
        if modifiers["shift"] != nil { f.insert(.maskShift) }
        if modifiers["option"] != nil { f.insert(.maskAlternate) }
        if modifiers["command"] != nil { f.insert(.maskCommand) }
        if modifiers["control"] != nil { f.insert(.maskControl) }
        return f
    }

    /// Delivery chosen by the modifiers currently held; `paste` when none match.
    func delivery(for flags: CGEventFlags) -> Delivery {
        let held: [(String, CGEventFlags)] = [("shift", .maskShift), ("option", .maskAlternate), ("command", .maskCommand),
                                              ("control", .maskControl)]
        for (name, flag) in held where flags.contains(flag) {
            if let d = modifiers[name] { return d }
        }
        return .paste
    }

    struct HomophonePair: Codable {
        var heard: String
        var meant: String
        var near: [String]?
        var unless: [String]?
    }

    struct Replacement: Codable {
        var from: String
        var to: String
        /// When true, `from` is a regular expression.
        var regex: Bool? = nil
    }

    init() {}

    /// Whether `name` is a key of the config file.
    static func isKey(_ name: String) -> Bool { CodingKeys(stringValue: name) != nil }

    /// Missing keys fall back to defaults so old configs survive new fields.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        hotkey = try c.decodeIfPresent(String.self, forKey: .hotkey) ?? d.hotkey
        mode = try c.decodeIfPresent(Mode.self, forKey: .mode) ?? d.mode
        holdHotkey = try c.decodeIfPresent(String.self, forKey: .holdHotkey)
        holdToTalkAfterSeconds = try c.decodeIfPresent(Double.self, forKey: .holdToTalkAfterSeconds) ?? d.holdToTalkAfterSeconds
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? d.model
        language = c.contains(.language) ? try c.decode(String?.self, forKey: .language) : d.language
        unloadAfterSeconds = try c.decodeIfPresent(Double.self, forKey: .unloadAfterSeconds) ?? d.unloadAfterSeconds
        microphone = try c.decodeIfPresent(String.self, forKey: .microphone)
        preferBuiltInMic = try c.decodeIfPresent(Bool.self, forKey: .preferBuiltInMic) ?? d.preferBuiltInMic
        sounds = try c.decodeIfPresent(Bool.self, forKey: .sounds) ?? d.sounds
        soundPack = try c.decodeIfPresent(SoundPack.self, forKey: .soundPack) ?? d.soundPack
        modifiers = try c.decodeIfPresent([String: Delivery].self, forKey: .modifiers) ?? d.modifiers
        ownModifierGraceSeconds = try c.decodeIfPresent(Double.self, forKey: .ownModifierGraceSeconds) ?? d.ownModifierGraceSeconds
        doubleTapControlCancels = try c.decodeIfPresent(Bool.self, forKey: .doubleTapControlCancels) ?? d.doubleTapControlCancels
        pasteLastHotkey = try c.decodeIfPresent(String.self, forKey: .pasteLastHotkey)
        muteHotkey = try c.decodeIfPresent(String.self, forKey: .muteHotkey)
        clipboardRichMiB = try c.decodeIfPresent(Int.self, forKey: .clipboardRichMiB) ?? d.clipboardRichMiB
        restoreClipboard = try c.decodeIfPresent(Bool.self, forKey: .restoreClipboard) ?? d.restoreClipboard
        restoreClipboardAfterSeconds = try c.decodeIfPresent(Double.self, forKey: .restoreClipboardAfterSeconds) ?? d.restoreClipboardAfterSeconds
        casing = try c.decodeIfPresent(Casing.self, forKey: .casing) ?? d.casing
        transcriptStyle = try c.decodeIfPresent(TranscriptStyleName.self, forKey: .transcriptStyle) ?? d.transcriptStyle
        endPeriod = try c.decodeIfPresent(Bool.self, forKey: .endPeriod) ?? d.endPeriod
        muteSpeakersWhileRecording = try c.decodeIfPresent(Bool.self, forKey: .muteSpeakersWhileRecording) ?? d.muteSpeakersWhileRecording
        indicator = try c.decodeIfPresent(Bool.self, forKey: .indicator) ?? d.indicator
        indicatorPosition = try c.decodeIfPresent(IndicatorPosition.self, forKey: .indicatorPosition) ?? d.indicatorPosition
        indicatorMargin = try c.decodeIfPresent(Double.self, forKey: .indicatorMargin) ?? d.indicatorMargin
        pillKeyHints = try c.decodeIfPresent(Bool.self, forKey: .pillKeyHints) ?? d.pillKeyHints
        pillBird = try c.decodeIfPresent(Bool.self, forKey: .pillBird) ?? d.pillBird
        birdMatchesBackground = try c.decodeIfPresent(Bool.self, forKey: .birdMatchesBackground) ?? d.birdMatchesBackground
        birdClock = (try? c.decodeIfPresent(BirdClock.self, forKey: .birdClock)) ?? d.birdClock
        birdSide = (try? c.decodeIfPresent(BirdSide.self, forKey: .birdSide)) ?? d.birdSide
        writingMode = try c.decodeIfPresent(Bool.self, forKey: .writingMode) ?? d.writingMode
        menuBarIcon = (try? c.decodeIfPresent(MenuBarIconChoice.self, forKey: .menuBarIcon)) ?? d.menuBarIcon
        pillWave = (try? c.decodeIfPresent(PillLook.Wave.self, forKey: .pillWave)) ?? d.pillWave
        pillCorners = (try? c.decodeIfPresent(PillLook.Corners.self, forKey: .pillCorners)) ?? d.pillCorners
        pillTransparent = try c.decodeIfPresent(Bool.self, forKey: .pillTransparent) ?? d.pillTransparent
        pillTransparency = try c.decodeIfPresent(Double.self, forKey: .pillTransparency) ?? d.pillTransparency
        pillColors = (try? c.decodeIfPresent(PillLook.Colors.self, forKey: .pillColors)) ?? d.pillColors
        // Unset or null: the default. "system" (or empty): the system font.
        if let set = (try? c.decodeIfPresent(String.self, forKey: .pillFont)) ?? nil {
            pillFont = set.isEmpty || set.lowercased() == Config.systemFont ? nil : set
        } else {
            pillFont = d.pillFont
        }
        pillFontSize = min(16, max(9, (try? c.decodeIfPresent(Double.self, forKey: .pillFontSize)) ?? nil ?? d.pillFontSize))
        appearance = (try? c.decodeIfPresent(Appearance.self, forKey: .appearance)) ?? d.appearance
        appIcon = (try? c.decodeIfPresent(AppIconChoice.self, forKey: .appIcon)) ?? d.appIcon
        trailingSpace = try c.decodeIfPresent(Bool.self, forKey: .trailingSpace) ?? d.trailingSpace
        cursorContext = try c.decodeIfPresent(Bool.self, forKey: .cursorContext) ?? d.cursorContext
        minimumSeconds = try c.decodeIfPresent(Double.self, forKey: .minimumSeconds) ?? d.minimumSeconds
        maximumSeconds = try c.decodeIfPresent(Double.self, forKey: .maximumSeconds) ?? d.maximumSeconds
        maximumWarnSeconds = try c.decodeIfPresent(Double.self, forKey: .maximumWarnSeconds) ?? d.maximumWarnSeconds
        keepRecordings = try c.decodeIfPresent(Int.self, forKey: .keepRecordings) ?? d.keepRecordings
        chunkSeconds = try c.decodeIfPresent(Double.self, forKey: .chunkSeconds) ?? d.chunkSeconds
        eagerCutSeconds = try c.decodeIfPresent(Double.self, forKey: .eagerCutSeconds) ?? d.eagerCutSeconds
        maxPauseSeconds = try c.decodeIfPresent(Double.self, forKey: .maxPauseSeconds) ?? d.maxPauseSeconds
        cancelConfirmAfterSeconds = try c.decodeIfPresent(Double.self, forKey: .cancelConfirmAfterSeconds) ?? d.cancelConfirmAfterSeconds
        cancelKeys = try c.decodeIfPresent([String].self, forKey: .cancelKeys) ?? d.cancelKeys
        dictionary = try c.decodeIfPresent([String].self, forKey: .dictionary) ?? d.dictionary
        dictionaryThreshold = try c.decodeIfPresent(Double.self, forKey: .dictionaryThreshold) ?? d.dictionaryThreshold
        replacements = try c.decodeIfPresent([Replacement].self, forKey: .replacements) ?? d.replacements
        cheatSheet = try c.decodeIfPresent([String].self, forKey: .cheatSheet) ?? d.cheatSheet
        codeNotation = try c.decodeIfPresent(Bool.self, forKey: .codeNotation) ?? d.codeNotation
        codeSpans = try c.decodeIfPresent(Bool.self, forKey: .codeSpans) ?? d.codeSpans
        layout = try c.decodeIfPresent(Bool.self, forKey: .layout) ?? d.layout
        units = try c.decodeIfPresent(Bool.self, forKey: .units) ?? d.units
        homophones = try c.decodeIfPresent(Bool.self, forKey: .homophones) ?? d.homophones
        paths = try c.decodeIfPresent(Bool.self, forKey: .paths) ?? d.paths
        quotes = try c.decodeIfPresent(Bool.self, forKey: .quotes) ?? d.quotes
        punctuation = try c.decodeIfPresent(Bool.self, forKey: .punctuation) ?? d.punctuation
        oxfordComma = try c.decodeIfPresent(Bool.self, forKey: .oxfordComma) ?? d.oxfordComma
        history = try c.decodeIfPresent(Bool.self, forKey: .history) ?? d.history
        latencyBudgetMs = try c.decodeIfPresent(Int.self, forKey: .latencyBudgetMs) ?? d.latencyBudgetMs
        logQuietBeforeStop = try c.decodeIfPresent(Bool.self, forKey: .logQuietBeforeStop) ?? d.logQuietBeforeStop
        logTimingDetails = try c.decodeIfPresent(Bool.self, forKey: .logTimingDetails) ?? d.logTimingDetails
        checkForUpdates = try c.decodeIfPresent(Bool.self, forKey: .checkForUpdates) ?? d.checkForUpdates
        homophonePairs = try c.decodeIfPresent([HomophonePair].self, forKey: .homophonePairs) ?? d.homophonePairs
        pasteOrder = try c.decodeIfPresent(ClipboardHistory.Order.self, forKey: .pasteOrder) ?? d.pasteOrder
        profiles = Profile.table { try c.decodeIfPresent([String: Profile.Lenient].self, forKey: .profiles) }
    }

    /// What a new install's config starts with, beyond the defaults: only the last
    /// take kept (setup's Keep your last take), no history, and a few examples to learn the
    /// word rules from. Written only when there is no config yet, so an update
    /// never changes what an existing setup keeps.
    static let starter: [String: JSONValue] = [
        "keepRecordings": .number(1),
        "history": .bool(false),
        "dictionary": .array([.string("Kubernetes")]),
        "replacements": .array([
            .object(["from": .string("Excalibur"), "to": .string("Excalidraw")]),
            .object(["from": .string(#"\bwink(?:y|ie)? face\b"#), "to": .string(";)"), "regex": .bool(true)]),
        ]),
        "cheatSheet": .array(["winky face", "a, new line, b", "bullet milk bullet eggs", "she said, quote, I'm done, end quote",
                              "snake case user id", "5 megabytes"].map(JSONValue.string)),
    ]

    /// Writes `starter` when there is no config file yet; true when it did. A new
    /// install also gets the setup window (`setupDue`).
    @discardableResult
    static func writeStarterIfNew(at file: URL = path, setupMarker: URL? = Config.setupDue) -> Bool {
        let url = file.resolvingSymlinksInPath()
        guard !FileManager.default.fileExists(atPath: url.path) else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try (encoder.encode(JSONValue.object(starter)) + Data("\n".utf8)).write(to: url, options: .withoutOverwriting)
        } catch {
            return false
        }
        if let setupMarker {
            try? FileManager.default.createDirectory(at: setupMarker.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: setupMarker.path, contents: nil)
        }
        return true
    }

    /// Left by `writeStarterIfNew`: the app opens the setup window at each launch
    /// until it is finished, holding the step to open at. Existing setups never get it.
    static var setupDue: URL { Setup.logURL.deletingLastPathComponent().appendingPathComponent("setup-due") }

    static var path: URL {
        let xdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"]
        let base = xdg.map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        return base.appendingPathComponent("hum/config.json")
    }

    static func load() -> Config {
        guard let data = try? Data(contentsOf: path) else { return Config() }
        do {
            let decoder = JSONDecoder()
            return try decoder.decode(Config.self, from: data)
        } catch {
            log("config: \(path.path) failed to parse: \(error); using defaults")
            return Config()
        }
    }

    /// Writes `dictionary` into the config file, leaving every other key's
    /// value as it is (keys come out sorted). Goes through the symlink, so a
    /// dotfiles link stays a link. Refuses a file that does not parse rather
    /// than overwrite it.
    static func saveDictionary(_ terms: [String]) throws {
        try update("dictionary") { _ in .array(terms.map { .string($0) }) }
    }

    /// Sets one key of the config file to what `change` makes of its current
    /// value (nil when absent), leaving every other key as `saveDictionary`
    /// does: through the symlink, and never over a file that does not parse.
    static func update(_ key: String, in file: URL = path, _ change: (JSONValue?) throws -> JSONValue) throws {
        let url = file.resolvingSymlinksInPath()
        var object: [String: JSONValue] = [:]
        if let data = try? Data(contentsOf: url) {
            guard case .object(let parsed) = try JSONDecoder().decode(JSONValue.self, from: data) else {
                throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: url.path])
            }
            object = parsed
        } else {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        object[key] = try change(object[key])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try (encoder.encode(JSONValue.object(object)) + Data("\n".utf8)).write(to: url, options: .atomic)
    }

    /// Stray commas, dictionary, replacements, homophones, quotes, paths, code notation, punctuation, Oxford comma, units, then layout, in that order.
    /// A spoken "paste" comes out as `ClipboardHistory.placeholder`.
    func postProcess(_ raw: String) -> String {
        transcript(raw).text
    }

    /// `postProcess`, naming the rules that changed the text.
    /// The text the dictionary step of `transcript` gets: the steps before
    /// it. Keep in step with `transcript`.
    func wordRuleInput(_ raw: String) -> String {
        let commas = Punctuation.strayCommas(raw)
        var out = writingMode ? commas : ClipboardHistory.mark(commas)
        if casing == .lower { out = out.lowercased() }
        return out
    }

    /// The dictionary and replacements steps of `transcript`, on the text
    /// `wordRuleInput` gives. `terms` saves working them out again.
    func wordRules(_ text: String, terms: [Dictionary.Term]? = nil) -> String {
        let fixed = Dictionary.apply(text, terms: terms ?? Dictionary.terms(dictionary), threshold: dictionaryThreshold)
        return Replacements.apply(fixed, rules: replacements)
    }

    func transcript(_ raw: String) -> Transcript {
        var rules: [String] = []
        var out = raw
        func run(_ rule: String, _ on: Bool = true, _ step: (String) -> String) {
            guard on else { return }
            let next = step(out)
            if next != out { rules.append(rule) }
            out = next
        }
        run("strayCommas") { Punctuation.strayCommas($0) }
        // Writing Mode keeps only rules that cannot change a word you said.
        let w = writingMode
        run("paste", !w) { ClipboardHistory.mark($0) }
        run("casing", casing == .lower) { $0.lowercased() }
        run("dictionary") { Dictionary.apply($0, terms: Dictionary.terms(dictionary), threshold: dictionaryThreshold) }
        run("replacements") { Replacements.apply($0, rules: replacements) }
        run("homophonePairs") { Homophones.apply($0, pairs: homophonePairs) }
        run("homophones", homophones && !w) { Homophones.apply($0) }
        run("quotes", quotes) { Quotes.apply($0) }
        // A quoted command is the word itself: no rule after this may act on it.
        let (masked, literals) = Literals.protect(out)
        out = masked
        run("paths", paths && !w) { Paths.apply($0) }
        run("codeNotation", codeNotation && !w) { CodeNotation.apply($0, spans: codeSpans) }
        // Prose keeps the spoken ellipsis and brackets that code notation also writes.
        run("proseSymbols", w) { CodeNotation.proseSymbols($0) }
        run("punctuation", punctuation) { Punctuation.apply($0, numbers: !w) }
        run("oxfordComma", oxfordComma) { OxfordComma.apply($0) }
        run("units", units && !w) { Units.apply($0) }
        run("layout", layout) { Layout.apply($0, capitalize: casing != .lower, breaksOnly: w) }
        out = Literals.restore(out, literals)
        run("casing", casing == .sentence) { text in
            guard let first = text.first, first.isLowercase, !CodeNotation.startsWithCode(text) else { return text }
            return first.uppercased() + text.dropFirst()
        }
        run("endPeriod", !endPeriod) { text in
            var text = text.trimmingCharacters(in: .whitespaces)
            // A single period only; "..." is a deliberate trail-off.
            if text.hasSuffix("."), !text.hasSuffix("..") { text.removeLast() }
            // Inside a closing quote too: `She said, "I agree"`.
            else if text.hasSuffix(".\""), !text.hasSuffix("..\"") { text.remove(at: text.index(text.endIndex, offsetBy: -2)) }
            return text
        }
        // The daemon fills these from the clipboard history after this.
        let text = out.replacingOccurrences(of: ClipboardHistory.marker, with: ClipboardHistory.placeholder)
        return Transcript(raw: raw, text: text, rules: rules)
    }

    /// The built-in spoken shorthands by group, for menu bar > Cheat Sheet.
    static let shorthands: [(String, [String])] = [
        ("Layout", ["bullet a, bullet b", "number 1 a, number 2 b", "a, new line, b", "a, new paragraph, b", "paste"]),
        ("Big-O", ["O of n log n", "theta of n squared", "omega of n"]),
        ("Arithmetic", ["x squared plus 1", "i mod n", "negative 48", "2 to the n", "n divided by 2"]),
        ("Comparisons", ["i is less than or equal to j", "x does not equal y", "n is at least 2",
                         "i is less than j and j is less than n", "x is approximately 3.14"]),
        ("Names", ["the string s, s of i", "camel case max depth", "snake case user id", "pascal case tree node",
                   "the function f, f of x and y"]),
        ("Code", ["x dot length", "count plus equals 1", "i plus plus", "x arrow y", "x fat arrow y",
                  "std double colon vector", "open paren a plus b close paren times c", "wait dot dot dot"]),
        ("Math", ["log base 2 of n", "n choose k", "x sub i", "sum from i equals 1 to n of x sub i",
                  "2.5 times 10 to the minus 3"]),
        ("Quotes", ["Locke's quote blank slate unquote idea", "she said, quote, I'm done, end quote."]),
        ("Punctuation", ["three things colon first the plan", "it works semicolon however it is slow", "a ratio of 3 colon 1",
                         "apples, pears and plums"]),
        ("Units", ["5 megabytes", "200 milliseconds", "100 megabits per second", "3 gigahertz", "five percent"]),
    ]

    /// Each shorthand with what this config makes of it now; those a turned
    /// off flag leaves as spoken are left out.
    func shorthandRows() -> [(String, [(String, String)])] {
        Config.shorthands.map { group, phrases in
            (group, phrases.map { ($0, postProcess($0)) }.filter { $0.0 != $0.1 })
        }.filter { !$0.1.isEmpty }
    }

    private static let styleKey = "style"

    /// Menu pick stored in app defaults; nil = follow the config file.
    static var pickedStyle: Style? {
        get { UserDefaults.standard.string(forKey: styleKey).flatMap(Style.init(rawValue:)) }
        set { UserDefaults.standard.set(newValue?.rawValue, forKey: styleKey) }
    }

    /// Where Menu > Mute Sounds used to keep its own switch, apart from
    /// `sounds`. Read once to carry a mute over (`takeOldMute`), then removed.
    private static let oldMuteKey = "muteSounds"

    /// Whether a mute was left in the old menu-only switch; clears it either way.
    static func takeOldMute() -> Bool {
        defer { UserDefaults.standard.removeObject(forKey: oldMuteKey) }
        return UserDefaults.standard.bool(forKey: oldMuteKey)
    }

    /// This config with the menu pick applied over it; the daemon only.
    var withMenuPicks: Config {
        var c = self
        if let style = Config.pickedStyle {
            c.casing = style.casing
            c.endPeriod = style.endPeriod
        }
        return c
    }

    /// Modification time of the resolved config file, for live reload.
    static var modified: Date? {
        (try? FileManager.default.attributesOfItem(atPath: path.resolvingSymlinksInPath().path))?[.modificationDate] as? Date
    }

    /// The model file. With `model` left at the default and only the
    /// previous default downloaded (an install from before Transcribe 2),
    /// that one, so an update does not leave hum without a model.
    var modelURL: URL { Config.resolveModel(model) }

    static func resolveModel(_ model: String, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL {
        var path = (model as NSString).expandingTildeInPath
        // A config from before the rename to Hum names the old data folder,
        // whose models the migration moved.
        if !exists(path), path.contains(oldDataFolder) {
            let moved = path.replacingOccurrences(of: oldDataFolder, with: "/.local/share/hum/")
            if exists(moved) { path = moved }
        }
        if model == defaultModel, !exists(path) {
            let previous = (previousDefaultModel as NSString).expandingTildeInPath
            if exists(previous) { return URL(fileURLWithPath: previous) }
        }
        return URL(fileURLWithPath: path)
    }
}

/// Any JSON, for rewriting one key of the config file without dropping keys
/// this version does not know. Unlike JSONSerialization, numbers come back
/// as written (0.8, not 0.80000000000000004).
enum JSONValue: Codable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
}

/// Off for `hum listen`, whose stderr carries only `ready` and one error line.
var logEnabled = true

/// Runs `body` with this thread's log lines dropped (other threads still
/// log): for running the rules over old transcripts, whose words must not
/// reach the log.
func withoutLog<T>(_ body: () throws -> T) rethrows -> T {
    let key = "hum.quiet"
    let was = Thread.current.threadDictionary[key]
    Thread.current.threadDictionary[key] = true
    defer { Thread.current.threadDictionary[key] = was }
    return try body()
}

func log(_ message: String) {
    guard logEnabled, Thread.current.threadDictionary["hum.quiet"] == nil else { return }
    let ts = ISO8601DateFormatter().string(from: Date())
    FileHandle.standardError.write("\(ts) \(message)\n".data(using: .utf8)!)
}
