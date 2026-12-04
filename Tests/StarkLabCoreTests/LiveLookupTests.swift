import Foundation
import Testing

@testable import StarkLabCore

private actor Page: SystemControl {
    private let text: String
    private let failsToRead: Bool
    private(set) var opened: [URL] = []
    private(set) var scripts: [(AutomationScript, [String])] = []

    init(_ text: String, failsToRead: Bool = false) {
        self.text = text
        self.failsToRead = failsToRead
    }

    func openInBackground(_ url: URL) async throws { opened.append(url) }
    func run(_ script: AutomationScript, arguments: [String]) async throws -> String {
        scripts.append((script, arguments))
        if script == .safariLookupRead {
            if failsToRead { throw ActionError.failed("Safari didn't accept that.") }
            return text
        }
        return ""
    }
    func open(_ url: URL, using application: InstalledApplication?) async throws {}
    func songSearchResults(from url: URL) async throws -> Data { Data() }
    func autoPlay(songTitled title: String) async throws -> AutoPlayAttempt { .off }
    func chooseNetflixProfile(named name: String) async throws -> ProfileChoice { .off }
    func shortcutNames() async throws -> [String] { [] }
    func runShortcut(named name: String) async throws {}
}

private actor Seen {
    private(set) var prompts: [String] = []
    func add(_ prompt: String) { prompts.append(prompt) }
}

private struct Writer: LanguageModel {
    let seen = Seen()
    func generate(instructions: String, context: ConversationContext) async throws -> String {
        await seen.add(context.prompt)
        return "Gold is 128,730 rupees per 10 grams in Navi Mumbai, says Groww."
    }
}

private struct Said: AssistantResponder {
    let text: String
    func reply(to history: [ConversationMessage]) async throws -> String { text }
}

private let goldPage = "Skip to main content\nAI Mode\nSearch Results\nShow more\nMax\n"
    + String(repeating: "24K gold in Navi Mumbai today is 12,873 rupees per gram. Groww\n", count: 80)

private func asked(_ text: String) -> [ConversationMessage] { [ConversationMessage(role: .user, text: text)] }

private func router(_ page: Page, writer: Writer = Writer(), usesChatGPT: Bool = true) -> RoutingResponder {
    RoutingResponder(
        apple: Said(text: "apple"), chatGPT: Said(text: "chatgpt"),
        answersWithChatGPT: { usesChatGPT }, controlsMac: { true },
        lookup: LiveLookupResponder(system: page, model: writer, mark: { "starkTEST" }))
}

@Suite struct LiveLookupTests {
    @Test(arguments: [true, false])
    func liveQuestionsAreSearchedAndAnsweredOnTheMac(usesChatGPT: Bool) async throws {
        let page = Page(goldPage), writer = Writer()
        var last = ReplyProgress(text: "", isComplete: false)
        for try await progress in router(page, writer: writer, usesChatGPT: usesChatGPT)
            .replyStream(to: asked("gold price today")) { last = progress }
        #expect(last.text.hasPrefix("Gold is") && last.answeredBy == .apple)
        let url = try #require(await page.opened.first)
        #expect(url.host() == "www.google.com" && url.absoluteString.contains("starkid=starkTEST"))
        #expect(await page.scripts.map(\.0) == [.safariLookupRead, .safariLookupClose])
        #expect(await page.scripts.map(\.1) == [["starkTEST"], ["starkTEST"]])
        let prompt = try #require(await writer.seen.prompts.first)
        #expect(prompt.hasPrefix("Question: gold price today") && !prompt.contains("Skip to main content"))
        #expect(prompt.count < LiveLookupResponder.charactersGiven + 200 && !prompt.contains("\nMax\n"))
    }

    @Test(arguments: ["what's my bank share price today", "what is gravity", "write a poem"])
    func privateAndOtherQuestionsAreNotSearched(question: String) async throws {
        let page = Page(goldPage)
        _ = try await router(page).reply(to: asked(question))
        #expect(await page.opened.isEmpty, "\(question)")
    }

    @Test(arguments: ["what's the news", "bitcoin price", "what's the cricket score", "latest news about India"])
    func newsScoresAndPricesAreLookedUp(question: String) async throws {
        let page = Page(goldPage)
        _ = try await router(page).reply(to: asked(question))
        #expect(await page.opened.count == 1, "\(question)")
    }

    @Test func theTabIsClosedEvenWhenReadingFails() async throws {
        let page = Page("", failsToRead: true)
        _ = try await router(page).reply(to: asked("bitcoin price"))
        #expect(await page.scripts.last?.0 == .safariLookupClose)
    }

    @Test func aBotCheckOrAnEmptyPageIsSaidPlainly() async throws {
        let blocked = Page("Our systems have detected unusual traffic from your computer network.")
        #expect(try await router(blocked).reply(to: asked("bitcoin price")) == LiveLookupResponder.botCheck)
        let writer = Writer()
        #expect(try await router(Page(""), writer: writer).reply(to: asked("bitcoin price"))
            == LiveLookupResponder.nothingRead)
        #expect(await writer.seen.prompts.isEmpty)
    }

    @Test func aShortFollowUpSearchesTheSameThingForTheNewPlace() async throws {
        let page = Page(goldPage)
        let responder = router(page)
        var history = asked("silver price right now")
        for next in ["India?", "what about Dubai"] {
            history.append(ConversationMessage(role: .assistant, text: try await responder.reply(to: history)))
            history.append(ConversationMessage(role: .user, text: next))
        }
        _ = try await responder.reply(to: history)
        let searched = await page.opened.compactMap {
            URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value
        }
        #expect(searched == ["silver price right now", "silver price right now India", "silver price right now Dubai"])
    }

    @Test(arguments: ["thanks", "why is that", "open Safari", "tell me more", "write me a long poem about it"])
    func otherRepliesEndTheLookup(next: String) async throws {
        let page = Page(goldPage)
        let responder = router(page)
        var history = asked("silver price right now")
        history.append(ConversationMessage(role: .assistant, text: try await responder.reply(to: history)))
        history.append(ConversationMessage(role: .user, text: next))
        _ = try await responder.reply(to: history)
        #expect(await page.opened.count == 1, "\(next)")
    }
}

@Suite struct RightNowQuestionTests {
    @Test(arguments: [
        "Amount of people playing GTA VI right now?", "how many people are playing Fortnite right now",
        "who is leading the election right now", "is Instagram down right now",
        "what is the most watched show on Netflix at the moment", "number of people watching the final today",
    ])
    func questionsAboutThisMomentAreLive(question: String) {
        #expect(RoutingRules.needsLiveInformation(question), "\(question)")
    }

    @Test(arguments: [
        "what time is it right now", "what's the date today", "what am I doing right now",
        "how are you right now", "what's on my screen right now", "how much battery is left right now",
        "which apps are open right now", "what is playing now", "how many days are there in this week",
        "how many calories should someone eat in a day", "explain what is happening right now in photosynthesis please",
        "write a poem about what the sea is doing right now",
    ])
    func otherQuestionsAreNot(question: String) {
        #expect(!RoutingRules.needsLiveInformation(question), "\(question)")
    }
}
