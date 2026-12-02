import Foundation

/// The only things the app tells the 3D reactor page. Each one becomes a fixed line of script made
/// from a state name or a clamped number, never from text the user or the model wrote, so nothing
/// that was said can ever end up in the page's code.
///
/// The names match `Reactor3D/src/params.js`, and `Reactor3DCommandTests` checks them.
public enum Reactor3DCommand: Equatable, Sendable {
    case state(AssistantState)
    /// The voice level from 0 to 1, or nil to go back to the page's own estimate.
    case level(Double?)
    case pulse(Double)
    case active(Bool)

    public var script: String {
        switch self {
        case .state(let state): "STARK.setState(\"\(state.rawValue)\")"
        case .level(let value?): "STARK.setLevel(\(Self.number(value)))"
        case .level(nil): "STARK.clearLevel()"
        case .pulse(let strength): "STARK.pulse(\(Self.number(strength)))"
        case .active(let on): "STARK.setActive(\(on ? "true" : "false"))"
        }
    }

    /// A number from 0 to 1 with a point (never a comma, whatever the Mac's language), or 0 if it isn't one.
    static func number(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        return String(format: "%.3f", min(max(value, 0), 1))
    }

    /// True for exactly the lines this type can produce.
    public static func isAllowed(_ script: String) -> Bool {
        script.range(
            of: #"^STARK\.(setState\("(idle|listening|thinking|speaking)"\)|setLevel\([01](\.\d{3})?\)|clearLevel\(\)|pulse\([01](\.\d{3})?\)|setActive\((true|false)\))$"#,
            options: .regularExpression) != nil
    }
}
