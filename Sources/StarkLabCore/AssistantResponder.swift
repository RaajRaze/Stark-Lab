/// The seam where intelligence plugs in.
///
/// A later milestone adds a cloud AI implementation; nothing else in the app
/// needs to know which implementation is in use.
public protocol AssistantResponder: Sendable {
    /// Returns the reply to the latest user message in `history`.
    func reply(to history: [ConversationMessage]) async throws -> String
}

/// Stand-in for the AI. It makes no network calls and says so plainly.
public struct OfflineResponder: AssistantResponder {
    private let latency: Duration

    public init(latency: Duration = .seconds(1.6)) {
        self.latency = latency
    }

    public func reply(to history: [ConversationMessage]) async throws -> String {
        try await Task.sleep(for: latency)
        return "I can't answer that because no AI is connected. "
            + "I can open your apps. For example, say or type “open Google Chrome”."
    }
}
