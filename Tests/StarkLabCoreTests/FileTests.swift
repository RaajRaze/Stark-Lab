import Foundation
import Testing

@testable import StarkLabCore

private func file(_ name: String, in folder: String? = nil) -> FileEntry {
    FileEntry(name: name, relativePath: folder.map { "\($0)/\(name)" } ?? name)
}

private let sample = [
    file("Budget 2026.pdf"), file("Budget 2025.pdf"), file("Notes.txt"), file("Notes.docx"),
    file("Holiday Photos.zip"), file("résumé.pdf"), file("Plan.md", in: "Work"), file("Plan.md", in: "Home"),
    file("Meeting-Minutes_Final.docx"),
]

@Suite struct FileCatalogTests {
    private let catalog = FileCatalog(entries: sample)

    @Test func matchesWithoutTheExtensionOrCapitals() {
        #expect(catalog.match("holiday photos") == .found(file("Holiday Photos.zip")))
        #expect(catalog.match("HOLIDAY PHOTOS") == .found(file("Holiday Photos.zip")))
    }

    @Test func ignoresPunctuationAndAccents() {
        #expect(catalog.match("resume") == .found(file("résumé.pdf")))
        #expect(catalog.match("meeting minutes final") == .found(file("Meeting-Minutes_Final.docx")))
    }

    @Test func theExtensionCanBeSpokenAsDot() {
        #expect(catalog.match("notes dot txt") == .found(file("Notes.txt")))
        #expect(catalog.match("notes.docx") == .found(file("Notes.docx")))
    }

    @Test func partOfANameWorksWhenOnlyOneFits() {
        #expect(catalog.match("holiday") == .found(file("Holiday Photos.zip")))
        #expect(catalog.match("minutes") == .found(file("Meeting-Minutes_Final.docx")))
    }

    @Test func asksWhenSeveralFilesFit() {
        guard case .ambiguous(let choices) = catalog.match("budget") else {
            Issue.record("expected a choice")
            return
        }
        #expect(choices.map(\.name) == ["Budget 2026.pdf", "Budget 2025.pdf"])
        // Same name, same extension, different folders: still a choice, never a guess.
        guard case .ambiguous(let copies) = catalog.match("plan") else {
            Issue.record("expected a choice")
            return
        }
        #expect(copies.map(\.relativePath) == ["Work/Plan.md", "Home/Plan.md"])
        // Same name with different extensions.
        #expect(catalog.match("notes") != .notFound)
        guard case .ambiguous = catalog.match("notes") else {
            Issue.record("expected a choice")
            return
        }
    }

    @Test func forgivesSmallTyposAndMisheardWords() {
        let books = FileCatalog(entries: [
            file("Chemistry Textbook.pdf"), file("Physics Textbook.pdf"), file("Better Physics Textbook.pdf"),
            file("Maths Textbook.pdf"), file("Computer Science Textbook.pdf"),
        ])
        #expect(books.match("chemistry texbook") == .found(file("Chemistry Textbook.pdf")))
        #expect(books.match("chemestry textbook") == .found(file("Chemistry Textbook.pdf")))
        #expect(books.match("chemistyr textbook") == .found(file("Chemistry Textbook.pdf")))
        #expect(books.match("computer sceince textbook") == .found(file("Computer Science Textbook.pdf")))
        // Two files are equally close: a choice, never a guess.
        guard case .ambiguous(let tied) = books.match("physic textbook") else {
            Issue.record("expected a choice")
            return
        }
        #expect(tied.map(\.name) == ["Physics Textbook.pdf", "Better Physics Textbook.pdf"])
    }

    @Test func typoTolerancePassesOverShortWordsAndStrangers() {
        let books = FileCatalog(entries: [file("Tax Return 2025.pdf"), file("Maths Textbook.pdf")])
        #expect(books.match("tux return") == .notFound)   // three-letter words must be exact
        #expect(books.match("chemistry textbook") == .notFound)
        #expect(books.match("banana") == .notFound)
        #expect(books.match("maths tx") == .notFound)
    }

    @Test func findsNothingForUnknownOrEmptyNames() {
        #expect(catalog.match("tax return") == .notFound)
        #expect(catalog.match("") == .notFound)
        #expect(catalog.match("!!!") == .notFound)
        #expect(FileCatalog(entries: []).match("budget") == .notFound)
    }
}

@Suite struct FileSafetyTests {
    @Test(arguments: [
        "Installer.pkg", "Setup.DMG", "run.command", "build.sh", "task.py", "x.scpt", "game.exe",
        "Thing.app", "tool.workflow", "a.jar", "profile.mobileconfig", "UPPER.SH",
    ])
    func refusesProgramsInstallersAndScripts(name: String) {
        #expect(FileSafety.isBlocked(name: name))
    }

    @Test(arguments: ["report.pdf", "photo.jpeg", "notes.txt", "Budget 2026.xlsx", "song.m4a", "README", "archive.zip"])
    func allowsOrdinaryDocuments(name: String) {
        #expect(!FileSafety.isBlocked(name: name))
    }

    @Test func onlyFilesInsideTheFolderCount() {
        let folder = URL(filePath: "/Users/me/Files", directoryHint: .isDirectory)
        #expect(FileSafety.isInside(URL(filePath: "/Users/me/Files/a.pdf"), folder: folder))
        #expect(FileSafety.isInside(URL(filePath: "/Users/me/Files/sub/dir/a.pdf"), folder: folder))
        #expect(!FileSafety.isInside(URL(filePath: "/Users/me/Files/../Secrets/a.pdf"), folder: folder))
        #expect(!FileSafety.isInside(URL(filePath: "/Users/me/Files-old/a.pdf"), folder: folder))
        #expect(!FileSafety.isInside(URL(filePath: "/Users/me/Files"), folder: folder))
        #expect(!FileSafety.isInside(URL(filePath: "/etc/passwd"), folder: folder))
    }

    @Test func aLinkThatPointsOutsideTheFolderIsNotInside() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appending(path: "stark-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = root.appending(path: "Files", directoryHint: .isDirectory)
        let outside = root.appending(path: "Secret.txt")
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try "secret".write(to: outside, atomically: true, encoding: .utf8)
        defer { try? fileManager.removeItem(at: root) }

        let link = folder.appending(path: "innocent.txt")
        try fileManager.createSymbolicLink(at: link, withDestinationURL: outside)
        #expect(!FileSafety.isInside(link, folder: folder))

        let real = folder.appending(path: "real.txt")
        try "ok".write(to: real, atomically: true, encoding: .utf8)
        #expect(FileSafety.isInside(real, folder: folder))
    }
}

@Suite struct FileCommandTests {
    private let parser = CommandParser()

    @Test(arguments: [
        ("open file budget", "budget"),
        ("Open the file called Holiday Photos", "holiday photos"),
        ("open document notes", "notes"),
        ("could you please open my file named minutes", "minutes"),
        ("launch the doc budget 2026", "budget 2026"),
    ])
    func readsFileRequests(text: String, name: String) {
        #expect(parser.parse(text) == .perform(.openFile(name: name)))
    }

    @Test func plainOpenStillMeansAnApp() {
        #expect(parser.parse("open budget") == .openApplication(names: ["budget"]))
        #expect(parser.parse("open file") == .openApplication(names: ["file"]))
    }
}

private actor FolderSystem: SystemControl {
    private let files: [FileEntry]?
    private(set) var opened: [String] = []
    private let failure: ActionError?

    init(files: [FileEntry]?, failure: ActionError? = nil) {
        self.files = files
        self.failure = failure
    }

    func chosenFolderFiles() async throws -> [FileEntry]? { files }
    func openFile(_ entry: FileEntry) async throws {
        if let failure { throw failure }
        opened.append(entry.relativePath)
    }

    func run(_ script: AutomationScript, arguments: [String]) async throws -> String { "" }
    func open(_ url: URL, using application: InstalledApplication?) async throws {}
    func songSearchResults(from url: URL) async throws -> Data { Data() }
    func autoPlay(songTitled title: String) async throws -> AutoPlayAttempt { .off }
    func chooseNetflixProfile(named name: String) async throws -> ProfileChoice { .off }
    func shortcutNames() async throws -> [String] { [] }
    func runShortcut(named name: String) async throws {}
}

private struct NoApps: ApplicationOpening {
    func open(_ application: InstalledApplication) async throws {}
}

private struct Fallback: AssistantResponder {
    func reply(to history: [ConversationMessage]) async throws -> String { "model reply" }
}

private func responder(_ system: FolderSystem) -> CommandResponder {
    CommandResponder(
        opener: NoApps(), performer: ActionPerformer(system: system),
        installed: { [] }, fallback: Fallback())
}

private func ask(_ text: String, _ system: FolderSystem) async throws -> String {
    try await responder(system).reply(to: [ConversationMessage(role: .user, text: text)])
}

@Suite struct FileOpeningTests {
    @Test func opensTheMatchingFileAndSaysSoAfterwards() async throws {
        let system = FolderSystem(files: sample)
        let reply = try await ask("open file holiday photos", system)
        #expect(reply == "Opened Holiday Photos.zip.")
        #expect(await system.opened == ["Holiday Photos.zip"])
    }

    @Test func listsChoicesAndOpensNothingWhenSeveralFit() async throws {
        let system = FolderSystem(files: sample)
        let reply = try await ask("open file budget", system)
        #expect(reply.hasPrefix("More than one file matches: Budget 2026.pdf and Budget 2025.pdf."))
        #expect(await system.opened.isEmpty)
    }

    @Test func saysWhenNoFolderIsChosen() async throws {
        let system = FolderSystem(files: nil)
        let reply = try await ask("open file budget", system)
        #expect(reply == "To open files, choose a folder for them in the control window first.")
        #expect(await system.opened.isEmpty)
    }

    @Test func saysWhenNoFileMatches() async throws {
        let system = FolderSystem(files: sample)
        let reply = try await ask("open file tax return", system)
        #expect(reply == "I couldn't find a file called “tax return” in your files folder.")
        #expect(await system.opened.isEmpty)
    }

    @Test func doesNotClaimSuccessWhenOpeningFails() async throws {
        let system = FolderSystem(files: sample, failure: .failed("Nope."))
        await #expect(throws: ActionError.failed("Nope.")) {
            _ = try await ask("open file notes dot txt", system)
        }
    }

    @Test func aPlainOpenFallsBackToAFileWhenNoAppFits() async throws {
        let system = FolderSystem(files: sample)
        #expect(try await ask("open holiday photos", system) == "Opened Holiday Photos.zip.")
        #expect(await system.opened == ["Holiday Photos.zip"])
    }

    @Test func aPlainOpenWithNoFileKeepsTheAppMessage() async throws {
        let none = FolderSystem(files: nil)
        let reply = try await ask("open photoshop", none)
        #expect(reply.hasPrefix("I couldn't find an app called “photoshop” on this Mac."))
        #expect(reply.contains("only open files from the folder you choose"))
        let some = FolderSystem(files: sample)
        #expect(try await ask("open photoshop", some).hasPrefix("I couldn't find an app called"))
        #expect(await some.opened.isEmpty)
    }

    @Test func aFileNeverOutranksAnInstalledApp() async throws {
        let system = FolderSystem(files: [file("Safari.pdf")])
        let chrome = InstalledApplication(name: "Safari", url: URL(filePath: "/Applications/Safari.app"))
        let reply = try await CommandResponder(
            opener: NoApps(), performer: ActionPerformer(system: system),
            installed: { [chrome] }, fallback: Fallback())
            .reply(to: [ConversationMessage(role: .user, text: "open safari")])
        #expect(reply == "Opened Safari.")
        #expect(await system.opened.isEmpty)
    }

    @Test func aModelReplyNeverOpensAFile() async throws {
        let system = FolderSystem(files: sample)
        let reply = try await responder(system).reply(to: [
            ConversationMessage(role: .user, text: "hello"),
            ConversationMessage(role: .assistant, text: "open file notes"),
        ])
        #expect(reply == "model reply")
        #expect(await system.opened.isEmpty)
    }
}


@Suite struct FolderScannerTests {
    /// Builds a folder with a mix of safe and unsafe things, and a secret outside it.
    private func makeFolder() throws -> (root: URL, folder: URL) {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appending(path: "stark-scan-\(UUID().uuidString)", directoryHint: .isDirectory)
        let folder = root.appending(path: "Files", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: folder.appending(path: "Work/Deep/Deeper/Deepest/Bottom/Abyss"), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: folder.appending(path: "Thing.app/Contents"), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: root.appending(path: "Outside"), withIntermediateDirectories: true)

        func write(_ path: String, _ text: String = "x", in base: URL? = nil) throws {
            try text.write(to: (base ?? folder).appending(path: path), atomically: true, encoding: .utf8)
        }
        try write("Budget.pdf")
        try write("Notes.txt")
        try write(".hidden.txt")
        try write("script.sh", "#!/bin/sh\necho hi\n")
        try write("installer.pkg")
        try write("tool.command")
        try write("Work/Plan.md")
        try write("Work/Deep/Deeper/Deepest/Bottom/Abyss/Too Deep.txt")
        try write("Thing.app/Contents/Inside.txt")
        try write("Secret.txt", "secret", in: root.appending(path: "Outside"))
        try write("runme", "#!/bin/sh\necho hi\n")
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appending(path: "runme").path)
        try fileManager.createSymbolicLink(at: folder.appending(path: "innocent.txt"),
                                           withDestinationURL: root.appending(path: "Outside/Secret.txt"))
        try fileManager.createSymbolicLink(at: folder.appending(path: "Escape"),
                                           withDestinationURL: root.appending(path: "Outside"))
        return (root, folder)
    }

    @Test func listsOnlyPlainSafeFilesInsideTheFolder() throws {
        let (root, folder) = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }

        guard case .success(let entries) = FolderScanner.scan(folder) else {
            Issue.record("scan failed")
            return
        }
        #expect(entries.map(\.relativePath) == ["Budget.pdf", "Notes.txt", "Work/Plan.md"])
    }

    @Test func nothingFromOutsideEverAppears() throws {
        let (root, folder) = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }

        guard case .success(let entries) = FolderScanner.scan(folder) else { return }
        for entry in entries {
            let url = folder.appending(path: entry.relativePath)
            #expect(FileSafety.isInside(url, folder: folder), "\(entry.relativePath)")
        }
        #expect(!entries.contains { $0.name == "Secret.txt" || $0.name == "innocent.txt" })
    }

    @Test func respectsTheDepthAndCountLimits() throws {
        let (root, folder) = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }

        // Depth 1 means the folder's own files; "Work/Plan.md" is one level deeper.
        guard case .success(let shallow) = FolderScanner.scan(folder, maximumDepth: 1) else { return }
        #expect(shallow.map(\.relativePath) == ["Budget.pdf", "Notes.txt"])
        guard case .success(let few) = FolderScanner.scan(folder, maximumFiles: 1) else { return }
        #expect(few.count == 1)
    }

    @Test func reportsAMissingFolderAndRefusesAPlainFile() throws {
        let missing = FileManager.default.temporaryDirectory.appending(path: "stark-missing-\(UUID().uuidString)")
        #expect(FolderScanner.scan(missing) == .failure(.missing))

        let (root, folder) = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(FolderScanner.scan(folder.appending(path: "Budget.pdf")) == .failure(.missing))
    }

    @Test func isOpenableRejectsLinksProgramsAndScripts() throws {
        let (root, folder) = try makeFolder()
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(FolderScanner.isOpenable(folder.appending(path: "Budget.pdf")))
        #expect(!FolderScanner.isOpenable(folder.appending(path: "innocent.txt")))
        #expect(!FolderScanner.isOpenable(folder.appending(path: "script.sh")))
        #expect(!FolderScanner.isOpenable(folder.appending(path: "runme")))
        #expect(!FolderScanner.isOpenable(folder.appending(path: "Thing.app")))
        #expect(!FolderScanner.isOpenable(folder.appending(path: "Work")))
        #expect(!FolderScanner.isOpenable(folder.appending(path: "nothing-here.pdf")))
    }
}
