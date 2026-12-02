import Foundation

/// Things STARK can do to the Mac itself. Each is reversible and none touches the user's files.
/// Shutting down, restarting, logging out and putting the whole Mac to sleep are left out on
/// purpose: they would stop timers and could lose unsaved work.
public enum SystemAction: Equatable, Sendable {
    case appearance(AppearanceChange)
    case brightness(BrightnessChange)
    /// Do Not Disturb, run through two Shortcuts the user makes, because macOS has no public way
    /// to switch a Focus on directly.
    case focus(on: Bool)
    case lockScreen
    case sleepDisplay
    case screenshot
    case battery
}

public enum AppearanceChange: Equatable, Sendable {
    case dark
    case light
    case toggle
}

public enum BrightnessChange: Equatable, Sendable {
    case up
    case down
    /// A percentage, 0 to 100. STARK never sets it below `BrightnessLimits.lowestPercent`.
    case set(Int)
    case query
}

public enum BrightnessLimits {
    /// Lower than this, the screen is too dark to see how to put it back.
    public static let lowestPercent = 5
    public static let stepPercent = 10
}

/// What the battery is doing, read from `pmset -g batt`.
public struct BatteryStatus: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case discharging
        case charging
        case charged
        /// On the charger and not charging (for example, held at a limit).
        case pluggedIn
    }

    public let percent: Int
    public let state: State
    /// Minutes until empty or full, when macOS has an estimate.
    public let minutesRemaining: Int?

    public init(percent: Int, state: State, minutesRemaining: Int? = nil) {
        self.percent = percent
        self.state = state
        self.minutesRemaining = minutesRemaining
    }

    /// Nil when there is no battery (a desktop Mac) or the text isn't understood.
    public static func parse(_ text: String) -> BatteryStatus? {
        guard let line = text.split(separator: "\n").first(where: { $0.contains("%") }),
              let percentRange = line.range(of: #"\d{1,3}(?=%)"#, options: .regularExpression),
              let percent = Int(line[percentRange]) else { return nil }

        let lower = line.lowercased()
        let state: State
        if lower.contains("discharging") {
            state = .discharging
        } else if lower.contains("finishing charge") || lower.contains("charged") {
            state = lower.contains("not charging") ? .pluggedIn : .charged
        } else if lower.contains("not charging") {
            state = .pluggedIn
        } else if lower.contains("charging") {
            state = .charging
        } else {
            state = text.contains("AC Power") ? .pluggedIn : .discharging
        }

        var minutes: Int?
        if let timeRange = line.range(of: #"(\d+):(\d{2}) remaining"#, options: .regularExpression) {
            let parts = line[timeRange].split(separator: " ")[0].split(separator: ":").compactMap { Int($0) }
            if parts.count == 2 { minutes = parts[0] * 60 + parts[1] }
        }
        return BatteryStatus(percent: min(percent, 100), state: state, minutesRemaining: minutes)
    }

    /// "Battery is at 82 percent and charging."
    public var spoken: String {
        let head = "Battery is at \(percent) percent"
        let time = minutesRemaining.flatMap { $0 > 0 ? TimerWords.duration($0 * 60) : nil }
        switch state {
        case .discharging:
            return time.map { "\(head), with about \($0) left." } ?? "\(head) and not charging."
        case .charging:
            return time.map { "\(head) and charging, about \($0) until full." } ?? "\(head) and charging."
        case .charged:
            return "\(head) and fully charged."
        case .pluggedIn:
            return "\(head), plugged in and not charging."
        }
    }
}
