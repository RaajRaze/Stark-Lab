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
    /// After a spoken answer that invites one, listen briefly for a reply without being asked to.
    public var listensForFollowUp = true
    /// True while the microphone is open for a follow-up, until the user speaks or the time runs out.
    public private(set) var isFollowUp = false

    @ObservationIgnored private let responder: any AssistantResponder
    @ObservationIgnored private let voice: any SpeechOutput
    @ObservationIgnored private let input: (any SpeechInput)?
    @ObservationIgnored private var exchange: Task<Void, Never>?
    @ObservationIgnored private var announcements: [String] = []
    @ObservationIgnored private let followUpWindow: Duration
    @ObservationIgnored private var followUpWatchdog: Task<Void, Never>?
    /// What the latest exchange was like, to decide whether to listen for a follow-up.
    @ObservationIgnored private var exchangeWasSpoken = false
    @ObservationIgnored private var replyInvitesFollowUp = false
    /// Called when the user stops everything (Stop, or the ⌘. key), so alarms can be silenced too.
    @ObservationIgnored public var onStop: (() -> Void)?

    public static let greeting =
        "STARK LAB interface online. Ask me a question, or say “open Google Chrome”. "
        + "Press ⌘L or the microphone button to talk."

    public init(
        responder: any AssistantResponder = OfflineResponder(),
        voice: any SpeechOutput = TimedSpeechOutput(),
        input: (any SpeechInput)? = nil,
        followUpWindow: Duration = .seconds(6)
    ) {
        self.responder = responder
        self.voice = voice
        self.input = input
        self.followUpWindow = followUpWindow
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
        listen(followUp: false)
    }

    /// Opens the microphone. A follow-up waits a moment for STARK's own voice to die away, and
    /// closes quietly if nothing is said in time.
    private func listen(followUp: Bool) {
        guard let input else { return }
        cancelExchange()  // Silences any reply before the microphone opens.
        isPreviewing = false
        isFollowUp = followUp
        state = .listening
        prepare()  // The answer's model loads while the user is still speaking.

        exchange = Task { [weak self, input] in
            do {
                if followUp {
                    try await Task.sleep(for: .milliseconds(350))
                    try Task.checkCancellation()
                    // The time to answer starts now that the microphone is opening.
                    self?.startFollowUpTimer()
                }
                try Task.checkCancellation()
                let heard = try await input.listen { partial in
                    guard let self, self.isRecording else { return }
                    self.liveTranscript = NameSpelling.correct(partial)
                    // Someone is speaking, so the time limit no longer applies.
                    if !partial.isEmpty { self.stopFollowUpTimer() }
                }
                try Task.checkCancellation()
                self?.finishedListening(heard)
            } catch {
                guard !Task.isCancelled else { return }
                self?.fail("Voice input failed", with: error)
            }
        }
    }

    private func startFollowUpTimer() {
        followUpWatchdog?.cancel()
        followUpWatchdog = Task { [weak self, followUpWindow] in
            try? await Task.sleep(for: followUpWindow)
            guard !Task.isCancelled else { return }
            self?.endSilentFollowUp()
        }
    }

    private func stopFollowUpTimer() {
        followUpWatchdog?.cancel()
        followUpWatchdog = nil
    }

    /// Nobody answered: close the microphone without a word.
    private func endSilentFollowUp() {
        guard isFollowUp, state == .listening, liveTranscript.isEmpty else { return }
        cancelExchange()
        state = .idle
    }

    private func finishedListening(_ heard: String) {
        liveTranscript = ""
        let wasFollowUp = isFollowUp
        if !submit(heard, spoken: true) {
            isFollowUp = false
            state = .idle
            if !wasFollowUp {
                messages.append(ConversationMessage(role: .system, text: "I didn't hear anything."))
            }
        }
    }

    // MARK: - Conversation

    /// Submits a message. Returns false if there was nothing to send.
    @discardableResult
    public func send(_ rawText: String) -> Bool {
        submit(rawText, spoken: false)
    }

    /// `spoken` is true when the words came from the microphone, which is what makes
    /// a follow-up possible afterwards.
    private func submit(_ rawText: String, spoken: Bool) -> Bool {
        let text = NameSpelling.correct(rawText.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !text.isEmpty else { return false }

        cancelExchange()
        exchangeWasSpoken = spoken
        replyInvitesFollowUp = false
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
        var quiet = false  // The reply is shown without being read out.

        do {
            for try await progress in responder.replyStream(to: history) {
                try Task.checkCancellation()
                lastText = progress.text
                completed = progress.isComplete
                if progress.isComplete { replyInvitesFollowUp = progress.expectsFollowUp }
                if !progress.text.isEmpty || progress.isComplete { show(progress.text, by: progress.answeredBy, id: &messageID) }

                // A reply that arrives whole is spoken whole, as one piece.
                let pieces: [String]
                if let spoken = progress.spoken {
                    quiet = true
                    pieces = progress.isComplete && !spoken.isEmpty ? [spoken] : []
                } else {
                    pieces = progress.isComplete && !queuedAny
                        ? [progress.text]
                        : splitter.feed(progress.text, isFinal: progress.isComplete)
                }
                for piece in pieces {
                    queuedAny = true
                    queue.yield(piece)
                }
                if queuedAny { state = .speaking }
            }
            if !completed && !quiet {  // A stream that ended without saying so.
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
        // A timer going off may have taken the floor; otherwise listen for an answer.
        if listensForFollowUp, exchangeWasSpoken, replyInvitesFollowUp, state == .idle, !isPreviewing {
            listen(followUp: true)
        }
    }

    private func speakAll(_ sentences: AsyncStream<String>) async {
        for await sentence in sentences {
            if Task.isCancelled { return }
            await voice.speak(sentence)
        }
    }

    /// Adds the reply to the conversation, or updates it as more arrives.
    private func show(_ text: String, by answerer: Answerer?, id: inout UUID?) {
        if let current = id, let index = messages.firstIndex(where: { $0.id == current }) {
            let old = messages[index]
            messages[index] = ConversationMessage(
                role: old.role, text: text, id: old.id, timestamp: old.timestamp,
                answeredBy: answerer ?? old.answeredBy)
        } else {
            let message = ConversationMessage(role: .assistant, text: text, answeredBy: answerer)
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
        isFollowUp = false
        liveTranscript = ""
        messages.append(
            ConversationMessage(role: .system, text: "\(summary): \(error.localizedDescription)"))
        state = .idle
    }

    private func cancelExchange() {
        stopFollowUpTimer()
        isFollowUp = false
        exchange?.cancel()
        exchange = nil
        voice.stop()
        input?.cancel()
        liveTranscript = ""
    }
}
