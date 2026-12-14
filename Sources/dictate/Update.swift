import AppKit
import Foundation

/// Release versions and the update check. The check is dictate's one network
/// call: about once a day it asks GitHub for the latest release, sending
/// nothing about the user, and `checkForUpdates: false` turns it off.
enum Update {
    static let repo = "stanley-910/dictate"

    struct Version: Comparable, CustomStringConvertible {
        var major: Int, minor: Int, patch: Int

        /// "v1.2.3", "1.2.3", or a `git describe` string ("v1.2.3-4-gabc1234",
        /// the commits after it are ignored). nil for anything else.
        init?(_ text: String) {
            var s = Substring(text.trimmingCharacters(in: .whitespaces))
            if s.first == "v" { s = s.dropFirst() }
            let core = s.prefix { $0.isNumber || $0 == "." }
            let parts = core.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
            guard parts.count == 3, let a = parts[0], let b = parts[1], let c = parts[2] else { return nil }
            let rest = s.dropFirst(core.count)
            guard rest.isEmpty || rest.first == "-" || rest.first == "+" else { return nil }
            (major, minor, patch) = (a, b, c)
        }

        static func < (l: Version, r: Version) -> Bool {
            (l.major, l.minor, l.patch) < (r.major, r.minor, r.patch)
        }

        var description: String { "\(major).\(minor).\(patch)" }
    }

    struct Release: Equatable {
        var tag: String
        var version: Version
        var url: URL
        var notes: String
    }

    /// This build's version as `git describe` gave it when it was built
    /// ("0.2.0", "0.2.0-3-gabc1234"); "dev" for a binary outside the app.
    static var current: String {
        Bundle.main.object(forInfoDictionaryKey: "DictateVersion") as? String ?? "dev"
    }

    /// The release this build is, or is built on. nil for "dev".
    static var currentVersion: Version? { Version(current) }

    /// GitHub's latest-release JSON. Drafts and pre-releases never appear there.
    static func release(from json: Data) -> Release? {
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let tag = object["tag_name"] as? String, let version = Version(tag),
              let link = object["html_url"] as? String, let url = URL(string: link) else { return nil }
        return Release(tag: tag, version: version, url: url, notes: object["body"] as? String ?? "")
    }

    /// Whether `release` is newer than this build. A build with no version
    /// ("dev", run from .build) never asks to update.
    static func isNewer(_ release: Release, than current: Version?) -> Bool {
        guard let current else { return false }
        return release.version > current
    }

    /// The first few lines of the notes, without Markdown list marks or
    /// headings, for the popover.
    static func excerpt(_ notes: String, lines: Int = 3, width: Int = 70) -> [String] {
        var out: [String] = []
        for raw in notes.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") || line.isEmpty { continue }
            for mark in ["- ", "* ", "+ "] where line.hasPrefix(mark) { line.removeFirst(mark.count) }
            line = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            if line.count > width { line = String(line.prefix(width - 1)).trimmingCharacters(in: .whitespaces) + "…" }
            out.append(line)
            if out.count == lines { break }
        }
        return out
    }

    /// Where the check asks. DICTATE_UPDATE_FEED (a URL, file:// too) points
    /// it elsewhere, for testing.
    static var feed: URL {
        ProcessInfo.processInfo.environment["DICTATE_UPDATE_FEED"].flatMap(URL.init(string:))
            ?? URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!
    }

    /// The latest release, or nil when offline or the answer is not one.
    static func fetchLatest(_ done: @escaping (Release?) -> Void) {
        let session = URLSession(configuration: .ephemeral)
        var request = URLRequest(url: feed, timeoutInterval: 15)
        request.setValue("dictate", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        session.dataTask(with: request) { data, response, _ in
            let ok = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? (data != nil)
            let release = ok ? data.flatMap(release(from:)) : nil
            session.finishTasksAndInvalidate()
            DispatchQueue.main.async { done(release) }
        }.resume()
    }

    /// Opens the user's terminal (the app that opens .command files) running
    /// `dictate update`, which shows its progress and restarts dictate.
    static func openTerminal() {
        let state = ProcessInfo.processInfo.environment["XDG_STATE_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/state")
        let file = state.appendingPathComponent("dictate/update.command")
        let binary = Bundle.main.executablePath ?? "dictate"
        let script = """
            #!/bin/zsh -l
            clear
            "\(binary)" update
            echo
            echo "You can close this window."

            """
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            NSWorkspace.shared.open(file)
        } catch {
            log("update: could not open a terminal: \(error)")
        }
    }
}

/// Checks on launch and then once a day; tells the app when a newer release
/// is out.
final class UpdateChecker {
    private(set) var available: Update.Release?
    private var timer: Timer?
    private let enabled: () -> Bool
    /// A newer release was found; `atLaunch` is true for the check made at startup.
    var onAvailable: (Update.Release, _ atLaunch: Bool) -> Void = { _, _ in }

    init(enabled: @escaping () -> Bool) { self.enabled = enabled }

    func start() {
        // A little after launch, so login is not slowed and the network is up.
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.check(atLaunch: true) }
        timer = Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { [weak self] _ in
            self?.check(atLaunch: false)
        }
        timer?.tolerance = 3600
    }

    func check(atLaunch: Bool, done: ((Update.Release?) -> Void)? = nil) {
        guard enabled() else { done?(nil); return }
        Update.fetchLatest { [weak self] release in
            guard let self else { return }
            if let release, Update.isNewer(release, than: Update.currentVersion) {
                let first = self.available?.tag != release.tag
                self.available = release
                if first { log("update: \(release.tag) is out (this is \(Update.current))") }
                if atLaunch || first { self.onAvailable(release, atLaunch) }
            } else if release != nil {
                self.available = nil
            }
            done?(release)
        }
    }
}

/// The popover under the menu bar icon: what is new, and Update Now.
final class UpdatePopover: NSViewController {
    private let release: Update.Release
    var onUpdate: () -> Void = {}
    var onNotes: () -> Void = {}
    var onLater: () -> Void = {}

    init(release: Update.Release) {
        self.release = release
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let title = NSTextField(labelWithString: "Dictate \(release.version) is available")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        let have = Update.currentVersion.map { "You have \($0)." } ?? ""
        let subtitle = NSTextField(labelWithString: have)
        subtitle.font = .systemFont(ofSize: 11)
        subtitle.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [title, subtitle])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        let lines = Update.excerpt(release.notes)
        if !lines.isEmpty {
            stack.setCustomSpacing(10, after: subtitle)
            for line in lines {
                let label = NSTextField(labelWithString: "·  " + line)
                label.font = .systemFont(ofSize: 11)
                label.textColor = .secondaryLabelColor
                label.lineBreakMode = .byTruncatingTail
                stack.addArrangedSubview(label)
            }
        }

        let notes = NSButton(title: "Release Notes", target: self, action: #selector(notesPressed))
        let later = NSButton(title: "Later", target: self, action: #selector(laterPressed))
        let update = NSButton(title: "Update Now", target: self, action: #selector(updatePressed))
        update.keyEquivalent = "\r"
        for b in [notes, later, update] { b.bezelStyle = .rounded; b.controlSize = .small }
        // No focus ring on the first button: Return is Update Now.
        notes.refusesFirstResponder = true
        later.refusesFirstResponder = true
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttons = NSStackView(views: [notes, spacer, later, update])
        buttons.orientation = .horizontal
        buttons.spacing = 6
        stack.addArrangedSubview(buttons)
        stack.setCustomSpacing(14, after: stack.arrangedSubviews[stack.arrangedSubviews.count - 2])
        buttons.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 12, right: 16)
        stack.widthAnchor.constraint(equalToConstant: 320).isActive = true
        view = stack
    }

    @objc private func updatePressed() { onUpdate() }
    @objc private func notesPressed() { onNotes() }
    @objc private func laterPressed() { onLater() }
}
