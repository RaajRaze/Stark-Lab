import Foundation
import Observation

/// Owns the conversation and drives the assistant's state.
///
/// A spoken exchange runs idle → listening → thinking → speaking → idle; a typed
/// one skips listening. Starting anything new cancels whatever is in flight,
/// including speech and recording. So a stale task can never overwrite newer
/// state, and the microphone is never open while STARK is talking.
@MainActor
@Observable
public final class AssistantSession {
    public private(set) var state: AssistantState = .idle {
        didSet { if state == .idle { speakNextAnnouncement() } }
    }
    public private(set) var messages: [ConversationMessage]
    /// True while a state is being shown manually rather than by a real exchange.
    public private(set) var isPreviewing = false
    /// Words recognised so far during the current recording.
    public private(set) var liveTranscript = ""

    @ObservationIgnored private let responder: any AssistantResponder
    @ObservationIgnored private let voice: any SpeechOutput
    @ObservationIgnored private let input: (any SpeechInput)?
    @ObservationIgnored private var exchange: Task<Void, Never>?
    @ObservationIgnored private var announcements: [String] = []
    /// Called when the user stops everything (Stop, or the ⌘. key), so alarms can be silenced too.
    @ObservationIgnored public var onStop: (() -> Void)?

    public static let greeting =
        "STARK LAB interface online. Ask me a question, or say “open Google Chrome”. "
        + "Press ⌘L or the microphone button to talk."

    public init(
        responder: any AssistantResponder = OfflineResponder(),
        voice: any SpeechOutput = TimedSpeechOutput(),
        input: (any SpeechInput)? = nil
    ) {
        self.responder = responder
        self.voice = voice
        self.input = input
        self.messages = [ConversationMessage(role: .assistant, text: Self.greeting)]
    }

    public var canListen: Bool { input != nil }

    /// True during a real recording, as opposed to a preview of the animation.
    public var isRecording: Bool { state == .listening && !isPreviewing }

    /// Lets the responder get ready (for example, load a model) ahead of a question.
    public func prepare() {
        Task { [responder] in await responder.prepare() }
    }

    // MARK: - Voice

    /// The talk button: starts recording, or sends what has been said.
    public func toggleListening() {
        if isRecording {
            input?.finish()
        } else {
            startListening()
        }
    }

    public func startListening() {
        guard let input else { return }
        cancelExchange()  // Silences any reply before the microphone opens.
        isPreviewing = false
        state = .listening
        prepare()  // The answer's model loads while the user is still speaking.

        exchange = Task { [weak self, input] in
            do {
                try Task.checkCancellation()
                let heard = try await input.listen { partial in
                    guard let self, self.isRecording else { return }
                    self.liveTranscript = partial
                }
                try Task.checkCancellation()
                self?.finishedListening(heard)
            } catch {
                guard !Task.isCancelled else { return }
                self?.fail("Voice input failed", with: error)
            }
        }
    }

    private func finishedListening(_ heard: String) {
        liveTranscript = ""
        if !send(heard) {
            state = .idle
            messages.append(ConversationMessage(role: .system, text: "I didn't hear anything."))
        }
    }

    // MARK: - Conversation

    /// Submits a message. Returns false if there was nothing to send.
    @discardableResult
    public func send(_ rawText: String) -> Bool {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }

        cancelExchange()
        isPreviewing = false
        messages.append(ConversationMessage(role: .user, text: text))
        state = .thinking

        let history = messages
        exchange = Task { [weak self] in
            do {
                try await self?.converse(history: history)
            } catch {
                // A cancelled exchange has already been superseded; leave state alone.
                guard !Task.isCancelled else { return }
                self?.fail("Request failed", with: error)
            }
        }
        return true
    }

    /// Shows the reply as it is written and speaks it a sentence at a time, so
    /// STARK starts talking while the rest of the reply is still being made.
    private func converse(history: [ConversationMessage]) async throws {
        // Stop may have been pressed before this began. Nothing may start, and no command may run, after that.
        try Task.checkCancellation()
        let (sentences, queue) = AsyncStream.makeStream(of: String.self)
        async let finishedSpeaking: Void = speakAll(sentences)

        var splitter = SentenceSplitter()
        var messageID: UUID?
        var queuedAny = false
        var lastText = ""
        var completed = false

        do {
            for try await progress in responder.replyStream(to: history) {
                try Task.checkCancellation()
                lastText = progress.text
                completed = progress.isComplete
                if !progress.text.isEmpty || progress.isComplete { show(progress.text, id: &messageID) }

                // A reply that arrives whole is spoken whole, as one piece.
                let pieces = progress.isComplete && !queuedAny
                    ? [progress.text]
                    : splitter.feed(progress.text, isFinal: progress.isComplete)
                for piece in pieces {
                    queuedAny = true
                    queue.yield(piece)
                }
                if queuedAny { state = .speaking }
            }
            if !completed {  // A stream that ended without saying so.
                for piece in splitter.feed(lastText, isFinal: true) { queue.yield(piece) }
            }
        } catch {
            queue.finish()
            await finishedSpeaking
            throw error
        }
        queue.finish()
        await finishedSpeaking
        try Task.checkCancellation()
        state = .idle
    }

    private func speakAll(_ sentences: AsyncStream<String>) async {
        for await sentence in sentences {
            if Task.isCancelled { return }
            await voice.speak(sentence)
        }
    }

    /// Adds the reply to the conversation, or updates it as more arrives.
    private func show(_ text: String, id: inout UUID?) {
        if let current = id, let index = messages.firstIndex(where: { $0.id == current }) {
            let old = messages[index]
            messages[index] = ConversationMessage(
                role: old.role, text: text, id: old.id, timestamp: old.timestamp)
        } else {
            let message = ConversationMessage(role: .assistant, text: text)
            id = message.id
            messages.append(message)
        }
    }

    /// Shows a state on demand so its animation can be inspected.
    public func preview(_ newState: AssistantState) {
        cancelExchange()
        state = newState
        isPreviewing = newState != .idle
    }

    /// Cancels any exchange, recording or preview and returns to idle.
    public func stop() {
        announcements.removeAll()
        onStop?()
        preview(.idle)
    }

    /// Says something STARK started itself, such as a timer going off. It waits for the
    /// current conversation to finish so it never talks over you or cuts a reply short.
    public func announce(_ text: String) {
        announcements.append(text)
        if state == .idle, !isPreviewing { speakNextAnnouncement() }
    }

    private func speakNextAnnouncement() {
        guard state == .idle, !isPreviewing, !announcements.isEmpty else { return }
        let text = announcements.removeFirst()
        messages.append(ConversationMessage(role: .assistant, text: text))
        state = .speaking
        exchange = Task { [weak self, voice] in
            await voice.speak(text)
            guard !Task.isCancelled else { return }
            self?.state = .idle  // Then the next announcement, if any, starts.
        }
    }

    public func clearConversation() {
        stop()
        messages.removeAll()
    }

    /// Waits for the current exchange, if any, to finish.
    public func waitUntilSettled() async {
        // Finishing a recording starts a new exchange, so follow the chain.
        while let current = exchange {
            await current.value
            if exchange == current { return }
        }
    }

    private func fail(_ summary: String, with error: any Error) {
        liveTranscript = ""
        messages.append(
            ConversationMessage(role: .system, text: "\(summary): \(error.localizedDescription)"))
        state = .idle
    }

    private func cancelExchange() {
        exchange?.cancel()
        exchange = nil
        voice.stop()
        input?.cancel()
        liveTranscript = ""
    }
}
