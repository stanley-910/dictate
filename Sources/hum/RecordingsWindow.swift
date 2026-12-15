import AppKit
import AVFoundation

/// Menu bar > Recent Recordings window: each kept recording with the model's
/// text (from the history) and the text after the rules, which can be
/// edited, saved, copied, pasted back into the app that was in front,
/// played, decoded again, or used to teach a spelling.
final class RecordingsWindow: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, AVAudioPlayerDelegate {
    private let config: () -> Config
    private let retry: (Recovery.Take) -> Void
    private let paste: (String) -> Void

    private var window: NSWindow?
    private let table = NSTableView()
    private let original = NSTextView()
    private let formatted = NSTextView()
    private let playButton = NSButton()
    private var buttons: [NSButton] = []
    private var takes: [Recovery.Take] = []
    /// The newest history line for each recording, read on reload.
    private var lines: [String: History.Entry] = [:]
    private var previews: [String: String] = [:]
    private var shownID: String?
    private var player: AVAudioPlayer?
    private var sheet: TeachSheet?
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
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(table)
    }

    /// Lists the recordings again, keeping the selection, and refreshes the
    /// selected one unless its text has unsaved edits.
    func reload() {
        guard let window else { return }
        takes = Recovery.recent()
        lines = [:]
        if config().history {
            for e in History.read(History.url) { if let id = e.recording { lines[id] = e } }
        }
        previews = [:]
        for take in takes { previews[take.id] = formattedText(take) }
        table.reloadData()
        let row = takes.firstIndex { $0.id == shownID } ?? (takes.isEmpty ? -1 : 0)
        if row >= 0 { table.selectRowIndexes([row], byExtendingSelection: false) }
        if !(window.isDocumentEdited && selected?.id == shownID) { showSelected() }
    }

    // MARK: Building

    private func build() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 500),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false)
        window.title = "Recent Recordings"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 560, height: 340)
        window.delegate = self

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("take"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 38
        table.dataSource = self
        table.delegate = self
        table.allowsEmptySelection = false
        let list = NSScrollView()
        list.documentView = table
        list.hasVerticalScroller = true
        list.borderType = .bezelBorder

        let originalScroll = textScroll(original, editable: false)
        let formattedScroll = textScroll(formatted, editable: true)
        NotificationCenter.default.addObserver(
            forName: NSText.didChangeNotification, object: formatted, queue: .main
        ) { [weak window] _ in window?.isDocumentEdited = true }

        let originalLabel = heading("Original")
        let formattedLabel = heading("Formatted")

        playButton.title = "Play"
        playButton.bezelStyle = .rounded
        playButton.target = self
        playButton.action = #selector(togglePlay)
        let copy = button("Copy", #selector(copyText))
        let pasteButton = button("Paste", #selector(pasteText))
        let retryButton = button("Retry", #selector(retryTake))
        let teach = button("Teach…", #selector(teach))
        let save = button("Save", #selector(saveText))
        save.keyEquivalent = "s"
        save.keyEquivalentModifierMask = .command
        buttons = [playButton, copy, pasteButton, retryButton, teach, save]
        let row = NSStackView(views: [playButton, copy, pasteButton, retryButton, teach, NSView(), save])
        row.orientation = .horizontal
        row.spacing = 8

        let content = NSView()
        for v in [list, originalLabel, originalScroll, formattedLabel, formattedScroll, row] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            list.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            list.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            list.widthAnchor.constraint(equalToConstant: 250),
            originalLabel.topAnchor.constraint(equalTo: list.topAnchor),
            originalLabel.leadingAnchor.constraint(equalTo: list.trailingAnchor, constant: 12),
            originalScroll.topAnchor.constraint(equalTo: originalLabel.bottomAnchor, constant: 4),
            originalScroll.leadingAnchor.constraint(equalTo: originalLabel.leadingAnchor),
            originalScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            formattedLabel.topAnchor.constraint(equalTo: originalScroll.bottomAnchor, constant: 10),
            formattedLabel.leadingAnchor.constraint(equalTo: originalLabel.leadingAnchor),
            formattedScroll.topAnchor.constraint(equalTo: formattedLabel.bottomAnchor, constant: 4),
            formattedScroll.leadingAnchor.constraint(equalTo: originalLabel.leadingAnchor),
            formattedScroll.trailingAnchor.constraint(equalTo: originalScroll.trailingAnchor),
            formattedScroll.heightAnchor.constraint(equalTo: originalScroll.heightAnchor, multiplier: 1.5),
            row.topAnchor.constraint(equalTo: formattedScroll.bottomAnchor, constant: 10),
            row.leadingAnchor.constraint(equalTo: originalLabel.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: originalScroll.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: list.bottomAnchor),
        ])
        window.contentView = content
        window.center()
        self.window = window
    }

    private func textScroll(_ text: NSTextView, editable: Bool) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        text.isEditable = editable
        text.isRichText = false
        text.allowsUndo = editable
        text.font = .systemFont(ofSize: 13)
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.textContainerInset = NSSize(width: 4, height: 6)
        text.autoresizingMask = [.width]
        text.isVerticallyResizable = true
        text.textContainer?.widthTracksTextView = true
        scroll.documentView = text
        return scroll
    }

    private func heading(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = .boldSystemFont(ofSize: NSFont.smallSystemFontSize)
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
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? NSTextField ?? {
            let f = NSTextField(labelWithString: "")
            f.identifier = id
            f.maximumNumberOfLines = 2
            f.lineBreakMode = .byTruncatingTail
            f.cell?.truncatesLastVisibleLine = true
            return f
        }()
        let when = take.date.map { RecordingsWindow.time.string(from: $0) } ?? take.id
        let length = Int(take.seconds.rounded())
        let text = (previews[take.id] ?? "").replacingOccurrences(of: "\n", with: " ")
        let head = NSAttributedString(string: "\(when) · \(length / 60):\(String(format: "%02d", length % 60))\n",
                                      attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)])
        let body = NSAttributedString(string: text.isEmpty ? "No text" : text,
                                      attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        let both = NSMutableAttributedString(attributedString: head)
        both.append(body)
        cell.attributedStringValue = both
        return cell
    }

    private static let time: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, HH:mm:ss"
        return f
    }()

    /// Asks before dropping unsaved edits to the shown text.
    func selectionShouldChange(in tableView: NSTableView) -> Bool {
        guard let window, window.isDocumentEdited else { return true }
        let alert = NSAlert()
        alert.messageText = "Discard changes?"
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        window.isDocumentEdited = false
        return true
    }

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
        if take?.id != shownID { stopPlaying() }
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
        formatted.string = formattedText(take)
        formatted.undoManager?.removeAllActions()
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
            playButton.title = "Stop"
        } catch {
            log("could not play recording \(take.id): \(error)")
            NSSound.beep()
        }
    }

    private func stopPlaying() {
        player?.stop()
        player = nil
        playButton.title = "Play"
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
                log("paste from Recent Recordings: the app did not come back to the front")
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

    /// The selected words in Formatted and their correct spelling become a
    /// dictionary term or a replacement.
    @objc private func teach() {
        guard let take = selected, let window else { return }
        let range = formatted.selectedRange()
        let text = formatted.string as NSString
        guard range.length > 0, NSMaxRange(range) <= text.length else { return NSSound.beep() }
        let words = text.substring(with: range)
        guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return NSSound.beep() }
        let config = config()
        let entries = config.history ? History.read(History.url) : []
        let own = config.history ? lines[take.id]?.raw ?? formatted.string : formatted.string
        let sheet = TeachSheet(selection: words, own: own, config: config, entries: entries) { [weak self] _, correct in
            guard let self, self.shownID == take.id else { return }
            // The shown text gets the correction too, to save or paste.
            let now = self.formatted.string as NSString
            if NSMaxRange(range) <= now.length, now.substring(with: range) == words,
               self.formatted.shouldChangeText(in: range, replacementString: correct) {
                self.formatted.replaceCharacters(in: range, with: correct)
                self.formatted.didChangeText()
            }
            self.sheet = nil
        }
        self.sheet = sheet
        sheet.begin(over: window)
    }

    func windowWillClose(_ notification: Notification) {
        stopPlaying()
        window?.isDocumentEdited = false
    }
}
