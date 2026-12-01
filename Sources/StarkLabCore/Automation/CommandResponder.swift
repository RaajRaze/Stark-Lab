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
    private let fallback: any AssistantResponder

    /// `installed` is asked on every command, so new apps work straight away.
    public init(
        opener: any ApplicationOpening,
        performer: ActionPerformer? = nil,
        installed: @escaping @Sendable () -> [InstalledApplication],
        fallback: any AssistantResponder = OfflineResponder()
    ) {
        self.opener = opener
        self.performer = performer
        self.installed = installed
        self.fallback = fallback
    }

    public func reply(to history: [ConversationMessage]) async throws -> String {
        guard let latest = history.last, latest.role == .user,
              let command = parser.parse(latest.text) else {
            return try await fallback.reply(to: history)
        }
        let catalog = ApplicationCatalog(applications: installed())

        switch command {
        case .openApplication(let names):
            if let reply = try await openApp(names, in: catalog) { return reply }
            let name = names.last ?? ""
            // A well-known website that isn't an installed app, such as YouTube.
            if let address = WebAddress.knownSite(name), performer != nil {
                return try await perform(.website(address: address, browser: nil), in: catalog)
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
            + "I can't open files or folders."
    }
}
