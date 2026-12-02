import AppKit
import StarkLabCore

/// Runs tasks using macOS's own tools. Arguments are handed to each tool as a
/// list, never through a shell.
struct MacSystemControl: SystemControl {
    let autoPlayer: MusicAutoPlayer
    let profilePicker: NetflixProfilePicker
    let fileFolder: FileFolder
    let timerStore: TimerStore

    func addTimer(kind: StarkTimer.Kind, label: String?, fireDate: Date) async throws -> StarkTimer {
        await timerStore.add(kind: kind, label: label, fireDate: fireDate)
    }

    func activeTimers() async -> [StarkTimer] { await timerStore.timers }
    func cancelTimers(ids: [UUID]) async { await timerStore.cancel(ids: ids) }
    func silenceAlerts() async -> Bool { await timerStore.silence() }

    func chosenFolderFiles() async throws -> [FileEntry]? {
        try await fileFolder.files()
    }

    func openFile(_ entry: FileEntry) async throws {
        try await fileFolder.open(entry)
    }

    func chooseNetflixProfile(named name: String) async throws -> ProfileChoice {
        try await profilePicker.choose(profile: name)
    }

    func autoPlay(songTitled title: String) async throws -> AutoPlayAttempt {
        try await autoPlayer.play(songTitled: title)
    }

    func run(_ script: AutomationScript, arguments: [String]) async throws -> String {
        // The script goes in on standard input; "-" tells osascript to read it.
        let result = try await Self.execute(
            "/usr/bin/osascript", ["-"] + arguments, input: script.source)
        guard result.status == 0 else {
            // -1743: the user declined to let STARK control the app.
            if let app = script.controlledApp, result.errors.contains("-1743") {
                throw ActionError.notAllowed(app: app)
            }
            let target = script.controlledApp ?? "the system"
            throw ActionError.failed(
                "\(target) didn't accept that. \(result.errors.prefix(200))")
        }
        return result.output
    }

    @MainActor
    func open(_ url: URL, using application: InstalledApplication?) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        if let application {
            _ = try await NSWorkspace.shared.open(
                [url], withApplicationAt: application.url, configuration: configuration)
        } else {
            _ = try await NSWorkspace.shared.open(url, configuration: configuration)
        }
    }

    func songSearchResults(from url: URL) async throws -> Data {
        let unreachable = ActionError.failed(
            "I couldn't reach Apple's song search. Check your internet connection.")
        guard url.scheme == "https", url.host() == AppleMusicCatalog.searchHost else {
            throw unreachable
        }
        // Ephemeral: no cookies, cache or other history is kept or sent.
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: URLRequest(url: url, timeoutInterval: 10))
        } catch {
            try Task.checkCancellation()
            throw unreachable
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 else {
            throw ActionError.failed("Apple's song search isn't answering right now. Try again shortly.")
        }
        return data
    }

    func shortcutNames() async throws -> [String] {
        let result = try await Self.execute("/usr/bin/shortcuts", ["list"])
        guard result.status == 0 else { throw ActionError.failed("I couldn't read your shortcuts.") }
        return result.output.split(separator: "\n").map(String.init)
    }

    func runShortcut(named name: String) async throws {
        // The name comes from the list above, so it is one of the user's shortcuts.
        let result = try await Self.execute("/usr/bin/shortcuts", ["run", name])
        guard result.status == 0 else {
            throw ActionError.failed("The shortcut \(name) didn't finish. \(result.errors.prefix(200))")
        }
    }

    private struct Result: Sendable {
        let status: Int32
        let output: String
        let errors: String
    }

    /// Runs a tool without blocking. Pressing Stop ends it.
    private static func execute(
        _ path: String, _ arguments: [String], input: String? = nil
    ) async throws -> Result {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        let output = Pipe(), errors = Pipe(), standardInput = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = standardInput

        let running = RunningProcess(process)
        return try await withTaskCancellationHandler {
            try process.run()
            if let input { standardInput.fileHandleForWriting.write(Data(input.utf8)) }
            try standardInput.fileHandleForWriting.close()
            // Read before waiting, so a long output can't stall the tool.
            async let outputData = read(output.fileHandleForReading)
            async let errorData = read(errors.fileHandleForReading)
            let (outputText, errorText) = await (outputData, errorData)
            await Task.detached { running.process.waitUntilExit() }.value
            try Task.checkCancellation()
            return Result(
                status: running.process.terminationStatus,
                output: outputText.trimmingCharacters(in: .newlines),
                errors: errorText.trimmingCharacters(in: .whitespacesAndNewlines))
        } onCancel: {
            if running.process.isRunning { running.process.terminate() }
        }
    }

    private static func read(_ handle: FileHandle) async -> String {
        await Task.detached {
            String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
        }.value
    }

    /// `Process` is safe to wait on and terminate from other threads.
    private final class RunningProcess: @unchecked Sendable {
        let process: Process
        init(_ process: Process) { self.process = process }
    }
}
