import AppKit
import SwiftUI

/// What the Settings window reads and writes. Every control maps to one key
/// of the config file and writes only that key (`Setup.set`, which refuses a
/// value Config would not read), so the daemon's file watcher applies it like
/// any hand edit, and keys the window does not show are never touched.
final class SettingsModel: ObservableObject {
    enum Page: String, CaseIterable, Identifiable {
        case general, appearance, shortcuts, transcription, dictionary, recordings, updates
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    /// What the window needs from the running app.
    struct Actions {
        var selectedMicrophone: () -> String? = { AudioDevices.selectedUID }
        var pickMicrophone: (String?) -> Void = { AudioDevices.selectedUID = $0 }
        /// While a shortcut is being recorded the global hotkeys stand down, so pressing one records it.
        var suspendHotkeys: (Bool) -> Void = { _ in }
        var retranscribe: (Recovery.Take) -> Void = { _ in }
        var openRecordings: () -> Void = {}
        var updateAvailable: () -> Update.Release? = { nil }
        var checkForUpdates: (@escaping (Update.Release?) -> Void) -> Void = { $0(nil) }
    }

    @Published var page: Page
    /// A section of the page to bring into view once it shows ("cheat").
    @Published var scrollTarget: String?

    // What the pages hold while open. Kept here, not in SwiftUI's @State:
    // that is a macro the Command Line Tools cannot expand, and Hum builds with them.
    @Published var devices: [AudioInputDevice] = []
    @Published var previewState: PillPreview.State = .recording
    @Published var confirmRemove: Model?
    /// What is being typed into the Dictionary page's fields: its own object,
    /// so a keystroke redraws the row it is typed in, not the whole page.
    let drafts = Drafts()
    @Published var thresholdDraft: Double?
    @Published var takes: [Recovery.Take] = []
    @Published var updateStatus = ""
    @Published var checking = false
    /// The catalog list under the models, open or not.
    @Published var showDownloads = false
    /// Downloads under way: catalog id → share done.
    @Published var downloading: [String: Double] = [:]
    @Published var downloadError: String?
    /// Push to talk given its own key, before one is typed.
    @Published private(set) var config: Config {
        didSet { results = nil; shorthandCache = nil }
    }
    /// The last write that was refused, shown under the page title.
    @Published var problem: String?
    let actions: Actions
    let file: URL

    init(page: Page = .general, actions: Actions = Actions(), file: URL = Config.path) {
        self.page = page
        self.actions = actions
        self.file = file
        config = SettingsModel.read(file)
    }

    private static func read(_ file: URL) -> Config {
        guard let data = try? Data(contentsOf: file) else { return Config() }
        return (try? JSONDecoder().decode(Config.self, from: data)) ?? Config()
    }

    /// The file changed (from here, an editor or `hum config set`).
    func reload() { config = SettingsModel.read(file) }

    /// Writes one key, then reads the file back so the window shows what took.
    /// Every font family installed, Font Book's own included, by name;
    /// the system's hidden ones (named from a dot) left out.
    static let fontFamilies: [String] = NSFontManager.shared.availableFontFamilies
        .filter { !$0.hasPrefix(".") }
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }

    func set(_ key: String, _ value: JSONValue) {
        do {
            try Setup.set(key, to: value, in: file)
            problem = nil
        } catch {
            problem = "\(error)"
            log("settings: \(key): \(error)")
        }
        reload()
    }

    func set(_ key: String, _ value: Bool) { set(key, .bool(value)) }
    func set(_ key: String, _ value: Double) { set(key, .number(value)) }
    func set(_ key: String, _ value: String?) { set(key, value.map(JSONValue.string) ?? .null) }
    func set(_ key: String, strings: [String]) { set(key, .array(strings.map(JSONValue.string))) }

    /// A binding that reads the config and writes `key` when changed.
    func binding<T: Equatable>(_ path: KeyPath<Config, T>, _ write: @escaping (T) -> Void) -> Binding<T> {
        Binding(get: { self.config[keyPath: path] }, set: { new in
            if new != self.config[keyPath: path] { write(new) }
        })
    }

    func toggle(_ path: KeyPath<Config, Bool>, _ key: String) -> Binding<Bool> {
        binding(path) { self.set(key, $0) }
    }

    // MARK: Pill look

    /// What a colour well or slider shows while it moves; written once it settles.
    @Published private(set) var draftLook: PillLook?
    private var pending: [String: DispatchWorkItem] = [:]

    var look: PillLook { draftLook ?? PillLook(config) }

    /// Writes `key` once nothing has changed it for a moment, so dragging a
    /// slider or a colour does not rewrite the file dozens of times a second.
    private func later(_ key: String, _ value: JSONValue) {
        pending[key]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pending[key] = nil
            self.set(key, value)
            if self.pending.isEmpty { self.draftLook = nil }
        }
        pending[key] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    /// Writes anything still waiting, now.
    func flush() {
        let work = pending.values
        work.forEach { $0.perform(); $0.cancel() }
    }

    func setColor(_ key: WritableKeyPath<PillLook.Colors, String?>, _ color: NSColor?) {
        var draft = look
        draft.colors[keyPath: key] = color.map(PillLook.hex)
        // The stock colour picked again is no change: leave the key unset.
        if let color, PillLook.hex(color) == PillLook.hex(PillLook.Colors.defaults[key]!) { draft.colors[keyPath: key] = nil }
        draftLook = draft
        later("pillColors", SettingsModel.json(draft.colors))
    }

    /// The slider moving: the preview follows, the file does not.
    func dragTransparency(_ percent: Double) {
        var draft = look
        draft.transparency = percent.rounded()
        draftLook = draft
    }

    /// The pill's text size as a drag moves it, before it is written.
    @Published var draftFontSize: Double?

    /// The config with the size being dragged in, for the preview.
    var previewConfig: Config {
        var c = config
        if let d = draftFontSize { c.pillFontSize = d }
        return c
    }

    /// The size let go of: written once, and only if it moved.
    func commitFontSize() {
        guard let d = draftFontSize else { return }
        draftFontSize = nil
        if d != config.pillFontSize { set("pillFontSize", d) }
    }

    /// The slider let go: written once, and only if it moved.
    func commitTransparency() {
        guard let draft = draftLook else { return }
        if pending.isEmpty { draftLook = nil }
        if draft.transparency != PillLook(config).transparency {
            set("pillTransparency", .number(draft.transparency))
        }
    }

    func resetColors() {
        pending["pillColors"]?.cancel()
        pending["pillColors"] = nil
        draftLook = nil
        set("pillColors", .null)
    }

    /// The colours as the file holds them; none set is null, so the key goes quiet.
    static func json(_ colors: PillLook.Colors) -> JSONValue {
        guard colors != PillLook.Colors(), let data = try? JSONEncoder().encode(colors),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data) else { return .null }
        return value
    }

    // MARK: Delivery modifiers

    static let modifierNames = ["control", "option", "command", "shift"]

    /// The modifier that gives `delivery`, if one does.
    func modifier(for delivery: Config.Delivery) -> String? {
        SettingsModel.modifierNames.first { config.modifiers[$0] == delivery }
    }

    /// The row that already uses `spec`, if any, leaving out `own`: the row
    /// asking, with the key it has now. Such a key is refused.
    func owner(of spec: String, own: (row: String, spec: String?)) -> String? {
        guard let key = Hotkey.parse(spec) else { return nil }
        var used: [(row: String, spec: String)] = [("Record", config.hotkey)]
        if let h = config.holdHotkey { used.append(("Push to talk", h)) }
        used += config.cancelKeys.map { ("Cancel", $0) }
        if let p = config.pasteLastHotkey { used.append(("Paste last transcript", p)) }
        if let m = config.muteHotkey { used.append(("Mute", m)) }
        if let i = used.firstIndex(where: { $0.row == own.row && $0.spec == own.spec }) { used.remove(at: i) }
        return used.first { entry in
            guard let other = Hotkey.parse(entry.spec) else { return false }
            return other.keyCode == key.keyCode && other.modifiers == key.modifiers && other.loneModifierKeyCode == key.loneModifierKeyCode
        }?.row
    }

    /// A cancel key being added: its empty field shows, waiting for keys.
    @Published var addingCancelKey = false

    /// Replaces the cancel key at `index` (nil: adds one); a nil spec removes it.
    func setCancelKey(_ spec: String?, at index: Int?) {
        var keys = config.cancelKeys
        if let index, keys.indices.contains(index) {
            if let spec { keys[index] = spec } else { keys.remove(at: index) }
        } else if let spec, !keys.contains(spec) {
            keys.append(spec)
        }
        set("cancelKeys", strings: keys)
    }

    /// Whether the modifier that gives `delivery` is also part of Record's
    /// or Push to talk's key, so its hold only counts once the stop is past
    /// (`ownModifierGraceSeconds`). Nil when it isn't, or there is none.
    func overlapping(_ delivery: Config.Delivery) -> String? {
        guard let name = modifier(for: delivery) else { return nil }
        let flag: CGEventFlags = switch name {
        case "control": .maskControl
        case "option": .maskAlternate
        case "command": .maskCommand
        default: .maskShift
        }
        let keys = [config.hotkey, config.holdHotkey].compactMap { $0.flatMap(Hotkey.parse) }
        return keys.contains { $0.ownFlags(tapped: true).contains(flag) } ? name : nil
    }

    /// Makes `modifier` (nil: none) the one for `delivery`; a modifier can do only one thing.
    func setModifier(_ modifier: String?, for delivery: Config.Delivery) {
        var map = config.modifiers.filter { $0.value != delivery }
        if let modifier { map[modifier] = delivery }
        set("modifiers", .object(map.mapValues { .string($0.rawValue) }))
    }

    // MARK: Text formatting

    /// Casing and end period as dictation applies them: a pick from the menu's Style wins over the file.
    var casing: Config.Casing { config.withMenuPicks.casing }
    var endPeriod: Bool { config.withMenuPicks.endPeriod }

    /// Setting either here supersedes the menu's Style pick, which would otherwise hide it.
    func setCasing(_ casing: Config.Casing) {
        let period = endPeriod
        Config.pickedStyle = nil
        if period != config.endPeriod { set("endPeriod", period) }
        set("casing", casing.rawValue)
    }

    func setEndPeriod(_ on: Bool) {
        let casing = self.casing
        Config.pickedStyle = nil
        if casing != config.casing { set("casing", casing.rawValue) }
        set("endPeriod", on)
    }

    // MARK: Models

    struct Model: Identifiable, Equatable {
        let url: URL
        var id: String { url.path }
        var name: String { SettingsModel.modelName(url.lastPathComponent) }
        /// Cohere Transcribe 2 reads `transcriptStyle`.
        var takesStyle: Bool { url.lastPathComponent.contains("transcribe-2") }
    }

    /// The GGUF files in the models folder, with the one in use first if it lives elsewhere.
    var models: [Model] {
        let dir = Config.resolveModel(Config.defaultModel).deletingLastPathComponent()
        var urls = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "gguf" }
            .sorted { SettingsModel.modelName($0.lastPathComponent) < SettingsModel.modelName($1.lastPathComponent) }
        let current = config.modelURL.standardizedFileURL
        if !urls.contains(where: { $0.standardizedFileURL == current }), FileManager.default.fileExists(atPath: current.path) {
            urls.insert(current, at: 0)
        }
        return urls.map(Model.init)
    }

    var currentModel: URL { config.modelURL.standardizedFileURL }

    /// Catalog models not yet in the models folder.
    var downloadable: [ModelCatalog.Entry] {
        let have = Set(models.map { $0.url.lastPathComponent })
        return ModelCatalog.load().filter { !have.contains($0.file) }
    }

    func download(_ entry: ModelCatalog.Entry) {
        guard downloading[entry.id] == nil else { return }
        downloadError = nil
        downloading[entry.id] = 0
        downloadTasks[entry.id] = ModelCatalog.download(entry, progress: { [weak self] in self?.downloading[entry.id] = $0 }) { [weak self] error in
            guard let self else { return }
            self.downloading[entry.id] = nil
            self.downloadTasks[entry.id] = nil
            // A cancel stops curl first; the script's error after it is not news.
            let cancelled = self.cancelled.remove(entry.id) != nil
            self.downloadError = cancelled ? nil : error.map { "\(entry.name): \($0)" }
            // The models folder changed: the list reads it again.
            self.objectWillChange.send()
        }
    }

    private var downloadTasks: [String: Process] = [:]
    private var cancelled: Set<String> = []

    /// Stops a download; what came so far is kept for the next try.
    func cancelDownload(_ entry: ModelCatalog.Entry) {
        guard let task = downloadTasks[entry.id] else { return }
        cancelled.insert(entry.id)
        ModelCatalog.cancel(task)
    }

    func pickModel(_ model: Model) {
        let path = (model.url.path as NSString).abbreviatingWithTildeInPath
        set("model", path)
    }

    /// A readable name for a catalog file; anything else keeps its file name.
    static func modelName(_ file: String) -> String {
        let f = file.lowercased()
        let quant = f.contains("q4") ? " Q4" : ""
        if f.hasPrefix("cohere-transcribe-2") { return "Cohere Transcribe 2" + quant }
        if f.hasPrefix("cohere-transcribe-03-2026") { return "Cohere Transcribe 1" + quant }
        if f.hasPrefix("parakeet-tdt-0.6b-v3") { return "Parakeet TDT 0.6B v3" }
        if f.hasPrefix("whisper-large-v3-turbo") { return "Whisper large-v3-turbo" }
        return (file as NSString).deletingPathExtension
    }

    // MARK: Cheat sheet

    /// Shown until the cheat sheet is edited; after that it is the user's own list.
    static let starterPhrases = [
        "a, new line, b", "bullet milk bullet eggs", "she said, quote, I'm done, end quote",
        "open paren a plus b close paren times c", "snake case user id", "5 megabytes", "i is less than or equal to j",
    ]

    var cheatSheet: [String] { config.cheatSheet.isEmpty ? SettingsModel.starterPhrases : config.cheatSheet }

    func removePhrase(_ phrase: String) {
        set("cheatSheet", strings: cheatSheet.filter { $0 != phrase })
    }

    func addPhrase(_ phrase: String) {
        let p = phrase.trimmingCharacters(in: .whitespaces)
        guard !p.isEmpty, !cheatSheet.contains(p) else { return }
        set("cheatSheet", strings: cheatSheet + [p])
    }

    /// What dictation would make of `phrase` with the current settings. Each
    /// phrase is worked out once until the settings or the menu's style change:
    /// the page redraws on every keystroke, and the rules are slow to run.
    func result(_ phrase: String) -> String {
        let picked = config.withMenuPicks, style = SettingsModel.style(picked)
        if results?.style != style { results = (style, [:]) }
        if let known = results?.texts[phrase] { return known }
        let text = picked.postProcess(phrase)
        results?.texts[phrase] = text
        return text
    }
    private var results: (style: String, texts: [String: String])?

    /// What the menu bar's style changes of the settings.
    private static func style(_ c: Config) -> String { "\(c.casing)|\(c.endPeriod)" }

    /// The built-in shorthands, grouped, with what saying each gives now.
    /// Each example run through the rules, worked out again only when the
    /// config changes: the page redraws on every keystroke and slider step.
    var shorthands: [(String, [(String, String)])] {
        let picked = config.withMenuPicks, key = SettingsModel.style(picked)
        if let cached = shorthandCache, cached.key == key { return cached.rows }
        let rows = picked.shorthandRows()
        shorthandCache = (key, rows)
        return rows
    }
    private var shorthandCache: (key: String, rows: [(String, [(String, String)])])?

    // MARK: Dictionary

    func addWord(_ word: String) {
        let w = word.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty, !config.dictionary.contains(w) else { return }
        set("dictionary", strings: config.dictionary + [w])
    }

    func removeWord(_ word: String) { set("dictionary", strings: config.dictionary.filter { $0 != word }) }

    func addReplacement(from: String, to: String) {
        let f = from.trimmingCharacters(in: .whitespaces)
        guard !f.isEmpty else { return }
        writeReplacements(config.replacements + [Config.Replacement(from: f, to: to)])
    }

    func removeReplacement(at index: Int) {
        var r = config.replacements
        guard r.indices.contains(index) else { return }
        r.remove(at: index)
        writeReplacements(r)
    }

    private func writeReplacements(_ r: [Config.Replacement]) {
        guard let data = try? JSONEncoder().encode(r), let value = try? JSONDecoder().decode(JSONValue.self, from: data) else { return }
        set("replacements", value)
    }
}

/// What is being typed on the Dictionary page, before it is added.
final class Drafts: ObservableObject {
    @Published var word = ""
    @Published var replaceFrom = ""
    @Published var replaceTo = ""
    @Published var phrase = ""
}
