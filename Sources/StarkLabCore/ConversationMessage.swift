import Foundation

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

    public init(role: Role, text: String, id: UUID = UUID(), timestamp: Date = Date()) {
        self.id = id
        self.role = role
        self.text = text
        self.timestamp = timestamp
    }
}
