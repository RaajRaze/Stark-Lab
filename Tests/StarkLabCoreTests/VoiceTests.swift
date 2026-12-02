import Foundation
import Testing

@testable import StarkLabCore

/// Records what happens to the microphone and speaker, in order.
@MainActor
private final class AudioLog {
    var events: [String] = []
}

/// A microphone the test controls.
@MainActor
private final class FakeInput: SpeechInput {
    private let log: AudioLog
    private var pending: CheckedContinuation<String, any Error>?
    private var partial: (@MainActor (String) -> Void)?
    private(set) var latest = ""
    var failure: (any Error)?

    init(log: AudioLog) { self.log = log }

    var isOpen: Bool { pending != nil }

    func listen(onPartial: @escaping @MainActor (String) -> Void) async throws -> String {
        if let failure { throw failure }
        latest = ""
        partial = onPartial
        log.events.append("mic open")
        return try await withCheckedThrowingContinuation { pending = $0 }
    }

    func hear(_ text: String) {
        latest = text
        partial?(text)
    }

    func finish() {
        close { $0.resume(returning: latest) }
    }

    func cancel() {
        close { $0.resume(throwing: CancellationError()) }
    }

    private func close(_ resolve: (CheckedContinuation<String, any Error>) -> Void) {
        guard let continuation = pending else { return }
        pending = nil
        log.events.append("mic closed")
        resolve(continuation)
    }
}

/// A speaker that keeps talking until stopped or told to finish.
@MainActor
private final class FakeVoice: SpeechOutput {
    private let log: AudioLog
    private var pending: CheckedContinuation<Void, Never>?
    private(set) var spoken: [String] = []

    init(log: AudioLog) { self.log = log }

    func speak(_ text: String) async {
        spoken.append(text)
        log.events.append("voice start")
        await withCheckedContinuation { pending = $0 }
    }

    func finishSpeaking() { stop() }

    func stop() {
        guard let continuation = pending else { return }
        pending = nil
        log.events.append("voice end")
        continuation.resume()
    }
}

private struct EchoResponder: AssistantResponder {
    func reply(to history: [ConversationMessage]) async throws -> String {
        "echo: \(history.last?.text ?? "")"
    }
}

private actor RecordingOpener: ApplicationOpening {
    private(set) var opened: [String] = []
    func open(_ application: InstalledApplication) async throws { opened.append(application.name) }
}

@MainActor
private struct Rig {
    let log = AudioLog()
    let input: FakeInput
    let voice: FakeVoice
    let session: AssistantSession

    init(responder: any AssistantResponder = EchoResponder()) {
        input = FakeInput(log: log)
        voice = FakeVoice(log: log)
        session = AssistantSession(responder: responder, voice: voice, input: input)
    }

    func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<1200 where !condition() {  // Up to 6 s, so a busy Mac isn't mistaken for a failure.
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(condition())
    }
}

@MainActor
@Suite struct VoiceSessionTests {
    @Test func aSpokenExchangeRunsThroughEveryState() async throws {
        let rig = Rig()
        rig.session.toggleListening()
        #expect(rig.session.state == .listening && rig.session.isRecording)

        try await rig.waitFor { rig.input.isOpen }
        rig.input.hear("hello there")
        #expect(rig.session.liveTranscript == "hello there")

        rig.session.toggleListening()  // Second press sends.
        // STARK is "speaking" a moment before the first sentence reaches the voice, so wait for the voice.
        try await rig.waitFor { rig.session.state == .speaking && !rig.voice.spoken.isEmpty }
        #expect(rig.session.liveTranscript.isEmpty)
        #expect(rig.voice.spoken == ["echo: hello there"])

        rig.voice.finishSpeaking()
        try await rig.waitFor { rig.session.state == .idle }
        #expect(rig.session.messages.suffix(2).map(\.text) == ["hello there", "echo: hello there"])
    }

    @Test func talkingOverAReplySilencesItBeforeTheMicrophoneOpens() async throws {
        let rig = Rig()
        rig.session.send("first")
        try await rig.waitFor { rig.session.state == .speaking && rig.log.events.contains("voice start") }

        rig.session.startListening()
        try await rig.waitFor { rig.input.isOpen }

        #expect(rig.log.events == ["voice start", "voice end", "mic open"])
        #expect(rig.session.state == .listening)
    }

    @Test func aTypedMessageClosesTheMicrophoneBeforeReplying() async throws {
        let rig = Rig()
        rig.session.startListening()
        try await rig.waitFor { rig.input.isOpen }
        rig.input.hear("half a sentence")

        rig.session.send("typed instead")
        try await rig.waitFor { rig.session.state == .speaking && rig.log.events.contains("voice start") }

        #expect(rig.log.events == ["mic open", "mic closed", "voice start"])
        #expect(!rig.session.messages.contains { $0.text == "half a sentence" })
        rig.session.stop()
    }

    @Test func stopDiscardsWhatWasSaid() async throws {
        let rig = Rig()
        let before = rig.session.messages
        rig.session.startListening()
        try await rig.waitFor { rig.input.isOpen }
        rig.input.hear("open chrome")

        rig.session.stop()
        try await Task.sleep(for: .milliseconds(50))

        #expect(rig.session.state == .idle)
        #expect(rig.session.messages == before)
        #expect(rig.session.liveTranscript.isEmpty)
        #expect(!rig.input.isOpen)
    }

    @Test func restartingARecordingKeepsListening() async throws {
        let rig = Rig()
        rig.session.startListening()
        try await rig.waitFor { rig.input.isOpen }
        rig.session.startListening()
        try await rig.waitFor { rig.input.isOpen }
        #expect(rig.session.state == .listening)
        rig.session.stop()
    }

    @Test func silenceSendsNothing() async throws {
        let rig = Rig()
        rig.session.startListening()
        try await rig.waitFor { rig.input.isOpen }
        rig.session.toggleListening()
        try await rig.waitFor { rig.session.state == .idle }
        #expect(rig.session.messages.last?.text == "I didn't hear anything.")
        #expect(rig.voice.spoken.isEmpty)
    }

    @Test func aMicrophoneProblemIsShownAndStateRecovers() async throws {
        struct Denied: LocalizedError { var errorDescription: String? { "Not allowed." } }
        let rig = Rig()
        rig.input.failure = Denied()
        rig.session.startListening()
        try await rig.waitFor { rig.session.state == .idle }
        #expect(rig.session.messages.last?.role == .system)
        #expect(rig.session.messages.last?.text == "Voice input failed: Not allowed.")
    }

    @Test func aSpokenCommandOpensTheApp() async throws {
        let opener = RecordingOpener()
        let rig = Rig(responder: CommandResponder(opener: opener, installed: { sampleApplications }))
        rig.session.startListening()
        try await rig.waitFor { rig.input.isOpen }
        rig.input.hear("Stark open Google Chrome")
        rig.session.toggleListening()
        try await rig.waitFor { rig.session.state == .speaking }

        #expect(await opener.opened == ["Google Chrome"])
        #expect(rig.voice.spoken == ["Opened Google Chrome."])
        rig.session.stop()
    }

    @Test func aPreviewNeverOpensTheMicrophone() {
        let rig = Rig()
        rig.session.preview(.listening)
        #expect(!rig.session.isRecording)
        #expect(rig.log.events.isEmpty)
    }

    @Test func withoutAMicrophoneTheTalkButtonDoesNothing() {
        let session = AssistantSession()
        session.toggleListening()
        #expect(!session.canListen && session.state == .idle)
    }
}

@Suite struct SpeechEndpointDetectorTests {
    @Test func waitsForSpeechThenForAPause() {
        var detector = SpeechEndpointDetector(start: 100)
        #expect(!detector.shouldFinish(at: 105))
        detector.heard("open", at: 105)
        detector.heard("open chrome", at: 106)
        #expect(!detector.shouldFinish(at: 106 + SpeechEndpointDetector.pause - 0.1))
        #expect(detector.shouldFinish(at: 106 + SpeechEndpointDetector.pause + 0.01))
    }

    @Test func aRepeatedTranscriptDoesNotCountAsNewSpeech() {
        var detector = SpeechEndpointDetector(start: 0)
        detector.heard("open", at: 1)
        detector.heard("open", at: 2.5)
        #expect(detector.shouldFinish(at: 1 + SpeechEndpointDetector.pause))
    }

    @Test func givesUpOnSilence() {
        let detector = SpeechEndpointDetector(start: 0)
        #expect(!detector.shouldFinish(at: SpeechEndpointDetector.noSpeechTimeout - 0.1))
        #expect(detector.shouldFinish(at: SpeechEndpointDetector.noSpeechTimeout))
    }

    @Test func hasAMaximumLength() {
        var detector = SpeechEndpointDetector(start: 0)
        for second in 1...45 { detector.heard("word \(second)", at: Double(second)) }
        #expect(detector.shouldFinish(at: SpeechEndpointDetector.maximumLength))
    }
}

@Suite struct MeasuredLevelTests {
    @Test func theReactorFollowsAMeasuredVoiceLevel() {
        var dynamics = ReactorDynamics(state: .speaking)
        dynamics.advance(to: 0, state: .speaking, measuredLevel: 0)
        #expect(dynamics.advance(to: 0.1, state: .speaking, measuredLevel: 0).level == 0)
        #expect(dynamics.advance(to: 0.2, state: .speaking, measuredLevel: 5).level == 1)
    }
}
