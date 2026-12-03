import Foundation

public enum WeatherDay: Equatable, Sendable {
    case today
    case tomorrow
    /// Any other time, which STARK doesn't offer.
    case other
}

public struct WeatherRequest: Equatable, Sendable {
    /// Nil if no city was named, so STARK must ask. It never uses the Mac's location.
    public let place: String?
    public let day: WeatherDay

    public init(place: String?, day: WeatherDay = .today) {
        self.place = place
        self.day = day
    }
}

/// The reply to a weather request.
struct WeatherAnswer: Equatable, Sendable {
    let text: String
    /// True if the reply asks which city, so a bare city name may come next.
    var asksForPlace = false
}

// MARK: - Understanding the question

/// "What's the weather in Toronto", "will it rain in Pune tomorrow". As with every
/// command, the sentence must begin with one of these forms.
extension ActionParser {
    private static let weatherOpenings: [String] = {
        let leads = [
            "", "the", "what's the", "what is the", "whats the", "how's the", "how is the", "hows the",
            "tell me the", "show me the", "give me the", "get the", "get me the", "check the",
        ]
        var openings = leads.flatMap { lead in
            ["weather", "weather forecast", "forecast"].map { lead.isEmpty ? $0 : "\(lead) \($0)" }
        }
        openings += [
            "will it rain", "is it going to rain", "is it gonna rain", "is it raining",
            "will it snow", "is it going to snow", "is it gonna snow", "is it snowing",
            "do i need an umbrella", "will i need an umbrella", "should i take an umbrella",
            "should i carry an umbrella",
        ]
        return openings
    }()

    private static let dayOpenings: [(String, WeatherDay)] = ["today", "tomorrow"].flatMap { word in
        ["", "what's ", "what is ", "whats ", "how's ", "how is "].flatMap { lead in
            ["weather", "forecast"].map {
                ("\(lead)\(word)'s \($0)", word == "today" ? WeatherDay.today : .tomorrow)
            }
        }
    }

    /// These are also general knowledge ("the temperature of the sun"), so they
    /// count only with "in <city>" or "outside".
    private static let temperatureOpenings = [
        "what's the temperature", "what is the temperature", "whats the temperature", "temperature",
        "how hot is it", "how cold is it", "how warm is it", "is it hot", "is it cold",
    ]

    private static let todayWords = [
        "today", "tonight", "right now", "right", "now", "currently", "at the moment",
        "this morning", "this afternoon", "this evening",
    ]
    private static let otherTimes = [
        "the day after tomorrow", "day after tomorrow", "this week", "next week", "this weekend",
        "next weekend", "at the weekend", "on the weekend", "this month", "next month", "yesterday",
        "next few days", "the next few days", "for the week",
        "on monday", "on tuesday", "on wednesday", "on thursday", "on friday", "on saturday", "on sunday",
    ]
    private static let here = [
        "here", "my area", "my city", "my town", "my location", "this city", "this area", "outside",
    ]

    func weather(_ spoken: Words) -> AssistantAction? {
        let words = spoken.removingRepeatedStart()

        var day = WeatherDay.today
        var rest: [String]
        var needsPlaceWord = false
        if let (opening, when) = Self.dayOpenings.first(where: { words.starts(with: $0.0) }) {
            day = when
            rest = words.dropping(opening)
        } else if let opening = Self.longest(Self.temperatureOpenings, startingWith: words) {
            needsPlaceWord = true
            rest = words.dropping(opening)
        } else if let opening = Self.longest(Self.weatherOpenings, startingWith: words) {
            rest = words.dropping(opening)
        } else {
            return nil
        }

        var remaining = Words(rest.joined(separator: " ")).removingOpenings([
            "report", "like", "looking like", "looking", "going to be like", "going to be",
            "gonna be like", "gonna be",
        ])
        var saidOutside = false

        // Take out the time, wherever it was said.
        var changed = true
        while changed {
            changed = false
            func take(_ phrases: [String]) -> Bool {
                for phrase in phrases.sorted(by: { $0.count > $1.count }) {
                    let forms = ["for \(phrase)", phrase]
                    for form in forms {
                        if remaining.phrase == form {
                            remaining = Words("")
                        } else if let after = remaining.after([form]) {
                            remaining = after
                        } else if let before = remaining.before([form]) {
                            remaining = before
                        } else {
                            continue
                        }
                        return true
                    }
                }
                return false
            }
            if take(Self.otherTimes) { day = .other; changed = true }
            if take(["tomorrow", "tomorrow morning", "tomorrow night"]) {
                if day != .other { day = .tomorrow }
                changed = true
            }
            if take(Self.todayWords) { changed = true }
            if take(["outside", "like"]) { saidOutside = true; changed = true }
        }

        if remaining.isEmpty || remaining.isAny(of: Self.here) {
            // "Is it cold" alone isn't clearly a question about the weather.
            if needsPlaceWord && !saidOutside { return nil }
            return .weather(WeatherRequest(place: nil, day: day))
        }

        let prepositions = needsPlaceWord ? ["in"] : ["in", "for", "at", "of", "over"]
        guard var place = remaining.after(prepositions) else { return nil }
        place = place.removingOpenings(["the city of", "the town of", "city of", "town of"])
        if place.isAny(of: Self.here) { return .weather(WeatherRequest(place: nil, day: day)) }
        guard WeatherPlaces.looksLikeAPlace(place, longest: needsPlaceWord ? 3 : 5) else { return nil }
        return .weather(WeatherRequest(place: place.text, day: day))
    }

    private static func longest(_ openings: [String], startingWith words: Words) -> String? {
        openings.filter { words.starts(with: $0) }.max { $0.count < $1.count }
    }
}

extension Words {
    /// Speech recognition sometimes doubles the first word: "What's what's the weather".
    func removingRepeatedStart() -> Words {
        var result = self
        while result.count > 1, result.lower[0] == result.lower[1] {
            result = Words(result.original.dropFirst().joined(separator: " "))
        }
        return result
    }

    func starts(with opening: String) -> Bool {
        phrase == opening || phrase.hasPrefix(opening + " ")
    }

    /// The words after an opening this starts with, possibly none.
    func dropping(_ opening: String) -> [String] {
        Array(original.dropFirst(opening.split(separator: " ").count))
    }
}

/// A short answer to "Which city?", such as "Toronto" or "how about Pune tomorrow".
enum CityAnswer {
    private static let dismissals = [
        "never mind", "nevermind", "cancel", "forget it", "leave it", "no", "no thanks",
        "no thank you", "nothing", "thanks", "thank you", "okay", "ok",
    ]
    private static let notAPlace: Set<String> = [
        "what", "what's", "whats", "why", "how", "how's", "who", "when", "where", "which", "is", "are",
        "was", "were", "can", "could", "would", "will", "do", "does", "did", "tell", "give", "i", "you",
        "my", "a", "an", "yes", "yeah", "yep", "sure", "hello", "hi", "hey",
    ]

    static func isDismissal(_ text: String) -> Bool {
        words(text).isAny(of: dismissals)
    }

    static func request(from text: String, day: WeatherDay) -> WeatherRequest? {
        var day = day
        var place = words(text).removingRepeatedStart().removingOpenings([
            "in", "for", "at", "how about", "what about", "try", "it's", "its", "i mean", "um", "uh",
            "the city of", "city of",
        ])
        if let before = place.before(["tomorrow", "for tomorrow"]) { place = before; day = .tomorrow }
        if let before = place.before(["today", "for today", "right now", "right"]) { place = before; day = .today }
        guard let first = place.lower.first, !notAPlace.contains(first),
              WeatherPlaces.looksLikeAPlace(place, longest: 4) else { return nil }
        return WeatherRequest(place: place.text, day: day)
    }

    private static func words(_ text: String) -> Words {
        Words(text)
            .removingOpenings(CommandParser.leadingFillers)
            .removingEndings(CommandParser.trailingFillers)
    }
}

// MARK: - Places

/// What the place search gets wrong, found by trying it on 3 December 2026.
enum WeatherPlaces {
    /// Names to search for instead: "Bangalore" alone finds a town in Pakistan.
    private static let otherNames: [String: (name: String, within: String?)] = [
        "bombay": ("Mumbai", nil), "bangalore": ("Bengaluru", nil), "calcutta": ("Kolkata", nil),
        "madras": ("Chennai", nil), "gurgaon": ("Gurugram", nil), "poona": ("Pune", nil),
        "mysore": ("Mysuru", nil), "trivandrum": ("Thiruvananthapuram", nil),
        "mangalore": ("Mangaluru", nil), "cochin": ("Kochi", "India"), "kochi": ("Kochi", "India"),
        "nyc": ("New York", nil), "new york city": ("New York", nil), "la": ("Los Angeles", nil),
        "washington dc": ("Washington", "District of Columbia"),
        "washington d.c": ("Washington", "District of Columbia"),
    ]

    /// Cities that are also countries or territories.
    private static let cityStates: Set<String> = ["singapore", "monaco", "gibraltar", "hong kong", "macao"]

    private static let countries: Set<String> = {
        let english = Locale(identifier: "en_US")
        var names = Set(Locale.Region.isoRegions.compactMap {
            english.localizedString(forRegionCode: $0.identifier)?.lowercased()
        })
        names.formUnion([
            "usa", "us", "u.s", "u.s.a", "the us", "the usa", "the states", "the united states",
            "united states of america", "america", "uk", "u.k", "the uk", "the united kingdom",
            "britain", "great britain", "england", "scotland", "wales", "northern ireland", "uae",
            "the uae", "the united arab emirates", "korea", "holland", "the netherlands", "czech republic",
            "turkey", "burma", "the philippines", "the maldives", "the bahamas",
        ])
        return names.subtracting(cityStates)
    }()

    /// States, provinces and continents: one temperature for them would mislead,
    /// and the search often finds a small town of the same name.
    private static let regions: Set<String> = [
        "africa", "antarctica", "asia", "europe", "north america", "south america", "oceania",
        // United States, leaving out New York and Washington, which are also cities.
        "alabama", "alaska", "arizona", "arkansas", "california", "colorado", "connecticut", "delaware",
        "florida", "hawaii", "idaho", "illinois", "indiana", "iowa", "kansas", "kentucky", "louisiana",
        "maine", "maryland", "massachusetts", "michigan", "minnesota", "mississippi", "missouri",
        "montana", "nebraska", "nevada", "new hampshire", "new jersey", "new mexico", "north carolina",
        "north dakota", "ohio", "oklahoma", "oregon", "pennsylvania", "rhode island", "south carolina",
        "south dakota", "tennessee", "texas", "utah", "vermont", "virginia", "west virginia",
        "wisconsin", "wyoming",
        // Canada, leaving out Quebec, which is also a city.
        "alberta", "british columbia", "manitoba", "new brunswick", "newfoundland", "nova scotia",
        "ontario", "prince edward island", "saskatchewan",
        // India.
        "andhra pradesh", "arunachal pradesh", "assam", "bihar", "chhattisgarh", "goa", "gujarat",
        "haryana", "himachal pradesh", "jharkhand", "karnataka", "kashmir", "kerala", "ladakh",
        "madhya pradesh", "maharashtra", "manipur", "meghalaya", "mizoram", "nagaland", "odisha",
        "punjab", "rajasthan", "sikkim", "tamil nadu", "telangana", "tripura", "uttar pradesh",
        "uttarakhand", "west bengal",
        // Australia.
        "new south wales", "northern territory", "queensland", "south australia", "tasmania",
        "western australia",
    ]

    static func isTooBig(_ place: String) -> Bool {
        let name = place.lowercased()
        return countries.contains(name) || regions.contains(name)
    }

    /// Rules out "the sun", "celsius" and long phrases that are really other questions.
    static func looksLikeAPlace(_ place: Words, longest: Int) -> Bool {
        guard !place.isEmpty, place.count <= longest else { return false }
        if place.lower.contains(where: { ["celsius", "fahrenheit", "kelvin"].contains($0) }) { return false }
        if place.lower.first == "the" {
            return place.isAny(of: ["the hague", "the bronx"]) || isTooBig(place.phrase)
        }
        return place.lower.contains { $0.contains(where: \.isLetter) }
    }

    /// Searches to try in turn. `within` must match the country or state found.
    static func searches(for place: String) -> [(name: String, within: String?)] {
        if let other = otherNames[place.lowercased()] { return [other] }
        var searches: [(name: String, within: String?)] = [(place, nil)]
        // "Toronto Canada", "London Ontario": the search takes only the city's name.
        let words = place.split(separator: " ").map(String.init)
        guard words.count > 1 else { return searches }
        for cut in stride(from: words.count - 1, through: max(words.count - 3, 1), by: -1) {
            let city = words[..<cut].joined(separator: " ")
            let within = words[cut...].joined(separator: " ")
            searches.append((otherNames[city.lowercased()]?.name ?? city, within))
        }
        return searches
    }
}

// MARK: - Open-Meteo

/// Open-Meteo: free for non-commercial use, with no key. Data under CC BY 4.0.
/// STARK sends it the city asked about, then that city's coordinates.
public enum OpenMeteo {
    public static let hosts: Set<String> = ["geocoding-api.open-meteo.com", "api.open-meteo.com"]
    public static let credit = "https://open-meteo.com/"

    struct Place: Equatable {
        let name: String
        let region: String?
        let country: String?
        let countryCode: String?
        let latitude: Double
        let longitude: Double
        let isCountry: Bool

        /// "Toronto, Ontario, Canada", so a wrong match can be noticed.
        var spoken: String {
            var parts = [name]
            for part in [region, country].compactMap({ $0 }) where !parts.contains(part) {
                parts.append(part)
            }
            return parts.joined(separator: ", ")
        }

        func isWithin(_ area: String) -> Bool {
            [region, country, countryCode].compactMap { $0 }.contains {
                $0.compare(area, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            }
        }
    }

    struct Forecast: Equatable {
        struct Day: Equatable {
            let code: Int?
            let high: Double
            let low: Double
            let rainChance: Int?
        }
        let temperature: Double
        let code: Int?
        /// Today, then tomorrow, in the city's own time zone.
        let days: [Day]
    }

    static func searchURL(_ name: String) -> URL? {
        WebAddress.link("https://geocoding-api.open-meteo.com/v1/search", [
            ("name", name), ("count", "10"), ("language", "en"), ("format", "json"),
        ])
    }

    static func forecastURL(for place: Place) -> URL? {
        WebAddress.link("https://api.open-meteo.com/v1/forecast", [
            ("latitude", String(format: "%.4f", place.latitude)),
            ("longitude", String(format: "%.4f", place.longitude)),
            ("current", "temperature_2m,weather_code"),
            ("daily", "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            ("forecast_days", "2"), ("timezone", "auto"),
        ])
    }

    private static let unreadable = ActionError.failed("The weather service sent a reply I couldn't read.")

    static func places(from data: Data) throws -> [Place] {
        struct Response: Decodable {
            struct Item: Decodable {
                let name: String
                let admin1: String?
                let country: String?
                let country_code: String?
                let feature_code: String?
                let latitude: Double
                let longitude: Double
            }
            /// Absent when nothing was found.
            let results: [Item]?
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { throw unreadable }
        return (response.results ?? []).compactMap { item in
            guard abs(item.latitude) <= 90, abs(item.longitude) <= 180 else { return nil }
            let name = clean(item.name)
            guard !name.isEmpty else { return nil }
            return Place(
                name: name, region: item.admin1.map(clean), country: item.country.map(clean),
                countryCode: item.country_code, latitude: item.latitude, longitude: item.longitude,
                isCountry: item.feature_code?.hasPrefix("PCL") == true)
        }
    }

    /// Names arrive from the internet and are shown and spoken, so keep them short and plain.
    private static func clean(_ text: String) -> String {
        let allowed = text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        return String(String(String.UnicodeScalarView(allowed)).prefix(60))
            .trimmingCharacters(in: .whitespaces)
    }

    static func forecast(from data: Data) throws -> Forecast {
        struct Response: Decodable {
            struct Current: Decodable {
                let temperature_2m: Double
                let weather_code: Int?
            }
            struct Daily: Decodable {
                let weather_code: [Int?]
                let temperature_2m_max: [Double?]
                let temperature_2m_min: [Double?]
                let precipitation_probability_max: [Int?]?
            }
            let current: Current
            let daily: Daily
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { throw unreadable }
        let daily = response.daily
        var days: [Forecast.Day] = []
        for index in daily.temperature_2m_max.indices {
            guard let high = daily.temperature_2m_max[index],
                  daily.temperature_2m_min.indices.contains(index),
                  let low = daily.temperature_2m_min[index] else { break }
            let chances = daily.precipitation_probability_max ?? []
            days.append(Forecast.Day(
                code: daily.weather_code.indices.contains(index) ? daily.weather_code[index] : nil,
                high: high, low: low,
                rainChance: chances.indices.contains(index) ? chances[index] : nil))
        }
        guard !days.isEmpty else { throw unreadable }
        return Forecast(
            temperature: response.current.temperature_2m, code: response.current.weather_code, days: days)
    }
}

// MARK: - Wording

enum WeatherWords {
    static let whichCity = "Which city would you like the weather for?"
    static let onlyTwoDays = "I can only get the weather for today and tomorrow."

    static func tooBig(_ place: String) -> String {
        "\(capitalised(place)) is too big for one forecast. Which city?"
    }

    static func notFound(_ place: String) -> String {
        "I couldn't find a place called “\(capitalised(place))”. Which city did you mean?"
    }

    private static func capitalised(_ place: String) -> String {
        guard place == place.lowercased() else { return place.prefix(1).uppercased() + place.dropFirst() }
        return place.capitalized
    }

    static func report(_ forecast: OpenMeteo.Forecast, in place: String, day: WeatherDay) -> String {
        if day == .tomorrow {
            guard forecast.days.count > 1 else { return "I couldn't get tomorrow's forecast for \(place)." }
            let next = forecast.days[1]
            var parts = [sky(next.code), "a high of \(degrees(next.high))", "a low of \(degrees(next.low)) degrees Celsius"]
                .compactMap { $0 }
            if let chance = chance(next) { parts.append(chance) }
            return "Tomorrow in \(place): \(parts.joined(separator: ", "))."
        }
        let today = forecast.days[0]
        let now = sky(forecast.code).map { ", with \($0)" } ?? ""
        let rain = chance(today).map { ", and \($0)" } ?? ""
        return "In \(place) it's \(degrees(forecast.temperature)) degrees Celsius right now\(now). "
            + "Today has a high of \(degrees(today.high)), a low of \(degrees(today.low))\(rain)."
    }

    private static func degrees(_ value: Double) -> String {
        let whole = Int(value.rounded())
        return whole < 0 ? "minus \(-whole)" : String(whole)
    }

    private static func chance(_ day: OpenMeteo.Forecast.Day) -> String? {
        guard let percent = day.rainChance else { return nil }
        let snow = day.code.map { (71...77).contains($0) || (85...86).contains($0) } ?? false
        // "an 8 percent chance", "an 80 percent chance".
        let article = percent == 8 || percent == 11 || percent == 18 || (80...89).contains(percent) ? "an" : "a"
        return "\(article) \(percent) percent chance of \(snow ? "snow" : "rain")"
    }

    /// The service's weather codes (WMO), in words.
    private static func sky(_ code: Int?) -> String? {
        switch code {
        case 0: "clear skies"
        case 1: "mostly clear skies"
        case 2: "some cloud"
        case 3: "overcast skies"
        case 45, 48: "fog"
        case 51, 53, 55: "drizzle"
        case 56, 57: "freezing drizzle"
        case 61: "light rain"
        case 63: "rain"
        case 65: "heavy rain"
        case 66, 67: "freezing rain"
        case 71: "light snow"
        case 73, 77: "snow"
        case 75: "heavy snow"
        case 80, 81, 82: "rain showers"
        case 85, 86: "snow showers"
        case 95: "thunderstorms"
        case 96, 99: "thunderstorms and hail"
        default: nil
        }
    }
}
