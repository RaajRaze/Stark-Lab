import Foundation

/// A named list of commands, run in order by saying the name.
///
/// Each step is an ordinary command, exactly as the user could type it. So a
/// routine can't do anything a typed command can't, and can't run another routine.
public struct Routine: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var steps: [String]

    public init(id: UUID = UUID(), name: String, steps: [String]) {
        self.id = id
        self.name = name
        self.steps = steps
    }

    /// One step per line; blank lines are ignored.
    public static func steps(from text: String) -> [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// An example to edit, provided the first time.
    public static let starters = [Routine(name: "Study mode", steps: ["set volume to 30", "open Notes"])]
}

/// Checking and matching routines.
public enum RoutineRules {
    public static let maximumSteps = 10
    public static let maximumRoutines = 20
    public static let maximumNameLength = 40

    /// Words that may come before a routine's name.
    private static let starts = ["start", "run", "activate", "turn on", "begin"]

    /// The routine this sentence asks for. The whole name must be said.
    public static func match(_ sentence: String, in routines: [Routine]) -> Routine? {
        let said = spoken(sentence)
        guard !said.isEmpty else { return nil }
        return routines.first { phrases(for: $0.name).contains(said) }
    }

    /// Everything that is wrong with a routine, in words for the user. Empty if
    /// it can be saved.
    public static func problems(
        in routine: Routine, others: [Routine], catalog: ApplicationCatalog
    ) -> [String] {
        var problems: [String] = []
        let parser = CommandParser()
        let name = routine.name.trimmingCharacters(in: .whitespaces)
        let triggers = phrases(for: name)

        if triggers.isEmpty || !name.contains(where: \.isLetter) {
            problems.append("Give the routine a name with letters in it.")
        } else if name.count > maximumNameLength {
            problems.append("Keep the name to \(maximumNameLength) characters.")
        } else if triggers.contains(where: { parser.parse($0) != nil }) {
            // Otherwise the routine would take over a built-in command.
            problems.append("“\(name)” clashes with a command STARK already has. Choose another name.")
        } else if others.contains(where: {
            $0.id != routine.id && !phrases(for: $0.name).isDisjoint(with: triggers)
        }) {
            problems.append("Another routine already answers to that name.")
        }

        if routine.steps.isEmpty {
            problems.append("Add at least one command.")
        } else if routine.steps.count > maximumSteps {
            problems.append("A routine can have up to \(maximumSteps) commands.")
        }
        for step in routine.steps {
            if let problem = problem(with: step, parser: parser, catalog: catalog) {
                problems.append("“\(step)”: \(problem)")
            }
        }
        return problems
    }

    private static func problem(
        with step: String, parser: CommandParser, catalog: ApplicationCatalog
    ) -> String? {
        func missing(_ names: [String]) -> String? {
            for name in names {
                switch catalog.match(name) {
                case .found: return nil
                case .ambiguous: return "more than one app matches. Use the full name."
                case .notFound: continue
                }
            }
            if let last = names.last, WebAddress.knownSite(last) != nil { return nil }
            return "no installed app has that name."
        }

        switch parser.parse(step) {
        case nil:
            return "STARK doesn't know this command."
        case .openApplication(let names):
            return missing(names)
        case .openAndDo(let wholeNames, let app, _, let action):
            if missing(wholeNames) == nil { return nil }
            if let problem = missing([app]) { return problem }
            return action == nil ? "STARK can't do that in this app." : nil
        case .perform:
            return nil
        }
    }

    /// Lower case, without punctuation or polite words.
    private static func spoken(_ sentence: String) -> String {
        Words(sentence)
            .removingOpenings(CommandParser.leadingFillers)
            .removingEndings(CommandParser.trailingFillers)
            .phrase
    }

    /// Every sentence that runs the routine with this name.
    private static func phrases(for name: String) -> Set<String> {
        let name = Words(name).phrase
        guard !name.isEmpty else { return [] }
        var phrases: Set<String> = [name, "\(name) routine"]
        for start in starts {
            for article in ["", "my ", "the "] {
                phrases.insert("\(start) \(article)\(name)")
                phrases.insert("\(start) \(article)\(name) routine")
            }
        }
        return phrases
    }
}
