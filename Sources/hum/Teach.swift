import AppKit

/// Teach Hum: a word or phrase that came out wrong and how it should be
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
            case .dictionary(let term): "Adds “\(term)” to Dictionary"
            case .replacement(let from, let to): "Replaces “\(from)” with “\(to)”"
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
            case .empty: ""
            case .identical: "Same as heard"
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

        /// The words that differ, with up to `context` words around them.
        var excerpt: Excerpt { excerpt() }

        func excerpt(context: Int = 4) -> Excerpt {
            let a = before.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            let b = after.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            var head = 0
            while head < min(a.count, b.count), a[head] == b[head] { head += 1 }
            var tail = 0
            while tail < min(a.count, b.count) - head, a[a.count - 1 - tail] == b[b.count - 1 - tail] { tail += 1 }
            let lead = a[max(0, head - context)..<head]
            let rest = a[(a.count - tail)..<min(a.count, a.count - tail + context)]
            return Excerpt(lead: lead.joined(separator: " "), removed: a[head..<(a.count - tail)].joined(separator: " "),
                           added: b[head..<(b.count - tail)].joined(separator: " "), trail: rest.joined(separator: " "),
                           clippedStart: head > context, clippedEnd: tail > context)
        }
    }

    /// One change, cut down to the words it touches.
    struct Excerpt: Equatable {
        var lead: String
        var removed: String
        var added: String
        var trail: String
        var clippedStart = false
        var clippedEnd = false
    }

    /// Where `ranges` (in order, not overlapping) sit once each is replaced
    /// by text `length` long.
    static func replaced(_ ranges: [NSRange], with length: Int) -> [NSRange] {
        var shift = 0
        return ranges.sorted { $0.location < $1.location }.map { r in
            defer { shift += length - r.length }
            return NSRange(location: r.location + shift, length: length)
        }
    }

    /// `range` of `text` grown to whole words and trimmed of the spaces and
    /// punctuation at its ends; a caret becomes the word it is in or
    /// touches. Empty when there is no word there.
    static func wordRange(in text: String, around range: NSRange) -> NSRange {
        let s = text as NSString
        guard range.location != NSNotFound, NSMaxRange(range) <= s.length else { return NSRange(location: 0, length: 0) }
        func isWord(_ i: Int) -> Bool {
            guard i >= 0, i < s.length, let u = Unicode.Scalar(s.character(at: i)) else { return false }
            return CharacterSet.alphanumerics.contains(u) || "'’-_+.#".unicodeScalars.contains(u) && i > 0 && i + 1 < s.length
                && (Unicode.Scalar(s.character(at: i - 1)).map(CharacterSet.alphanumerics.contains) ?? false)
                && (Unicode.Scalar(s.character(at: i + 1)).map(CharacterSet.alphanumerics.contains) ?? false)
        }
        var start = range.location, end = NSMaxRange(range)
        if range.length > 0 {
            while start < end, !isWord(start) { start += 1 }
            while end > start, !isWord(end - 1) { end -= 1 }
            guard start < end else { return NSRange(location: range.location, length: 0) }
        } else if !isWord(start) {
            guard isWord(start - 1) else { return NSRange(location: range.location, length: 0) }
        }
        while isWord(start - 1) { start -= 1 }
        while isWord(end) { end += 1 }
        return NSRange(location: start, length: end - start)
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
        Scan(config: config, entries: entries, own: own, limit: limit).preview(edit)
    }

    /// Old dictations as the current rules leave them, worked out once per
    /// sheet so each spelling typed only reruns what the edit can change.
    final class Scan {
        struct Item {
            var raw: String
            /// What the dictionary step gets; the edit does not change it.
            var input: String
            /// After the dictionary and replacements, with the current rules.
            var words: String
            /// The finished text with the current rules, once asked for.
            var text: String?
        }

        let config: Config
        private var items: [Item]
        private var own: Item?
        private let fromHistory: Bool

        init(config: Config, entries: [History.Entry], own: String?, limit: Int = 200) {
            self.config = config
            let terms = Dictionary.terms(config.dictionary)
            func item(_ raw: String) -> Item {
                let input = config.wordRuleInput(raw)
                return Item(raw: raw, input: input, words: config.wordRules(input, terms: terms))
            }
            (items, self.own, fromHistory) = quietly {
                let raws = entries.suffix(limit).reversed().map(\.raw)
                return (raws.map(item), own.map(item), !raws.isEmpty)
            }
        }

        /// Only a dictation whose words the edit changes is run through the
        /// rest of the rules: the steps after them do not see the edit.
        func preview(_ edit: Edit) -> Preview {
            let after = edit.applied(to: config)
            let terms = Dictionary.terms(after.dictionary)
            func change(_ item: inout Item) -> Change? {
                guard after.wordRules(item.input, terms: terms) != item.words else { return nil }
                let before = item.text ?? config.transcript(item.raw).text
                item.text = before
                let c = Change(before: before, after: after.transcript(item.raw).text)
                return c.before == c.after ? nil : c
            }
            return quietly {
                var changes: [Change] = []
                for i in items.indices { if let c = change(&items[i]) { changes.append(c) } }
                var ownChange: Change?
                if var o = own { ownChange = change(&o); own = o }
                return Preview(scanned: items.count, changes: changes, fromHistory: fromHistory, own: ownChange)
            }
        }
    }

    /// The dictionary logs each near miss with its words; the preview runs
    /// the rules over old dictations, which must not go to the log.
    fileprivate static func quietly<T>(_ body: () -> T) -> T {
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

/// The sheet over Recordings: what was heard (the picked words), how it
/// should be spelled, the edit that makes it, and what it would change in
/// recent dictations.
final class TeachSheet: NSObject, NSTextFieldDelegate {
    private let selection: String
    private let own: String?
    private let config: Config
    private let entries: [History.Entry]
    /// Built on `work` when the sheet opens, before any preview there;
    /// touched only on `work`.
    private final class Box { var scan: Teach.Scan? }
    private let box = Box()
    private let work = DispatchQueue(label: "hum.teach.preview", qos: .userInitiated)
    /// Bumped per preview asked for, so a stale one is dropped.
    private var generation = 0
    private let saved: (Teach.Edit, String, String) -> Void
    private(set) var sheet: NSWindow?
    let heard = NSTextField()
    let field = NSTextField()
    private let planLabel = NSTextField(labelWithString: "")
    private let impactLabel = NSTextField(labelWithString: "")
    private let examples = NSTextView()
    private let examplesScroll = NSScrollView()
    private let saveButton = NSButton()
    private var edit: Teach.Edit?
    private var pending: DispatchWorkItem?

    /// `own`: the recording's model text, or its text when that is not known.
    /// `saved` gets the edit, the words heard and the correct spelling once
    /// it is written.
    init(selection: String, own: String?, config: Config, entries: [History.Entry],
         saved: @escaping (Teach.Edit, String, String) -> Void) {
        self.selection = selection
        self.own = own
        self.config = config
        self.entries = entries
        self.saved = saved
    }

    func begin(over parent: NSWindow) {
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 330),
                             styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        sheet.minSize = NSSize(width: 380, height: 270)
        let title = NSTextField(labelWithString: "Teach Hum")
        title.font = .boldSystemFont(ofSize: 13)

        heard.stringValue = selection
        heard.placeholderString = "Words that came out wrong"
        field.placeholderString = "Right spelling"
        for f in [heard, field] {
            f.delegate = self
            f.font = .systemFont(ofSize: 13)
            f.lineBreakMode = .byTruncatingTail
            f.cell?.usesSingleLineMode = true
        }
        let form = NSGridView(views: [[label("Heard"), heard], [label("Should be"), field]])
        form.rowSpacing = 8
        form.columnSpacing = 10
        form.column(at: 0).xPlacement = .trailing
        form.rowAlignment = .firstBaseline

        planLabel.font = .systemFont(ofSize: 12, weight: .medium)
        planLabel.lineBreakMode = .byTruncatingMiddle
        impactLabel.textColor = .secondaryLabelColor
        impactLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)

        examplesScroll.hasVerticalScroller = true
        examplesScroll.borderType = .noBorder
        examplesScroll.drawsBackground = false
        examples.isEditable = false
        examples.isRichText = true
        examples.drawsBackground = false
        examples.textContainerInset = NSSize(width: 0, height: 2)
        examples.textContainer?.lineFragmentPadding = 0
        examples.autoresizingMask = [.width]
        examples.isVerticallyResizable = true
        examples.textContainer?.widthTracksTextView = true
        examplesScroll.documentView = examples

        saveButton.title = "Teach"
        saveButton.bezelStyle = .rounded
        saveButton.target = self
        saveButton.action = #selector(save)
        saveButton.keyEquivalent = "\r"
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel))
        cancel.keyEquivalent = "\u{1b}"

        let content = NSView()
        for v in [title, form, planLabel, impactLabel, examplesScroll, saveButton, cancel] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            title.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            form.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 14),
            form.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            form.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            planLabel.topAnchor.constraint(equalTo: form.bottomAnchor, constant: 16),
            planLabel.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            planLabel.trailingAnchor.constraint(equalTo: form.trailingAnchor),
            impactLabel.topAnchor.constraint(equalTo: planLabel.bottomAnchor, constant: 3),
            impactLabel.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            impactLabel.trailingAnchor.constraint(equalTo: form.trailingAnchor),
            examplesScroll.topAnchor.constraint(equalTo: impactLabel.bottomAnchor, constant: 8),
            examplesScroll.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            examplesScroll.trailingAnchor.constraint(equalTo: form.trailingAnchor),
            saveButton.topAnchor.constraint(equalTo: examplesScroll.bottomAnchor, constant: 14),
            saveButton.trailingAnchor.constraint(equalTo: form.trailingAnchor),
            saveButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18),
            saveButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 76),
            cancel.centerYAnchor.constraint(equalTo: saveButton.centerYAnchor),
            cancel.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -8),
            cancel.widthAnchor.constraint(equalTo: saveButton.widthAnchor),
        ])
        sheet.contentView = content
        self.sheet = sheet
        let (config, entries, own) = (config, entries, own)
        work.async { [box] in box.scan = Teach.Scan(config: config, entries: entries, own: own) }
        update()
        parent.beginSheet(sheet)
        sheet.makeFirstResponder(selection.isEmpty ? heard : field)
    }

    private func label(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.textColor = .secondaryLabelColor
        return l
    }

    func controlTextDidChange(_ obj: Notification) {
        pending?.cancel()
        saveButton.isEnabled = false
        let work = DispatchWorkItem { [weak self] in self?.update() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    func update() {
        switch Teach.plan(selection: heard.stringValue, correct: field.stringValue, config: config) {
        case .failure(let refusal):
            generation += 1
            edit = nil
            planLabel.stringValue = refusal.message
            planLabel.textColor = .secondaryLabelColor
            impactLabel.stringValue = ""
            examples.textStorage?.setAttributedString(NSAttributedString())
        case .success(let edit):
            self.edit = edit
            planLabel.stringValue = edit.summary
            planLabel.textColor = .labelColor
            generation += 1
            let asked = generation
            work.async { [weak self, box] in
                guard let preview = box.scan?.preview(edit) else { return }
                DispatchQueue.main.async { self?.show(preview, for: asked) }
            }
        }
        saveButton.isEnabled = edit != nil
    }

    private func show(_ preview: Teach.Preview, for asked: Int) {
        guard asked == generation, sheet != nil else { return }
        impactLabel.stringValue = preview.summary
        var shown = preview.own.map { [$0] } ?? []
        for c in preview.changes where shown.count < 6 && !shown.contains(c) { shown.append(c) }
        examples.textStorage?.setAttributedString(Self.render(shown.map(\.excerpt)))
    }

    /// One line per change: the words around it, what goes struck through,
    /// what comes in green.
    static func render(_ excerpts: [Teach.Excerpt]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let font = NSFont.systemFont(ofSize: 12)
        let plain: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.secondaryLabelColor]
        let paragraph = NSMutableParagraphStyle()
        paragraph.paragraphSpacing = 6
        paragraph.lineBreakMode = .byWordWrapping
        for (i, e) in excerpts.enumerated() {
            if i > 0 { out.append(NSAttributedString(string: "\n", attributes: plain)) }
            let line = NSMutableAttributedString()
            line.append(NSAttributedString(string: (e.clippedStart ? "… " : "") + (e.lead.isEmpty ? "" : e.lead + " "), attributes: plain))
            if !e.removed.isEmpty {
                line.append(NSAttributedString(string: e.removed, attributes: [
                    .font: font, .foregroundColor: NSColor.tertiaryLabelColor,
                    .strikethroughStyle: NSUnderlineStyle.single.rawValue]))
                line.append(NSAttributedString(string: " ", attributes: plain))
            }
            line.append(NSAttributedString(string: e.added, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: PillStyle.mintText]))
            line.append(NSAttributedString(string: (e.trail.isEmpty ? "" : " " + e.trail) + (e.clippedEnd ? " …" : ""), attributes: plain))
            line.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: line.length))
            out.append(line)
        }
        return out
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
        saved(edit, heard.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
              field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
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
