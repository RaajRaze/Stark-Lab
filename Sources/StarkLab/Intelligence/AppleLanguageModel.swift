import FoundationModels
import StarkLabCore

/// Apple's language model, which is built into macOS and runs on this Mac.
/// It needs no API key and nothing is sent over the network by this app.
struct AppleLanguageModel: LanguageModel {
    private static let maximumReplyTokens = 400

    func generate(instructions: String, context: ConversationContext) async throws -> String {
        guard #available(macOS 26.0, *) else {
            throw LanguageModelError.unavailable("The on-device model needs macOS 26 or later.")
        }
        try Self.requireReady()

        // A fresh session per message, so the app's conversation is the only
        // memory. Clearing it really does make the model forget.
        let session = LanguageModelSession(transcript: Self.transcript(instructions, context.earlier))
        do {
            let response = try await session.respond(
                to: context.prompt,
                options: GenerationOptions(maximumResponseTokens: Self.maximumReplyTokens))
            return response.content
        } catch let error as LanguageModelSession.GenerationError {
            throw Self.translated(error)
        }
    }

    /// The reply as the model writes it, so the first sentence can be spoken early.
    func stream(instructions: String, context: ConversationContext) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                guard #available(macOS 26.0, *) else {
                    continuation.finish(throwing: LanguageModelError.unavailable(
                        "The on-device model needs macOS 26 or later."))
                    return
                }
                do {
                    try Self.requireReady()
                    let session = LanguageModelSession(
                        transcript: Self.transcript(instructions, context.earlier))
                    let snapshots = session.streamResponse(
                        to: context.prompt,
                        options: GenerationOptions(maximumResponseTokens: Self.maximumReplyTokens))
                    for try await snapshot in snapshots {
                        continuation.yield(snapshot.content)
                    }
                    continuation.finish()
                } catch let error as LanguageModelSession.GenerationError {
                    continuation.finish(throwing: Self.translated(error))
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Loads the model ahead of the question; the first answer after a quiet spell
    /// otherwise waits for it to load. Costs nothing if it is already loaded.
    func prepare(instructions: String) async {
        guard #available(macOS 26.0, *), IntelligenceStatus.current() == .ready else { return }
        LanguageModelSession(instructions: instructions).prewarm()
    }

    /// Checked every time: Apple Intelligence can be switched on or off.
    private static func requireReady() throws {
        let status = IntelligenceStatus.current()
        guard status == .ready else { throw LanguageModelError.unavailable(status.explanation) }
    }

    @available(macOS 26.0, *)
    private static func translated(_ error: LanguageModelSession.GenerationError) -> Error {
        switch error {
        case .exceededContextWindowSize: LanguageModelError.tooLong
        case .guardrailViolation, .refusal: LanguageModelError.declined
        default: error
        }
    }

    @available(macOS 26.0, *)
    private static func transcript(
        _ instructions: String, _ earlier: [ConversationExchange]
    ) -> Transcript {
        func text(_ content: String) -> [Transcript.Segment] {
            [.text(Transcript.TextSegment(content: content))]
        }
        var entries: [Transcript.Entry] = [
            .instructions(Transcript.Instructions(segments: text(instructions), toolDefinitions: []))
        ]
        for exchange in earlier {
            entries.append(.prompt(Transcript.Prompt(segments: text(exchange.user))))
            entries.append(.response(Transcript.Response(assetIDs: [], segments: text(exchange.assistant))))
        }
        return Transcript(entries: entries)
    }
}
