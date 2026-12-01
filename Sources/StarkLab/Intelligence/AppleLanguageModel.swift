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
        // Checked every time: Apple Intelligence can be switched on or off.
        let status = IntelligenceStatus.current()
        guard status == .ready else { throw LanguageModelError.unavailable(status.explanation) }

        // A fresh session per message, so the app's conversation is the only
        // memory. Clearing it really does make the model forget.
        let session = LanguageModelSession(transcript: Self.transcript(instructions, context.earlier))
        do {
            let response = try await session.respond(
                to: context.prompt,
                options: GenerationOptions(maximumResponseTokens: Self.maximumReplyTokens))
            return response.content
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize: throw LanguageModelError.tooLong
            case .guardrailViolation, .refusal: throw LanguageModelError.declined
            default: throw error
            }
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
