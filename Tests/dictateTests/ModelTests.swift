import AppKit
import Foundation
import Testing
@testable import dictate

/// With the real model: speech made by the system voice, decoded whole and
/// as a recording is (arriving while pieces are cut and decoded), must give
/// the same text. Slow and needs the model, so it runs only with
/// DICTATE_MODEL_TESTS=1 or when asked for by name:
/// `swift test --filter ModelTests`.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["DICTATE_MODEL_TESTS"] != nil
                || CommandLine.arguments.contains { $0.contains("ModelTests") }))
struct ModelTests {
    static let passage = """
        This morning, I went to the library and picked up three books on computer science. The first one was about \
        how to build a reliable program. The second explained why it is important to measure performance before \
        making changes. The third book had a bright green cover and several diagrams. After lunch, I sat down at my \
        desk, opened my notebook, and wrote a list of the things I wanted to remember. Later that evening I called my \
        sister, and we talked about her new job at the hospital, the long commute, and the small apartment she found \
        near the river. She said the rent is twelve hundred dollars a month, which seemed fair to both of us. We also \
        talked about the trip we are planning for the spring, the cabin by the lake, and whether the old car would \
        make it up the mountain road. Before bed I read two chapters of the green book and set an alarm for six thirty.
        """

    @MainActor
    static func speak(_ text: String) async throws -> [Float] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".aiff")
        defer { try? FileManager.default.removeItem(at: url) }
        let voice = NSSpeechSynthesizer()
        #expect(voice.startSpeaking(text, to: url))
        for _ in 0..<1200 where voice.isSpeaking { try await Task.sleep(for: .milliseconds(100)) }
        return try Wav.readMono16k(url)
    }

    static func decode(_ start: (@escaping (Result<String, Error>) -> Void) -> Void) async -> String {
        await withCheckedContinuation { done in
            start { result in done.resume(returning: (try? result.get()) ?? "error: \(result)") }
        }
    }

    @Test func liveDecodeMatchesWholeDecode() async throws {
        let pcm = try await Self.speak(Self.passage)
        #expect(pcm.count > 35 * 16_000, "long enough to need a cut")
        let transcriber = Transcriber(config: Config())
        let whole = await Self.decode { transcriber.transcribe(pcm, completion: $0) }
        #expect(!whole.isEmpty && !whole.hasPrefix("error"))

        // Played in at four times real time; cuts depend only on the audio.
        let t0 = Date()
        let arrived = { min(pcm.count, Int(Date().timeIntervalSince(t0) * 4 * Recorder.targetRate)) }
        let live = transcriber.begin(LiveAudio(count: arrived, read: { Array(pcm[$0.clamped(to: 0..<arrived())]) }))
        while arrived() < pcm.count { try await Task.sleep(for: .milliseconds(200)) }
        let streamed = await Self.decode { live.finish(pcm, completion: $0) }
        #expect(streamed == whole)
        transcriber.unloadSync()
    }
}
