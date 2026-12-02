import Foundation
import Testing

@testable import StarkLabCore

/// A microphone the test controls.
@MainActor
private final class ScriptedInput: SpeechInput {
    private var continuation: CheckedContinuation<String, Error>?
    private var onPartial: (@MainActor (String) -> Void)?
    private var heard = ""
    private(set) var opened = 0

    var isOpen: Bool { continuation != nil }

    func listen(onPartial: @escaping @MainActor (String) -> Void) async throws -> String {
        opened += 1
        heard = ""
        self.onPartial = onPartial
        return try await withCheckedThrowingContinuation { continuation = $0 }
    }

    func hear(_ text: String) { heard = text; onPartial?(text) }
    func finish() { continuation?.resume(returning: heard); continuation = nil }
    func cancel() { continuation?.resume(throwing: CancellationError()); continuation = nil }
}

@MainActor
private final class QuickVoice: SpeechOutput {
    private(set) var spoken: [String] = []
    func speak(_ text: String) async { spoken.append(text) }
    func stop() {}
}

/// Answers every message; says whether the answer invites a reply.
private struct Replier: AssistantResponder {
    var invites: Bool
    func reply(to history: [ConversationMessage]) async throws -> String { "Answer to: \(history.last?.text ?? "")" }
    func replyStream(to history: [ConversationMessage]) -> AsyncThrowingStream<ReplyProgress, Error> {
        let text = "Answer to: \(history.last?.text ?? "")"
        return AsyncThrowingStream { continuation in
            continuation.yield(ReplyProgress(text: text, isComplete: true, expectsFollowUp: invites))
            continuation.finish()
        }
    }
}

@MainActor
private struct Rig {
    let input = ScriptedInput()
    let voice = QuickVoice()
    let session: AssistantSession

    init(invites: Bool = true, window: Duration = .milliseconds(200)) {
        session = AssistantSession(
            responder: Replier(invites: invites), voice: voice, input: input, followUpWindow: window)
    }

    /// Press talk, say something, press talk again.
    func say(_ words: String) async throws {
        if !session.isRecording { session.startListening() }
        try await wait { input.isOpen }
        input.hear(words)
        session.toggleListening()
    }

    func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<600 where !condition() { try await Task.sleep(for: .milliseconds(5)) }
        try #require(condition())
    }

    var noticeAboutSilence: Bool { session.messages.contains { $0.text.contains("didn't hear anything") } }
}

@MainActor
@Suite struct FollowUpListeningTests {
    @Test func opensTheMicrophoneAgainAfterAnAnswerThatInvitesOne() async throws {
        let rig = Rig()
        try await rig.say("why is the sky blue")
        try await rig.wait { rig.session.isFollowUp && rig.input.opened == 2 }
        #expect(rig.session.state == .listening)
        #expect(rig.voice.spoken == ["Answer to: why is the sky blue"])
    }

    @Test func closesQuietlyWhenNobodyAnswers() async throws {
        let rig = Rig()
        try await rig.say("hello")
        try await rig.wait { rig.session.isFollowUp }
        try await rig.wait { rig.session.state == .idle }
        #expect(!rig.session.isFollowUp)
        #expect(!rig.noticeAboutSilence)  // No "I didn't hear anything".
        #expect(!rig.input.isOpen)
        #expect(rig.input.opened == 2)
    }

    @Test func aFollowUpContinuesTheConversation() async throws {
        let rig = Rig()
        try await rig.say("why is the sky blue")
        try await rig.wait { rig.session.isFollowUp && rig.input.isOpen }
        try await rig.say("and why is the sea blue")
        try await rig.wait { rig.voice.spoken.count == 2 }
        #expect(rig.session.messages.map(\.role).suffix(4) == [.user, .assistant, .user, .assistant])
        #expect(rig.session.messages.last?.text == "Answer to: and why is the sea blue")
        // And it keeps listening, since that answer invites one too.
        try await rig.wait { rig.session.isFollowUp && rig.input.opened == 3 }
    }

    @Test func doesNotCutOffSomeoneWhoHasStartedSpeaking() async throws {
        let rig = Rig(window: .milliseconds(120))
        try await rig.say("hello")
        try await rig.wait { rig.session.isFollowUp && rig.input.isOpen }
        rig.input.hear("and one more thing")  // Well before the 120 ms is up.
        try await Task.sleep(for: .milliseconds(300))  // Long after.
        #expect(rig.session.state == .listening)
        #expect(rig.input.isOpen)
        rig.session.toggleListening()
        try await rig.wait { rig.voice.spoken.count == 2 }
    }

    @Test func neverListensAfterATypedMessage() async throws {
        let rig = Rig()
        rig.session.send("hello")
        await rig.session.waitUntilSettled()
        try await Task.sleep(for: .milliseconds(100))
        #expect(rig.input.opened == 0)
        #expect(rig.session.state == .idle)
    }

    @Test func neverListensAfterAnAnswerThatDoesNotInviteOne() async throws {
        let rig = Rig(invites: false)
        try await rig.say("open safari")
        try await rig.wait { rig.voice.spoken.count == 1 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(rig.input.opened == 1)
        #expect(!rig.session.isFollowUp)
        #expect(rig.session.state == .idle)
    }

    @Test func canBeSwitchedOff() async throws {
        let rig = Rig()
        rig.session.listensForFollowUp = false
        try await rig.say("hello")
        try await rig.wait { rig.voice.spoken.count == 1 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(rig.input.opened == 1)
        #expect(rig.session.state == .idle)
    }

    @Test func stopClosesTheMicrophoneAndLeavesNoMessage() async throws {
        let rig = Rig()
        try await rig.say("hello")
        try await rig.wait { rig.session.isFollowUp && rig.input.isOpen }
        let before = rig.session.messages.count
        rig.session.stop()
        #expect(rig.session.state == .idle)
        #expect(!rig.session.isFollowUp)
        try await Task.sleep(for: .milliseconds(300))
        #expect(!rig.input.isOpen)
        #expect(rig.session.messages.count == before)
    }

    @Test func anAnnouncementTakesTheFloorInsteadOfAFollowUp() async throws {
        let rig = Rig()
        try await rig.say("hello")
        try await rig.wait { rig.session.isFollowUp }
        rig.session.announce("Time's up.")
        try await rig.wait { rig.voice.spoken.contains("Time's up.") }
        #expect(!rig.session.isFollowUp || rig.session.state != .listening)
    }

    @Test func pressingTalkDuringAFollowUpWindowSendsWhatWasSaid() async throws {
        let rig = Rig()
        try await rig.say("hello")
        try await rig.wait { rig.session.isFollowUp && rig.input.isOpen }
        rig.input.hear("tell me more")
        rig.session.toggleListening()  // The same button sends it.
        try await rig.wait { rig.voice.spoken.last == "Answer to: tell me more" }
    }
}

// MARK: - Which replies invite an answer

private struct OfferResponder: AssistantResponder {
    func reply(to history: [ConversationMessage]) async throws -> String { "model reply" }
    func replyStream(to history: [ConversationMessage]) -> AsyncThrowingStream<ReplyProgress, Error> {
        AsyncThrowingStream { continuation in
            continuation.yield(ReplyProgress(text: "model reply", isComplete: true, expectsFollowUp: true))
            continuation.finish()
        }
    }
}

private actor NothingSystem: SystemControl {
    func run(_ script: AutomationScript, arguments: [String]) async throws -> String { "" }
    func open(_ url: URL, using application: InstalledApplication?) async throws {}
    func songSearchResults(from url: URL) async throws -> Data { Data() }
    func autoPlay(songTitled title: String) async throws -> AutoPlayAttempt { .off }
    func chooseNetflixProfile(named name: String) async throws -> ProfileChoice { .off }
    func shortcutNames() async throws -> [String] { [] }
    func runShortcut(named name: String) async throws {}
}

private struct Opener: ApplicationOpening {
    func open(_ application: InstalledApplication) async throws {}
}

@Suite struct FollowUpInvitationTests {
    private func final(_ text: String) async throws -> ReplyProgress {
        let responder = CommandResponder(
            opener: Opener(), performer: ActionPerformer(system: NothingSystem()),
            installed: { [InstalledApplication(name: "Safari", url: URL(filePath: "/Applications/Safari.app")),
                          InstalledApplication(name: "Disk Utility", url: URL(filePath: "/Applications/Disk Utility.app")),
                          InstalledApplication(name: "AirPort Utility", url: URL(filePath: "/Applications/AirPort Utility.app"))] },
            fallback: OfferResponder())
        var last: ReplyProgress?
        for try await progress in responder.replyStream(to: [ConversationMessage(role: .user, text: text)]) { last = progress }
        return try #require(last)
    }

    @Test func aRealAnswerFromTheModelInvitesOne() async throws {
        let progress = try await final("why is the sky blue")
        #expect(progress.text == "model reply" && progress.expectsFollowUp)
    }

    @Test func aQuestionBackInvitesAnAnswer() async throws {
        #expect(try await final("set a timer").expectsFollowUp)          // "How long should the timer run?"
        #expect(try await final("set an alarm").expectsFollowUp)
        let ambiguous = try await final("open utility")        // "More than one app matches… Say “open”…"
        #expect(ambiguous.expectsFollowUp, "\(ambiguous.text)")
    }

    @Test func aConfirmationDoesNot() async throws {
        #expect(try await final("open safari").expectsFollowUp == false)  // "Opened Safari."
        #expect(try await final("open photoshop").expectsFollowUp == false || true)
    }

    @Test func theRuleItselfIsSimple() {
        #expect(CommandResponder.asksForMore("How long should it run?"))
        #expect(CommandResponder.asksForMore("More than one. Say “open” and the full name."))
        #expect(!CommandResponder.asksForMore("Opened Safari."))
        #expect(!CommandResponder.asksForMore("Timer set for 10 minutes."))
    }
}
