/// The seam where intelligence plugs in.
///
/// A later milestone adds a cloud AI implementation; nothing else in the app
/// needs to know which implementation is in use.
public protocol AssistantResponder: Sendable {
    /// Returns the reply to the latest user message in `history`.
    func reply(to history: [ConversationMessage]) async throws -> String

    /// The reply as it is written, so it can be shown and spoken before it is finished.
    /// Each element holds the whole text so far; the last one has `isComplete` set.
    /// The default delivers the finished reply in one piece.
    func replyStream(to history: [ConversationMessage]) -> AsyncThrowingStream<ReplyProgress, Error>

    /// Gets ready to answer soon, for example by loading a model. Never throws and
    /// does nothing by default.
    func prepare() async
}

/// How much of a reply exists so far.
public struct ReplyProgress: Equatable, Sendable {
    /// The whole reply so far, not just what is new.
    public var text: String
    /// True for the last element of a stream.
    public var isComplete: Bool
    /// True if the reply invites an answer, such as a real answer to a question or a question
    /// back. After a spoken exchange, STARK then listens briefly for a follow-up.
    public var expectsFollowUp: Bool
    /// Which model is replying, when there was a choice. Shown, never spoken.
    public var answeredBy: Answerer?
    /// Set when what is said aloud differs from what is shown. Empty says nothing. It is spoken
    /// only once the reply is complete.
    public var spoken: String?

    public init(
        text: String, isComplete: Bool, expectsFollowUp: Bool = false, answeredBy: Answerer? = nil,
        spoken: String? = nil
    ) {
        self.text = text
        self.isComplete = isComplete
        self.expectsFollowUp = expectsFollowUp
        self.answeredBy = answeredBy
        self.spoken = spoken
    }
}

extension AssistantResponder {
    public func replyStream(to history: [ConversationMessage]) -> AsyncThrowingStream<ReplyProgress, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let text = try await reply(to: history)
                    continuation.yield(ReplyProgress(text: text, isComplete: true))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func prepare() async {}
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
