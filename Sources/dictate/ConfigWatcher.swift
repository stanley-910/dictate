import Foundation

/// Watch the file and its parent for in-place writes and atomic replacements.
/// Also watch the resolved target for configs linked from a dotfiles repo.
final class ConfigWatcher {
    private let url: URL
    private let changed: () -> Void
    private var sources = [DispatchSourceFileSystemObject]()
    private var pending: DispatchWorkItem?
    private var retry: DispatchWorkItem?

    init(url: URL = Config.path, changed: @escaping () -> Void) {
        self.url = url
        self.changed = changed
        watch()
    }

    private func watch() {
        sources.forEach { $0.cancel() }
        sources.removeAll()
        retry?.cancel()
        let files: Set = [url, url.resolvingSymlinksInPath()]
        let folders = Set(files.map { $0.deletingLastPathComponent() })
        var needsRetry = false
        for path in folders.union(files) {
            let fd = open(path.path, O_EVTONLY | O_CLOEXEC)
            guard fd >= 0 else {
                if folders.contains(path) || errno != ENOENT { needsRetry = true }
                continue
            }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                eventMask: [.write, .delete, .rename, .attrib, .revoke], queue: .main)
            source.setCancelHandler { close(fd) }
            source.setEventHandler { [weak self] in self?.schedule() }
            sources.append(source)
            source.resume()
        }
        if needsRetry {
            let retry = DispatchWorkItem { [weak self] in self?.schedule() }
            self.retry = retry
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: retry)
        }
    }

    private func schedule() {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.watch()
            self?.changed()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }

    deinit {
        pending?.cancel()
        retry?.cancel()
        sources.forEach { $0.cancel() }
    }
}
