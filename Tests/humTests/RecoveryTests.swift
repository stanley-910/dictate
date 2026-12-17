import Foundation
import Testing
@testable import hum

/// Against a throwaway directory (`Recovery.directoryOverride`). Serialized:
/// the directory is process-wide.
@Suite(.serialized) struct RecoveryTests {
    let home: URL

    init() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("hum-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        Recovery.directoryOverride = home.appendingPathComponent("hum")
    }

    static func take(_ n: Int) -> Recovery.Take {
        Recovery.Take(id: String(format: "2026-11-06T10-00-%02d.000", n))
    }

    @Test func savesAndLinksTheNewest() throws {
        let a = Self.take(1), b = Self.take(2)
        a.saveAudio([Float](repeating: 0.1, count: 16_000), done: true)
        a.saveText("first")
        b.saveAudio([Float](repeating: 0.1, count: 32_000), done: true)
        b.saveText("second")
        Recovery.flush()
        #expect(Recovery.recent().map(\.id) == [b.id, a.id])
        #expect(Recovery.lastText == "second")
        #expect(try Wav.readMono16k(Recovery.audioURL).count == 32_000)
        #expect(abs(b.seconds - 2) < 0.01)
        let mode = try FileManager.default.attributesOfItem(atPath: b.audioURL.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    /// What the model heard stays with the take, for Teach without history,
    /// and goes with it when the next take prunes it.
    @Test func heardTextIsKeptAndPrunedWithTheTake() {
        let a = Self.take(1), b = Self.take(2)
        a.saveAudio([Float](repeating: 0.1, count: 16_000), done: true)
        a.saveText("Excalidraw.", heard: "excalibur")
        Recovery.flush()
        #expect(a.heard == "excalibur" && a.text == "Excalidraw.")
        // Edited in Recordings: the heard text is left as it was.
        a.saveText("Excalidraw!", newest: true)
        Recovery.flush()
        #expect(a.heard == "excalibur")
        b.saveAudio([Float](repeating: 0.1, count: 16_000), done: true)
        Recovery.prune(keep: 1)
        Recovery.flush()
        #expect(Recovery.recent().map(\.id) == [b.id])
        #expect(a.heard == nil && !FileManager.default.fileExists(atPath: a.heardURL.path))
    }

    /// Recordings reloads its list when this changes: a new recording,
    /// one pruned, or its text saved again.
    @Test func listSignatureChangesWithRecordingsAndTheirText() throws {
        let a = Self.take(1), b = Self.take(2)
        a.saveAudio([Float](repeating: 0.1, count: 16_000), done: true)
        a.saveText("first")
        Recovery.flush()
        let one = RecordingsWindow.signature(Recovery.recent())
        #expect(RecordingsWindow.signature(Recovery.recent()) == one)
        b.saveAudio([Float](repeating: 0.1, count: 16_000), done: true)
        Recovery.flush()
        let two = RecordingsWindow.signature(Recovery.recent())
        #expect(two != one)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: a.textURL.path)
        let older = RecordingsWindow.signature(Recovery.recent())
        a.saveText("fixed", newest: false)
        Recovery.flush()
        #expect(RecordingsWindow.signature(Recovery.recent()) != older)
    }

    @Test func editingAnOlderRecordingKeepsLastTextOnTheNewest() {
        let a = Self.take(1), b = Self.take(2)
        a.saveAudio([Float](repeating: 0.1, count: 16_000), done: true)
        b.saveAudio([Float](repeating: 0.1, count: 16_000), done: true)
        b.saveText("newest")
        a.saveText("edited", newest: false)
        Recovery.flush()
        #expect(Recovery.lastText == "newest")
        #expect(a.text == "edited")
    }

    @Test func prunesTheOldest() {
        for n in 1...4 { Self.take(n).saveAudio([0.1], done: true) }
        Recovery.flush()
        Recovery.prune(keep: 2)
        Recovery.flush()
        #expect(Recovery.recent().map(\.id) == [Self.take(4).id, Self.take(3).id])
    }

    @Test func aLatePartialSaveDoesNotReplaceTheFullOne() throws {
        let t = Self.take(5)
        t.saveAudio([Float](repeating: 0.1, count: 1000), done: true)
        t.saveAudio([Float](repeating: 0.1, count: 10))
        Recovery.flush()
        #expect(try Wav.readMono16k(t.audioURL).count == 1000)
    }

    @Test func findsAnInterruptedRecording() {
        let t = Self.take(6)
        t.begin()
        t.saveAudio([Float](repeating: 0.1, count: 100))
        Recovery.flush()
        #expect(Recovery.interrupted()?.id == t.id)
        #expect(Recovery.interrupted() == nil)
    }

    @Test func aStoppedRecordingIsNotInterrupted() {
        let t = Self.take(7)
        t.begin()
        t.saveAudio([Float](repeating: 0.1, count: 100), done: true)
        Recovery.flush()
        #expect(Recovery.interrupted() == nil)
    }

    @Test func movesAnOldLastRecordingIn() throws {
        try FileManager.default.createDirectory(at: Recovery.directory, withIntermediateDirectories: true)
        try Wav.write16k([Float](repeating: 0.1, count: 500), to: Recovery.audioURL)
        try "old".write(to: Recovery.textURL, atomically: true, encoding: .utf8)
        Recovery.migrate()
        let moved = try #require(Recovery.recent().first)
        #expect(moved.text == "old")
        let mode = try FileManager.default.attributesOfItem(atPath: moved.audioURL.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        #expect(try Wav.readMono16k(moved.audioURL).count == 500)
        #expect(Recovery.lastText == "old")
        #expect(try Wav.readMono16k(Recovery.audioURL).count == 500)
        Recovery.migrate()  // nothing left to move
        #expect(Recovery.recent().count == 1)
    }

    @Test func noTextForAPrunedRecording() {
        let t = Self.take(10)
        t.saveAudio([0.1], done: true)
        t.delete()
        t.saveText("late")
        Recovery.flush()
        #expect(!FileManager.default.fileExists(atPath: t.textURL.path))
    }

    /// Audio that grows and can be cut back, like `Recorder` while recording.
    final class Growing {
        var pcm: [Float] = []
        var read = 0
        var audio: LiveAudio {
            LiveAudio(count: { self.pcm.count }, read: {
                let out = Array(self.pcm[$0.clamped(to: 0..<self.pcm.count)])
                self.read += out.count
                return out
            })
        }
    }

    static func speech(_ seconds: Double, seed: UInt64) -> [Float] {
        AudioTests.speech(seconds, talk: 0.3...2, pause: 0.1...1, seed: seed)
    }

    static func bytes(_ url: URL) throws -> Data { try Data(contentsOf: url) }

    static func written16k(_ pcm: [Float]) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hum-ref-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try Wav.write16k(pcm, to: url)
        return try Data(contentsOf: url)
    }

    /// `Wav.write16k` as it was before its header and samples were split out.
    static func oldWrite16k(_ pcm: [Float]) -> Data {
        let rate = UInt32(Recorder.targetRate)
        let dataBytes = UInt32(pcm.count * 2)
        var d = Data(capacity: 44 + Int(dataBytes))
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + dataBytes)
        d.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16)
        u16(1); u16(1); u32(rate); u32(rate * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(dataBytes)
        let samples = pcm.map { Int16(max(-1, min(1, $0)) * Float(Int16.max)).littleEndian }
        samples.withUnsafeBytes { d.append(contentsOf: $0) }
        return d
    }

    @Test func writesTheSameBytesAsBefore() throws {
        for pcm in [[], [0.5, -2, 2, -0.25], Self.speech(3, seed: 9)] as [[Float]] {
            #expect(try Self.written16k(pcm) == Self.oldWrite16k(pcm))
        }
    }

    @Test func checkpointsAppendOnlyTheNewAudio() throws {
        let t = Self.take(20), rec = Growing()
        t.begin()
        let all = Self.speech(12, seed: 1) + [1.5, -1.5]  // clipped as write16k clips
        for n in stride(from: 16_000, through: all.count, by: 16_000) + [all.count] {
            rec.pcm = Array(all[..<n])
            t.checkpoint(rec.audio)
        }
        Recovery.flush()
        #expect(rec.read == all.count)  // each sample read once
        // The checkpoint is a readable WAV of everything so far.
        #expect(try Self.bytes(t.partialURL) == Self.written16k(all))
        #expect(try Wav.readMono16k(t.partialURL).count == all.count)
        #expect(Recovery.recent().isEmpty)
        t.saveAudio(all, done: true)
        Recovery.flush()
        #expect(try Self.bytes(t.audioURL) == Self.written16k(all))
        #expect(!FileManager.default.fileExists(atPath: t.partialURL.path))
        #expect(!FileManager.default.fileExists(atPath: Recovery.markerURL.path))
        #expect(Recovery.recent().map(\.id) == [t.id])
        #expect(try Wav.readMono16k(Recovery.audioURL).count == all.count)
    }

    @Test func aRewindTruncatesTheCheckpoint() throws {
        let t = Self.take(21), rec = Growing()
        t.begin()
        rec.pcm = Self.speech(10, seed: 2)
        t.checkpoint(rec.audio)
        // Cut back 6..9 s: what came after moves up, as `Recorder.remove` does.
        rec.pcm.removeSubrange(96_000..<144_000)
        t.rewind(to: 96_000)
        rec.pcm += Self.speech(4, seed: 3)
        t.checkpoint(rec.audio)
        // A rewind past everything checkpointed so far leaves it be.
        t.rewind(to: rec.pcm.count + 10)
        Recovery.flush()
        #expect(try Self.bytes(t.partialURL) == Self.written16k(rec.pcm))
        t.saveAudio(rec.pcm, done: true)
        Recovery.flush()
        #expect(try Self.bytes(t.audioURL) == Self.written16k(rec.pcm))
    }

    /// A rewind lets the saved text go (it may hold words taken back), and
    /// last.txt goes back to the newest text left until it is saved again.
    @Test func aRewindLetsTheSavedTextGo() throws {
        let a = Self.take(30), b = Self.take(31)
        a.saveAudio([Float](repeating: 0.1, count: 16_000), done: true)
        a.saveText("first")
        let rec = Growing()
        b.begin()
        rec.pcm = Self.speech(1, seed: 4)
        b.checkpoint(rec.audio)
        b.saveText("we could keep both")
        Recovery.flush()
        #expect(Recovery.lastText == "we could keep both")
        b.rewind(to: 8_000)
        Recovery.flush()
        #expect(b.text == nil)
        #expect(Recovery.lastText == "first")
        b.saveText("we could keep one")
        Recovery.flush()
        #expect(Recovery.lastText == "we could keep one")
    }

    @Test func aCrashLeavesARecoverableRecording() throws {
        let t = Self.take(22), rec = Growing()
        t.begin()
        rec.pcm = Self.speech(5, seed: 4)
        t.checkpoint(rec.audio)
        t.saveText("so far")
        Recovery.flush()
        // Died mid-append: a sample and a half past what the header says.
        let file = try FileHandle(forWritingTo: t.partialURL)
        try file.seekToEnd()
        try file.write(contentsOf: Data([1, 2, 3]))
        try file.close()
        let recovered = try #require(Recovery.interrupted())
        #expect(recovered.id == t.id)
        #expect(recovered.text == "so far")
        #expect(!FileManager.default.fileExists(atPath: t.partialURL.path))
        let back = try Wav.readMono16k(t.audioURL)
        #expect(back.count == rec.pcm.count + 1)
        // The header covers every whole sample; the half one is dropped.
        let expected = try Wav.header16k(samples: rec.pcm.count + 1) + Self.written16k(rec.pcm).dropFirst(44) + Data([1, 2])
        #expect(try Self.bytes(t.audioURL) == expected)
        #expect(Recovery.recent().map(\.id) == [t.id])
        #expect(try Wav.readMono16k(Recovery.audioURL).count == back.count)
        #expect(Recovery.interrupted() == nil)
    }

    @Test func pruneSkipsTheRecordingInProgress() {
        for n in 30...32 { Self.take(n).saveAudio([0.1], done: true) }
        let current = Self.take(29)  // sorts oldest
        current.begin()
        current.saveAudio([0.1, 0.2])  // a checkpoint of all so far
        current.saveText("so far")
        Recovery.flush()
        Recovery.prune(keep: 1)
        Recovery.flush()
        #expect(Recovery.recent().map(\.id) == [Self.take(32).id])
        #expect(FileManager.default.fileExists(atPath: current.partialURL.path))
        #expect(FileManager.default.fileExists(atPath: current.textURL.path))
        current.saveAudio([0.1, 0.2], done: true)
        Recovery.flush()
        Recovery.prune(keep: 1)
        Recovery.flush()
        #expect(Recovery.recent().map(\.id) == [Self.take(32).id])
    }

    @Test func aDiscardDeletesTheCheckpoint() {
        let t = Self.take(23), rec = Growing()
        t.begin()
        rec.pcm = Self.speech(2, seed: 5)
        t.checkpoint(rec.audio)
        t.delete()
        // A piece that finished decoding after the discard checkpoints nothing.
        rec.pcm += Self.speech(1, seed: 6)
        t.checkpoint(rec.audio)
        t.saveText("late")
        Recovery.flush()
        for url in [t.partialURL, t.audioURL, t.textURL, Recovery.markerURL] {
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
        #expect(Recovery.interrupted() == nil)
    }

    /// Cancelled recordings are stopped `done` like any other: kept whole.
    @Test func aCancelledRecordingKeepsItsAudio() throws {
        let t = Self.take(24), rec = Growing()
        t.begin()
        rec.pcm = Self.speech(3, seed: 7)
        t.checkpoint(rec.audio)
        rec.pcm += Self.speech(1, seed: 8)
        t.saveAudio(rec.pcm, done: true)
        // A checkpoint queued behind the stop does not bring the partial back.
        t.checkpoint(rec.audio)
        Recovery.flush()
        #expect(try Self.bytes(t.audioURL) == Self.written16k(rec.pcm))
        #expect(!FileManager.default.fileExists(atPath: t.partialURL.path))
        #expect(Recovery.interrupted() == nil)
    }

    @Test func neverOverwritesAnOldLastRecording() throws {
        try FileManager.default.createDirectory(at: Recovery.directory, withIntermediateDirectories: true)
        try Wav.write16k([Float](repeating: 0.1, count: 500), to: Recovery.audioURL)
        Self.take(9).saveAudio([0.1], done: true)
        Recovery.flush()
        #expect(try Wav.readMono16k(Recovery.audioURL).count == 500)
    }
}
