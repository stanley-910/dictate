import Foundation

/// The models the installer offers, read from `scripts/models.sh` in the
/// checkout hum was installed from, so Settings and `hum setup` share one
/// list, one set of checksums and one downloader.
enum ModelCatalog {
    struct Entry: Equatable, Identifiable {
        let id: String
        let file: String
        let bytes: Int64
        let name: String
        let summary: String

        var size: String {
            bytes >= 1_000_000_000 ? String(format: "%.1f GB", Double(bytes) / 1e9) : "\(bytes / 1_000_000) MB"
        }
    }

    /// The `MODELS='…'` table: id|file|repo|revision|sha256|bytes|name|summary per line.
    static func parse(_ script: String) -> [Entry] {
        guard let start = script.range(of: "MODELS='") else { return [] }
        let rest = script[start.upperBound...]
        guard let end = rest.firstIndex(of: "'") else { return [] }
        return rest[..<end].split(separator: "\n").compactMap { line in
            let f = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 8, let bytes = Int64(f[5]) else { return nil }
            return Entry(id: f[0], file: f[1], bytes: bytes, name: f[6], summary: f[7])
        }
    }

    /// The checkout's scripts folder, if the install recorded one.
    static var scripts: URL? {
        let note = Setup.dataDir.appendingPathComponent("source")
        guard let src = (try? String(contentsOf: note, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines),
              !src.isEmpty else { return nil }
        let dir = URL(fileURLWithPath: src).appendingPathComponent("scripts")
        return FileManager.default.fileExists(atPath: dir.appendingPathComponent("fetch-model.sh").path) ? dir : nil
    }

    static func load() -> [Entry] {
        guard let dir = scripts, let text = try? String(contentsOf: dir.appendingPathComponent("models.sh"), encoding: .utf8)
        else { return [] }
        return parse(text)
    }

    /// Where models are kept, as `models.sh` puts them.
    static var folder: URL { Config.resolveModel(Config.defaultModel).deletingLastPathComponent() }

    /// Runs `fetch-model.sh ID`: resumes a partial file and checks the
    /// SHA-256. `progress` gets the share of the file so far, on main.
    static func download(_ entry: Entry, progress: @escaping (Double) -> Void,
                         done: @escaping (_ error: String?) -> Void) {
        guard let dir = scripts else { return done("No checkout to download from. Run hum setup in Terminal.") }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = [dir.appendingPathComponent("fetch-model.sh").path, entry.id]
        var env = ProcessInfo.processInfo.environment
        env["HUM_MODEL_DIR"] = folder.path
        task.environment = env
        // Drained as it comes: curl's progress bar would otherwise fill the
        // pipe and stall the download. Only the tail is kept, for the error.
        let errors = Pipe()
        let tail = Tail()
        errors.fileHandleForReading.readabilityHandler = { h in tail.append(h.availableData) }
        task.standardError = errors
        task.standardOutput = FileHandle.nullDevice
        let part = folder.appendingPathComponent(entry.file + ".part")
        let poll = Timer(timeInterval: 0.5, repeats: true) { _ in
            let size = (try? FileManager.default.attributesOfItem(atPath: part.path)[.size] as? NSNumber)?.doubleValue ?? 0
            progress(min(1, size / Double(max(1, entry.bytes))))
        }
        RunLoop.main.add(poll, forMode: .common)
        task.terminationHandler = { t in
            errors.fileHandleForReading.readabilityHandler = nil
            let message = tail.text.split(whereSeparator: { $0 == "\n" || $0 == "\r" })
                .last { !$0.contains("#") && !$0.contains("%") }.map(String.init)
            DispatchQueue.main.async {
                poll.invalidate()
                if t.terminationStatus == 0 {
                    log("downloaded \(entry.file)")
                    done(nil)
                } else {
                    log("download of \(entry.file) failed: \(message ?? "exit \(t.terminationStatus)")")
                    done(message ?? "Download failed.")
                }
            }
        }
        do { try task.run() } catch {
            poll.invalidate()
            done("\(error.localizedDescription)")
        }
    }

    /// The last few KB written to a pipe.
    private final class Tail: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()

        func append(_ more: Data) {
            lock.lock(); defer { lock.unlock() }
            data.append(more)
            if data.count > 4096 { data = data.suffix(4096) }
        }

        var text: String {
            lock.lock(); defer { lock.unlock() }
            return String(decoding: data, as: UTF8.self)
        }
    }
}
