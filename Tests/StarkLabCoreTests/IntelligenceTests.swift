import Foundation
import Testing

@testable import StarkLabCore

private func user(_ text: String) -> ConversationMessage { .init(role: .user, text: text) }
private func stark(_ text: String) -> ConversationMessage { .init(role: .assistant, text: text) }
private func notice(_ text: String) -> ConversationMessage { .init(role: .system, text: text) }
private func exchange(_ q: String, _ a: String) -> ConversationExchange { .init(user: q, assistant: a) }

/// Returns scripted results in order and records what it was asked.
private actor FakeModel: LanguageModel {
    private var script: [Result<String, LanguageModelError>]
    private(set) var requests: [ConversationContext] = []

    init(_ script: Result<String, LanguageModelError>...) { self.script = script }

    func generate(instructions: String, context: ConversationContext) async throws -> String {
        requests.append(context)
        return try script.removeFirst().get()
    }
}

@Suite struct ConversationContextTests {
    @Test func keepsOnlyCompletedExchanges() throws {
        let context = try #require(ConversationContext(history: [
            stark("greeting"),
            user("stopped before a reply"),
            user("first"), stark("one"),
            user("failed"), notice("Request failed"),
            notice("I didn't hear anything."),
            user("second"), stark("two"),
            user("third"),
        ]))
        #expect(context.earlier == [exchange("first", "one"), exchange("second", "two")])
        #expect(context.prompt == "third")
    }

    @Test func dropsTheOldestWhenOverBudgetWithoutLeavingGaps() throws {
        let long = String(repeating: "x", count: 100)
        let context = try #require(ConversationContext(history: [
            user("a"), stark("b"),
            user("big"), stark(long),
            user("c"), stark("d"),
            user("now"),
        ], characterBudget: 50))
        #expect(context.earlier == [exchange("c", "d")])
    }

    @Test func requiresANewUserMessage() {
        #expect(ConversationContext(history: []) == nil)
        #expect(ConversationContext(history: [user("hi"), stark("hello")]) == nil)
    }
}

@Suite struct ModelResponderTests {
    private let history = [
        user("q1"), stark("a1"), user("q2"), stark("a2"), user("q3"), stark("a3"),
        user("q4"), stark("a4"), user("now"),
    ]

    @Test func returnsTheModelsReplyAsPlainText() async throws {
        let model = FakeModel(.success("  ## Sky\n- It is **blue**, via `scatter`.\n"))
        let reply = try await ModelResponder(model: model).reply(to: history)
        #expect(reply == "Sky\nIt is blue, via scatter.")
    }

    @Test func forgetsOlderConversationWhenItDoesNotFit() async throws {
        let model = FakeModel(.failure(.tooLong), .failure(.tooLong), .success("ok"))
        #expect(try await ModelResponder(model: model).reply(to: history) == "ok")
        let requests = await model.requests
        #expect(requests.map(\.earlier.count) == [4, 2, 1])
        #expect(requests[1].earlier == [exchange("q3", "a3"), exchange("q4", "a4")])
        #expect(requests.allSatisfy { $0.prompt == "now" })
    }

    @Test func givesUpIfTheMessageAloneIsTooLong() async {
        let model = FakeModel(.failure(.tooLong))
        await #expect(throws: LanguageModelError.tooLong) {
            try await ModelResponder(model: model).reply(to: [user("enormous")])
        }
    }

    @Test func explainsARefusalAndAnUnavailableModel() async throws {
        let declined = ModelResponder(model: FakeModel(.failure(.declined)))
        #expect(try await declined.reply(to: history).contains("can't help with that"))

        let off = ModelResponder(model: FakeModel(.failure(.unavailable("It is turned off."))))
        #expect(try await off.reply(to: history).contains("It is turned off."))
    }

    @Test func anEmptyReplyIsAnError() async {
        let model = FakeModel(.success(" ** "))
        await #expect(throws: LanguageModelError.emptyReply) {
            try await ModelResponder(model: model).reply(to: history)
        }
    }

    @Test func instructionsDescribeLimitsAndTheOpenCommand() {
        let text = ModelResponder.instructions(on: Date(timeIntervalSince1970: 0))
        #expect(text.contains("you can't do that yet"))
        #expect(text.contains("say \"open\" and the app's name"))
        #expect(text.contains("1970") || text.contains("1969"))
    }

    @Test func plainTextLeavesOrdinarySymbolsAlone() {
        #expect(PlainText.clean("2 * 3 = 6 in file_name.txt - done") == "2 * 3 = 6 in file_name.txt - done")
    }
}

private actor CountingOpener: ApplicationOpening {
    private(set) var count = 0
    func open(_ application: InstalledApplication) async throws { count += 1 }
}

@Suite struct CommandsAndModelTests {
    @Test func commandsNeverReachTheModel() async throws {
        let model = FakeModel()
        let opener = CountingOpener()
        let responder = CommandResponder(
            opener: opener, installed: { sampleApplications }, fallback: ModelResponder(model: model))
        #expect(try await responder.reply(to: [user("open Chrome")]) == "Opened Google Chrome.")
        #expect(await model.requests.isEmpty)
    }

    @MainActor
    @Test func aModelReplyThatLooksLikeACommandDoesNothing() async {
        let opener = CountingOpener()
        let model = FakeModel(.success("open Google Chrome"), .success("fine"))
        let session = AssistantSession(
            responder: CommandResponder(
                opener: opener, installed: { sampleApplications }, fallback: ModelResponder(model: model)),
            voice: TimedSpeechOutput(duration: { _ in .zero }))
        session.send("say the words")
        await session.waitUntilSettled()
        session.send("thanks")
        await session.waitUntilSettled()
        #expect(session.messages.last?.text == "fine")
        #expect(await opener.count == 0)
    }
}
