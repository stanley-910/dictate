import Testing
@testable import dictate

/// When the idle model may be unloaded (`ModelLifecycle`).
struct LifecycleTests {
    static func idle(after: Double = 300) -> ModelLifecycle {
        var l = ModelLifecycle()
        l.unloadAfter = after
        return l
    }

    /// The generation a step scheduled, or nil when it scheduled nothing.
    static func scheduled(_ action: ModelLifecycle.Action) -> Int? {
        if case .schedule(let g, _) = action { return g }
        return nil
    }

    @Test func theLastReleaseSchedulesTheUnload() {
        var l = Self.idle()
        #expect(l.hold() == .none)
        #expect(l.hold() == .none)
        #expect(l.release() == .none)  // one still holds it
        let action = l.release()
        #expect(action == .schedule(generation: l.generation, after: 300))
        #expect(l.fire(l.generation))
    }

    @Test func aStaleFireDoesNothing() {
        var l = Self.idle()
        _ = l.hold()
        let first = Self.scheduled(l.release())
        _ = l.hold()  // the next recording starts
        let second = Self.scheduled(l.release())
        #expect(first != nil && second != nil && first != second)
        #expect(!l.fire(first!))
        #expect(l.fire(second!))
    }

    @Test func aFireWhileHeldDoesNothing() {
        var l = Self.idle()
        let g = Self.scheduled(l.loaded())  // preloaded with nothing holding it
        #expect(g != nil)
        _ = l.hold()
        #expect(!l.fire(g!))
        #expect(!l.fire(l.generation))
    }

    @Test func loadedWhileHeldIsNotIdle() {
        var l = Self.idle()
        _ = l.hold()
        #expect(l.loaded() == .none)
    }

    @Test func pressureUnloadsOnlyWhenIdle() {
        var l = Self.idle()
        #expect(l.pressure())
        _ = l.hold()
        #expect(!l.pressure())
        _ = l.release()
        #expect(l.pressure())
    }

    @Test func zeroSecondsNeverUnloads() {
        var l = Self.idle(after: 0)
        _ = l.hold()
        #expect(l.release() == .none)
        #expect(l.loaded() == .none)
    }

    @Test func unbalancedReleaseStaysAtZero() {
        var l = Self.idle()
        _ = l.release()
        #expect(l.holds == 0)
        _ = l.hold()
        #expect(l.holds == 1)
        #expect(!l.pressure())
    }

    /// A recording and a retranscribe (or the last recording's decode)
    /// overlap: the model stays until both are done.
    @Test func overlappingJobsKeepTheModel() {
        var l = Self.idle()
        _ = l.hold()  // recording
        _ = l.hold()  // decode of the one before
        let early = l.generation
        #expect(l.release() == .none)  // decode done, still recording
        #expect(!l.fire(early))
        #expect(!l.pressure())
        let g = Self.scheduled(l.release())
        #expect(g != nil && l.fire(g!))
    }

    /// A model path change while busy goes through the queue (`Transcriber.config`),
    /// not the lifecycle: holds and the pending generation are untouched.
    @Test func reloadWhileBusyKeepsTheHolds() {
        let transcriber = Transcriber(config: Config())
        transcriber.hold()
        var config = Config()
        config.model = "/nonexistent/other-model.gguf"
        transcriber.config = config
        #expect(!transcriber.isLoaded)
        #expect(transcriber.config.modelURL.path == "/nonexistent/other-model.gguf")
        transcriber.release()
        transcriber.unloadSync()
    }
}
