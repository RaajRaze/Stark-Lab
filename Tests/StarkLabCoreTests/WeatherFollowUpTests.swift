import Foundation
import Testing

@testable import StarkLabCore

@Suite struct WeatherFollowUpParsingTests {
    @Test(arguments: [
        ("At what time was the low of 21", WeatherFollowUp.Topic.lowTime),
        ("what time is the low?", .lowTime), ("when will it be hottest", .highTime),
        ("what's the high", .high), ("and the low?", .low), ("will it rain", .rain),
        ("do I need an umbrella", .rain), ("when will it rain", .rainTime),
        ("how humid is it", .humidity), ("what about the wind", .wind), ("what does it feel like", .feelsLike),
        ("what time is sunset", .sunset), ("when does the sun rise", .sunrise), ("what's the UV index", .uv),
        ("is it cloudy", .sky), ("how hot is it", .temperature), ("and the weather", .summary),
    ])
    func findsWhatIsAsked(sentence: String, topic: WeatherFollowUp.Topic) {
        #expect(WeatherFollowUp.parse(sentence)?.topic == topic, "\(sentence)")
    }

    @Test func findsTheDayHourAndCity() {
        #expect(WeatherFollowUp.parse("what about tomorrow?") == WeatherFollowUp(day: .tomorrow))
        #expect(WeatherFollowUp.parse("and next week") == WeatherFollowUp(day: .other))
        #expect(WeatherFollowUp.parse("what about at 5 pm")?.hour == 17)
        #expect(WeatherFollowUp.parse("will it rain at 17:00")?.hour == 17)
        #expect(WeatherFollowUp.parse("how hot is it at 12 a.m.")?.hour == 0)
        #expect(WeatherFollowUp.parse("will it rain tonight")?.hour == 21)
        #expect(WeatherFollowUp.parse("What about Pune?") == WeatherFollowUp(place: "Pune"))
        #expect(WeatherFollowUp.parse("and in New Delhi tomorrow")
            == WeatherFollowUp(day: .tomorrow, place: "New Delhi"))
        #expect(WeatherFollowUp.parse("what's the humidity in Mumbai")
            == WeatherFollowUp(topic: .humidity, place: "Mumbai"))
    }

    @Test(arguments: [
        "why is the sky blue", "what time is it", "what time is the match", "how high is Everest",
        "how hot is the sun", "why is it so humid", "what should I wear", "tell me more", "why", "thanks",
        "give me a high five", "what about dinner", "how about a joke", "what about you",
        "write a poem about rain", "what's the low carb diet", "and what's the news today",
        "what was the lowest point in history", "at 5", "what is gravity", "what time is it in Tokyo",
        "what's the time in London", "what time is it in Toronto", "what happened in Tokyo", "what's up in Delhi",
        "what about pune",
    ])
    func leavesOtherSentencesAlone(sentence: String) {
        #expect(WeatherFollowUp.parse(sentence) == nil, "\(sentence)")
    }
}

/// Two cities, with a forecast whose coldest hour is 6 AM, hottest 3 PM and wettest 4 PM.
private actor Service: SystemControl {
    private(set) var asked: [URL] = []
    var forecasts: Int { asked.filter { $0.host() == "api.open-meteo.com" }.count }

    func weatherData(from url: URL) async throws -> Data {
        asked.append(url)
        if url.host() == "api.open-meteo.com" {
            var times: [String] = [], temperatures: [Double] = [], chances: [Int] = []
            for (day, date) in ["2026-12-03", "2026-12-04"].enumerated() {
                for hour in 0..<24 {
                    times.append(String(format: "%@T%02d:00", date, hour))
                    temperatures.append(Double(hour == 6 ? 21 - day : hour == 15 ? 35 - day : 28))
                    chances.append(hour == 16 && day == 1 ? 60 : 0)
                }
            }
            return try JSONSerialization.data(withJSONObject: [
                "current": [
                    "time": "2026-12-03T10:15", "temperature_2m": 28, "weather_code": 3,
                    "apparent_temperature": 31.4, "relative_humidity_2m": 40, "wind_speed_10m": 11.6,
                ],
                "daily": [
                    "weather_code": [3, 61], "temperature_2m_max": [35, 34], "temperature_2m_min": [21, 20],
                    "precipitation_probability_max": [0, 60], "uv_index_max": [7.4, 6.0],
                    "sunrise": ["2026-12-03T06:52", "2026-12-04T06:53"],
                    "sunset": ["2026-12-03T18:01", "2026-12-04T18:01"],
                ],
                "hourly": [
                    "time": times, "temperature_2m": temperatures, "precipitation_probability": chances,
                    "weather_code": Array(repeating: 2, count: 48),
                ],
            ])
        }
        let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "name" }?.value ?? ""
        guard ["Kharghar", "Pune"].contains(name) else { return Data("{}".utf8) }
        return Data("""
            {"results":[{"name":"\(name)","admin1":"Maharashtra","country":"India","country_code":"IN",
             "latitude":19,"longitude":73}]}
            """.utf8)
    }

    func run(_ script: AutomationScript, arguments: [String]) async throws -> String { "" }
    func open(_ url: URL, using application: InstalledApplication?) async throws {}
    func songSearchResults(from url: URL) async throws -> Data { Data() }
    func autoPlay(songTitled title: String) async throws -> AutoPlayAttempt { .off }
    func chooseNetflixProfile(named name: String) async throws -> ProfileChoice { .off }
    func shortcutNames() async throws -> [String] { [] }
    func runShortcut(named name: String) async throws {}
}

private struct NoApps: ApplicationOpening {
    func open(_ application: InstalledApplication) async throws {}
}

private struct Model: AssistantResponder {
    func reply(to history: [ConversationMessage]) async throws -> String { "model reply" }
}

private struct Chat {
    let service = Service()
    let responder: CommandResponder
    var history: [ConversationMessage] = []

    init() {
        responder = CommandResponder(
            opener: NoApps(), performer: ActionPerformer(system: service), installed: { [] }, fallback: Model())
    }

    mutating func say(_ text: String) async throws -> String {
        history.append(ConversationMessage(role: .user, text: text))
        let reply = try await responder.reply(to: history)
        history.append(ConversationMessage(role: .assistant, text: reply))
        return reply
    }
}

@Suite struct WeatherChainTests {
    @Test func furtherQuestionsStayWithTheWeatherService() async throws {
        var chat = Chat()
        _ = try await chat.say("What's the weather in Kharghar")
        #expect(try await chat.say("At what time was the low of 21")
            == "The forecast low in Kharghar today, 21 degrees Celsius, was around 6 AM.")
        #expect(try await chat.say("and the high?")
            == "The forecast high in Kharghar today is 35 degrees Celsius.")
        #expect(try await chat.say("what time is it expected")  // No topic: not a weather question.
            == "model reply")
    }

    @Test func eachAnswerIsFetchedAfreshAndTheCityIsNotLookedUpAgain() async throws {
        var chat = Chat()
        _ = try await chat.say("weather in Kharghar")
        #expect(try await chat.say("what time is the high")
            == "The forecast high in Kharghar today, 35 degrees Celsius, is around 3 PM.")
        #expect(try await chat.say("how humid is it") == "Humidity in Kharghar is 40 percent right now.")
        #expect(try await chat.say("what about the wind") == "The wind in Kharghar is 12 kilometres an hour right now.")
        #expect(try await chat.say("what does it feel like")
            == "It feels like 31 degrees Celsius in Kharghar right now.")
        #expect(try await chat.say("when is sunset") == "Sunset in Kharghar today is at 6:01 PM.")
        #expect(try await chat.say("what's the UV index") == "The highest UV index in Kharghar today is 7.")
        #expect(await chat.service.forecasts == 7)
        #expect(await chat.service.asked.count == 8)  // One search for the city.
    }

    @Test func theDayAndTheTopicCarryOver() async throws {
        var chat = Chat()
        _ = try await chat.say("weather in Kharghar")
        _ = try await chat.say("will it rain")
        #expect(try await chat.say("what about tomorrow")
            == "There's a 60 percent chance of rain in Kharghar tomorrow, highest around 4 PM.")
        #expect(try await chat.say("what time is the low")
            == "The forecast low in Kharghar tomorrow, 20 degrees Celsius, is around 6 AM.")
        #expect(try await chat.say("and today") == "The forecast low in Kharghar today, 21 degrees Celsius, was around 6 AM.")
        #expect(try await chat.say("will it rain") == "No rain is forecast in Kharghar today: the chance is 0 percent.")
    }

    @Test func anHourCanBeAskedAbout() async throws {
        var chat = Chat()
        _ = try await chat.say("weather in Kharghar")
        #expect(try await chat.say("what about at 3 pm")
            == "At 3 PM today in Kharghar the forecast is 35 degrees Celsius, some cloud, a 0 percent chance of rain.")
        // "at 3 pm" is not taken for a city, though it looks like a weather command.
        #expect(try await chat.say("will it rain at 6 am").hasPrefix("At 6 AM today in Kharghar the forecast was"))
    }

    @Test func aNewCityMovesTheChain() async throws {
        var chat = Chat()
        _ = try await chat.say("weather in Kharghar")
        _ = try await chat.say("what time is the low")
        #expect(try await chat.say("What about Pune?").hasPrefix("In Pune, Maharashtra, India"))
        #expect(try await chat.say("how humid is it").hasPrefix("Humidity in Pune"))
        #expect(try await chat.say("and the wind in Kharghar").hasPrefix("The wind in Kharghar"))
        #expect(try await chat.say("weather in Kharghar").hasPrefix("In Kharghar, Maharashtra, India"))
        #expect(try await chat.say("how humid is it").hasPrefix("Humidity in Kharghar"))
    }

    @Test func anotherQuestionEndsTheChain() async throws {
        var chat = Chat()
        _ = try await chat.say("weather in Kharghar")
        #expect(try await chat.say("what is gravity") == "model reply")
        let before = await chat.service.asked.count
        #expect(try await chat.say("what time is the low") == "model reply")
        #expect(await chat.service.asked.count == before)
    }

    @Test func nothingCountsWithoutAWeatherAnswerFirst() async throws {
        var chat = Chat()
        chat.history = [
            ConversationMessage(role: .user, text: "say something"),
            ConversationMessage(role: .assistant, text: "In Kharghar it's 28 degrees Celsius right now."),
        ]
        #expect(try await chat.say("what time is the low") == "model reply")
        #expect(await chat.service.asked.isEmpty)
    }

    @Test func theChainStartsAfterWhichCity() async throws {
        var chat = Chat()
        _ = try await chat.say("what's the weather")
        _ = try await chat.say("Kharghar")
        #expect(try await chat.say("when is sunrise") == "Sunrise in Kharghar today was at 6:52 AM.")
    }

    @Test func otherDaysAreNotPretendedAndTheChainHolds() async throws {
        var chat = Chat()
        _ = try await chat.say("weather in Kharghar")
        #expect(try await chat.say("what about next week") == WeatherWords.onlyTwoDays)
        #expect(try await chat.say("and tomorrow").hasPrefix("Tomorrow in Kharghar"))
    }

    @Test func otherCommandsStillWin() async throws {
        var chat = Chat()
        _ = try await chat.say("weather in Kharghar")
        #expect(try await chat.say("open Sunset").contains("couldn't find an app"))
        #expect(try await chat.say("what time is the low") == "model reply")
    }

    @Test func theRequestStillCarriesOnlyCoordinates() async throws {
        var chat = Chat()
        _ = try await chat.say("weather in Kharghar")
        _ = try await chat.say("what time is the low")
        let url = try #require(await chat.service.asked.last)
        let names = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name)
        #expect(url.host() == "api.open-meteo.com")
        #expect(names == ["latitude", "longitude", "current", "daily", "hourly", "forecast_days", "timezone"])
    }
}

@Suite struct WeatherAtATimeTests {
    @Test(arguments: [
        ("Weather in Kharghar tomorrow at 8 AM", "Kharghar", WeatherDay.tomorrow, 8),
        ("weather in Kharghar at 8 a.m. tomorrow", "Kharghar", .tomorrow, 8),
        ("what's the weather at 5 pm in Pune", "Pune", .today, 17),
        ("will it rain in Pune today at 17:00", "Pune", .today, 17),
        ("weather in New Delhi tomorrow at 8 in the evening", "New Delhi", .tomorrow, 20),
        ("what's the temperature in Pune at noon", "Pune", .today, 12),
    ])
    func aTimeIsNotPartOfTheCity(sentence: String, city: String, day: WeatherDay, hour: Int) {
        guard case .perform(.weather(let request)) = CommandParser().parse(sentence) else {
            Issue.record("not weather: \(sentence)")
            return
        }
        #expect(request == WeatherRequest(place: city, day: day, hour: hour), "\(sentence)")
    }

    @Test func theReplyIsForThatHourAndTheChainFollows() async throws {
        var chat = Chat()
        #expect(try await chat.say("Weather in Kharghar tomorrow at 8 AM")
            == "At 8 AM tomorrow in Kharghar, Maharashtra, India the forecast is 28 degrees Celsius, "
            + "some cloud, a 0 percent chance of rain.")
        #expect(try await chat.say("what time is the low")
            == "The forecast low in Kharghar tomorrow, 20 degrees Celsius, is around 6 AM.")
    }

    @Test func theHourIsKeptWhileAskingWhichCity() async throws {
        var chat = Chat()
        #expect(try await chat.say("weather tomorrow at 8 am") == WeatherWords.whichCity)
        #expect(try await chat.say("Kharghar").hasPrefix("At 8 AM tomorrow in Kharghar"))
    }
}
