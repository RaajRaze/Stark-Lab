import Foundation
import os

/// Fixed word rules that decide who answers. No model is asked. They only pick an answerer:
/// they never start an action, and they only ever read what the user wrote.
enum RoutingRules {
    // MARK: Naming the answerer

    struct Named: Equatable {
        let answerer: Answerer
        /// The message without the naming words, or all of it if nothing else is left.
        let question: String
    }

    private static let chatGPTName = "chat[ -]?g ?p ?t"
    private static let appleName =
        "apple(?:['’]s)? intelligence|apple(?:['’]s)? (?:on[- ]device )?model|(?:the )?on[- ]device model"
    private static let polite = "^\\s*(?:(?:hey|ok|okay)\\s+)?(?:stark[,\\s]+)?(?:please\\s+|can you\\s+|could you\\s+)?"
    private static let joint = "[\\s,:.]*(?:(?:to|and)\\s+)?"

    static func named(in text: String) -> Named? {
        let openings: [(Answerer, String)] = [
            (.chatGPT, "\(polite)(?:ask|use)\\s+(?:\(chatGPTName))\\b\(joint)"),
            (.chatGPT, "^\\s*(?:\(chatGPTName))\\s*[,:]\\s*"),
            (.apple, "\(polite)(?:ask|use)\\s+(?:\(appleName))\\b\(joint)"),
            // "Apple" alone is also a company and a fruit: "use Apple Music" is not this.
            (.apple, "\(polite)(?:ask|use)\\s+apple(?=\\s*$|\\s*[,:.]|\\s+(?:to|and|what|why|how|who|when|where|"
                + "explain|tell|can|is|are|write|give)\\b)\(joint)"),
        ]
        for (answerer, pattern) in openings {
            if let found = range(of: pattern, in: text) {
                return Named(answerer: answerer, question: remainder(of: text, without: found))
            }
        }
        let endings: [(Answerer, String)] = [
            (.chatGPT, "(?:\(chatGPTName))"), (.apple, "(?:\(appleName)|apple)"),
        ]
        for (answerer, name) in endings {
            // After a comma the words are an instruction, and are taken off.
            if let found = range(of: "\\s*,\\s*(?:please\\s+)?(?:use|ask|using|with)\\s+\(name)\\s*[.!?]*\\s*$", in: text) {
                return Named(answerer: answerer, question: remainder(of: text, without: found))
            }
            // Without one they may be part of the question, so it is left whole.
            if range(of: "\\busing\\s+\(name)\\s*[.!?]*\\s*$", in: text) != nil {
                return Named(answerer: answerer, question: text)
            }
        }
        return nil
    }

    private static func range(of pattern: String, in text: String) -> Range<String.Index>? {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive])
    }

    private static func remainder(of text: String, without found: Range<String.Index>) -> String {
        var rest = text
        rest.removeSubrange(found)
        rest = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        return rest.isEmpty ? text : rest
    }

    // MARK: Privacy

    private static let personalNouns = [
        "health", "medical", "doctor", "diagnosis", "medicine", "medication", "prescription", "symptoms?",
        "blood", "test results?", "therapy", "therapist", "pregnancy", "illness", "disease", "pain", "weight",
        "period", "headache", "rash", "cough", "fever",
        "salary", "income", "pay", "payslip", "bank", "accounts?", "money", "debts?", "loan", "mortgage",
        "tax(?:es)?", "savings", "finances", "budget", "rent", "investments?",
        "messages?", "texts?", "e-?mails?", "inbox", "mail", "chats?", "dms?", "contacts?", "address",
        "phone number", "birthday", "passport", "licen[cs]e", "pin", "token", "secret",
    ]
    /// Too common in ordinary questions ("the secret to good bread") to count on their own.
    private static let everydayWords: Set<String> = ["pin", "token", "secret"]
    private static let personalStatements = [
        "\\bi(?: have|'ve| have got|'ve got) (?:been diagnosed|(?:a |an )?(?:diabetes|cancer|depression|anxiety|"
            + "asthma|fever|rash|lump|infection|migraine|adhd|hiv))",
        "\\bi(?: am|'m) (?:pregnant|depressed|anxious|sick|ill|diabetic|in debt|broke|being treated)\\b",
        "\\bi (?:feel|am feeling) (?:depressed|anxious|suicidal)\\b",
        "\\bi(?:'ve been| was| have been) diagnosed\\b",
        "\\b(?:do i owe|i owe|i earn|how much money do i)\\b",
        "\\b(?:confidential|keep (?:this|it) private)\\b",
    ]
    private static let secretNouns =
        "password|passcode|passphrase|pin|otp|verification code|security code|cvv|cvc|card number|"
        + "account number|routing number|sort code|iban|aadhaar|social security(?: number)?|api key|"
        + "(?:access|auth|authentication|refresh) token|secret key"

    /// Health, money, passwords, private messages: kept for the on-device model.
    static func isPrivate(_ text: String) -> Bool {
        let secretWords = ControlRules.secretWords.filter { !everydayWords.contains($0) }
        if ControlRules.mentions(text, secretWords) || holdsSecret(text) { return true }
        let words = plain(text)
        let nouns = personalNouns.joined(separator: "|")
        // "my latest bank statement", but not "how do banks work".
        if matches(words, "\\b(?:my|our)(?: [a-z'-]+){0,2}? (?:\(nouns))(?![a-z])") { return true }
        return personalStatements.contains { matches(words, $0) }
    }

    /// A password, key or card number itself, or the user's own. These never go to ChatGPT,
    /// even when it is asked for by name.
    static func holdsSecret(_ text: String) -> Bool {
        if matches(text, ControlRules.cardNumber) { return true }
        // Keys and tokens as they are usually written.
        if matches(text, "\\b(?:sk|pk|rk)-[A-Za-z0-9_-]{16,}|\\bgh[pousr]_[A-Za-z0-9]{20,}|\\beyJ[A-Za-z0-9_-]{10,}\\.")
        { return true }
        let words = text.lowercased()
        return matches(words, "\\b(?:my|our)\\b(?: [a-z'-]+){0,2}? (?:\(secretNouns))\\b")
            || matches(words, "\\b(?:\(secretNouns))\\s*(?::|=|\\bis\\b)\\s*\\S")
    }

    // MARK: Kinds of question

    private static let writingVerbs =
        "\\b(?:write|draft|compose|rewrite|re-write|rephrase|paraphrase|proofread|summari[sz]e|summary of)\\b"

    private static let heavy = [
        writingVerbs,
        "\\b(?:debug|refactor|compile|stack trace|error message|regex|algorithm|unit tests?|source code|pseudocode)\\b",
        "(?<!dress |area |zip |postal |post |country |morse |qr )\\bcode\\b(?! of conduct)",
        "\\bin (?:python|swift|javascript|java|typescript|rust|sql|html|css)\\b",
        "\\b(?:python|swift|javascript|java|sql|html|css) (?:code|script|function|program|class|query)\\b",
        "\\b(?:a|the|this|my) bug (?:in|with)\\b|\\bfix (?:this|the|my) bug\\b",
        "\\b(?:plan (?:a|an|my|our|the)|help me plan|make (?:me )?a plan|itinerary|roadmap|(?:business|workout|meal|study) plan)\\b",
        "\\b(?:compare|comparison|pros and cons|versus|vs|trade-?offs?)\\b",
        "\\b(?:step[ -]by[ -]step|analy[sz]e|brainstorm|prove|solve|work out|reason through|think through)\\b",
        "\\bfirst\\b.+\\bthen\\b",
    ]

    /// Writing, code, planning, comparing or several steps.
    static func isDemanding(_ text: String) -> Bool {
        let words = plain(text)
        return heavy.contains { matches(words, $0) }
    }

    private static let current = [
        "\\b(?:the|today's|latest|breaking|current) news\\b",
        "\\bnews (?:today|about|on|from|headlines)\\b|\\bheadlines\\b",
        "\\b(?:current|latest|today's|live) (?:[a-z]+ ){0,3}?(?:price|score|exchange rate)\\b",
        "\\bprice of (?:[a-z]+ ){1,3}?(?:today|now|right now|currently|at the moment)\\b",
        "\\b(?:stock|share) price of\\b",
        "\\b(?:bitcoin|ethereum|gold|silver|petrol|diesel) (?:price|rate)\\b",
        "\\bprice of (?:bitcoin|ethereum|gold|silver|petrol|diesel)\\b",
        "\\bhow much is (?:bitcoin|ethereum)\\b|\\bexchange rate (?:today|now)\\b",
        "\\bwho won\\b.*\\b(?:last night|yesterday|today)\\b",
        "\\b(?:stock|share|gold|silver|bitcoin|crypto) prices? (?:today|now|of)\\b",
        "\\b(?:match|cricket|football) score\\b|\\bscore of the\\b.*\\bmatch\\b",
    ]

    /// Today's news and current prices or scores. Neither answerer can check them here.
    static func needsLiveInformation(_ text: String) -> Bool {
        let words = plain(text)
        // "Write a story about someone reading the news" asks for writing, not news.
        if matches(words, "^(?:please )?\(writingVerbs)") { return false }
        return current.contains { matches(words, $0) } || asksAboutThisMoment(words)
    }

    /// "How many people are playing it right now": a question about the world at this moment.
    /// Questions about the user, STARK, the Mac or the clock are not looked up.
    private static func asksAboutThisMoment(_ words: String) -> Bool {
        let question = "^(?:please )?(?:how (?:many|much)|(?:the )?(?:amount|number|count) of|what|who|which|where|is|are)\\b"
        let counting = "^(?:please )?(?:how many|(?:the )?(?:amount|number|count) of)\\b"
        let own = "\\b(?:i|i'm|me|my|we|our|you|your|mac|computer|screen|battery|storage|memory|wifi|volume|"
            + "tab|window|app|apps|time|date|days?|months?|years?|playing now)\\b"
        guard matches(words, question), !matches(words, own) else { return false }
        return matches(words, "\\b(?:right now|currently|at the moment|as of now)\\b")
            || (matches(words, counting) && matches(words, "\\b(?:today|this week)$|\\bplaying\\b.*\\bnow$"))
    }

    /// Ways a request to operate the Mac begins. Narrow, so that "press freedom in India" and
    /// "type of tree" stay ordinary questions.
    private static let screenOpenings = [
        "(?:double[ -])?click\\b", "tap (?:on |the )", "scroll\\b", "type (?!of\\b|[0-9])",
        "press (?:the |return\\b|enter\\b|escape\\b|tab\\b|play\\b|pause\\b|ok\\b|that\\b|this\\b|(?:up|down|left|right)\\b)",
        "go to (?!sleep\\b|bed\\b)", "visit (?:\\S+\\.[a-z]{2,}\\b|the .*(?:site|website|page)\\b)",
        "(?:close|switch to|select|choose) .*\\b(?:tab|window|app|pop-?up|dialog|button|option|menu|link|profile|safari|chrome)\\b",
        "fill (?:in|out) .*\\b(?:form|field|box)\\b",
    ]

    /// Asking for the Mac to be operated or the screen looked at.
    static func operatesMac(_ text: String) -> Bool {
        // A command-shaped sentence only gets this far when commands couldn't do all of it.
        if CommandParser().parse(text) != nil { return true }
        let words = Words(text).removingOpenings(CommandParser.leadingFillers + ["now", "then", "and", "ok", "okay"])
        if screenOpenings.contains(where: { matches(words.phrase, "^(?:\($0))") }) { return true }
        return matches(words.phrase, "\\b(?:(?:my|the) screen$|on (?:my|the|this) screen|(?:at|read) my screen|"
            + "what do you see$|this (?:page|window|tab|picture)|on this (?:site|website)|on my mac|"
            + "play it$|(?:next|previous) episode)\\b")
    }

    // MARK: Following on

    private static let followUps = [
        "why", "why is that", "why not", "how", "how so", "how come", "tell me more", "more", "more detail",
        "more details", "go on", "continue", "carry on", "and then", "and then what", "then what", "what else",
        "anything else", "then", "explain", "explain more", "explain that", "explain it", "can you explain that",
        "what do you mean", "give me an example", "an example", "for example", "another one", "one more",
        "again", "say that again", "repeat that", "shorter", "longer", "simpler", "yes", "no", "yeah", "sure",
        "do it", "go ahead", "really", "are you sure",
    ]
    private static let followUpOpenings = [
        "what about", "how about", "and what about", "make it", "make that", "now make it", "tell me more about",
    ]

    /// A short reply that only makes sense after the last answer.
    static func isFollowUp(_ text: String) -> Bool {
        let words = Words(text).removingOpenings(["hey stark", "stark", "please", "ok", "okay", "and", "so"])
            .removingEndings(["please", "for me"])
        return words.isAny(of: followUps) || words.after(followUpOpenings) != nil
    }

    /// Speaks of something said earlier.
    static func refersBack(_ text: String) -> Bool {
        matches(plain(text), "\\b(?:(?:that|it|them|those|this one)[.!?]*$|(?:about|of|with|do|send|explain|make|"
            + "summari[sz]e|rewrite|translate|shorten) (?:that|it|them)\\b|(?:does|is|will|can|should) (?:it|that)\\b|"
            + "are they\\b)") || recallsConversation(text)
    }

    private static func recallsConversation(_ text: String) -> Bool {
        matches(plain(text), "\\b(?:you said|you just|the above|your (?:answer|reply)|my last|earlier|"
            + "(?:our|this) conversation|we talked|we discussed|i said|i told|i asked|did i)\\b")
    }

    // MARK: History for ChatGPT

    /// The conversation without anything private, which is what ChatGPT may be given. The
    /// newest message is always kept: whether to send it at all is decided before this.
    static func withoutPrivate(_ history: [ConversationMessage]) -> [ConversationMessage] {
        guard let latest = history.last else { return [] }
        var kept: [ConversationMessage] = []
        var exchange: [ConversationMessage] = []
        var previousWasPrivate = false
        var anyWasPrivate = false

        func close() {
            guard let first = exchange.first else { return }
            var isHidden = exchange.contains { holdsSecret($0.text) }
            if first.role == .user {
                // A follow-up to something private is private too.
                isHidden = isHidden || isPrivate(first.text)
                    || previousWasPrivate && (isFollowUp(first.text) || refersBack(first.text))
                    || anyWasPrivate && recallsConversation(first.text)
                previousWasPrivate = isHidden
            }
            anyWasPrivate = anyWasPrivate || isHidden
            if !isHidden { kept += exchange }
            exchange = []
        }

        for message in history.dropLast() {
            if message.role == .user { close() }
            exchange.append(message)
        }
        close()
        return kept + [latest]
    }

    /// Whether the newest message is private, in itself or by what it follows.
    static func isPrivate(newestOf history: [ConversationMessage]) -> Bool {
        guard let latest = history.last else { return false }
        if isPrivate(latest.text) { return true }
        let earlier = Array(history.dropLast())
        guard let previous = earlier.last(where: { $0.role == .user }) else { return false }
        let visible = Set(withoutPrivate(earlier + [latest]).map(\.id))
        if (isFollowUp(latest.text) || refersBack(latest.text)) && !visible.contains(previous.id) { return true }
        return recallsConversation(latest.text) && earlier.contains { !visible.contains($0.id) }
    }

    /// Whether this is more than the on-device model can be given.
    static func isTooLong(_ history: [ConversationMessage]) -> Bool {
        guard let latest = history.last else { return false }
        let limit = ConversationContext.defaultCharacterBudget
        if latest.text.count > limit { return true }
        guard isFollowUp(latest.text) || refersBack(latest.text),
              let whole = ConversationContext(history: history, characterBudget: .max) else { return false }
        return whole.earlier.reduce(latest.text.count) { $0 + $1.user.count + $1.assistant.count } > limit
    }

    private static func plain(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }
}

/// Sends each question to the on-device model or to ChatGPT.
///
/// With "Answer with ChatGPT" off, everything goes to the on-device model. Both responders
/// must throw `LanguageModelError.unavailable` rather than apologise, so that this can.
public struct RoutingResponder: AssistantResponder {
    static let cannotCheck = "I can't check current news or prices reliably, so I won't guess."
    static let chatGPTIsOff =
        "“Answer with ChatGPT” is off, so I haven't sent that to ChatGPT. "
        + "It's in the control window, under AI answers."
    static let keptSecret =
        "That looks like it involves a password, key or card number, so I haven't sent it to ChatGPT."
    /// Which rule chose, and whom. Never what was asked.
    private static let log = Logger(subsystem: "com.starklab.assistant", category: "routing")

    private let apple: any AssistantResponder
    private let chatGPT: any AssistantResponder
    private let answersWithChatGPT: @Sendable () async -> Bool
    /// Looks news, scores and prices up on Google. Without it STARK says it can't check them.
    private let lookup: LiveLookupResponder?
    private let controlsMac: @Sendable () async -> Bool

    public init(
        apple: any AssistantResponder, chatGPT: any AssistantResponder,
        answersWithChatGPT: @escaping @Sendable () async -> Bool,
        controlsMac: @escaping @Sendable () async -> Bool,
        lookup: LiveLookupResponder? = nil
    ) {
        self.apple = apple
        self.chatGPT = chatGPT
        self.answersWithChatGPT = answersWithChatGPT
        self.controlsMac = controlsMac
        self.lookup = lookup
    }

    enum Rule: String {
        case switchOff, named, secret, keptPrivate, liveInformation, macControl, followUp, tooLong
        case demanding, everyday
    }

    enum Decision {
        /// A fixed reply: no model is asked.
        case say(String)
        /// Searched on Google and answered by the on-device model.
        case lookUp
        case ask(Answerer, [ConversationMessage], mayFallBack: Bool)
    }

    func decide(
        _ history: [ConversationMessage], usesChatGPT: Bool, controlsMac: Bool
    ) -> (rule: Rule, decision: Decision) {
        guard let latest = history.last, latest.role == .user else {
            return (.everyday, .ask(.apple, history, mayFallBack: false))
        }
        let named = RoutingRules.named(in: latest.text)
        guard usesChatGPT else {
            if named?.answerer == .chatGPT { return (.switchOff, .say(Self.chatGPTIsOff)) }
            if lookup != nil, !RoutingRules.isPrivate(newestOf: history),
               RoutingRules.needsLiveInformation(latest.text) {
                return (.liveInformation, .lookUp)
            }
            return (.switchOff, .ask(.apple, history, mayFallBack: false))
        }

        if let named {
            let asked = history.dropLast() + [ConversationMessage(
                role: .user, text: named.question, id: latest.id, timestamp: latest.timestamp)]
            guard named.answerer == .chatGPT else {
                return (.named, .ask(.apple, Array(asked), mayFallBack: false))
            }
            if RoutingRules.holdsSecret(latest.text) { return (.secret, .say(Self.keptSecret)) }
            return (.named, .ask(.chatGPT, RoutingRules.withoutPrivate(Array(asked)), mayFallBack: false))
        }

        if RoutingRules.isPrivate(newestOf: history) {
            return (.keptPrivate, .ask(.apple, history, mayFallBack: false))
        }
        if RoutingRules.needsLiveInformation(latest.text) {
            return (.liveInformation, lookup == nil ? .say(Self.cannotCheck) : .lookUp)
        }
        let shared = RoutingRules.withoutPrivate(history)
        if RoutingRules.operatesMac(latest.text) {
            // With control off the on-device model gets it, and says it can't do that.
            guard controlsMac else { return (.macControl, .ask(.apple, history, mayFallBack: false)) }
            // Only ChatGPT can act, so there is no one to fall back to.
            return (.macControl, .ask(.chatGPT, shared, mayFallBack: false))
        }

        func give(_ answerer: Answerer, _ rule: Rule) -> (Rule, Decision) {
            (rule, .ask(answerer, answerer == .chatGPT ? shared : history, mayFallBack: true))
        }
        if RoutingRules.isFollowUp(latest.text),
           let last = history.dropLast().last(where: { $0.role == .assistant })?.answeredBy {
            return give(last, .followUp)
        }
        if RoutingRules.isTooLong(history) { return give(.chatGPT, .tooLong) }
        if RoutingRules.isDemanding(latest.text) { return give(.chatGPT, .demanding) }
        return give(.apple, .everyday)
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
                    // "India?" straight after a lookup searches again, rather than asking a model.
                    if let lookup, await lookup.followUp(to: history) != nil {
                        Self.log.notice("Rule lookupFollowUp: Google, then Apple")
                        for try await progress in lookup.replyStream(to: history) {
                            continuation.yield(progress)
                        }
                        continuation.finish()
                        return
                    }
                    let usesChatGPT = await answersWithChatGPT()
                    let (rule, decision) = decide(
                        history, usesChatGPT: usesChatGPT, controlsMac: await controlsMac())
                    switch decision {
                    case .say(let text):
                        Self.log.notice("Rule \(rule.rawValue, privacy: .public): fixed reply")
                        continuation.yield(ReplyProgress(text: text, isComplete: true))
                    case .lookUp:
                        Self.log.notice("Rule \(rule.rawValue, privacy: .public): Google, then Apple")
                        if let lookup {
                            for try await progress in lookup.replyStream(to: history) {
                                continuation.yield(progress)
                            }
                        }
                    case .ask(let answerer, let shown, let mayFallBack):
                        Self.log.notice("""
                            Rule \(rule.rawValue, privacy: .public): \(answerer.rawValue, privacy: .public)
                            """)
                        // With ChatGPT switched off there is only one answerer, so no tag.
                        try await relay(
                            answerer, shown, tag: usesChatGPT,
                            fallbackHistory: mayFallBack ? history : nil, into: continuation)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Passes on one answerer's reply. If it turns out to be unavailable before saying
    /// anything, and `fallbackHistory` is given, the other one answers and says so.
    private func relay(
        _ answerer: Answerer, _ history: [ConversationMessage], tag: Bool, notice: String = "",
        fallbackHistory: [ConversationMessage]?,
        into output: AsyncThrowingStream<ReplyProgress, Error>.Continuation
    ) async throws {
        var said = ""
        do {
            let responder = answerer == .apple ? apple : chatGPT
            for try await progress in responder.replyStream(to: history) {
                try Task.checkCancellation()
                said = progress.text
                var passed = progress
                passed.text = notice + progress.text
                passed.answeredBy = tag ? answerer : nil
                output.yield(passed)
            }
        } catch LanguageModelError.unavailable(let reason) {
            try Task.checkCancellation()
            let who = tag ? answerer : nil
            if !said.isEmpty {
                // Keep what was already said rather than starting again with someone else.
                output.yield(ReplyProgress(
                    text: "\(notice)\(said) \(reason)", isComplete: true, answeredBy: who))
                return
            }
            if let fallbackHistory {
                let other: Answerer = answerer == .apple ? .chatGPT : .apple
                Self.log.notice("Unavailable, so \(other.rawValue, privacy: .public) instead")
                let name = answerer == .apple ? "Apple's model" : "ChatGPT"
                let otherName = other == .apple ? "Apple's" : "ChatGPT's"
                try await relay(
                    other, other == .chatGPT ? RoutingRules.withoutPrivate(fallbackHistory) : fallbackHistory,
                    tag: tag, notice: "\(name) isn't available, so this is \(otherName) answer. ",
                    fallbackHistory: nil, into: output)
                return
            }
            let apology = answerer == .chatGPT
                ? "ChatGPT isn't available. \(reason)"
                : "I can't answer questions right now. \(reason) I can still open your apps."
            output.yield(ReplyProgress(text: notice + apology, isComplete: true, answeredBy: who))
        }
    }

    /// The on-device model is the one worth loading ahead of time.
    public func prepare() async {
        await apple.prepare()
    }
}
