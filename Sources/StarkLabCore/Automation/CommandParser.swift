import Foundation

/// Something STARK recognised as an instruction.
public enum LocalCommand: Equatable, Sendable {
    /// Open an app. The names to try, most literal first.
    case openApplication(names: [String])
    /// "Open <app> and <task>". `action` is nil if STARK can't do that task there.
    /// `wholeNames` are tried first, in case "and" is part of an app's name.
    case openAndDo(wholeNames: [String], app: String, task: String, action: AssistantAction?)
    case perform(AssistantAction)
}

/// Turns a sentence into a command using fixed rules. No AI is involved.
///
/// The rules are deliberately strict: the sentence must *begin* with a command,
/// after optional polite words. So "don't open Chrome" and "how do I open
/// Chrome?" do nothing.
public struct CommandParser: Sendable {
    static let leadingFillers = [
        "hey stark", "ok stark", "okay stark", "stark", "please",
        "can you", "could you", "would you", "will you",
    ]
    static let trailingFillers = ["for me", "please", "now"]
    private static let openVerbs = ["open up", "open", "launch"]
    private static let joiners = ["and then", "then", "and"]

    private let actions = ActionParser()

    public init() {}

    public func parse(_ text: String) -> LocalCommand? {
        let words = Words(text)
            .removingOpenings(Self.leadingFillers)
            .removingEndings(Self.trailingFillers)

        guard let rest = words.after(Self.openVerbs) else {
            return actions.parse(words).map(LocalCommand.perform)
        }

        // "open Netflix profile Alex" would otherwise be taken for an app's name.
        if let video = actions.youTubePlay(words) { return .perform(video) }
        if let show = actions.netflixPlay(words) { return .perform(show) }
        if let profile = actions.netflixProfile(words) { return .perform(profile) }

        // "open file budget", "open the document called notes"
        if let file = actions.file(rest) { return .perform(file) }

        // "open youtube.com"
        if let address = WebAddress.recognise(rest.phrase) {
            return .perform(.website(address: address, browser: nil))
        }

        for joiner in Self.joiners {
            guard let (app, task) = rest.split(at: joiner) else { continue }
            let name = Self.appName(app)
            let context = ActionParser.Context(appName: name)
            let action = context.flatMap { actions.parse(task, in: $0) }
            return .openAndDo(
                wholeNames: Self.candidates(rest), app: name, task: task.text, action: action)
        }
        return .openApplication(names: Self.candidates(rest))
    }

    /// "the" and "app" may be filler or part of the name ("App Store"), so the
    /// words as spoken are tried first.
    private static func candidates(_ spoken: Words) -> [String] {
        let trimmed = appName(spoken)
        return trimmed == spoken.phrase ? [spoken.phrase] : [spoken.phrase, trimmed]
    }

    private static func appName(_ spoken: Words) -> String {
        spoken.removingOpenings(["the", "my"]).removingEndings(["app", "application"]).phrase
    }
}
