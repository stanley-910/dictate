import AppKit

/// Teach Dictate: a word or phrase that came out wrong and how it should be
/// spelled become a `dictionary` term or a `replacements` entry. Nothing is
/// learned on its own; the user picks the words and saves the edit.
enum Teach {
    enum Edit: Equatable {
        /// A term the fuzzy match will find.
        case dictionary(String)
        /// For what the fuzzy match would not catch.
        case replacement(from: String, to: String)

        /// What is added, as the sheet shows it.
        var summary: String {
            switch self {
            case .dictionary(let term): "dictionary += \"\(term)\""
            case .replacement(let from, let to): "replacements += \"\(from)\" -> \"\(to)\""
            }
        }

        /// `config` with this edit.
        func applied(to config: Config) -> Config {
            var c = config
            switch self {
            case .dictionary(let term): c.dictionary.append(term)
            case .replacement(let from, let to): c.replacements.append(Config.Replacement(from: from, to: to))
            }
            return c
        }

        /// Adds it to the config file, changing only that key.
        func save(to file: URL = Config.path) throws {
            switch self {
            case .dictionary(let term):
                try Config.update("dictionary", in: file) { current in
                    let list = try Teach.array(current, "dictionary")
                    let known = list.contains { if case .string(let s) = $0 { s.lowercased() == term.lowercased() } else { false } }
                    return .array(known ? list : list + [.string(term)])
                }
            case .replacement(let from, let to):
                try Config.update("replacements", in: file) { current in
                    .array(try Teach.array(current, "replacements") + [.object(["from": .string(from), "to": .string(to)])])
                }
            }
        }
    }

    enum Refusal: Error, Equatable {
        case empty, identical, alreadyPresent
        /// A replacement for the same words already writes this.
        case conflicts(String)
        /// A replacement could not match the selection as a whole word.
        case unmatchable

        var message: String {
            switch self {
            case .empty: "Nothing to teach"
            case .identical: "Same as the selection"
            case .alreadyPresent: "Already taught"
            case .conflicts(let to): "A replacement already writes \"\(to)\""
            case .unmatchable: "Select whole words"
            }
        }
    }

    /// A dictionary term when the fuzzy match would turn `selection` into
    /// `correct`, else a replacement.
    static func plan(selection: String, correct: String, config: Config) -> Result<Edit, Refusal> {
        let from = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        let to = correct.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !from.isEmpty, !to.isEmpty else { return .failure(.empty) }
        guard from != to else { return .failure(.identical) }
        return quietly {
            let threshold = config.dictionaryThreshold
            if Dictionary.apply(from, terms: Dictionary.terms(config.dictionary), threshold: threshold) == to
                || Replacements.apply(from, rules: config.replacements) == to {
                return .failure(.alreadyPresent)
            }
            if let same = config.replacements.first(where: { $0.regex != true && $0.from.lowercased() == from.lowercased() }) {
                return .failure(same.to == to ? .alreadyPresent : .conflicts(same.to))
            }
            if Dictionary.apply(from, terms: Dictionary.terms(config.dictionary + [to]), threshold: threshold) == to {
                return .success(.dictionary(to))
            }
            let edit = Edit.replacement(from: from, to: to)
            guard Replacements.apply(from, rules: edit.applied(to: Config()).replacements) == to else {
                return .failure(.unmatchable)
            }
            return .success(edit)
        }
    }

    struct Change: Equatable {
        var before: String
        var after: String
    }

    struct Preview {
        /// Dictations looked at, newest first.
        var scanned: Int
        /// Those whose text the edit changes, newest first.
        var changes: [Change]
        /// False when there was no history to look at.
        var fromHistory: Bool
        /// The selected recording's own text, when given and changed.
        var own: Change?

        var summary: String {
            if !fromHistory { return own == nil ? "History off: no change to this recording" : "History off: this recording only" }
            return "Changes \(changes.count) of the last \(scanned) dictations"
        }
    }

    /// The edit's effect on the model text of the newest `limit` history
    /// entries, and on `own` (the selected recording's text).
    static func preview(edit: Edit, config: Config, entries: [History.Entry], own: String? = nil, limit: Int = 200) -> Preview {
        let after = edit.applied(to: config)
        func change(_ raw: String) -> Change? {
            let c = Change(before: config.transcript(raw).text, after: after.transcript(raw).text)
            return c.before == c.after ? nil : c
        }
        return quietly {
            let raws = entries.suffix(limit).reversed().map(\.raw)
            return Preview(scanned: raws.count, changes: raws.compactMap(change), fromHistory: !raws.isEmpty,
                           own: own.flatMap(change))
        }
    }

    /// The dictionary logs each near miss with its words; the preview runs
    /// the rules over old dictations, which must not go to the log.
    private static func quietly<T>(_ body: () -> T) -> T {
        withoutLog(body)
    }

    fileprivate static func array(_ value: JSONValue?, _ key: String) throws -> [JSONValue] {
        switch value {
        case nil, .null?: return []
        case .array(let list)?: return list
        default: throw CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: "\(key) in the config is not a list"])
        }
    }
}

/// The sheet over Recent Recordings: the correct spelling for the selected
/// words, the planned edit, and what it would change in recent dictations.
final class TeachSheet: NSObject, NSTextFieldDelegate {
    private let selection: String
    private let own: String?
    private let config: Config
    private let entries: [History.Entry]
    private let saved: (Teach.Edit, String) -> Void
    private var sheet: NSWindow?
    private let field = NSTextField()
    private let planLabel = NSTextField(labelWithString: "")
    private let impactLabel = NSTextField(labelWithString: "")
    private let examples = NSTextView()
    private let saveButton = NSButton()
    private var edit: Teach.Edit?
    private var pending: DispatchWorkItem?

    /// `own`: the recording's model text, or its text when that is not known.
    /// `saved` gets the edit and the correct spelling once it is written.
    init(selection: String, own: String?, config: Config, entries: [History.Entry],
         saved: @escaping (Teach.Edit, String) -> Void) {
        self.selection = selection
        self.own = own
        self.config = config
        self.entries = entries
        self.saved = saved
    }

    func begin(over parent: NSWindow) {
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 340),
                             styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        sheet.minSize = NSSize(width: 360, height: 260)
        let shown = selection.count > 60 ? selection.prefix(60) + "…" : selection
        let prompt = NSTextField(wrappingLabelWithString: "“\(shown)” should be:")
        field.stringValue = selection
        field.delegate = self
        planLabel.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        planLabel.lineBreakMode = .byTruncatingMiddle
        impactLabel.textColor = .secondaryLabelColor
        impactLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        examples.isEditable = false
        examples.isRichText = false
        examples.font = .systemFont(ofSize: 12)
        examples.textContainerInset = NSSize(width: 4, height: 6)
        examples.autoresizingMask = [.width]
        examples.isVerticallyResizable = true
        examples.textContainer?.widthTracksTextView = true
        scroll.documentView = examples

        saveButton.title = "Save"
        saveButton.bezelStyle = .rounded
        saveButton.target = self
        saveButton.action = #selector(save)
        saveButton.keyEquivalent = "\r"
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"

        let content = NSView()
        for v in [prompt, field, planLabel, impactLabel, scroll, saveButton, cancel] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            prompt.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            prompt.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            prompt.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            field.topAnchor.constraint(equalTo: prompt.bottomAnchor, constant: 6),
            field.leadingAnchor.constraint(equalTo: prompt.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: prompt.trailingAnchor),
            planLabel.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 10),
            planLabel.leadingAnchor.constraint(equalTo: prompt.leadingAnchor),
            planLabel.trailingAnchor.constraint(equalTo: prompt.trailingAnchor),
            impactLabel.topAnchor.constraint(equalTo: planLabel.bottomAnchor, constant: 4),
            impactLabel.leadingAnchor.constraint(equalTo: prompt.leadingAnchor),
            impactLabel.trailingAnchor.constraint(equalTo: prompt.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: impactLabel.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: prompt.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: prompt.trailingAnchor),
            saveButton.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 12),
            saveButton.trailingAnchor.constraint(equalTo: prompt.trailingAnchor),
            saveButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            cancel.centerYAnchor.constraint(equalTo: saveButton.centerYAnchor),
            cancel.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -8),
        ])
        sheet.contentView = content
        self.sheet = sheet
        update()
        parent.beginSheet(sheet)
        sheet.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    func controlTextDidChange(_ obj: Notification) {
        pending?.cancel()
        saveButton.isEnabled = false
        let work = DispatchWorkItem { [weak self] in self?.update() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func update() {
        switch Teach.plan(selection: selection, correct: field.stringValue, config: config) {
        case .failure(let refusal):
            edit = nil
            planLabel.stringValue = refusal.message
            impactLabel.stringValue = ""
            examples.string = ""
        case .success(let edit):
            self.edit = edit
            planLabel.stringValue = edit.summary
            let preview = Teach.preview(edit: edit, config: config, entries: entries, own: own)
            impactLabel.stringValue = preview.summary
            var shown = preview.own.map { [$0] } ?? []
            for c in preview.changes where shown.count < 5 && !shown.contains(c) { shown.append(c) }
            examples.string = shown.map { "\($0.before)\n→ \($0.after)" }.joined(separator: "\n\n")
        }
        saveButton.isEnabled = edit != nil
    }

    @objc private func save() {
        pending?.cancel()
        update()
        guard let edit, let sheet else { return NSSound.beep() }
        do {
            try edit.save()
        } catch {
            NSAlert(error: error).beginSheetModal(for: sheet)
            return
        }
        log("taught: \(edit.isDictionary ? "a dictionary term" : "a replacement")")
        close()
        saved(edit, field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @objc private func cancel() { close() }

    private func close() {
        guard let sheet else { return }
        sheet.sheetParent?.endSheet(sheet)
        self.sheet = nil
    }
}

private extension Teach.Edit {
    var isDictionary: Bool { if case .dictionary = self { true } else { false } }
}
