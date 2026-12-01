/// Says replies aloud. The app supplies the macOS version; tests supply a fake.
@MainActor
public protocol SpeechOutput: AnyObject {
    /// Returns when the text has been delivered, or when `stop()` is called.
    func speak(_ text: String) async
    func stop()
}

/// Captures one spoken sentence at a time.
@MainActor
public protocol SpeechInput: AnyObject {
    /// Records until the speaker pauses or `finish()` is called, then returns
    /// what was heard. The result is empty if nothing was said.
    func listen(onPartial: @escaping @MainActor (String) -> Void) async throws -> String
    /// Stops recording; `listen` returns what it has heard.
    func finish()
    /// Abandons recording; `listen` throws and the words are discarded.
    func cancel()
}

/// Silent delivery: just waits about as long as saying the text would take.
@MainActor
public final class TimedSpeechOutput: SpeechOutput {
    private let duration: @Sendable (String) -> Duration
    private var wait: Task<Void, Never>?

    public init(duration: @escaping @Sendable (String) -> Duration = TimedSpeechOutput.estimatedDuration) {
        self.duration = duration
    }

    public nonisolated static func estimatedDuration(for text: String) -> Duration {
        .seconds(min(max(Double(text.count) * 0.045, 1.5), 8))
    }

    public func speak(_ text: String) async {
        stop()
        let length = duration(text)
        let task = Task { _ = try? await Task.sleep(for: length) }
        wait = task
        await task.value
    }

    public func stop() {
        wait?.cancel()
        wait = nil
    }
}
