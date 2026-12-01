import Foundation
import Testing

@testable import StarkLabCore

private struct StubResponder: AssistantResponder {
    var delay: Duration = .zero
    var failure: Failure?

    struct Failure: LocalizedError {
        var errorDescription: String? { "No connection." }
    }

    func reply(to history: [ConversationMessage]) async throws -> String {
        try await Task.sleep(for: delay)
        if let failure { throw failure }
        return "echo: \(history.last?.text ?? "")"
    }
}

@MainActor
private func makeSession(
    _ responder: StubResponder = StubResponder(), speaking: Duration = .zero
) -> AssistantSession {
    AssistantSession(responder: responder, voice: TimedSpeechOutput(duration: { _ in speaking }))
}

@MainActor
@Suite struct AssistantSessionTests {
    @Test func exchangeAppendsBothMessagesAndReturnsToIdle() async {
        let session = makeSession()
        #expect(session.send("  hello \n"))
        #expect(session.state == .thinking)

        await session.waitUntilSettled()

        #expect(session.state == .idle)
        #expect(session.messages.suffix(2).map(\.text) == ["hello", "echo: hello"])
        #expect(session.messages.suffix(2).map(\.role) == [.user, .assistant])
    }

    @Test func blankInputIsIgnored() {
        let session = makeSession()
        let before = session.messages
        #expect(!session.send("   \n "))
        #expect(session.state == .idle)
        #expect(session.messages == before)
    }

    @Test func replyIsShownWhileSpeaking() async throws {
        let session = makeSession(speaking: .seconds(30))
        session.send("hi")
        try await waitFor { session.state == .speaking }
        #expect(session.messages.last?.text == "echo: hi")
        session.stop()
        #expect(session.state == .idle)
    }

    @Test func stopDiscardsAPendingReply() async throws {
        let session = makeSession(StubResponder(delay: .milliseconds(80)))
        session.send("hi")
        session.stop()
        try await Task.sleep(for: .milliseconds(200))
        #expect(session.state == .idle)
        #expect(session.messages.last?.role == .user)
    }

    @Test func previewIsNotOverwrittenByASupersededExchange() async throws {
        let session = makeSession(StubResponder(delay: .milliseconds(80)))
        session.send("hi")
        session.preview(.listening)
        try await Task.sleep(for: .milliseconds(200))
        #expect(session.state == .listening)
        #expect(session.isPreviewing)
    }

    @Test func newMessageSupersedesTheOneInFlight() async {
        let session = makeSession(StubResponder(delay: .milliseconds(40)))
        session.send("first")
        session.send("second")
        await session.waitUntilSettled()
        let replies = session.messages.dropFirst().filter { $0.role == .assistant }
        #expect(replies.map(\.text) == ["echo: second"])
    }

    @Test func failureIsReportedAndStateRecovers() async {
        let session = makeSession(StubResponder(failure: .init()))
        session.send("hi")
        await session.waitUntilSettled()
        #expect(session.state == .idle)
        #expect(session.messages.last?.role == .system)
        #expect(session.messages.last?.text.contains("No connection.") == true)
    }

    @Test func clearingEmptiesTheTranscript() {
        let session = makeSession()
        session.preview(.speaking)
        session.clearConversation()
        #expect(session.messages.isEmpty)
        #expect(session.state == .idle)
        #expect(!session.isPreviewing)
    }

    @Test func speakingDurationIsBounded() {
        #expect(TimedSpeechOutput.estimatedDuration(for: "ok") == .seconds(1.5))
        #expect(TimedSpeechOutput.estimatedDuration(for: String(repeating: "a", count: 5000)) == .seconds(8))
    }

    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(condition())
    }
}
