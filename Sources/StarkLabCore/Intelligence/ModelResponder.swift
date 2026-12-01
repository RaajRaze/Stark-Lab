import Foundation

/// A language model. The app supplies Apple's; tests supply a fake.
public protocol LanguageModel: Sendable {
    func generate(instructions: String, context: ConversationContext) async throws -> String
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

    public init(model: any LanguageModel, now: @escaping @Sendable () -> Date = { Date() }) {
        self.model = model
        self.now = now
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
        internet, so answer them. Only today's weather, today's news and current prices need \
        the internet, and for those alone reply that you have no internet access.
        If the user wants an app on their Mac opened, tell them to say "open" and the app's name. \
        That cannot open files or folders.
        Today is \(date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())). \
        The time is \(date.formatted(.dateTime.hour().minute())).
        """
    }

    public func reply(to history: [ConversationMessage]) async throws -> String {
        guard var context = ConversationContext(history: history) else {
            throw LanguageModelError.emptyReply
        }
        let instructions = Self.instructions(on: now())

        while true {
            try Task.checkCancellation()
            do {
                let raw = try await model.generate(instructions: instructions, context: context)
                let reply = PlainText.clean(raw)
                guard !reply.isEmpty else { throw LanguageModelError.emptyReply }
                return reply
            } catch LanguageModelError.tooLong where !context.earlier.isEmpty {
                // Forget the older half and try again.
                let keep = context.earlier.count / 2
                context = ConversationContext(
                    earlier: Array(context.earlier.suffix(keep)), prompt: context.prompt)
            } catch LanguageModelError.declined {
                return "Sorry, I can't help with that one."
            } catch LanguageModelError.unavailable(let reason) {
                return "I can't answer questions right now. \(reason) "
                    + "I can still open your apps."
            }
        }
    }
}
