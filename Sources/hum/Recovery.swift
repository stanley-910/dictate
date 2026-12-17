import Foundation

/// Keeps the last few recordings and their transcripts on disk, so nothing
/// said is lost when a transcription fails, a paste lands in the wrong window,
/// a long recording is cancelled by mistake, or the app dies mid-recording.
/// Each recording is `recordings/<time>.wav` with a `.txt` beside it;
/// `last.wav` and `last.txt` link to the newest. `hum transcribe` on a
/// `.wav` decodes it again.
enum Recovery {
    /// Replaces `directory`; for tests only.
    static var directoryOverride: URL?

    /// $XDG_STATE_HOME/hum, else ~/.local/state/hum: next to the log.
    static var directory: URL {
        if let directoryOverride { return directoryOverride }
        let env = ProcessInfo.processInfo.environment
        let base = env["XDG_STATE_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/state")
        return base.appendingPathComponent("hum")
    }

    static var recordings: URL { directory.appendingPathComponent("recordings") }
    static var audioURL: URL { directory.appendingPathComponent("last.wav") }
    static var textURL: URL { directory.appendingPathComponent("last.txt") }
    /// Names the recording in progress; still there at launch means the app
    /// died before that recording was stopped.
    static var markerURL: URL { recordings.appendingPathComponent("in-progress") }

    fileprivate static let queue = DispatchQueue(label: "hum.recovery")
    /// Recordings saved in full; on `queue`. A save of the audio so far that
    /// lands after the full one (a piece decoding as recording stopped) is dropped.
    /// Deleted ones too, so a late checkpoint never brings one back.
    fileprivate static var finished: Set<String> = []
    /// Samples in each take's checkpoint (`Take.partialURL`); on `queue`.
    fileprivate static var checkpoints: [String: Int] = [:]

    /// Waits for the saves already asked for.
    static func flush() { queue.sync {} }

    static var lastText: String? { try? String(contentsOf: textURL, encoding: .utf8) }

    /// Saved recordings, newest first.
    static func recent() -> [Take] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: recordings.path)) ?? []
        return names.filter { $0.hasSuffix(".wav") }.sorted(by: >).map { Take(id: String($0.dropLast(4))) }
    }

    /// The id the in-progress marker names, if any.
    fileprivate static var inProgress: String? {
        (try? String(contentsOf: markerURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The recording the app was making when it last died, if any; clears
    /// the marker. Its checkpoint becomes its WAV, so it can be played and
    /// transcribed again. At launch.
    static func interrupted() -> Take? {
        queue.sync {
            guard let id = inProgress else { return nil }
            try? FileManager.default.removeItem(at: markerURL)
            let take = Take(id: id)
            if !FileManager.default.fileExists(atPath: take.audioURL.path) {
                do { try take.finalizePartial() } catch { log("could not recover recording \(id): \(error)") }
            }
            return FileManager.default.fileExists(atPath: take.audioURL.path) ? take : nil
        }
    }

    /// Moves a `last.wav` / `last.txt` from before recordings were kept into
    /// `recordings/`, named for the audio's modification time. At launch.
    static func migrate() {
        queue.sync {
            let fm = FileManager.default
            guard (try? fm.destinationOfSymbolicLink(atPath: audioURL.path)) == nil,
                  let attrs = try? fm.attributesOfItem(atPath: audioURL.path),
                  let date = attrs[.modificationDate] as? Date else { return }
            let take = Take(id: Take.formatter.string(from: date))
            do {
                try fm.createDirectory(at: recordings, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try fm.moveItem(at: audioURL, to: take.audioURL)
                if (try? fm.destinationOfSymbolicLink(atPath: textURL.path)) == nil, fm.fileExists(atPath: textURL.path) {
                    try fm.moveItem(at: textURL, to: take.textURL)
                }
                for url in [take.audioURL, take.textURL] where fm.fileExists(atPath: url.path) {
                    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                }
                try fm.createSymbolicLink(atPath: audioURL.path, withDestinationPath: "recordings/" + take.audioURL.lastPathComponent)
                if fm.fileExists(atPath: take.textURL.path) {
                    try fm.createSymbolicLink(atPath: textURL.path, withDestinationPath: "recordings/" + take.textURL.lastPathComponent)
                }
                log("moved \(audioURL.lastPathComponent) to recordings/\(take.id).wav")
            } catch {
                log("could not move \(audioURL.lastPathComponent) into recordings: \(error)")
            }
        }
    }

    /// Deletes all but the newest `keep` recordings; never the one in progress.
    static func prune(keep: Int) {
        queue.async {
            let current = inProgress
            for take in recent().dropFirst(max(0, keep)) where take.id != current { take.remove() }
        }
    }

    /// One recording's files. Writes happen in order on one queue, off the
    /// caller's thread; `wait` blocks until they are on disk (for quitting).
    struct Take {
        let id: String

        static let formatter: DateFormatter = {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd'T'HH-mm-ss.SSS"
            return f
        }()

        /// A new recording named for the current time, to the millisecond.
        static func new() -> Take { Take(id: formatter.string(from: Date())) }

        var audioURL: URL { recordings.appendingPathComponent(id + ".wav") }
        var textURL: URL { recordings.appendingPathComponent(id + ".txt") }
        /// What the model heard, before the text rules: kept with the take so
        /// Teach can set it beside the text without transcript history.
        var heardURL: URL { recordings.appendingPathComponent(id + ".heard") }
        /// The audio so far while recording: a `Wav.write16k` file grown in
        /// place, its header never claiming more than is on disk.
        var partialURL: URL { recordings.appendingPathComponent(id + ".wav.part") }

        var date: Date? { Take.formatter.date(from: id) }

        /// Length from the file size: 16-bit mono at 16 kHz after a 44-byte header.
        var seconds: Double {
            let size = (try? FileManager.default.attributesOfItem(atPath: audioURL.path)[.size] as? Int) ?? 0
            return Double(max(0, size - 44)) / (2 * Recorder.targetRate)
        }

        var text: String? { try? String(contentsOf: textURL, encoding: .utf8) }
        var heard: String? { try? String(contentsOf: heardURL, encoding: .utf8) }

        /// Marks this as the recording in progress.
        func begin() {
            write { try Data(id.utf8).write(to: markerURL, options: .atomic) }
        }

        /// With `done`, the recording in full: written whole (as `Wav.write16k`,
        /// replaced atomically), becomes `last.wav`, and is no longer in
        /// progress. Without, the recording so far replaces the checkpoint.
        func saveAudio(_ pcm: [Float], done: Bool = false, wait: Bool = false) {
            write(wait: wait) {
                guard done else {
                    if finished.contains(id) { return }
                    try? FileManager.default.removeItem(at: partialURL)
                    checkpoints[id] = nil
                    try append(pcm[...], at: 0)
                    return
                }
                finished.insert(id)
                if !pcm.isEmpty {
                    try Wav.write16k(pcm, to: audioURL)
                    try lock(audioURL)
                    try link(audioURL, as: Recovery.audioURL)
                }
                try? FileManager.default.removeItem(at: partialURL)
                checkpoints[id] = nil
                if inProgress == id { try? FileManager.default.removeItem(at: markerURL) }
            }
        }

        /// Appends to the checkpoint what `audio` has past it: only the new
        /// samples are read and written.
        func checkpoint(_ audio: LiveAudio) {
            write {
                if finished.contains(id) { return }
                let have = written(), count = audio.count()
                guard count > have else { return }
                try append(audio.read(have..<count)[...], at: have)
            }
        }

        /// The recording was cut back to sample `cut` (`Recorder.remove`):
        /// the checkpoint drops what is past it, and the samples that moved
        /// up are appended by the next checkpoint. The text saved so far may
        /// hold words taken back, so it goes until the text is saved again.
        func rewind(to cut: Int) {
            write {
                if finished.contains(id) { return }
                let fm = FileManager.default
                try? fm.removeItem(at: heardURL)
                if fm.fileExists(atPath: textURL.path) {
                    try? fm.removeItem(at: textURL)
                    // `last.txt` goes back to the newest text left, until this one is saved again.
                    if (try? fm.destinationOfSymbolicLink(atPath: Recovery.textURL.path)) == "recordings/" + textURL.lastPathComponent {
                        let names = (try? fm.contentsOfDirectory(atPath: recordings.path)) ?? []
                        if let newest = names.filter({ $0.hasSuffix(".txt") }).sorted(by: >).first {
                            try? link(recordings.appendingPathComponent(newest), as: Recovery.textURL)
                        } else {
                            try? fm.removeItem(at: Recovery.textURL)
                        }
                    }
                }
                let have = written()
                guard cut < have else { return }
                let file = try FileHandle(forUpdating: partialURL)
                defer { try? file.close() }
                // Header first: it never claims samples that are not there.
                try Wav.setSizes(file, samples: cut)
                try file.truncate(atOffset: UInt64(Wav.headerBytes + 2 * cut))
                checkpoints[id] = cut
            }
        }

        /// Skipped once the audio is gone: a recording pruned while it was
        /// still decoding (the next one started meanwhile) leaves no stray text.
        /// `newest: false` (an older recording edited or decoded again) leaves
        /// `last.txt` on the latest recording.
        /// `heard`: the model's text before the rules, when it is new.
        func saveText(_ text: String, heard: String? = nil, newest: Bool = true) {
            write {
                let fm = FileManager.default
                guard fm.fileExists(atPath: audioURL.path) || fm.fileExists(atPath: partialURL.path) else { return }
                try Data(text.utf8).write(to: textURL, options: [.atomic])
                try lock(textURL)
                if let heard {
                    try Data(heard.utf8).write(to: heardURL, options: [.atomic])
                    try lock(heardURL)
                }
                if newest { try link(textURL, as: Recovery.textURL) }
            }
        }

        /// Gone, with its checkpoint, and the marker if it is the one in progress.
        func delete(wait: Bool = false) {
            write(wait: wait) { remove() }
        }

        /// `delete` on `queue`.
        fileprivate func remove() {
            finished.insert(id)
            checkpoints[id] = nil
            for url in [audioURL, textURL, heardURL, partialURL] { try? FileManager.default.removeItem(at: url) }
            if inProgress == id { try? FileManager.default.removeItem(at: markerURL) }
        }

        /// Samples in the checkpoint. On `queue`.
        private func written() -> Int {
            if let n = checkpoints[id] { return n }
            let size = (try? FileManager.default.attributesOfItem(atPath: partialURL.path)[.size] as? Int) ?? 0
            let n = max(0, size - Wav.headerBytes) / 2
            checkpoints[id] = n
            return n
        }

        /// Writes `samples` into the checkpoint at sample `at`, then the
        /// header to cover them. On `queue`.
        private func append(_ samples: ArraySlice<Float>, at: Int) throws {
            let fm = FileManager.default
            if !fm.fileExists(atPath: partialURL.path) {
                guard fm.createFile(atPath: partialURL.path, contents: Wav.header16k(samples: 0),
                                    attributes: [.posixPermissions: 0o600])
                else { throw CocoaError(.fileWriteUnknown) }
            }
            let file = try FileHandle(forUpdating: partialURL)
            defer { try? file.close() }
            try file.seek(toOffset: UInt64(Wav.headerBytes + 2 * at))
            try file.write(contentsOf: Wav.pcm16(samples))
            try file.truncate(atOffset: UInt64(Wav.headerBytes + 2 * (at + samples.count)))
            try Wav.setSizes(file, samples: at + samples.count)
            checkpoints[id] = at + samples.count
        }

        /// Turns a checkpoint left by a crash into the take's WAV: the header
        /// set to every whole sample on disk. On `queue`.
        fileprivate func finalizePartial() throws {
            let fm = FileManager.default
            guard fm.fileExists(atPath: partialURL.path) else { return }
            let size = (try fm.attributesOfItem(atPath: partialURL.path)[.size] as? Int) ?? 0
            let samples = max(0, size - Wav.headerBytes) / 2
            guard size >= Wav.headerBytes, samples > 0 else {
                try? fm.removeItem(at: partialURL)
                return
            }
            let file = try FileHandle(forUpdating: partialURL)
            try file.seek(toOffset: 0)
            try file.write(contentsOf: Wav.header16k(samples: samples))
            try file.truncate(atOffset: UInt64(Wav.headerBytes + 2 * samples))
            try file.close()
            try fm.moveItem(at: partialURL, to: audioURL)
            try lock(audioURL)
            try link(audioURL, as: Recovery.audioURL)
            checkpoints[id] = nil
        }

        private func write(wait: Bool = false, _ body: @escaping () throws -> Void) {
            let run = {
                do {
                    try FileManager.default.createDirectory(
                        at: recordings, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    try body()
                } catch {
                    log("could not save recording \(id): \(error)")
                }
            }
            if wait { queue.sync(execute: run) } else { queue.async(execute: run) }
        }

        /// Personal audio and text: owner only.
        private func lock(_ url: URL) throws {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }

        /// `name` -> `target`, relative so the folder can move. A regular
        /// file there (from before recordings were kept) is never deleted.
        private func link(_ target: URL, as name: URL) throws {
            let fm = FileManager.default
            if fm.fileExists(atPath: name.path), (try? fm.destinationOfSymbolicLink(atPath: name.path)) == nil {
                log("not replacing \(name.lastPathComponent): not a link")
                return
            }
            try? fm.removeItem(at: name)
            try FileManager.default.createSymbolicLink(
                atPath: name.path, withDestinationPath: "recordings/" + target.lastPathComponent)
        }
    }
}
