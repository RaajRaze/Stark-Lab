import Foundation

/// Understands "set a timer for 10 minutes", "wake me up at 7", "cancel the pasta timer",
/// "how long is left" and "stop". The sentence must begin with one of these forms.
extension ActionParser {
    private static let startVerbs: Set<String> = [
        "set", "start", "create", "begin", "make", "add", "run", "timer", "another", "countdown",
    ]
    private static let fillers: Set<String> = [
        "a", "an", "the", "me", "my", "new", "another", "for", "of", "to", "called", "named",
        "labelled", "labeled", "please", "on", "up", "that", "is", "it", "now", "at",
    ]
    private static let cancelVerbs: Set<String> = ["cancel", "delete", "remove", "clear", "kill", "end", "abort"]
    private static let silencePhrases = [
        "stop", "stop it", "stop the alarm", "stop the timer", "stop alarm", "stop timer",
        "silence", "silence it", "silence the alarm", "silence the timer", "dismiss", "dismiss it",
        "dismiss the alarm", "dismiss the timer", "turn off the alarm", "switch off the alarm",
        "turn it off", "that's enough", "thats enough", "shut up",
    ]
    private static let listStarts = [
        "how long", "how much time", "what timers", "what alarms", "what timer", "what alarm", "list",
        "show", "do i have", "are there", "any", "is there", "check", "when is", "when does",
    ]

    func timer(_ words: Words) -> AssistantAction? {
        if words.isAny(of: Self.silencePhrases) { return .timer(.silence) }
        if let manage = manageTimers(words) { return .timer(manage) }

        let tokens = words.lower
        guard let first = tokens.first, !tokens.contains("reminder"), !tokens.contains("remind") else { return nil }
        if tokens.contains(where: { $0 == "alarm" || $0 == "alarms" }) || words.phrase.hasPrefix("wake me") {
            guard ["set", "create", "make", "add", "wake", "alarm", "another", "start"].contains(first) else { return nil }
            return .timer(alarm(words))
        }
        guard Self.startVerbs.contains(first), tokens.contains("timer") || tokens.contains("countdown") else { return nil }
        return .timer(startTimer(words))
    }

    // MARK: - Starting

    private func startTimer(_ words: Words) -> TimerAction {
        var tokens = words.lower
        if let index = tokens.firstIndex(where: { $0 == "timer" || $0 == "countdown" }) { tokens.remove(at: index) }
        // Drop the opening verb and its small words.
        while let head = tokens.first, Self.startVerbs.contains(head) || ["me", "a", "an", "the", "new"].contains(head) {
            // "a" can begin a duration ("a minute"), so keep it when a unit follows.
            if ["a", "an"].contains(head), tokens.count > 1, DurationParser.first(in: Array(tokens.prefix(2))) != nil { break }
            tokens.removeFirst()
        }

        if let found = DurationParser.first(in: tokens) {
            let around = Array(tokens[..<found.range.lowerBound]) + Array(tokens[found.range.upperBound...])
            return .start(seconds: found.seconds, label: Self.label(from: around))
        }
        // "set a timer for 10": a bare number means minutes.
        if let index = tokens.firstIndex(where: { Double($0) != nil }), let minutes = Double(tokens[index]), minutes > 0 {
            var rest = tokens
            rest.remove(at: index)
            return .start(seconds: Int((minutes * 60).rounded()), label: Self.label(from: rest))
        }
        return .needsDuration
    }

    /// What is left over once the duration is taken out: "for pasta" gives "pasta".
    private static func label(from tokens: [String]) -> String? {
        var rest = tokens
        while let head = rest.first, fillers.contains(head) { rest.removeFirst() }
        while let tail = rest.last, fillers.contains(tail) { rest.removeLast() }
        let label = rest.joined(separator: " ")
        return label.isEmpty || label.count > 40 ? nil : label
    }

    // MARK: - Alarms

    private func alarm(_ words: Words) -> TimerAction {
        var tokens = words.lower
        // "... called gym"
        var label: String?
        if let index = tokens.lastIndex(where: { ["called", "named", "labelled", "labeled"].contains($0) }), index + 1 < tokens.count {
            label = Self.label(from: Array(tokens[(index + 1)...]))
            tokens = Array(tokens[..<index])
        }
        let drop: Set<String> = [
            "set", "create", "make", "add", "start", "wake", "me", "up", "an", "a", "the", "alarm", "alarms",
            "for", "at", "to", "please", "my", "new", "another", "on",
        ]
        let time = tokens.filter { !drop.contains($0) }
        guard !time.isEmpty else { return .needsAlarmTime }

        // "in 30 minutes" or "at 7 am tomorrow".
        // A day said first ("tomorrow at 9") is moved to the end, where the time reader expects it.
        let days = time.filter { ["today", "tomorrow", "tonight"].contains($0) }
        let clock = time.filter { !["today", "tomorrow", "tonight"].contains($0) }
        let phrase = time.first == "in"
            ? "x " + time.joined(separator: " ")
            : "x at " + (clock + days).joined(separator: " ")
        let (leftover, parsed) = ReminderTime.extract(from: Words(phrase))
        if let parsed, leftover.phrase == "x" { return .alarm(parsed, label: label) }
        return .needsAlarmTime
    }

    // MARK: - Managing

    private func manageTimers(_ words: Words) -> TimerAction? {
        let tokens = words.lower
        guard let first = tokens.first else { return nil }
        let names: Set<String> = ["timer", "timers", "alarm", "alarms", "countdown"]
        guard tokens.contains(where: names.contains) else {
            return words.isAny(of: ["how much time is left", "how long is left", "time left", "how long left", "how much time left", "how long is left on it"])
                ? .list : nil
        }

        if Self.cancelVerbs.contains(first) {
            let plural = tokens.contains("timers") || tokens.contains("alarms")
            let kind: StarkTimer.Kind? = tokens.contains(where: { $0 == "alarm" || $0 == "alarms" }) ? .alarm
                : (tokens.contains(where: { $0 == "timer" || $0 == "timers" }) ? .timer : nil)
            let skip: Set<String> = [
                "cancel", "delete", "remove", "clear", "kill", "end", "abort", "the", "my", "a", "an", "all", "every", "of",
                "timer", "timers", "alarm", "alarms", "countdown", "please", "for", "that", "this", "it",
            ]
            let label = tokens.filter { !skip.contains($0) }.joined(separator: " ")
            let all = tokens.contains("all") || tokens.contains("every") || (plural && label.isEmpty)
            return .cancel(kind: kind, label: label.isEmpty ? nil : label, all: all)
        }

        let head = tokens.prefix(2).joined(separator: " ")
        if Self.listStarts.contains(where: { words.phrase.hasPrefix($0) }) || head == "how long" {
            return .list
        }
        return nil
    }
}
