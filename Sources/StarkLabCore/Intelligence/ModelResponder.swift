import Foundation

/// A language model. The app supplies Apple's; tests supply a fake.
public protocol LanguageModel: Sendable {
    func generate(instructions: String, context: ConversationContext) async throws -> String

    /// The reply as the model writes it. Each element is the whole text so far.
    /// The default waits for `generate` and delivers the finished text at once.
    func stream(instructions: String, context: ConversationContext) -> AsyncThrowingStream<String, Error>

    /// Loads whatever the model needs so the next answer starts sooner. Does nothing by default.
    func prepare(instructions: String) async
}

extension LanguageModel {
    public func stream(instructions: String, context: ConversationContext) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    continuation.yield(try await generate(instructions: instructions, context: context))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func prepare(instructions: String) async {}
}

public enum LanguageModelError: LocalizedError, Equatable {
    /// The conversation doesn't fit in the model's working memory.
    case tooLong
    /// The model's safety rules stopped it answering.
    case declined
    /// The model can't be used right now; the text says why.
    case unavailable(String)
    case emptyReply

    public var errorDescription: String? {
        switch self {
        case .tooLong: "That message is too long for the on-device model."
        case .declined: "The on-device model declined to answer that."
        case .unavailable(let reason): reason
        case .emptyReply: "The on-device model returned an empty reply."
        }
    }
}

/// Answers conversationally using a language model.
///
/// This only produces text. It has no way to perform actions, and its replies
/// are never read as commands.
public struct ModelResponder: AssistantResponder {
    private let model: any LanguageModel
    private let now: @Sendable () -> Date
    private let guidance: @Sendable (Date) -> String
    private let historyBudget: Int
    private let throwsWhenUnavailable: Bool

    /// With `throwsWhenUnavailable`, an unavailable model is the caller's to deal with.
    public init(
        model: any LanguageModel, now: @escaping @Sendable () -> Date = { Date() },
        instructions: @escaping @Sendable (Date) -> String = { ModelResponder.instructions(on: $0) },
        historyBudget: Int = ConversationContext.defaultCharacterBudget,
        throwsWhenUnavailable: Bool = false
    ) {
        self.model = model
        self.now = now
        self.guidance = instructions
        self.historyBudget = historyBudget
        self.throwsWhenUnavailable = throwsWhenUnavailable
    }

    /// For ChatGPT, which needs none of the on-device model's careful wording.
    public static func chatGPTInstructions(on date: Date) -> String {
        """
        You are STARK, a voice assistant on the user's Mac. Your replies are read aloud, so keep \
        them short unless asked for detail, in plain text with no markdown, lists, links or emoji.
        You cannot control the Mac, see the screen or search the web from this conversation, and \
        you must never say you have done something. If asked to look at the screen or to operate \
        the Mac, say that "Let STARK control my Mac" is off, and that it is switched on in the \
        control window under AI answers. STARK's own commands do some things when the \
        user says them directly: "open" and an app's name, "set a timer for 10 minutes", \
        "weather in" and a city, "play" and a song. Suggest those words when they fit.
        Today is \(date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())). \
        The time is \(date.formatted(.dateTime.hour().minute())).
        """
    }

    /// The wording matters: this small model invents commands if the one real
    /// command is described loosely. Re-test against the real model after edits.
    public static func instructions(on date: Date) -> String {
        """
        You are STARK, a helpful and friendly voice assistant. You answer general knowledge \
        questions, explain things, give advice, do simple sums, tell jokes and chat. Always try \
        to give a real answer. Usually reply in one to three short sentences. When the user \
        asks you to explain something or asks for detail, give a thorough explanation of \
        several sentences from your own knowledge. Always use plain text without markdown or \
        emoji. A joke must include its punchline.
        Only in these special cases do you behave differently:
        If the user asks you to operate the computer, such as sending an email or message, \
        setting a reminder or alarm, playing music, or changing or deleting files, reply that \
        you can't do that yet.
        Science, history, how things work and other general knowledge never need the \
        internet, so answer them. Only today's news and current prices need \
        the internet, and for those alone reply that you have no internet access.
        You can't see the weather forecast yourself. If asked about the weather, tell them to \
        say "weather in" and the city's name.
        If the user wants an app on their Mac opened, tell them to say "open" and the app's name. \
        That cannot open files or folders.
        Today is \(date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())). \
        The time is \(date.formatted(.dateTime.hour().minute())).
        """
    }

    public func reply(to history: [ConversationMessage]) async throws -> String {
        var last = ""
        for try await progress in replyStream(to: history) { last = progress.text }
        return last
    }

    public func replyStream(to history: [ConversationMessage]) -> AsyncThrowingStream<ReplyProgress, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await produce(for: history, into: continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func prepare() async {
        await model.prepare(instructions: guidance(now()))
    }

    private func produce(
        for history: [ConversationMessage],
        into output: AsyncThrowingStream<ReplyProgress, Error>.Continuation
    ) async throws {
        guard var context = ConversationContext(history: history, characterBudget: historyBudget) else {
            throw LanguageModelError.emptyReply
        }
        let instructions = guidance(now())

        while true {
            try Task.checkCancellation()
            // Each snapshot is passed on one step late, so the last one can be marked complete.
            var held: String?
            var passedOn = false
            do {
                for try await snapshot in model.stream(instructions: instructions, context: context) {
                    let text = PlainText.clean(snapshot)
                    if let previous = held, !previous.isEmpty {
                        output.yield(ReplyProgress(text: previous, isComplete: false))
                        passedOn = true
                    }
                    held = text
                }
                guard let finished = held, !finished.isEmpty else { throw LanguageModelError.emptyReply }
                // A real answer invites a follow-up question.
                output.yield(ReplyProgress(text: finished, isComplete: true, expectsFollowUp: true))
                return
            } catch LanguageModelError.tooLong where !context.earlier.isEmpty && !passedOn {
                // Forget the older half and try again.
                let keep = context.earlier.count / 2
                context = ConversationContext(
                    earlier: Array(context.earlier.suffix(keep)), prompt: context.prompt)
            } catch LanguageModelError.declined {
                // Keep what was already said rather than replacing it.
                let text = (held?.isEmpty == false && passedOn) ? held! : "Sorry, I can't help with that one."
                output.yield(ReplyProgress(text: text, isComplete: true))
                return
            } catch LanguageModelError.unavailable(let reason) where !throwsWhenUnavailable {
                output.yield(ReplyProgress(
                    text: "I can't answer questions right now. \(reason) I can still open your apps.",
                    isComplete: true))
                return
            }
        }
    }
}
