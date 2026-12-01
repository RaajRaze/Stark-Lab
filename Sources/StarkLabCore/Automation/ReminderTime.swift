import Foundation

/// When a reminder should alert. Only a few clear forms are understood; anything
/// else stays in the reminder's wording and no alert is set, which STARK says.
public enum ReminderTime: Equatable, Sendable {
    /// "in 10 minutes"
    case after(seconds: Int)
    /// "at 6 pm", "tomorrow at 9:30". `isAfternoon` is nil if not said.
    case clock(hour: Int, minute: Int, isAfternoon: Bool?, tomorrow: Bool)

    /// The moment meant, looking forward from `now`. Nil if it has passed.
    public func date(from now: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .after(let seconds):
            return now.addingTimeInterval(TimeInterval(seconds))
        case .clock(let hour, let minute, let isAfternoon, let tomorrow):
            let hours: [Int] = switch isAfternoon {
            case true?: [hour % 12 + 12]
            case false?: [hour % 12]
            // Not said: "12" means noon; 1–11 could be either half of the day.
            case nil: (1...11).contains(hour) ? [hour, hour + 12] : [hour]
            }
            guard let day = calendar.date(byAdding: .day, value: tomorrow ? 1 : 0, to: now) else {
                return nil
            }
            func moments(on day: Date) -> [Date] {
                hours.compactMap { calendar.date(bySettingHour: $0, minute: minute, second: 0, of: day) }
            }
            if tomorrow {
                // With no am or pm, assume daytime: 7 to 11 is morning, 1 to 6 afternoon.
                if isAfternoon == nil, (1...6).contains(hour) { return moments(on: day).last }
                return moments(on: day).first
            }
            if let soon = moments(on: day).filter({ $0 > now }).min() { return soon }
            // Already passed today, so the next day.
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            return moments(on: next).min()
        }
    }

    /// Takes a time off the end (or, for "tomorrow …", the start) of a reminder.
    static func extract(from words: Words) -> (title: Words, time: ReminderTime?) {
        // "in 10 minutes"
        if words.count >= 4 {
            let tail = Array(words.lower.suffix(3))
            if tail[0] == "in", let amount = number(tail[1]), let unit = secondsPer(tail[2]),
               let title = words.before([tail.joined(separator: " ")]) {
                return (title, .after(seconds: amount * unit))
            }
        }

        // "... [today|tomorrow] at 6 [30] [pm] [today|tomorrow]"
        var rest = words
        var tomorrow = false
        func takeDay() {
            for day in ["today", "tomorrow", "tonight"] {
                if let shorter = rest.before([day]) {
                    rest = shorter
                    tomorrow = tomorrow || day == "tomorrow"
                }
            }
        }
        takeDay()
        if let (title, timeWords) = rest.split(at: "at", last: true),
           let clock = parseClock(timeWords.lower) {
            rest = title
            takeDay()
            return (rest, .clock(hour: clock.hour, minute: clock.minute,
                                 isAfternoon: clock.isAfternoon, tomorrow: tomorrow))
        }
        // A day with no time stays in the wording, and no alert is set.
        return (words, nil)
    }

    private static func parseClock(_ words: [String]) -> (hour: Int, minute: Int, isAfternoon: Bool?)? {
        var text = words.joined().replacingOccurrences(of: ".", with: "")
        var isAfternoon: Bool?
        for (suffix, afternoon) in [("am", false), ("pm", true)] where text.hasSuffix(suffix) {
            text.removeLast(2)
            isAfternoon = afternoon
        }
        text = text.replacingOccurrences(of: "o'clock", with: "")
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        let hourText: Substring
        let minuteText: Substring
        if parts.count == 2 {
            (hourText, minuteText) = (parts[0], parts[1])
        } else if parts.count == 1, text.count >= 3 {
            (hourText, minuteText) = (parts[0].dropLast(2), parts[0].suffix(2))
        } else {
            (hourText, minuteText) = (parts.first ?? "", "0")
        }
        guard let hour = Int(hourText), let minute = Int(minuteText),
              (0...23).contains(hour), (0...59).contains(minute),
              isAfternoon == nil || (1...12).contains(hour) else { return nil }
        return (hour, minute, isAfternoon)
    }

    private static func number(_ word: String) -> Int? {
        let named = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
                     "ten": 10, "fifteen": 15, "twenty": 20, "thirty": 30]
        return named[word] ?? Int(word).flatMap { (1...1000).contains($0) ? $0 : nil }
    }

    private static func secondsPer(_ unit: String) -> Int? {
        switch unit {
        case "minute", "minutes", "min", "mins": 60
        case "hour", "hours": 3600
        case "day", "days": 86_400
        default: nil
        }
    }
}
