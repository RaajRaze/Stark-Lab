import Foundation

/// A timer or an alarm that STARK is keeping.
public struct StarkTimer: Equatable, Sendable, Codable, Identifiable {
    public enum Kind: String, Sendable, Codable {
        case timer
        case alarm
    }

    public let id: UUID
    public let kind: Kind
    public let label: String?
    public let fireDate: Date
    public let createdAt: Date

    public init(id: UUID = UUID(), kind: Kind, label: String?, fireDate: Date, createdAt: Date = Date()) {
        self.id = id
        self.kind = kind
        self.label = label
        self.fireDate = fireDate
        self.createdAt = createdAt
    }
}

/// What was asked about timers and alarms.
public enum TimerAction: Equatable, Sendable {
    case start(seconds: Int, label: String?)
    /// "Set a timer" with no length.
    case needsDuration
    case alarm(ReminderTime, label: String?)
    /// "Set an alarm" with no time.
    case needsAlarmTime
    case list
    /// `all` cancels every timer or alarm of that kind; otherwise `label` picks one.
    case cancel(kind: StarkTimer.Kind?, label: String?, all: Bool)
    /// Stop whatever is ringing.
    case silence
}

/// How timers and alarms are put into words, for replies and for speaking.
public enum TimerWords {
    /// "10 minutes", "1 hour 5 minutes", "45 seconds".
    public static func duration(_ total: Int) -> String {
        func unit(_ count: Int, _ name: String) -> String { "\(count) \(name)\(count == 1 ? "" : "s")" }
        let seconds = max(total, 0)
        if seconds < 60 { return unit(seconds, "second") }
        if seconds < 3600 {
            let minutes = seconds / 60
            let rest = seconds % 60
            // Seconds only matter for short waits.
            return minutes < 10 && rest > 0 ? "\(unit(minutes, "minute")) \(unit(rest, "second"))" : unit(minutes, "minute")
        }
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        return minutes == 0 ? unit(hours, "hour") : "\(unit(hours, "hour")) \(unit(minutes, "minute"))"
    }

    /// "7:00 am", "6:30 pm".
    public static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let hour = parts.hour ?? 0
        let shown = hour % 12 == 0 ? 12 : hour % 12
        return String(format: "%d:%02d %@", shown, parts.minute ?? 0, hour < 12 ? "am" : "pm")
    }

    /// "today", "tomorrow", or the weekday.
    public static func day(of date: Date, from now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "tomorrow"
        }
        var style = Date.FormatStyle().weekday(.wide)
        style.calendar = calendar
        return date.formatted(style)
    }

    /// "Pasta timer" or "Timer".
    public static func titled(_ label: String?, _ noun: String) -> String {
        guard let label, !label.isEmpty else { return noun.capitalized }
        return "\(label.prefix(1).uppercased() + label.dropFirst()) \(noun)"
    }

    /// A short description for a list.
    public static func describe(_ timer: StarkTimer, now: Date, calendar: Calendar = .current) -> String {
        switch timer.kind {
        case .timer:
            let left = Int(timer.fireDate.timeIntervalSince(now).rounded(.up))
            return "\(titled(timer.label, "timer")), \(duration(max(left, 0))) left"
        case .alarm:
            return "\(titled(timer.label, "alarm")) for \(clock(timer.fireDate, calendar: calendar)) "
                + day(of: timer.fireDate, from: now, calendar: calendar)
        }
    }
}
