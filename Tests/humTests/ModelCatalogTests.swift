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

    /// A fake fetch-model.sh in a temporary folder, as the downloader runs it.
    private func fakeScripts(_ body: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hum-fetch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try ("#!/bin/sh\n" + body).write(to: dir.appendingPathComponent("fetch-model.sh"), atomically: true, encoding: .utf8)
        return dir
    }

    private let entry = ModelCatalog.Entry(id: "fake", file: "fake.gguf", bytes: 1_000, name: "Fake", summary: "test")

    /// The error is the script's last line, read even after it has exited.
    @Test func downloadReportsTheScriptsLastError() async throws {
        let dir = try fakeScripts("printf '######## 40%%\\r' >&2; echo 'checksum mismatch for fake.gguf' >&2; exit 1\n")
        let error: String? = await withCheckedContinuation { done in
            ModelCatalog.download(entry, from: dir, into: dir, progress: { _ in }) { done.resume(returning: $0) }
        }
        #expect(error == "checksum mismatch for fake.gguf")
    }

    /// Cancel stops the script and the child it is waiting on, and is no error.
    @Test func cancelStopsTheDownload() async throws {
        // A sleep no other process has, so the test can look for it afterwards.
        let nap = "30.\(Int.random(in: 10_000...99_999))"
        let dir = try fakeScripts("sleep \(nap)\nexit 0\n")
        var task: Process?
        let error: String? = await withCheckedContinuation { done in
            task = ModelCatalog.download(entry, from: dir, into: dir, progress: { _ in }) { done.resume(returning: $0) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { task.map(ModelCatalog.cancel) }
        }
        #expect(error == nil)
        #expect(task?.isRunning == false)
        let pgrep = Process()
        pgrep.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        pgrep.arguments = ["-f", "sleep \(nap)"]
        pgrep.standardOutput = FileHandle.nullDevice
        try pgrep.run()
        pgrep.waitUntilExit()
        #expect(pgrep.terminationStatus == 1, "the script's sleep outlived the cancel")
    }

    /// A downloaded default replaces the old one at the next take, though the setting is unchanged.
    @Test func newDefaultFileReloadsTheModel() {
        let old = "/m/cohere-transcribe-03-2026-Q8_0.gguf", new = "/m/cohere-transcribe-2.0-Q8_0.gguf"
        #expect(!Transcriber.stale(loadedFor: Config.defaultModel, loadedPath: old, setting: Config.defaultModel, path: old))
        #expect(Transcriber.stale(loadedFor: Config.defaultModel, loadedPath: old, setting: Config.defaultModel, path: new))
        #expect(Transcriber.stale(loadedFor: "~/other.gguf", loadedPath: old, setting: Config.defaultModel, path: old))
    }
}
