import Foundation

/// Who answered a question that went to a model.
public enum Answerer: String, Sendable, Equatable {
    case apple
    case chatGPT
}

public struct ConversationMessage: Identifiable, Equatable, Sendable {
    public enum Role: Sendable, Equatable {
        case user
        case assistant
        /// Notices from the app itself, e.g. a failed request.
        case system
    }

    public let id: UUID
    public let role: Role
    public let text: String
    public let timestamp: Date
    /// Set on a model's reply when there was a choice of model.
    public let answeredBy: Answerer?

    public init(
        role: Role, text: String, id: UUID = UUID(), timestamp: Date = Date(), answeredBy: Answerer? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.timestamp = timestamp
        self.answeredBy = answeredBy
    }

    /// Which model gave STARK's newest reply. Nil if that reply wasn't a model's (a command, a
    /// weather report), or there was no choice of model.
    public static func newestAnswerer(in messages: [ConversationMessage]) -> Answerer? {
        messages.last { $0.role == .assistant }?.answeredBy
    }
}
