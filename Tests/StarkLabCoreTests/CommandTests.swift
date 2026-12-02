import Foundation
import Testing

@testable import StarkLabCore

private func app(_ name: String, file: String? = nil, in folder: String = "/Applications") -> InstalledApplication {
    InstalledApplication(name: name, fileName: file, url: URL(filePath: "\(folder)/\(file ?? name).app"))
}

/// A made-up Mac.
let sampleApplications: [InstalledApplication] = [
    app("Google Chrome"), app("WhatsApp"), app("Safari"), app("Calculator"), app("Terminal"),
    app("TextEdit"), app("FaceTime"), app("App Store"), app("Brother iPrint&Scan"),
    app("Find My", file: "FindMy"), app("PS Remote Play", file: "RemotePlay"),
    app("Music"), app("System Settings"), app("Disk Utility"), app("AirPort Utility"),
    app("Siri", file: "Siri AI"), app("Siri"),
]

/// Records requests instead of opening anything.
private actor FakeOpener: ApplicationOpening {
    private(set) var opened: [String] = []
    private let failure: ApplicationOpenError?

    init(failure: ApplicationOpenError? = nil) {
        self.failure = failure
    }

    func open(_ application: InstalledApplication) async throws {
        if let failure { throw failure }
        opened.append(application.url.lastPathComponent)
    }
}

private struct FallbackStub: AssistantResponder {
    func reply(to history: [ConversationMessage]) async throws -> String { "fallback" }
}

private func responder(_ opener: FakeOpener) -> CommandResponder {
    CommandResponder(opener: opener, installed: { sampleApplications }, fallback: FallbackStub())
}

@Suite struct CommandParserTests {
    private let parser = CommandParser()

    @Test(arguments: [
        "open Chrome", "Open Chrome.", "  OPEN   CHROME!  ", "launch chrome", "open up Chrome",
        "please open chrome", "open chrome please", "Hey STARK, can you open Chrome for me?",
        "Stark, please launch Chrome now",
    ])
    func findsTheAppName(sentence: String) {
        #expect(parser.parse(sentence) == .openApplication(names: ["chrome"]))
    }

    @Test func triesTheWordsAsSpokenBeforeDroppingFillerWords() {
        #expect(parser.parse("open the Chrome app") == .openApplication(names: ["the chrome app", "chrome"]))
    }

    @Test(arguments: [
        "don't open Chrome", "do not open Chrome", "how do I open Chrome?", "I opened Chrome",
        "openchrome", "open", "what is Chrome", "chrome", "",
    ])
    func ignoresSentencesThatAreNotCommands(sentence: String) {
        #expect(parser.parse(sentence) == nil)
    }
}

@Suite struct ApplicationCatalogTests {
    private let catalog = ApplicationCatalog(applications: sampleApplications)

    private func opened(_ phrase: String) -> String? {
        if case .found(let application) = catalog.match(phrase) { return application.url.lastPathComponent }
        return nil
    }

    @Test(arguments: [
        ("google chrome", "Google Chrome.app"), ("chrome", "Google Chrome.app"),
        ("whatsapp", "WhatsApp.app"), ("whats app", "WhatsApp.app"), ("what's app", "WhatsApp.app"),
        ("face time", "FaceTime.app"), ("text edit", "TextEdit.app"), ("app store", "App Store.app"),
        ("brother iprint and scan", "Brother iPrint&Scan.app"),
        ("find my", "FindMy.app"), ("remote play", "RemotePlay.app"),
        ("apple music", "Music.app"), ("settings", "System Settings.app"),
    ])
    func understandsHowNamesAreSaid(phrase: String, file: String) {
        #expect(opened(phrase) == file)
    }

    @Test func everyAppCanBeFoundByItsName() {
        for application in sampleApplications {
            guard case .found(let match) = catalog.match(application.name) else {
                Issue.record("\(application.name) not found")
                continue
            }
            #expect(match.name == application.name)
        }
    }

    @Test func asksWhenSeveralDifferentAppsFit() {
        guard case .ambiguous(let choices) = catalog.match("utility") else {
            Issue.record("expected a choice")
            return
        }
        #expect(choices.map(\.name) == ["Disk Utility", "AirPort Utility"])
    }

    @Test func prefersTheFileNamedLikeTheRequestWhenNamesRepeat() {
        #expect(opened("siri") == "Siri.app")
    }

    @Test(arguments: [
        "chrom", "crome", "goo", "google", "my files", "downloads", "chrome and delete my files",
        "chrome rm -rf ~", "/applications/terminal.app", "../terminal", "", "  ",
    ])
    func doesNotGuessOrAcceptPaths(phrase: String) {
        #expect(catalog.match(phrase) == .notFound)
    }
}

@Suite struct ApplicationScannerTests {
    @Test func findsAppsInListedFoldersOnly() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "stark-scan-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        for path in [
            "Apps/One.app/Contents/Helpers/Hidden Helper.app", "Apps/Utilities/Two.app",
            "Apps/a/b/Too Deep.app", "Apps/.Secret.app", "Downloads/Untrusted.app", "Extra/Added.app",
        ] {
            try files.createDirectory(at: root.appending(path: path), withIntermediateDirectories: true)
        }

        let scanner = ApplicationScanner(
            folders: [root.appending(path: "Apps"), root.appending(path: "Missing")],
            additional: [root.appending(path: "Extra/Added.app"), root.appending(path: "Extra/Nope.app")])

        #expect(scanner.scan().map(\.fileName).sorted() == ["Added", "One", "Two"])
    }

    @Test func removesInvisibleCharactersAndTheExtension() {
        #expect(ApplicationScanner.tidy("\u{200E}WhatsApp.app") == "WhatsApp")
    }

    @Test func theRealScanSkipsDownloadsAndTheDesktop() {
        let folders = ApplicationScanner.standard.folders.map(\.lastPathComponent)
        #expect(!folders.contains("Downloads") && !folders.contains("Desktop"))
    }
}

@Suite struct CommandResponderTests {
    private func ask(
        _ text: String, role: ConversationMessage.Role = .user, opener: FakeOpener
    ) async throws -> String {
        try await responder(opener).reply(to: [ConversationMessage(role: role, text: text)])
    }

    @Test func opensAnInstalledAppAndSaysSo() async throws {
        let opener = FakeOpener()
        let reply = try await ask("open the chrome app", opener: opener)
        #expect(reply == "Opened Google Chrome.")
        #expect(await opener.opened == ["Google Chrome.app"])
    }

    @Test func saysWhenAnAppIsNotFound() async throws {
        let opener = FakeOpener()
        let reply = try await ask("open the Photoshop app", opener: opener)
        #expect(reply.hasPrefix("I couldn't find an app called “photoshop” on this Mac."))
        #expect(reply.contains("only open files from the folder you choose"))
        #expect(await opener.opened.isEmpty)
    }

    @Test func opensNothingWhenTheNameIsAmbiguous() async throws {
        let opener = FakeOpener()
        let reply = try await ask("open utility", opener: opener)
        #expect(reply.contains("Disk Utility and AirPort Utility"))
        #expect(await opener.opened.isEmpty)
    }

    @Test func otherMessagesGoToTheFallback() async throws {
        let opener = FakeOpener()
        #expect(try await ask("hello", opener: opener) == "fallback")
        #expect(await opener.opened.isEmpty)
    }

    @Test(arguments: [ConversationMessage.Role.assistant, .system])
    func onlyTheUserCanTriggerAnAction(role: ConversationMessage.Role) async throws {
        let opener = FakeOpener()
        #expect(try await ask("open chrome", role: role, opener: opener) == "fallback")
        #expect(await opener.opened.isEmpty)
    }

    @Test func anOlderCommandIsNotRepeated() async throws {
        let opener = FakeOpener()
        _ = try await responder(opener).reply(to: [
            ConversationMessage(role: .user, text: "open chrome"),
            ConversationMessage(role: .user, text: "thanks"),
        ])
        #expect(await opener.opened.isEmpty)
    }

    @MainActor
    @Test func aFailureIsShownInTheConversation() async {
        let opener = FakeOpener(failure: .notInstalled("Google Chrome"))
        let session = AssistantSession(
            responder: responder(opener), voice: TimedSpeechOutput(duration: { _ in .zero }))
        session.send("open chrome")
        await session.waitUntilSettled()
        #expect(session.state == .idle)
        #expect(session.messages.last?.role == .system)
        #expect(session.messages.last?.text.contains("isn't installed") == true)
    }

    @MainActor
    @Test func stoppingImmediatelyPreventsTheAction() async throws {
        let opener = FakeOpener()
        let session = AssistantSession(responder: responder(opener))
        session.send("open chrome")
        session.stop()  // Before the exchange has had a chance to run.
        try await Task.sleep(for: .milliseconds(100))
        #expect(await opener.opened.isEmpty)
    }
}
