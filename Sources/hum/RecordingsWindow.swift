import AppKit
import AVFoundation

/// Menu bar > Recordings… window: each kept recording with the model's
/// text (from the history) and the text after the rules, which can be
/// edited, saved, copied, pasted back into the app that was in front,
/// played, decoded again, or used to teach a spelling.
final class RecordingsWindow: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextViewDelegate, AVAudioPlayerDelegate {
    private let config: () -> Config
    private let retry: (Recovery.Take) -> Void
    private let paste: (String) -> Void

    private(set) var window: NSWindow?
    private let table = NSTableView()
    let original = NSTextView()
    let formatted = NSTextView()
    private let playButton = NSButton()
    private let empty = NSTextField(labelWithString: "No recordings")
    private var buttons: [NSButton] = []
    private var takes: [Recovery.Take] = []
    /// The newest history line for each recording, read on reload.
    private var lines: [String: History.Entry] = [:]
    private var previews: [String: String] = [:]
    private var shownID: String?
    private var player: AVAudioPlayer?
    private(set) var sheet: TeachSheet?
    /// The app in front before the window opened; Paste goes back to it.
    private var previousApp: NSRunningApplication?

    /// `config`: the current config. `retry`: decode a recording again (call
    /// `reload` when done). `paste`: paste text into the frontmost app, never
    /// pressing Return.
    init(config: @escaping () -> Config, retry: @escaping (Recovery.Take) -> Void, paste: @escaping (String) -> Void) {
        self.config = config
        self.retry = retry
        self.paste = paste
    }

    func show() {
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = front }
        if window == nil { build() }
        guard let window else { return }
        reload()
        watch()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(table)
    }

    /// Lists the recordings again, keeping the selection, and refreshes the
    /// selected one unless its text has unsaved edits.
    func reload() {
        guard let window else { return }
        takes = Recovery.recent()
        seen = RecordingsWindow.signature(takes)
        lines = [:]
        if config().history {
            for e in History.read(History.url) { if let id = e.recording { lines[id] = e } }
        }
        previews = [:]
        for take in takes { previews[take.id] = formattedText(take) }
        table.reloadData()
        empty.isHidden = !takes.isEmpty
        let row = takes.firstIndex { $0.id == shownID } ?? (takes.isEmpty ? -1 : 0)
        if row >= 0 { table.selectRowIndexes([row], byExtendingSelection: false) }
        if !(window.isDocumentEdited && selected?.id == shownID) { showSelected() }
    }

    // MARK: Building

    private func build() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 520),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false)
        window.title = "Recordings"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 600, height: 360)
        window.delegate = self

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("take"))
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .sourceList
        table.rowHeight = 48
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.allowsEmptySelection = false
        let list = NSScrollView()
        list.documentView = table
        list.hasVerticalScroller = true
        list.drawsBackground = false
        list.borderType = .noBorder
        let sidebar = NSVisualEffectView()
        sidebar.material = .sidebar
        sidebar.blendingMode = .behindWindow
        let divider = NSBox()
        divider.boxType = .separator
        empty.textColor = .tertiaryLabelColor
        empty.isHidden = true

        let originalScroll = textScroll(original, editable: false)
        let formattedScroll = textScroll(formatted, editable: true)
        original.delegate = self
        formatted.delegate = self
        NotificationCenter.default.addObserver(
            forName: NSText.didChangeNotification, object: formatted, queue: .main
        ) { [weak window] _ in window?.isDocumentEdited = true }

        let originalLabel = heading("Original")
        let formattedLabel = heading("Formatted")

        playButton.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Play")
        playButton.imagePosition = .imageOnly
        playButton.bezelStyle = .rounded
        playButton.toolTip = "Play"
        playButton.target = self
        playButton.action = #selector(togglePlay)
        playButton.widthAnchor.constraint(equalToConstant: 44).isActive = true
        let copy = button("Copy", #selector(copyText))
        let pasteButton = button("Paste", #selector(pasteText))
        let retryButton = button("Retry", #selector(retryTake))
        let teach = button("Teach…", #selector(teach as () -> Void))
        teach.toolTip = "Teach the right spelling of the picked words"
        teach.keyEquivalent = "t"
        teach.keyEquivalentModifierMask = .command
        let save = button("Save", #selector(saveText))
        save.keyEquivalent = "s"
        save.keyEquivalentModifierMask = .command
        buttons = [playButton, copy, pasteButton, retryButton, teach, save]
        let row = NSStackView(views: [playButton, copy, pasteButton, retryButton, NSView(), teach, save])
        row.orientation = .horizontal
        row.spacing = 8
        row.setCustomSpacing(16, after: playButton)
        row.setCustomSpacing(16, after: teach)

        let content = NSView()
        for v in [sidebar, list, empty, divider, originalLabel, originalScroll, formattedLabel, formattedScroll, row] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            sidebar.topAnchor.constraint(equalTo: content.topAnchor),
            sidebar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            sidebar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            sidebar.widthAnchor.constraint(equalToConstant: 260),
            list.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 6),
            list.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),
            list.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            empty.centerXAnchor.constraint(equalTo: sidebar.centerXAnchor),
            empty.centerYAnchor.constraint(equalTo: sidebar.centerYAnchor),
            divider.topAnchor.constraint(equalTo: content.topAnchor),
            divider.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            originalLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            originalLabel.leadingAnchor.constraint(equalTo: divider.trailingAnchor, constant: 18),
            originalScroll.topAnchor.constraint(equalTo: originalLabel.bottomAnchor, constant: 6),
            originalScroll.leadingAnchor.constraint(equalTo: originalLabel.leadingAnchor),
            originalScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
            formattedLabel.topAnchor.constraint(equalTo: originalScroll.bottomAnchor, constant: 14),
            formattedLabel.leadingAnchor.constraint(equalTo: originalLabel.leadingAnchor),
            formattedScroll.topAnchor.constraint(equalTo: formattedLabel.bottomAnchor, constant: 6),
            formattedScroll.leadingAnchor.constraint(equalTo: originalLabel.leadingAnchor),
            formattedScroll.trailingAnchor.constraint(equalTo: originalScroll.trailingAnchor),
            formattedScroll.heightAnchor.constraint(equalTo: originalScroll.heightAnchor, multiplier: 2),
            row.topAnchor.constraint(equalTo: formattedScroll.bottomAnchor, constant: 12),
            row.leadingAnchor.constraint(equalTo: originalLabel.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: originalScroll.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])
        window.contentView = content
        window.center()
        self.window = window
    }

    /// Formatted is the page you edit; Original sits back, read-only.
    private func textScroll(_ text: NSTextView, editable: Bool) -> NSView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 8
        box.borderWidth = 1
        box.borderColor = .separatorColor
        box.fillColor = editable ? .textBackgroundColor : .clear
        box.contentViewMargins = NSSize(width: 1, height: 1)
        box.contentView = scroll
        text.isEditable = editable
        text.isRichText = false
        text.allowsUndo = editable
        text.drawsBackground = false
        text.font = .systemFont(ofSize: 13)
        text.textColor = editable ? .labelColor : .secondaryLabelColor
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.textContainerInset = NSSize(width: 8, height: 8)
        text.autoresizingMask = [.width]
        text.isVerticallyResizable = true
        text.textContainer?.widthTracksTextView = true
        scroll.documentView = text
        return box
    }

    private func heading(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        label.textColor = .secondaryLabelColor
        return label
    }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        return b
    }

    // MARK: List

    func numberOfRows(in tableView: NSTableView) -> Int { takes.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let take = takes[row]
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? TakeCell ?? TakeCell(identifier: id)
        cell.when.stringValue = take.date.map { RecordingsWindow.time.string(from: $0) } ?? take.id
        let length = Int(take.seconds.rounded())
        cell.length.stringValue = "\(length / 60):\(String(format: "%02d", length % 60))"
        let text = (previews[take.id] ?? "").replacingOccurrences(of: "\n", with: " ")
        cell.preview.stringValue = text.isEmpty ? "No text" : text
        return cell
    }

    /// "Today at 14:08", "Yesterday at 9:30", then the date.
    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    /// Asks before dropping unsaved edits to the shown text.
    func selectionShouldChange(in tableView: NSTableView) -> Bool { discardEditsIfAsked() }

    /// Also fires when a new recording shifts the rows; the same one stays as it is.
    func tableViewSelectionDidChange(_ notification: Notification) {
        if selected?.id != shownID { showSelected() }
    }

    private var selected: Recovery.Take? {
        let row = table.selectedRow
        return row >= 0 && row < takes.count ? takes[row] : nil
    }

    private func showSelected() {
        let take = selected
        let moved = take?.id != shownID
        if moved { stopPlaying() }
        shownID = take?.id
        buttons.forEach { $0.isEnabled = take != nil }
        guard let take else {
            setOriginal(nil, note: "")
            formatted.string = ""
            window?.isDocumentEdited = false
            return
        }
        if !config().history { setOriginal(nil, note: "History off") }
        else if let line = lines[take.id] { setOriginal(line.raw, note: "") }
        else { setOriginal(nil, note: "Not in history") }
        // The same text stays as it is: caret, scroll and a Teach flash too.
        let text = formattedText(take)
        if moved || formatted.string != text {
            formatted.string = text
            formatted.undoManager?.removeAllActions()
        }
        window?.isDocumentEdited = false
    }

    private func setOriginal(_ text: String?, note: String) {
        original.string = text ?? note
        original.textColor = text == nil ? .secondaryLabelColor : .labelColor
    }

    /// The saved text (edits land there), else the history's.
    private func formattedText(_ take: Recovery.Take) -> String {
        if let text = take.text, !text.isEmpty { return text }
        return lines[take.id]?.text ?? ""
    }

    // MARK: Actions

    @objc private func togglePlay() {
        if player != nil { return stopPlaying() }
        guard let take = selected else { return }
        do {
            let p = try AVAudioPlayer(contentsOf: take.audioURL)
            p.delegate = self
            p.play()
            player = p
            playButton.image = NSImage(systemSymbolName: "stop.fill", accessibilityDescription: "Stop")
            playButton.toolTip = "Stop"
        } catch {
            log("could not play recording \(take.id): \(error)")
            NSSound.beep()
        }
    }

    private func stopPlaying() {
        player?.stop()
        player = nil
        playButton.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Play")
        playButton.toolTip = "Play"
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            if self?.player === player { self?.stopPlaying() }
        }
    }

    @objc private func copyText() {
        guard !formatted.string.isEmpty else { return NSSound.beep() }
        Paster.copy(formatted.string)
    }

    /// Hides the window, brings back the app that was in front, and pastes
    /// once it is frontmost again.
    @objc private func pasteText() {
        let text = formatted.string
        guard !text.isEmpty, let window else { return NSSound.beep() }
        stopPlaying()
        window.orderOut(nil)
        let target = previousApp
        if let target, !target.isTerminated { target.activate() } else { NSApp.hide(nil) }
        let me = ProcessInfo.processInfo.processIdentifier
        func attempt(_ left: Int) {
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let ready = target.map { front == $0.processIdentifier } ?? (front != nil && front != me)
            if ready { return paste(text) }
            guard left > 0 else {
                log("paste from Recordings: the app did not come back to the front")
                return NSSound.beep()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt(left - 1) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt(20) }
    }

    @objc private func retryTake() {
        guard let take = selected else { return }
        retry(take)
    }

    @objc private func saveText() {
        guard let take = selected, let window else { return }
        take.saveText(formatted.string, newest: take.id == Recovery.recent().first?.id)
        previews[take.id] = formatted.string
        if let row = takes.firstIndex(where: { $0.id == take.id }) {
            table.reloadData(forRowIndexes: [row], columnIndexes: [0])
        }
        window.isDocumentEdited = false
    }

    /// The words picked in Formatted (or Original), grown to whole words,
    /// or the word at the caret, and their right spelling become a
    /// dictionary term or a replacement. With no word there the sheet asks
    /// for it.
    @objc func teach() { teach(from: window?.firstResponder === original ? original : formatted) }

    private func teach(from view: NSTextView) {
        guard let take = selected, let window, sheet?.sheet == nil else { return }
        let range = Teach.wordRange(in: view.string, around: view.selectedRange())
        let words = range.length > 0 ? (view.string as NSString).substring(with: range) : ""
        if range.length > 0 { view.setSelectedRange(range) }
        let config = config()
        let entries = config.history ? History.read(History.url) : []
        let own = config.history ? lines[take.id]?.raw ?? formatted.string : formatted.string
        let target = view === formatted ? range : NSRange(location: NSNotFound, length: 0)
        let sheet = TeachSheet(selection: words, own: own, config: config, entries: entries) { [weak self] _, heard, correct in
            guard let self else { return }
            self.sheet = nil
            guard self.shownID == take.id else { return }
            self.correct(heard, to: correct, at: target, take: take)
        }
        self.sheet = sheet
        sheet.begin(over: window)
    }

    /// The shown text gets the correction too, and is saved with it unless
    /// it had other edits not yet saved.
    private func correct(_ heard: String, to correct: String, at range: NSRange, take: Recovery.Take) {
        let wasEdited = window?.isDocumentEdited ?? false
        let now = formatted.string as NSString
        var ranges: [NSRange] = []
        if range.location != NSNotFound, NSMaxRange(range) <= now.length, now.substring(with: range) == heard {
            ranges = [range]
        } else if !heard.isEmpty {
            var from = 0
            while from < now.length {
                let r = now.range(of: heard, options: .caseInsensitive, range: NSRange(location: from, length: now.length - from))
                guard r.location != NSNotFound else { break }
                if Teach.wordRange(in: formatted.string, around: r) == r { ranges.append(r) }
                from = NSMaxRange(r)
            }
        }
        guard !ranges.isEmpty else { return }
        for r in ranges.reversed() where formatted.shouldChangeText(in: r, replacementString: correct) {
            formatted.replaceCharacters(in: r, with: correct)
            formatted.didChangeText()
        }
        if !wasEdited { saveText() }
        flash(Teach.replaced(ranges, with: (correct as NSString).length))
    }

    /// The fixed words light up in mint, then settle back.
    private func flash(_ ranges: [NSRange]) {
        guard let layout = formatted.layoutManager else { return }
        let length = (formatted.string as NSString).length
        let shown = ranges.filter { NSMaxRange($0) <= length }
        for r in shown {
            layout.addTemporaryAttributes([.foregroundColor: PillStyle.mintText], forCharacterRange: r)
        }
        if let first = shown.first { formatted.scrollRangeToVisible(first) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, let layout = self.formatted.layoutManager else { return }
            let now = (self.formatted.string as NSString).length
            layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: now))
        }
    }

    /// Right-click on picked words in either text offers Teach first.
    func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        guard selected != nil else { return menu }
        let item = NSMenuItem(title: "Teach…", action: #selector(teachFromMenu(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = view
        menu.insertItem(item, at: 0)
        menu.insertItem(.separator(), at: 1)
        return menu
    }

    @objc private func teachFromMenu(_ item: NSMenuItem) {
        teach(from: item.representedObject as? NSTextView ?? formatted)
    }

    /// Closing asks first, as picking another row does.
    func windowShouldClose(_ sender: NSWindow) -> Bool { discardEditsIfAsked() }

    func windowWillClose(_ notification: Notification) {
        stopPlaying()
        watcher?.cancel()
        watcher = nil
        window?.isDocumentEdited = false
    }

    /// True when there are no unsaved edits, or the user discards them.
    private func discardEditsIfAsked() -> Bool {
        guard let window, window.isDocumentEdited else { return true }
        let alert = NSAlert()
        alert.messageText = "Discard changes?"
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        window.isDocumentEdited = false
        return true
    }

    // MARK: Watching

    private var watcher: DispatchSourceFileSystemObject?
    private var refreshWork: DispatchWorkItem?
    private var seen = ""

    /// New, pruned and re-saved recordings show while the window is open.
    private func watch() {
        guard watcher == nil else { return }
        let dir = Recovery.recordings
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return log("Recordings: could not watch \(dir.path)") }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in self?.changed() }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }

    /// Waits for writes to settle, then reloads if a recording or its text changed.
    private func changed() {
        refreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            DispatchQueue.global(qos: .userInitiated).async {
                Recovery.flush()
                History.flush()
                let now = RecordingsWindow.signature(Recovery.recent())
                DispatchQueue.main.async {
                    guard let self, self.window?.isVisible == true, now != self.seen else { return }
                    self.reload()
                }
            }
        }
        refreshWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// What the list shows from disk: each recording and when its text last changed.
    static func signature(_ takes: [Recovery.Take]) -> String {
        takes.map { take -> String in
            let date = (try? FileManager.default.attributesOfItem(atPath: take.textURL.path)[.modificationDate] as? Date)
            return "\(take.id):\(date?.timeIntervalSinceReferenceDate ?? 0)"
        }.joined(separator: "|")
    }
}

/// A row in the list: when, how long, and the start of its text.
private final class TakeCell: NSTableCellView {
    let when = NSTextField(labelWithString: "")
    let length = NSTextField(labelWithString: "")
    let preview = NSTextField(labelWithString: "")

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier
        when.font = .systemFont(ofSize: 12, weight: .semibold)
        when.lineBreakMode = .byTruncatingTail
        length.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        length.textColor = .secondaryLabelColor
        length.setContentCompressionResistancePriority(.required, for: .horizontal)
        preview.font = .systemFont(ofSize: 12)
        preview.textColor = .secondaryLabelColor
        preview.lineBreakMode = .byTruncatingTail
        for v in [when, length, preview] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            when.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            when.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            length.firstBaselineAnchor.constraint(equalTo: when.firstBaselineAnchor),
            length.leadingAnchor.constraint(greaterThanOrEqualTo: when.trailingAnchor, constant: 6),
            length.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            preview.topAnchor.constraint(equalTo: when.bottomAnchor, constant: 2),
            preview.leadingAnchor.constraint(equalTo: when.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: length.trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}
