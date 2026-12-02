import Foundation
import Testing

@testable import StarkLabCore

// MARK: - Sentence splitting

@Suite struct SentenceSplitterTests {
    @Test func returnsEachSentenceOnceAsItCompletes() {
        var splitter = SentenceSplitter()
        #expect(splitter.feed("The sky looks blue because of scattering. Light from", isFinal: false)
            == ["The sky looks blue because of scattering."])
        #expect(splitter.feed("The sky looks blue because of scattering. Light from the sun is split into colours. And", isFinal: false)
            == ["Light from the sun is split into colours."])
        #expect(splitter.feed("The sky looks blue because of scattering. Light from the sun is split into colours. And so on", isFinal: true)
            == ["And so on"])
    }

    @Test func waitsUntilTheEndingIsCertain() {
        var splitter = SentenceSplitter()
        // No space after the full stop yet: it could be the start of "3.5".
        #expect(splitter.feed("This sentence is long enough to be spoken.", isFinal: false).isEmpty)
        #expect(splitter.feed("This sentence is long enough to be spoken.", isFinal: true)
            == ["This sentence is long enough to be spoken."])
    }

    @Test func joinsShortSentencesToTheNextOne() {
        var splitter = SentenceSplitter()
        let pieces = splitter.feed("Yes. The sky is blue because of scattering. Next", isFinal: false)
        #expect(pieces == ["Yes. The sky is blue because of scattering."])
    }

    @Test func doesNotCutAtDecimalsOrAbbreviations() {
        var splitter = SentenceSplitter()
        let pieces = splitter.feed(
            "It costs 3.5 dollars, said Dr. Smith to the whole group. Then", isFinal: false)
        #expect(pieces == ["It costs 3.5 dollars, said Dr. Smith to the whole group."])
    }

    @Test func handlesQuestionsClosingQuotesAndNewLines() {
        var splitter = SentenceSplitter()
        // The closing quote stays with its question.
        #expect(splitter.feed("Did you hear him say \"go home now?\" I certainly did", isFinal: false)
            == ["Did you hear him say \"go home now?\""])
        // A new line ends a sentence even without a full stop.
        var lines = SentenceSplitter()
        #expect(lines.feed("This line is long enough to stand alone\nAnd another line follows", isFinal: false)
            == ["This line is long enough to stand alone"])
    }

    @Test func finalReturnsEverythingLeftAndNothingTwice() {
        var splitter = SentenceSplitter()
        #expect(splitter.feed("Short.", isFinal: true) == ["Short."])
        #expect(splitter.feed("Short.", isFinal: true).isEmpty)
    }

    @Test func aWholeReplyWithoutEndingsIsOnePiece() {
        var splitter = SentenceSplitter()
        #expect(splitter.feed("no punctuation here at all", isFinal: true) == ["no punctuation here at all"])
    }
}

// MARK: - A model that streams

private struct StreamingModel: LanguageModel {
    var snapshots: [String]
    var failure: LanguageModelError?

    func generate(instructions: String, context: ConversationContext) async throws -> String {
        snapshots.last ?? ""
    }

    func stream(instructions: String, context: ConversationContext) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            for snapshot in snapshots { continuation.yield(snapshot) }
            continuation.finish(throwing: failure)
        }
    }
}

private func ask(_ text: String) -> [ConversationMessage] { [.init(role: .user, text: text)] }

@Suite struct ModelStreamingTests {
    @Test func marksOnlyTheLastSnapshotComplete() async throws {
        let responder = ModelResponder(model: StreamingModel(snapshots: ["Hel", "Hello th", "Hello there."]))
        var seen: [ReplyProgress] = []
        for try await progress in responder.replyStream(to: ask("hi")) { seen.append(progress) }
        #expect(seen == [
            ReplyProgress(text: "Hel", isComplete: false),
            ReplyProgress(text: "Hello th", isComplete: false),
            ReplyProgress(text: "Hello there.", isComplete: true, expectsFollowUp: true),
        ])
    }

    @Test func replyIsTheFinishedCleanedText() async throws {
        let responder = ModelResponder(model: StreamingModel(snapshots: ["**Hel", "**Hello** there."]))
        #expect(try await responder.reply(to: ask("hi")) == "Hello there.")
    }

    @Test func aStreamThatEndsEmptyIsAnError() async {
        let responder = ModelResponder(model: StreamingModel(snapshots: ["  "]))
        await #expect(throws: LanguageModelError.emptyReply) {
            _ = try await responder.reply(to: ask("hi"))
        }
    }

    @Test func aRefusalAfterPartOfTheReplyKeepsWhatWasSaid() async throws {
        let responder = ModelResponder(model: StreamingModel(
            snapshots: ["Well, here is a start.", "Well, here is a start. And more"], failure: .declined))
        #expect(try await responder.reply(to: ask("hi")) == "Well, here is a start. And more")
    }

    @Test func aRefusalBeforeAnyTextGetsTheApology() async throws {
        let responder = ModelResponder(model: StreamingModel(snapshots: [], failure: .declined))
        #expect(try await responder.reply(to: ask("hi")) == "Sorry, I can't help with that one.")
    }
}

// MARK: - The session speaks while the reply is still arriving

/// Lets a test decide when the rest of a reply arrives.
private actor Gate {
    private var open = false
    private var waiting: CheckedContinuation<Void, Never>?

    func wait() async {
        if open { return }
        await withCheckedContinuation { waiting = $0 }
    }

    func release() {
        open = true
        waiting?.resume()
        waiting = nil
    }
}

private actor Counter {
    private(set) var value = 0
    func add() { value += 1 }
}

private struct SlowStreamResponder: AssistantResponder {
    let first: String
    let full: String
    let gate: Gate
    let prepared = Counter()

    func reply(to history: [ConversationMessage]) async throws -> String { full }

    func replyStream(to history: [ConversationMessage]) -> AsyncThrowingStream<ReplyProgress, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                continuation.yield(ReplyProgress(text: first, isComplete: false))
                await gate.wait()
                continuation.yield(ReplyProgress(text: full, isComplete: true))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func prepare() async { await prepared.add() }
}

@MainActor
private final class RecordingVoice: SpeechOutput {
    private(set) var spoken: [String] = []
    private(set) var stops = 0

    func speak(_ text: String) async { spoken.append(text) }
    func stop() { stops += 1 }
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async throws {
    for _ in 0..<400 where !condition() {
        try await Task.sleep(for: .milliseconds(5))
    }
    try #require(condition())
}

@MainActor
@Suite struct StreamingSessionTests {
    private static let one = "The sky looks blue because of scattering."
    private static let two = "Shorter wavelengths scatter far more strongly."

    @Test func speaksTheFirstSentenceBeforeTheReplyIsFinished() async throws {
        let gate = Gate()
        let responder = SlowStreamResponder(first: "\(Self.one) Shorter", full: "\(Self.one) \(Self.two)", gate: gate)
        let voice = RecordingVoice()
        let session = AssistantSession(responder: responder, voice: voice)

        session.send("why is the sky blue")
        try await waitUntil { voice.spoken == [Self.one] }
        #expect(session.state == .speaking)  // Still being written, already talking.
        #expect(session.messages.last?.text == "\(Self.one) Shorter")

        await gate.release()
        await session.waitUntilSettled()
        #expect(voice.spoken == [Self.one, Self.two])
        #expect(session.messages.last?.text == "\(Self.one) \(Self.two)")
        #expect(session.messages.filter { $0.role == .assistant }.count == 2)  // Greeting + one reply.
        #expect(session.state == .idle)
    }

    @Test func stoppingMidReplySilencesTheRest() async throws {
        let gate = Gate()
        let responder = SlowStreamResponder(first: "\(Self.one) Shorter", full: "\(Self.one) \(Self.two)", gate: gate)
        let voice = RecordingVoice()
        let session = AssistantSession(responder: responder, voice: voice)

        session.send("why is the sky blue")
        try await waitUntil { voice.spoken == [Self.one] }
        session.stop()
        await gate.release()
        await session.waitUntilSettled()
        try await Task.sleep(for: .milliseconds(50))

        #expect(voice.spoken == [Self.one])
        #expect(session.state == .idle)
    }

    @Test func aReplyThatArrivesWholeIsSpokenWhole() async throws {
        struct Whole: AssistantResponder {
            func reply(to history: [ConversationMessage]) async throws -> String {
                "Opened Safari. Then I opened Notes as well."
            }
        }
        let voice = RecordingVoice()
        let session = AssistantSession(responder: Whole(), voice: voice)
        session.send("open safari and notes")
        await session.waitUntilSettled()
        #expect(voice.spoken == ["Opened Safari. Then I opened Notes as well."])
    }

    @Test func aFailureAfterPartOfTheReplyIsReportedAndStopsSpeech() async throws {
        struct Breaks: AssistantResponder {
            func reply(to history: [ConversationMessage]) async throws -> String { "" }
            func replyStream(to history: [ConversationMessage]) -> AsyncThrowingStream<ReplyProgress, Error> {
                AsyncThrowingStream { continuation in
                    continuation.yield(ReplyProgress(
                        text: "The sky looks blue because of scattering. More", isComplete: false))
                    continuation.finish(throwing: LanguageModelError.tooLong)
                }
            }
        }
        let voice = RecordingVoice()
        let session = AssistantSession(responder: Breaks(), voice: voice)
        session.send("why")
        await session.waitUntilSettled()
        #expect(voice.spoken == ["The sky looks blue because of scattering."])
        #expect(session.messages.last?.role == .system)
        #expect(session.state == .idle)
    }

    @Test func startingToListenPreparesTheModel() async throws {
        let responder = SlowStreamResponder(first: "a", full: "a", gate: Gate())
        let session = AssistantSession(
            responder: responder, voice: RecordingVoice(), input: PreparedInput())
        session.startListening()
        try await waitUntil { false || true }
        for _ in 0..<200 where await responder.prepared.value == 0 {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await responder.prepared.value == 1)
        session.stop()
    }
}

@MainActor
private final class PreparedInput: SpeechInput {
    private var pending: CheckedContinuation<String, Error>?

    func listen(onPartial: @escaping @MainActor (String) -> Void) async throws -> String {
        try await withCheckedThrowingContinuation { pending = $0 }
    }

    func finish() { pending?.resume(returning: ""); pending = nil }
    func cancel() { pending?.resume(throwing: CancellationError()); pending = nil }
}

// MARK: - Announcements (timers and alarms going off)

@MainActor
@Suite struct AnnouncementTests {
    private func makeSession(voice: RecordingVoice) -> AssistantSession {
        AssistantSession(responder: OfflineResponder(latency: .milliseconds(30)), voice: voice)
    }

    @Test func speaksAtOnceWhenIdle() async throws {
        let voice = RecordingVoice()
        let session = makeSession(voice: voice)
        session.announce("Time's up.")
        try await waitUntil { voice.spoken == ["Time's up."] && session.state == .idle }
        #expect(session.messages.last?.text == "Time's up.")
        #expect(session.messages.last?.role == .assistant)
    }

    @Test func waitsForAConversationToFinishBeforeSpeaking() async throws {
        let voice = RecordingVoice()
        let session = makeSession(voice: voice)
        session.send("hello")
        session.announce("Time's up.")
        #expect(session.state == .thinking)
        #expect(voice.spoken.isEmpty)  // Not yet: STARK is answering.
        try await waitUntil { voice.spoken.count == 2 && session.state == .idle }
        #expect(voice.spoken.last == "Time's up.")
    }

    @Test func severalAnnouncementsComeOutInOrder() async throws {
        let voice = RecordingVoice()
        let session = makeSession(voice: voice)
        session.announce("First.")
        session.announce("Second.")
        try await waitUntil { voice.spoken == ["First.", "Second."] && session.state == .idle }
    }

    @Test func stopClearsWaitingAnnouncementsAndTellsTheApp() async throws {
        let voice = RecordingVoice()
        let session = makeSession(voice: voice)
        var stopped = 0
        session.onStop = { stopped += 1 }
        session.send("hello")
        session.announce("Time's up.")
        session.stop()
        try await Task.sleep(for: .milliseconds(100))
        #expect(stopped == 1)
        #expect(voice.spoken.isEmpty)
        #expect(session.state == .idle)
    }

    @Test func neverTalksOverARecording() async throws {
        let voice = RecordingVoice()
        let session = AssistantSession(responder: OfflineResponder(latency: .zero), voice: voice, input: PreparedInput())
        session.startListening()
        session.announce("Time's up.")
        try await Task.sleep(for: .milliseconds(60))
        #expect(session.state == .listening)
        #expect(voice.spoken.isEmpty)
        session.stop()
    }
}
