/// One earlier question and the reply it got.
public struct ConversationExchange: Equatable, Sendable {
    public let user: String
    public let assistant: String

    public init(user: String, assistant: String) {
        self.user = user
        self.assistant = assistant
    }
}

/// What a language model is given: the new message, plus as much recent
/// conversation as fits.
public struct ConversationContext: Equatable, Sendable {
    /// Oldest first.
    public let earlier: [ConversationExchange]
    public let prompt: String

    /// Roughly 1,500 tokens. The on-device model's working memory is small, and
    /// it must also hold the instructions, the new message and the reply.
    public static let defaultCharacterBudget = 6000

    public init(earlier: [ConversationExchange], prompt: String) {
        self.earlier = earlier
        self.prompt = prompt
    }

    /// Nil unless the newest message is from the user.
    ///
    /// Only completed exchanges are kept. That leaves out the greeting, app
    /// notices and messages that were stopped before a reply arrived.
    public init?(history: [ConversationMessage], characterBudget: Int = Self.defaultCharacterBudget) {
        guard let latest = history.last, latest.role == .user else { return nil }

        var exchanges: [ConversationExchange] = []
        var question: String?
        for message in history.dropLast() {
            switch message.role {
            case .user:
                question = message.text
            case .assistant:
                if let asked = question {
                    exchanges.append(ConversationExchange(user: asked, assistant: message.text))
                }
                question = nil
            case .system:
                question = nil
            }
        }

        // Keep the newest exchanges, with no gaps.
        var remaining = characterBudget
        var kept: [ConversationExchange] = []
        for exchange in exchanges.reversed() {
            remaining -= exchange.user.count + exchange.assistant.count
            if remaining < 0 { break }
            kept.append(exchange)
        }
        self.init(earlier: kept.reversed(), prompt: latest.text)
    }
}
