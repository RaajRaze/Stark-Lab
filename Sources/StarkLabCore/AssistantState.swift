/// What the assistant is doing right now. Every visual in the app derives from this.
public enum AssistantState: String, CaseIterable, Sendable, Identifiable {
    case idle
    case listening
    case thinking
    case speaking

    public var id: String { rawValue }

    public var title: String { rawValue.uppercased() }

    public var caption: String {
        switch self {
        case .idle: "Standing by"
        case .listening: "Receiving input"
        case .thinking: "Processing request"
        case .speaking: "Delivering response"
        }
    }
}
