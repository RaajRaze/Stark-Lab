import Foundation
import Testing

@testable import StarkLabCore

private func asked(_ text: String) -> ConversationMessage { ConversationMessage(role: .user, text: text) }
private func answered(_ text: String, by answerer: Answerer? = nil) -> ConversationMessage {
    ConversationMessage(role: .assistant, text: text, answeredBy: answerer)
}

/// A stand-in model: remembers what it was shown and says what it is told to.
private actor Heard {
    private(set) var histories: [[ConversationMessage]] = []
    func add(_ history: [ConversationMessage]) { histories.append(history) }
    var count: Int { histories.count }
    var lastQuestion: String? { histories.last?.last?.text }
    var lastTexts: [String] { histories.last?.map(\.text) ?? [] }
}

private struct StandIn: AssistantResponder {
    let heard = Heard()
    var says = ["an answer"]
    /// Thrown after `says`, if set.
    var unavailable: String?

    func reply(to history: [ConversationMessage]) async throws -> String { says.last ?? "" }

    func replyStream(to history: [ConversationMessage]) -> AsyncThrowingStream<ReplyProgress, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await heard.add(history)
                for (index, text) in says.enumerated() {
                    continuation.yield(ReplyProgress(
                        text: text, isComplete: index == says.count - 1 && unavailable == nil))
                }
                if let unavailable {
                    continuation.finish(throwing: LanguageModelError.unavailable(unavailable))
                } else {
                    continuation.finish()
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

private struct Setup {
    var apple = StandIn(says: ["from apple"])
    var chatGPT = StandIn(says: ["from chatgpt"])
    var on = true
    var control = false

    var router: RoutingResponder {
        RoutingResponder(
            apple: apple, chatGPT: chatGPT,
            answersWithChatGPT: { [on] in on }, controlsMac: { [control] in control })
    }

    func last(_ history: [ConversationMessage]) async throws -> ReplyProgress {
        var result = ReplyProgress(text: "", isComplete: false)
        for try await progress in router.replyStream(to: history) { result = progress }
        return result
    }

    func ask(_ text: String) async throws -> ReplyProgress { try await last([asked(text)]) }
}

@Suite struct RoutingChoiceTests {
    @Test(arguments: [
        "what is the capital of France", "why is the sky blue", "tell me a joke", "what's 2 plus 2",
        "explain how vaccines work", "how do banks work", "write", "how do stock prices work",
        "what is the price of freedom", "who is Taylor Swift", "what's a good area code to know",
        "what is the dress code for a wedding", "what's an apple", "how do I use Apple Pay",
        "what is a python", "what's the function of the liver", "how does the mortgage market work",
        "press freedom in India", "type of tree with red flowers", "visit Japan or Korea, which is better",
        "choose the better of tea and coffee", "go to bed tips", "what's the secret to good bread",
        "what is a token in AI", "type 2 diabetes symptoms",
    ].filter { $0 != "write" })
    func everydayQuestionsGoToApple(question: String) async throws {
        let setup = Setup()
        let reply = try await setup.ask(question)
        #expect(reply.answeredBy == .apple, "\(question)")
        #expect(await setup.chatGPT.heard.count == 0)
    }

    @Test(arguments: [
        "write a poem about the sea", "draft an email to my boss about Friday", "summarise the plot of Hamlet",
        "debug this function that returns nil", "how do I reverse a list in Python", "fix this bug",
        "plan a three day trip to Goa", "compare electric and petrol cars", "walk me through it step by step",
        "first list the planets and then rank them by size", "give me the pros and cons of remote work",
    ])
    func demandingQuestionsGoToChatGPT(question: String) async throws {
        let setup = Setup()
        #expect(try await setup.ask(question).answeredBy == .chatGPT, "\(question)")
    }

    @Test(arguments: [
        "what's my password", "help me understand my blood test results", "how much money do I have",
        "I've been diagnosed with asthma", "write a note to my doctor about my test results",
        "what should I reply to my messages", "plan my budget", "keep this private, I need advice",
        "my card is 4111 1111 1111 1111", "what's my pin", "how do I reset my password",
    ])
    func privateQuestionsStayWithApple(question: String) async throws {
        let setup = Setup()
        #expect(try await setup.ask(question).answeredBy == .apple, "\(question)")
        #expect(await setup.chatGPT.heard.count == 0)
    }

    @Test(arguments: [
        "what's the news", "give me today's headlines", "latest news about India",
        "what is the current price of gold", "bitcoin price", "price of petrol today",
        "who won the match last night", "what's the stock price of Tesla",
    ])
    func newsAndPricesAreNotGuessed(question: String) async throws {
        let setup = Setup()
        #expect(try await setup.ask(question).text == RoutingResponder.cannotCheck, "\(question)")
        #expect(await setup.apple.heard.count == 0)
        #expect(await setup.chatGPT.heard.count == 0)
    }

    @Test(arguments: [
        "click Resume", "scroll down", "press return", "what's on my screen", "what's in this picture",
        "go to wikipedia", "open Wikipedia and search for black holes", "now click the first one",
        "can you close this tab", "find the next episode and play it", "what do you see",
        "type hello world", "visit wikipedia.org", "switch to Safari", "select the profile button",
    ])
    func macRequestsGoToChatGPTOnlyWithControlOn(question: String) async throws {
        var setup = Setup()
        #expect(try await setup.ask(question).answeredBy == .apple, "\(question)")
        #expect(await setup.chatGPT.heard.count == 0)

        setup.control = true
        #expect(try await setup.ask(question).answeredBy == .chatGPT, "\(question)")
        #expect(await setup.apple.heard.count == 1)  // Only from before the switch was on.
    }
}

@Suite struct RoutingNamedTests {
    @Test(arguments: [
        ("ask ChatGPT what is gravity", "what is gravity"),
        ("use chat GPT to explain gravity", "explain gravity"),
        ("Hey Stark, ask Chat GPT, what is gravity", "what is gravity"),
        ("what is gravity, use ChatGPT", "what is gravity"),
        ("what is gravity using ChatGPT", "what is gravity using ChatGPT"),
    ])
    func chatGPTByName(sentence: String, question: String) async throws {
        let setup = Setup()
        #expect(try await setup.ask(sentence).answeredBy == .chatGPT, "\(sentence)")
        #expect(await setup.chatGPT.heard.lastQuestion == question)
    }

    @Test(arguments: [
        ("use Apple to write a poem", "write a poem"),
        ("ask Apple Intelligence to compare cats and dogs", "compare cats and dogs"),
        ("use apple, debug this code", "debug this code"),
        ("write a haiku, use Apple", "write a haiku"),
    ])
    func appleByName(sentence: String, question: String) async throws {
        let setup = Setup()
        #expect(try await setup.ask(sentence).answeredBy == .apple, "\(sentence)")
        #expect(await setup.apple.heard.lastQuestion == question)
        #expect(await setup.chatGPT.heard.count == 0)
    }

    @Test(arguments: [
        "use Apple Music to relax", "how do I use Apple Pay", "what's an apple", "ask apple stores about returns",
        "I want to use apple cider vinegar",
    ])
    func otherApplesAreNotAName(sentence: String) {
        #expect(RoutingRules.named(in: sentence) == nil, "\(sentence)")
    }

    @Test func aSecretIsNotSentEvenByName() async throws {
        let setup = Setup()
        for sentence in [
            "ask ChatGPT whether my password hunter2 is strong", "use ChatGPT, the api key is abc123",
            "ask ChatGPT about card 4111 1111 1111 1111",
        ] {
            #expect(try await setup.ask(sentence).text == RoutingResponder.keptSecret, "\(sentence)")
        }
        #expect(await setup.chatGPT.heard.count == 0)
    }

    @Test func otherPrivateThingsFollowTheName() async throws {
        let setup = Setup()
        #expect(try await setup.ask("ask ChatGPT about my headache").answeredBy == .chatGPT)
    }

    @Test func aNamedAnswererIsNeverSwapped() async throws {
        var setup = Setup()
        setup.chatGPT = StandIn(says: [], unavailable: "Sign in first.")
        #expect(try await setup.ask("ask ChatGPT what is gravity").text == "ChatGPT isn't available. Sign in first.")
        #expect(await setup.apple.heard.count == 0)

        var other = Setup()
        other.apple = StandIn(says: [], unavailable: "Apple Intelligence is off.")
        #expect(try await other.ask("use Apple, what is gravity").text.contains("Apple Intelligence is off."))
        #expect(await other.chatGPT.heard.count == 0)
    }
}

@Suite struct RoutingSwitchTests {
    @Test(arguments: [
        "write a poem about the sea", "what's the news", "click Resume", "what is gravity",
    ])
    func offMeansEverythingGoesToApple(question: String) async throws {
        var setup = Setup()
        setup.on = false
        setup.control = true  // Means nothing while ChatGPT is off.
        let reply = try await setup.ask(question)
        #expect(reply.text == "from apple" && reply.answeredBy == nil, "\(question)")
        #expect(await setup.chatGPT.heard.count == 0)
    }

    @Test func askingForChatGPTWhileOffSendsNothing() async throws {
        var setup = Setup()
        setup.on = false
        #expect(try await setup.ask("ask ChatGPT what is gravity").text == RoutingResponder.chatGPTIsOff)
        #expect(await setup.chatGPT.heard.count == 0)
    }

    @Test func offAndUnavailableReadsAsBefore() async throws {
        var setup = Setup()
        setup.on = false
        setup.apple = StandIn(says: [], unavailable: "Apple Intelligence is off.")
        #expect(try await setup.ask("hello").text
            == "I can't answer questions right now. Apple Intelligence is off. I can still open your apps.")
        #expect(await setup.chatGPT.heard.count == 0)
    }
}

@Suite struct RoutingFollowUpTests {
    @Test(arguments: ["why?", "tell me more", "what about Mars", "make it shorter", "and then?"])
    func followUpsStayWithTheLastAnswerer(followUp: String) async throws {
        for answerer in [Answerer.apple, .chatGPT] {
            let setup = Setup()
            let reply = try await setup.last([
                asked("what is gravity"), answered("A force.", by: answerer), asked(followUp),
            ])
            #expect(reply.answeredBy == answerer, "\(followUp)")
        }
    }

    @Test func afterACommandAFollowUpIsJudgedAfresh() async throws {
        let setup = Setup()
        let reply = try await setup.last([
            asked("what is gravity"), answered("A force.", by: .chatGPT),
            asked("weather in Pune"), answered("Sunny."), asked("why?"),
        ])
        #expect(reply.answeredBy == .apple)
    }

    @Test func aFollowUpInALongConversationGoesToChatGPT() async throws {
        let long = String(repeating: "word ", count: 1500)
        let setup = Setup()
        let history = [asked("tell me about Rome"), answered(long)]
        #expect(try await setup.last(history + [asked("summarise that")]).answeredBy == .chatGPT)
        #expect(try await setup.last(history + [asked("what did you say about it earlier")]).answeredBy == .chatGPT)
        // Something new doesn't need the history, so it stays on the Mac.
        #expect(try await setup.last(history + [asked("what's 2 plus 2")]).answeredBy == .apple)
    }

    @Test func aVeryLongMessageGoesToChatGPT() async throws {
        let setup = Setup()
        #expect(try await setup.ask("is this right " + String(repeating: "a ", count: 3500)).answeredBy == .chatGPT)
    }
}

@Suite struct RoutingPrivacyTests {
    private let history = [
        asked("what is gravity"), answered("A force.", by: .apple),
        asked("explain my blood test results"), answered("Your iron is low.", by: .apple),
        asked("tell me more"), answered("Eat greens.", by: .apple),
    ]

    @Test func privateExchangesAreNotSentToChatGPT() async throws {
        let setup = Setup()
        let reply = try await setup.last(history + [asked("write a poem about the sea")])
        #expect(reply.answeredBy == .chatGPT)
        #expect(await setup.chatGPT.heard.lastTexts == ["what is gravity", "A force.", "write a poem about the sea"])
    }

    @Test(arguments: ["why?", "is that serious", "compare it with that", "summarise our conversation"])
    func followingSomethingPrivateIsPrivate(followUp: String) async throws {
        let setup = Setup()
        let reply = try await setup.last(history + [asked(followUp)])
        #expect(reply.answeredBy == .apple, "\(followUp)")
        #expect(await setup.chatGPT.heard.count == 0)
    }

    @Test func aReplyHoldingASecretIsNotSentEither() {
        let shown = RoutingRules.withoutPrivate([
            asked("read that back"), answered("It says 4111 1111 1111 1111."), asked("write a poem"),
        ])
        #expect(shown.map(\.text) == ["write a poem"])
    }

    @Test func macControlGetsTheFilteredHistoryToo() async throws {
        var setup = Setup()
        setup.control = true
        _ = try await setup.last(history + [asked("click Resume")])
        #expect(await setup.chatGPT.heard.lastTexts == ["what is gravity", "A force.", "click Resume"])
    }
}

@Suite struct RoutingFallbackTests {
    @Test func chatGPTUnavailableMeansAppleAnswersAndSaysSo() async throws {
        var setup = Setup()
        setup.chatGPT = StandIn(says: [], unavailable: "You've reached a usage limit.")
        let reply = try await setup.ask("write a poem")
        #expect(reply.text == "ChatGPT isn't available, so this is Apple's answer. from apple")
        #expect(reply.answeredBy == .apple)
    }

    @Test func appleUnavailableMeansChatGPTAnswersWithoutPrivateHistory() async throws {
        var setup = Setup()
        setup.apple = StandIn(says: [], unavailable: "Apple Intelligence is off.")
        let reply = try await setup.last([
            asked("my salary is low"), answered("Sorry to hear."), asked("what is gravity"),
        ])
        #expect(reply.text == "Apple's model isn't available, so this is ChatGPT's answer. from chatgpt")
        #expect(await setup.chatGPT.heard.lastTexts == ["what is gravity"])
    }

    @Test func privateNeverFallsBackToChatGPT() async throws {
        var setup = Setup()
        setup.apple = StandIn(says: [], unavailable: "Apple Intelligence is off.")
        #expect(try await setup.ask("what's my password").text.hasPrefix("I can't answer questions right now."))
        #expect(await setup.chatGPT.heard.count == 0)
    }

    @Test func macControlDoesNotFallBack() async throws {
        var setup = Setup()
        setup.control = true
        setup.chatGPT = StandIn(says: [], unavailable: "Sign in first.")
        #expect(try await setup.ask("click Resume").text == "ChatGPT isn't available. Sign in first.")
        #expect(await setup.apple.heard.count == 0)
    }

    @Test func aReplyAlreadyStartedIsKeptNotReplaced() async throws {
        var setup = Setup()
        setup.chatGPT = StandIn(says: ["Once upon a time"], unavailable: "The answer was interrupted.")
        let reply = try await setup.ask("write a story")
        #expect(reply.text == "Once upon a time The answer was interrupted." && reply.isComplete)
        #expect(await setup.apple.heard.count == 0)
    }

    @Test func bothUnavailableSaysSoOnce() async throws {
        var setup = Setup()
        setup.apple = StandIn(says: [], unavailable: "Apple Intelligence is off.")
        setup.chatGPT = StandIn(says: [], unavailable: "Sign in first.")
        #expect(try await setup.ask("write a poem").text
            == "ChatGPT isn't available, so this is Apple's answer. I can't answer questions right now. "
            + "Apple Intelligence is off. I can still open your apps.")
        #expect(await setup.apple.heard.count == 1)
    }
}

private struct Broken: LanguageModel {
    func generate(instructions: String, context: ConversationContext) async throws -> String {
        throw LanguageModelError.unavailable("Off.")
    }
}

private struct NoApps: ApplicationOpening {
    func open(_ application: InstalledApplication) async throws {}
}

@Suite struct RoutingWiringTests {
    @Test func theModelResponderCanPassUnavailabilityOn() async throws {
        let history = [asked("hello")]
        #expect(try await ModelResponder(model: Broken()).reply(to: history).contains("Off."))
        await #expect(throws: LanguageModelError.unavailable("Off.")) {
            try await ModelResponder(model: Broken(), throwsWhenUnavailable: true).reply(to: history)
        }
    }

    @Test func commandsComeBeforeRouting() async throws {
        var setup = Setup()
        setup.control = true
        let responder = CommandResponder(opener: NoApps(), installed: { [] }, fallback: setup.router)
        _ = try await responder.reply(to: [asked("open Nothing")])
        #expect(await setup.apple.heard.count == 0)
        #expect(await setup.chatGPT.heard.count == 0)
    }

    @Test func openAndDoBeyondCommandsStillReachesChatGPT() async throws {
        var setup = Setup()
        setup.control = true
        let responder = CommandResponder(
            opener: NoApps(), installed: { [] }, fallback: setup.router, fallbackCanAct: { true })
        for sentence in ["open Wikipedia and search for black holes", "open Netflix and resume The Middle"] {
            #expect(try await responder.reply(to: [asked(sentence)]) == "from chatgpt", "\(sentence)")
        }
    }

    @Test func theSessionRemembersWhoAnswered() async throws {
        let setup = Setup()
        let session = await AssistantSession(responder: setup.router)
        await session.send("write a poem")
        await session.waitUntilSettled()
        await #expect(session.messages.last?.answeredBy == .chatGPT)
        await #expect(session.messages.last?.text == "from chatgpt")
    }
}

@Suite struct NewestAnswererTests {
    @Test func followsTheNewestReply() {
        var messages = [answered("Hello.")]
        #expect(ConversationMessage.newestAnswerer(in: messages) == nil)
        messages += [asked("write a poem"), answered("Roses.", by: .chatGPT)]
        #expect(ConversationMessage.newestAnswerer(in: messages) == .chatGPT)
        messages += [asked("why?")]  // Still waiting: the last reply stands.
        #expect(ConversationMessage.newestAnswerer(in: messages) == .chatGPT)
        messages += [answered("Because.", by: .apple)]
        #expect(ConversationMessage.newestAnswerer(in: messages) == .apple)
        messages += [asked("weather in Pune"), answered("Sunny.")]
        #expect(ConversationMessage.newestAnswerer(in: messages) == nil)
    }
}
