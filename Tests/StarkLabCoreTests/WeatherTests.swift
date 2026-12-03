import Foundation
import Testing

@testable import StarkLabCore

private func request(_ sentence: String) -> WeatherRequest? {
    guard case .perform(.weather(let request)) = CommandParser().parse(sentence) else { return nil }
    return request
}

@Suite struct WeatherParsingTests {
    @Test(arguments: [
        ("what's the weather in Toronto", "Toronto"),
        ("What's what's the weather in Canada", "Canada"),
        ("What’s the weather like in New York right now?", "New York"),
        ("hey stark, how's the weather in Pune today", "Pune"),
        ("can you tell me the weather for London please", "London"),
        ("weather in Mumbai", "Mumbai"),
        ("what is the temperature in Delhi", "Delhi"),
        ("how hot is it in Dubai right now", "Dubai"),
        ("is it raining in Bangalore", "Bangalore"),
        ("what is the weather in The Hague", "The Hague"),
        ("weather today in Toronto", "Toronto"),
        ("do I need an umbrella in London", "London"),
    ])
    func findsTheCity(sentence: String, city: String) {
        #expect(request(sentence) == WeatherRequest(place: city, day: .today))
    }

    @Test(arguments: [
        "what's the weather in Paris tomorrow", "weather tomorrow in Paris",
        "what's tomorrow's weather in Paris", "will it rain in Paris tomorrow",
        "what's the forecast for tomorrow in Paris",
    ])
    func findsTomorrow(sentence: String) {
        #expect(request(sentence) == WeatherRequest(place: "Paris", day: .tomorrow))
    }

    @Test(arguments: [
        "what's the weather", "weather", "what's the weather like today", "will it rain today",
        "what's the weather here", "what is the temperature outside", "what's the weather outside",
    ])
    func askingWithoutACity(sentence: String) {
        #expect(request(sentence) == WeatherRequest(place: nil, day: .today), "\(sentence)")
    }

    @Test(arguments: [
        "what's the weather in Pune this week", "will it rain in Pune on Friday",
        "weather in Pune the day after tomorrow",
    ])
    func otherDaysAreNotPretended(sentence: String) {
        #expect(request(sentence)?.day == .other, "\(sentence)")
    }

    @Test(arguments: [
        "what is the temperature of the sun", "how hot is it in the core of the earth",
        "is it cold", "weather patterns are interesting", "why does the weather change",
        "what's the weather like on Mars", "don't tell me the weather", "how do I check the weather",
        "what is the temperature in celsius of boiling water",
    ])
    func leavesOtherQuestionsToTheModel(sentence: String) {
        #expect(request(sentence) == nil, "\(sentence)")
    }

    @Test func otherCommandsAreUnchanged() {
        #expect(CommandParser().parse("open Weather") == .openApplication(names: ["weather"]))
        #expect(CommandParser().parse("search for weather in Pune")
            == .perform(.webSearch(query: "weather in Pune", site: .web, browser: nil)))
        #expect(CommandParser().parse("set a timer for 10 minutes")
            == .perform(.timer(.start(seconds: 600, label: nil))))
    }
}

@Suite struct WeatherPlaceTests {
    @Test(arguments: ["Canada", "india", "the USA", "UK", "England", "California", "Goa", "Ontario", "Europe"])
    func countriesAndStatesAreTooBig(place: String) {
        #expect(WeatherPlaces.isTooBig(place), "\(place)")
    }

    @Test(arguments: ["Toronto", "Mumbai", "New York", "Delhi", "Singapore", "Quebec", "Hong Kong"])
    func citiesAreNot(place: String) {
        #expect(!WeatherPlaces.isTooBig(place), "\(place)")
    }

    @Test func oldNamesAndAreasAreSearchedProperly() {
        #expect(WeatherPlaces.searches(for: "Bangalore").map(\.name) == ["Bengaluru"])
        #expect(WeatherPlaces.searches(for: "Washington DC").first?.within == "District of Columbia")
        let split = WeatherPlaces.searches(for: "Toronto Canada")
        #expect(split.map(\.name) == ["Toronto Canada", "Toronto"])
        #expect(split.last?.within == "Canada")
    }

    @Test func requestsCarryOnlyTheCityAndCoordinates() throws {
        let search = try #require(OpenMeteo.searchURL("Toronto & more+"))
        #expect(search.scheme == "https" && OpenMeteo.hosts.contains(search.host() ?? ""))
        #expect(search.absoluteString.contains("name=Toronto%20%26%20more%2B"))
        let place = OpenMeteo.Place(
            name: "Toronto", region: "Ontario", country: "Canada", countryCode: "CA",
            latitude: 43.70643, longitude: -79.39864, isCountry: false)
        let forecast = try #require(OpenMeteo.forecastURL(for: place))
        #expect(forecast.scheme == "https" && OpenMeteo.hosts.contains(forecast.host() ?? ""))
        #expect(forecast.absoluteString.contains("latitude=43.7064&longitude=-79.3986"))
        #expect(place.spoken == "Toronto, Ontario, Canada")
    }

    @Test func unreadableRepliesAreReported() {
        #expect(throws: ActionError.self) { try OpenMeteo.places(from: Data("oops".utf8)) }
        #expect(throws: ActionError.self) { try OpenMeteo.forecast(from: Data("{}".utf8)) }
    }
}

/// A weather service with one country and two cities.
private actor Sky: SystemControl {
    private(set) var asked: [String] = []

    func weatherData(from url: URL) async throws -> Data {
        asked.append(url.absoluteString)
        func json(_ text: String) -> Data { Data(text.utf8) }
        if url.host() == "api.open-meteo.com" {
            return json("""
                {"current":{"temperature_2m":-3.4,"weather_code":71},
                 "daily":{"weather_code":[73,61],"temperature_2m_max":[1.6,8.2],
                          "temperature_2m_min":[-6.5,2.0],"precipitation_probability_max":[40,null]}}
                """)
        }
        let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "name" }?.value
        switch name {
        case "Toronto":
            return json("""
                {"results":[{"name":"Toronto","admin1":"Ontario","country":"Canada","country_code":"CA",
                 "feature_code":"PPLA","latitude":43.7,"longitude":-79.4}]}
                """)
        case "Ruritania":
            return json("""
                {"results":[{"name":"Ruritania","country":"Ruritania","feature_code":"PCLI",
                 "latitude":1,"longitude":2}]}
                """)
        default:
            return json("{}")
        }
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

/// Keeps the conversation, as the session does.
private struct Chat {
    let sky = Sky()
    let responder: CommandResponder
    var history: [ConversationMessage] = []

    init() {
        responder = CommandResponder(
            opener: NoApps(), performer: ActionPerformer(system: sky), installed: { [] }, fallback: Model())
    }

    mutating func say(_ text: String) async throws -> String {
        history.append(ConversationMessage(role: .user, text: text))
        let reply = try await responder.reply(to: history)
        history.append(ConversationMessage(role: .assistant, text: reply))
        return reply
    }
}

@Suite struct WeatherReplyTests {
    @Test func todayNamesThePlaceInFull() async throws {
        var chat = Chat()
        #expect(try await chat.say("what's the weather in Toronto") ==
            "In Toronto, Ontario, Canada it's minus 3 degrees Celsius right now, with light snow. "
            + "Today has a high of 2, a low of minus 7, and a 40 percent chance of snow.")
    }

    @Test func tomorrowLeavesOutWhatIsMissing() async throws {
        var chat = Chat()
        #expect(try await chat.say("weather in Toronto tomorrow") ==
            "Tomorrow in Toronto, Ontario, Canada: light rain, a high of 8, a low of 2 degrees Celsius.")
    }

    @Test func theArticleFitsTheNumber() {
        func said(_ percent: Int) -> String {
            let day = OpenMeteo.Forecast.Day(code: 61, high: 20, low: 10, rainChance: percent)
            return WeatherWords.report(
                OpenMeteo.Forecast(temperature: 15, code: nil, days: [day]), in: "Pune", day: .today)
        }
        #expect(said(8).contains("an 8 percent chance"))
        #expect(said(80).contains("an 80 percent chance"))
        #expect(said(40).contains("a 40 percent chance"))
    }

    @Test func aCountrySendsNothingAndAsksWhichCity() async throws {
        var chat = Chat()
        #expect(try await chat.say("What's what's the weather in Canada")
            == "Canada is too big for one forecast. Which city?")
        #expect(await chat.sky.asked.isEmpty)
        #expect(try await chat.say("Toronto").hasPrefix("In Toronto, Ontario, Canada"))
    }

    @Test func theCityAnswerKeepsTheDayAskedAbout() async throws {
        var chat = Chat()
        #expect(try await chat.say("what's the weather tomorrow") == "Which city would you like the weather for?")
        #expect(try await chat.say("how about Toronto").hasPrefix("Tomorrow in Toronto"))
    }

    @Test func aMisheardCityCanBeSaidAgain() async throws {
        var chat = Chat()
        #expect(try await chat.say("weather in Torotno")
            == "I couldn't find a place called “Torotno”. Which city did you mean?")
        #expect(try await chat.say("Toronto").hasPrefix("In Toronto"))
    }

    @Test func aCountryTheListMissesIsStillCaught() async throws {
        var chat = Chat()
        #expect(try await chat.say("weather in Ruritania") == "Ruritania is too big for one forecast. Which city?")
        #expect(await chat.sky.asked.count == 1)
    }

    @Test func aBareCityMeansNothingWithoutTheQuestion() async throws {
        var chat = Chat()
        #expect(try await chat.say("Toronto") == "model reply")
        _ = try await chat.say("what's the weather")
        #expect(try await chat.say("why is the sky blue") == "model reply")
        // The question has gone by.
        #expect(try await chat.say("Toronto") == "model reply")
        #expect(await chat.sky.asked.isEmpty)
    }

    @Test func neverMindEndsIt() async throws {
        var chat = Chat()
        _ = try await chat.say("what's the weather")
        #expect(try await chat.say("never mind") == "Okay.")
        #expect(await chat.sky.asked.isEmpty)
    }

    @Test func anotherCommandStillWins() async throws {
        var chat = Chat()
        _ = try await chat.say("what's the weather")
        #expect(try await chat.say("open Toronto").contains("couldn't find an app"))
        #expect(await chat.sky.asked.isEmpty)
    }

    @Test func aReplyAloneNeverMakesABareCityACommand() async throws {
        // The same words as STARK's question, but said by the model: nothing is looked up.
        var chat = Chat()
        chat.history = [
            ConversationMessage(role: .user, text: "say something"),
            ConversationMessage(role: .assistant, text: "Which city would you like the weather for?"),
        ]
        #expect(try await chat.say("Toronto") == "model reply")
        #expect(await chat.sky.asked.isEmpty)
    }

    @Test func otherDaysSendNothing() async throws {
        var chat = Chat()
        #expect(try await chat.say("weather in Toronto next week") == "I can only get the weather for today and tomorrow.")
        #expect(await chat.sky.asked.isEmpty)
    }

    @Test func aQuestionBackOpensTheMicrophone() {
        #expect(CommandResponder.asksForMore(WeatherWords.whichCity))
        #expect(CommandResponder.asksForMore(WeatherWords.tooBig("canada")))
        #expect(CommandResponder.asksForMore(WeatherWords.notFound("Xyz")))
        #expect(!CommandResponder.asksForMore(WeatherWords.onlyTwoDays))
    }
}
