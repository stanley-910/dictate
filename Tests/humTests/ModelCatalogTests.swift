import Foundation
import Testing
@testable import hum

@Suite struct ModelCatalogTests {
    /// Settings lists what the installer offers, straight from its table.
    @Test func readsTheInstallersTable() throws {
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("scripts/models.sh")
        let entries = ModelCatalog.parse(try String(contentsOf: script, encoding: .utf8))
        #expect(entries.first?.id == "cohere2-q8")
        // The default by name: what is installed on this Mac does not matter.
        #expect(entries.first?.file == (Config.defaultModel as NSString).lastPathComponent)
        #expect(entries.count >= 4)
        #expect(entries.allSatisfy { $0.bytes > 100_000_000 && !$0.name.isEmpty && !$0.summary.isEmpty })
        #expect(entries.first?.size == "2.4 GB")
    }

    @Test func noTableIsNoModels() {
        #expect(ModelCatalog.parse("echo hi").isEmpty)
        #expect(ModelCatalog.parse("MODELS='a|b|c'").isEmpty)
    }
}
