import Foundation
import Testing
@testable import dictate

struct WatcherTests {
    @MainActor @Test func catchesCreationAndReplacement() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("config.json")
        var value: Data?
        let watcher = ConfigWatcher(url: url) { value = try? Data(contentsOf: url) }
        defer { withExtendedLifetime(watcher) {} }
        for data in [Data([1]), Data([2])] {
            try data.write(to: url, options: .atomic)
            for _ in 0..<100 where value != data { try await Task.sleep(for: .milliseconds(25)) }
            #expect(value == data)
        }
    }
}
