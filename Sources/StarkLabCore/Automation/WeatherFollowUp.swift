import Foundation

/// A further question about the weather just asked about, such as "what time is the low?",
/// "and tomorrow?" or "what about Pune?".
///
/// It counts only straight after a weather answer. A sentence with any word that isn't about
/// the weather is left alone, which ends the chain and goes on to the models.
struct WeatherFollowUp: Equatable, Sendable {
    enum Topic: Equatable, Sendable {
        case summary, temperature, sky
        case high, low, highTime, lowTime
        case rain, rainTime
        case humidity, wind, feelsLike, sunrise, sunset, uv
    }

    /// Nil keeps what was being asked about.
    var topic: Topic?
    /// Nil keeps the day.
    var day: WeatherDay?
    /// Nil keeps the city.
    var place: String?
    /// An hour of the day, 0 to 23, if one was asked about.
    var hour: Int?

    private static let vocabulary: Set<String> = [
        "a", "about", "above", "actually", "again", "an", "and", "any", "are", "around", "at", "be", "below",
        "bring", "by", "can", "carry", "celsius", "chance", "check", "could", "day", "degree", "degrees",
        "do", "does", "down", "during", "exact", "exactly", "expect", "expected", "feel", "feels", "for",
        "forecast", "get", "gets", "getting", "give", "go", "going", "gonna", "happen", "happened", "have",
        "hit", "how", "how's", "hows", "i", "index", "is", "it", "it's", "its", "level", "like", "likely",
        "me", "much", "need", "now", "occur", "of", "off", "outside", "percent", "reach", "right",
        "rise", "set", "should", "show", "speed", "still", "strong", "take", "tell", "temperature",
        "temperatures", "temp", "than", "that", "that's", "the", "then", "there", "this", "time", "to",
        "today's", "tomorrow's", "up", "was", "weather", "what", "what's", "whats", "when", "when's",
        "whens", "will", "with", "would", "you",
        // Topic words.
        "low", "lowest", "coldest", "coolest", "minimum", "high", "highest", "hottest", "warmest", "maximum",
        "peak", "rain", "raining", "rainy", "rains", "snow", "snowing", "showers", "umbrella", "humid",
        "humidity", "wind", "windy", "sunrise", "sunset", "sun", "uv", "sunny", "cloudy", "clouds",
        "overcast", "sky", "skies", "conditions", "hot", "cold", "warm", "cool", "report",
    ]

    private static let connecting: Set<String> = [
        "about", "and", "be", "how", "how's", "is", "it", "like", "of", "the", "what", "what's", "will",
    ]

    private static let otherTimes = [
        "the day after tomorrow", "day after tomorrow", "this week", "next week", "this weekend",
        "next weekend", "on the weekend", "at the weekend", "this month", "next month", "yesterday",
        "on monday", "on tuesday", "on wednesday", "on thursday", "on friday", "on saturday", "on sunday",
    ]

    /// Parts of the day, answered with the forecast for one hour in them.
    private static let periods = [
        ("in the morning", 9), ("this morning", 9), ("in the afternoon", 15), ("this afternoon", 15),
        ("in the evening", 18), ("this evening", 18), ("at night", 21), ("tonight", 21),
        ("at noon", 12), ("at midday", 12), ("at midnight", 0),
    ]

    private static let openings = CommandParser.leadingFillers + ["and", "so", "ok", "okay", "also", "then", "but"]

    static func parse(_ text: String) -> WeatherFollowUp? {
        let words = Words(text).removingRepeatedStart()
        let asksAbout = ["what about", "how about", "and in", "and for", "and", "what of"]
            .contains { words.removingOpenings(CommandParser.leadingFillers + ["so", "ok", "okay"]).starts(with: $0) }
        let trimmed = words.removingOpenings(openings).removingEndings(CommandParser.trailingFillers)
        var follow = WeatherFollowUp()
        var rest = " \(trimmed.phrase) "
        var original = trimmed.original

        func take(_ phrase: String) -> Bool {
            guard let found = rest.range(of: " \(phrase) ") else { return false }
            let before = rest[..<found.lowerBound].split(separator: " ").count
            original.removeSubrange(before..<min(before + phrase.split(separator: " ").count, original.count))
            rest.replaceSubrange(found, with: " ")
            return true
        }

        for phrase in otherTimes where take("for \(phrase)") || take(phrase) { follow.day = .other }
        for word in ["tomorrow", "today"] where take("for \(word)") || take(word) {
            if follow.day != .other { follow.day = word == "tomorrow" ? .tomorrow : .today }
        }
        for (phrase, hour) in periods where take(phrase) { follow.hour = hour }
        if follow.hour == nil, let (hour, phrase) = clockTime(in: rest) {
            follow.hour = hour
            _ = take(phrase)
        }

        // A city: "... in Pune", or "what about Pune".
        var left = rest.split(separator: " ").map(String.init)
        if let at = left.lastIndex(where: { ["in", "for", "at"].contains($0) }), at + 1 < left.count {
            let named = Array(left[(at + 1)...])
            let asSaid = original.suffix(named.count)
            // Capitalised, or after "what about", so "the lowest in history" names no city.
            if named.count <= 3, !named.contains(where: { vocabulary.contains($0) || Int($0) != nil }),
               asksAbout || asSaid.first?.first?.isUppercase == true {
                follow.place = asSaid.joined(separator: " ")
                left = Array(left[..<at])
            }
        }
        if follow.place == nil, asksAbout {
            var named = original
            while let first = named.first?.lowercased(), ["what", "how", "about", "of", "in", "for"].contains(first) {
                named.removeFirst()
            }
            // Capitalised, so "what about dinner" is not looked up as a town.
            if (1...3).contains(named.count), named[0].first?.isUppercase == true,
               !named.contains(where: { vocabulary.contains($0.lowercased()) }),
               CityAnswer.request(from: named.joined(separator: " "), day: .today) != nil {
                follow.place = named.joined(separator: " ")
                left = []
            }
        }

        guard left.allSatisfy({ vocabulary.contains($0) || Int($0) != nil }) else { return nil }
        // "The sun" is only here for sunrise and sunset: "how hot is the sun" is something else.
        if left.contains("sun") && !left.contains(where: { $0 == "rise" || $0 == "set" }) { return nil }
        follow.topic = topic(of: left)
        // With no weather word, only "what about …" and the like count: "what time is it in
        // Tokyo" and "what happened in Tokyo" are other questions.
        if follow.topic == nil && !left.allSatisfy({ connecting.contains($0) }) { return nil }

        // Something has to be asked: a topic, another day, another city or an hour.
        guard follow.topic != nil || follow.day != nil || follow.place != nil || follow.hour != nil else { return nil }
        // "at 5" alone, or a number with nothing else, says nothing about the weather.
        if follow.topic == nil && follow.day == nil && follow.place == nil && !asksAbout && left.isEmpty {
            return nil
        }
        return follow
    }

    /// "at 5 pm", "at 17:00", "5 p.m".
    static func clockTime(in text: String) -> (Int, String)? {
        let pattern = #"(?:(?<= )at )?(?<= )\d{1,2}(?::\d{2})? ?(?:a\.?m\.?|p\.?m\.?|o'clock)(?= )|(?<= )at \d{1,2}(?::\d{2})?(?= )"#
        guard let found = text.range(of: pattern, options: .regularExpression) else { return nil }
        let phrase = String(text[found])
        let digits = phrase.drop { !$0.isNumber }.prefix { $0.isNumber }
        guard var hour = Int(digits), hour <= 23 else { return nil }
        if phrase.contains("p") && hour < 12 { hour += 12 }
        if phrase.contains("am") || phrase.contains("a.m"), hour == 12 { hour = 0 }
        return (hour, phrase)
    }

    private static func topic(of words: [String]) -> Topic? {
        func has(_ any: String...) -> Bool { words.contains { any.contains($0) } }
        let when = has("when", "when's", "whens", "time")
        if has("sunrise") || has("sun") && has("rise") { return .sunrise }
        if has("sunset") || has("sun") && has("set") { return .sunset }
        if has("uv") { return .uv }
        if has("humid", "humidity") { return .humidity }
        if has("wind", "windy") { return .wind }
        if has("feel", "feels") { return .feelsLike }
        if has("rain", "raining", "rainy", "rains", "snow", "snowing", "showers", "umbrella") {
            return when ? .rainTime : .rain
        }
        if has("low", "lowest", "coldest", "coolest", "minimum") { return when ? .lowTime : .low }
        if has("high", "highest", "hottest", "warmest", "maximum", "peak") { return when ? .highTime : .high }
        if has("sunny", "cloudy", "clouds", "overcast", "sky", "skies", "conditions") { return .sky }
        if has("temperature", "temperatures", "temp", "hot", "cold", "warm", "cool") { return .temperature }
        if has("weather", "forecast", "report") { return .summary }
        return nil
    }
}
