import Foundation

/// Performs the opening. The app supplies the macOS version; tests supply a fake.
public protocol ApplicationOpening: Sendable {
    func open(_ application: InstalledApplication) async throws
}

public enum ApplicationOpenError: LocalizedError, Equatable {
    case notInstalled(String)

    public var errorDescription: String? {
        switch self {
        case .notInstalled(let name): "\(name) isn't installed on this Mac."
        }
    }
}

/// Carries out local commands, and passes everything else to another responder.
///
/// Only the newest message, and only if the user wrote it, can trigger an action.
/// Replies are never read as commands.
public struct CommandResponder: AssistantResponder {
    private static let longestChoiceList = 5

    private let parser = CommandParser()
    private let opener: any ApplicationOpening
    private let performer: ActionPerformer?
    private let installed: @Sendable () -> [InstalledApplication]
    private let routines: @Sendable () async -> [Routine]
    private let fallback: any AssistantResponder
    private let fallbackCanAct: @Sendable () async -> Bool
    private let researcher: ResearchResponder?
    private let cityQuestion = CityQuestion()
    private let weatherChain = WeatherChain()

    /// `installed` is asked on every command, so new apps work straight away.
    public init(
        opener: any ApplicationOpening,
        performer: ActionPerformer? = nil,
        installed: @escaping @Sendable () -> [InstalledApplication],
        routines: @escaping @Sendable () async -> [Routine] = { [] },
        fallback: any AssistantResponder = OfflineResponder(),
        fallbackCanAct: @escaping @Sendable () async -> Bool = { false },
        researcher: ResearchResponder? = nil
    ) {
        self.opener = opener
        self.performer = performer
        self.installed = installed
        self.routines = routines
        self.fallback = fallback
        self.fallbackCanAct = fallbackCanAct
        self.researcher = researcher
    }

    /// How a message will be answered.
    private enum Route {
        case routine(Routine)
        case command(LocalCommand)
        /// A further question about the weather just reported.
        case weatherFollowUp(WeatherFollowUp, WeatherChain.Subject)
        /// "Research …", which takes several steps and streams its answer.
        case research
        /// "Never mind", after being asked which city.
        case dismissed
        case model
    }

    private func route(for history: [ConversationMessage]) async -> Route {
        guard let latest = history.last, latest.role == .user else { return .model }
        // Saved names can't clash with built-in commands, so order is safe.
        if let routine = RoutineRules.match(latest.text, in: await routines()) { return .routine(routine) }
        // Before other commands, so "open Safari and research owls" is research.
        if let researcher, await researcher.handles(latest.text) { return .research }
        let command = parser.parse(latest.text)
        let previousID = history.dropLast().last(where: { $0.role == .user })?.id
        // Straight after a weather answer, a further weather question stays with the weather
        // service. Anything else ends that.
        if let previousID, let subject = await weatherChain.subject(answeredAfter: previousID),
           let followUp = Self.followUp(to: latest.text, parsedAs: command) {
            return .weatherFollowUp(followUp, subject)
        }
        if let command {
            // "Open Wikipedia and search for owls": if commands can't do the whole of it and the
            // fallback is able to operate the Mac, it gets the sentence. Nothing has been done yet.
            if isBeyondCommands(command), await fallbackCanAct() { return .model }
            return .command(command)
        }
        // A bare city counts only as the very next thing the user says after being asked for one.
        // What was asked is remembered here; replies are still never read.
        if let previous = history.dropLast().last(where: { $0.role == .user }),
           let asked = await cityQuestion.asked(answeredAfter: previous.id) {
            if CityAnswer.isDismissal(latest.text) { return .dismissed }
            if let request = CityAnswer.request(from: latest.text, day: asked.day, hour: asked.hour) {
                return .command(.perform(.weather(request)))
            }
        }
        return .model
    }

    /// Fixed commands still come first. A weather command naming a city is simply a new
    /// question; one without, such as "will it rain", is about the city just asked about.
    private static func followUp(to text: String, parsedAs command: LocalCommand?) -> WeatherFollowUp? {
        let followUp = WeatherFollowUp.parse(text)
        switch command {
        case nil:
            return followUp
        case .perform(.weather(let request)):
            // "Is it raining at 5 pm" must not be read as a city called "5 pm".
            if let followUp, followUp.place == nil, followUp.hour != nil || request.place == nil {
                return followUp
            }
            return nil
        default:
            return nil
        }
    }

    /// An "open X and Y" where X isn't an app, or Y isn't something commands can do in it.
    private func isBeyondCommands(_ command: LocalCommand) -> Bool {
        guard case .openAndDo(let wholeNames, let app, _, let action) = command else { return false }
        let catalog = ApplicationCatalog(applications: installed())
        // "and" may be part of one app's name.
        if wholeNames.contains(where: { catalog.match($0) != .notFound }) { return false }
        switch catalog.match(app) {
        case .notFound: return true
        case .ambiguous: return false
        case .found: return action == nil
        }
    }

    public func reply(to history: [ConversationMessage]) async throws -> String {
        switch await route(for: history) {
        case .routine(let routine): return try await run(routine)
        case .command(.perform(.weather(let request))):
            return try await weather(request, askedBy: history.last?.id)
        case .weatherFollowUp(let followUp, let subject):
            return try await weather(followUp, about: subject, askedBy: history.last?.id)
        case .command(let command):
            return try await execute(command, in: ApplicationCatalog(applications: installed()))
        case .dismissed: return "Okay."
        case .research: return try await researcher?.reply(to: history) ?? ""
        case .model: return try await fallback.reply(to: history)
        }
    }

    /// Commands answer in one piece. Anything else streams from the fallback.
    public func replyStream(to history: [ConversationMessage]) -> AsyncThrowingStream<ReplyProgress, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let route = await route(for: history)
                    let streamed: (any AssistantResponder)? = switch route {
                    case .model: fallback
                    case .research: researcher.map { $0 as any AssistantResponder }
                    default: nil
                    }
                    if let streamed {
                        for try await progress in streamed.replyStream(to: history) {
                            continuation.yield(progress)
                        }
                    } else {
                        let text = try await reply(to: history)
                        continuation.yield(ReplyProgress(
                            text: text, isComplete: true, expectsFollowUp: Self.asksForMore(text)))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func prepare() async {
        await fallback.prepare()
    }

    private func weather(_ request: WeatherRequest, askedBy message: UUID?) async throws -> String {
        guard let performer else { return "I can't carry out tasks right now." }
        let answer = try await performer.weather(request)
        if answer.asksForPlace, let message {
            await cityQuestion.ask(after: message, day: request.day, hour: request.hour)
        }
        if let place = answer.place, let message {
            await weatherChain.remember(.init(place: place, day: request.day, topic: .summary), after: message)
        }
        return answer.text
    }

    private func weather(
        _ followUp: WeatherFollowUp, about subject: WeatherChain.Subject, askedBy message: UUID?
    ) async throws -> String {
        guard let performer, let message else { return "I can't carry out tasks right now." }
        let day = followUp.day ?? subject.day
        // An hour is about that hour only; the next question goes back to the topic before it.
        let topic = followUp.topic ?? subject.topic
        var next = WeatherChain.Subject(place: subject.place, day: subject.day, topic: topic)
        // Remembered before fetching, so a failed fetch can be asked again.
        await weatherChain.remember(next, after: message)
        guard day != .other else { return WeatherWords.onlyTwoDays }
        next.day = day
        await weatherChain.remember(next, after: message)

        if let city = followUp.place {
            let answer = try await performer.weather(WeatherRequest(place: city, day: day))
            if answer.asksForPlace { await cityQuestion.ask(after: message, day: day) }
            guard let place = answer.place else { return answer.text }
            next.place = place
            // "What about Pune?" asks for Pune's weather; a named topic asks for just that.
            if (followUp.topic ?? .summary) == .summary && followUp.hour == nil {
                next.topic = .summary
                await weatherChain.remember(next, after: message)
                return answer.text
            }
            await weatherChain.remember(next, after: message)
        }
        return try await performer.weather(topic, hour: followUp.hour, in: next.place, day: day)
    }

    /// A reply that asks something back ("How long should the timer run?") or tells the user what
    /// to say ("Say “open” and the full name") is one the user is likely to answer.
    static func asksForMore(_ reply: String) -> Bool {
        reply.hasSuffix("?") || reply.contains("Say “")
    }

    /// Runs each step in turn and reports what each one said. A step that fails
    /// is reported and the rest still run. Pressing Stop ends the routine.
    private func run(_ routine: Routine) async throws -> String {
        let catalog = ApplicationCatalog(applications: installed())
        var results: [String] = []
        for step in routine.steps.prefix(RoutineRules.maximumSteps) {
            try Task.checkCancellation()
            // Only built-in commands: a step never runs another routine.
            guard let command = parser.parse(step) else {
                results.append("I skipped “\(step)” because it isn't a command I know.")
                continue
            }
            do {
                results.append(try await execute(command, in: catalog))
            } catch {
                try Task.checkCancellation()
                results.append("“\(step)” failed: \(error.localizedDescription)")
            }
        }
        return (["\(routine.name):"] + results).joined(separator: " ")
    }

    private func execute(_ command: LocalCommand, in catalog: ApplicationCatalog) async throws -> String {
        switch command {
        case .openApplication(let names):
            if let reply = try await openApp(names, in: catalog) { return reply }
            let name = names.last ?? ""
            // A well-known website that isn't an installed app, such as YouTube.
            if let address = WebAddress.knownSite(name), performer != nil {
                return try await perform(.website(address: address, browser: nil), in: catalog)
            }
            // Not an app or a site: it may be a file in the folder the user chose.
            if let performer {
                for candidate in names {
                    if let reply = try await performer.openFile(named: candidate, explain: false) { return reply }
                }
            }
            return Self.notFound(name)

        case .openAndDo(let wholeNames, let app, let task, let action):
            // "and" may be part of one app's name.
            if let reply = try await openApp(wholeNames, in: catalog) { return reply }
            switch catalog.match(app) {
            case .notFound:
                return Self.notFound(app)
            case .ambiguous(let choices):
                return Self.choose(choices)
            case .found(let application):
                guard let action else {
                    // Doing only half of what was asked would be misleading.
                    return "I don't know how to “\(task)” in \(application.name) yet, so I haven't "
                        + "done anything. Say “open \(application.name)” to just open it."
                }
                return try await perform(action, in: catalog)
            }

        case .perform(let action):
            return try await perform(action, in: catalog)
        }
    }

    /// Nil if none of the names is an app.
    private func openApp(_ names: [String], in catalog: ApplicationCatalog) async throws -> String? {
        for name in names {
            switch catalog.match(name) {
            case .found(let application):
                // Don't act if the user has already stopped or replaced this request.
                try Task.checkCancellation()
                try await opener.open(application)
                return "Opened \(application.name)."
            case .ambiguous(let choices):
                return Self.choose(choices)
            case .notFound:
                continue
            }
        }
        return nil
    }

    private func perform(_ action: AssistantAction, in catalog: ApplicationCatalog) async throws -> String {
        guard let performer else { return "I can't carry out tasks right now." }
        return try await performer.perform(action, catalog: catalog)
    }

    private static func choose(_ choices: [InstalledApplication]) -> String {
        let listed = choices.prefix(longestChoiceList).map(\.name).formatted(.list(type: .and))
        let more = choices.count > longestChoiceList ? " There are others too." : ""
        return "More than one app matches: \(listed).\(more) Say “open” and the full name."
    }

    private static func notFound(_ name: String) -> String {
        "I couldn't find an app called “\(name)” on this Mac. "
            + "I can only open files from the folder you choose in the control window."
    }
}

/// What the latest weather answer was about, and which message it answered. A further
/// question counts only if that message is the one just before it. Replies are never read.
private actor WeatherChain {
    struct Subject: Sendable {
        var place: OpenMeteo.Place
        var day: WeatherDay
        var topic: WeatherFollowUp.Topic
    }

    private var latest: (message: UUID, subject: Subject)?

    func remember(_ subject: Subject, after message: UUID) {
        latest = (message, subject)
    }

    func subject(answeredAfter message: UUID) -> Subject? {
        latest?.message == message ? latest?.subject : nil
    }
}

/// The one question a command can ask and take a short answer to: "Which city?"
private actor CityQuestion {
    private var pending: (message: UUID, day: WeatherDay, hour: Int?)?

    func ask(after message: UUID, day: WeatherDay, hour: Int? = nil) {
        pending = (message, day, hour)
    }

    /// The day and hour being asked about, if the question followed that message.
    func asked(answeredAfter message: UUID) -> (day: WeatherDay, hour: Int?)? {
        pending.flatMap { $0.message == message ? ($0.day, $0.hour) : nil }
    }
}
