import Foundation

/// Finds a length of time in spoken or typed words: "10 minutes", "an hour and a half",
/// "ninety seconds", "1 hour 30 minutes", "half an hour".
enum DurationParser {
    struct Found: Equatable {
        let seconds: Int
        /// Which of the words were the duration.
        let range: Range<Int>
    }

    private static let units: [String: Double] = [
        "second": 1, "seconds": 1, "sec": 1, "secs": 1,
        "minute": 60, "minutes": 60, "min": 60, "mins": 60,
        "hour": 3600, "hours": 3600, "hr": 3600, "hrs": 3600,
    ]
    private static let small: [String: Double] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
        "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13,
        "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    private static let tens: [String: Double] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70,
        "eighty": 80, "ninety": 90,
    ]

    /// The first duration in the words, as a run of one or more parts ("1 hour 30 minutes").
    static func first(in words: [String]) -> Found? {
        var start = 0
        while start < words.count {
            if let (first, end) = term(in: words, at: start) {
                var total = first
                var stop = end
                while true {
                    var next = stop
                    if next < words.count, words[next] == "and" { next += 1 }
                    guard let (more, after) = term(in: words, at: next) else { break }
                    total += more
                    stop = after
                }
                return Found(seconds: Int(total.rounded()), range: start..<stop)
            }
            start += 1
        }
        return nil
    }

    /// One part, such as "10 minutes", "half an hour" or "2 and a half hours".
    private static func term(in words: [String], at index: Int) -> (seconds: Double, end: Int)? {
        guard index < words.count else { return nil }
        let word = words[index]

        // "half an hour", "quarter of an hour"
        for (name, share) in [("half", 0.5), ("quarter", 0.25)] where word == name {
            var next = index + 1
            if name == "quarter", next < words.count, words[next] == "of" { next += 1 }
            if next < words.count, ["a", "an"].contains(words[next]) { next += 1 }
            if next < words.count, let unit = units[words[next]] { return (share * unit, next + 1) }
            return nil
        }

        guard let (amount, afterNumber) = number(in: words, at: index) else { return nil }
        var next = afterNumber
        var value = amount
        // "2 and a half hours"
        if next + 2 < words.count, words[next] == "and", ["a", "an"].contains(words[next + 1]), words[next + 2] == "half" {
            value += 0.5
            next += 3
        }
        guard next < words.count, let unit = units[words[next]] else { return nil }
        var seconds = value * unit
        next += 1
        // "an hour and a half"
        if next + 2 < words.count, words[next] == "and", ["a", "an"].contains(words[next + 1]), words[next + 2] == "half" {
            seconds += 0.5 * unit
            next += 3
        } else if next + 1 < words.count, words[next] == "and", words[next + 1] == "half" {
            seconds += 0.5 * unit
            next += 2
        }
        return (seconds, next)
    }

    /// A number in digits or words, and how many words it used.
    static func number(in words: [String], at index: Int) -> (value: Double, end: Int)? {
        let word = words[index]
        if word == "a" || word == "an" { return (1, index + 1) }
        if let digits = Double(word), digits >= 0, digits < 100_000 { return (digits, index + 1) }
        if let value = small[word] { return (value, index + 1) }
        if let value = tens[word] {
            // "twenty five"
            if index + 1 < words.count, let units = small[words[index + 1]], units >= 1, units <= 9 {
                return (value + units, index + 2)
            }
            return (value, index + 1)
        }
        // "twenty-five"
        let parts = word.split(separator: "-").map(String.init)
        if parts.count == 2, let value = tens[parts[0]], let units = small[parts[1]], units >= 1, units <= 9 {
            return (value + units, index + 1)
        }
        return nil
    }
}
