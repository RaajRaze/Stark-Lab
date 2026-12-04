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

    func brightness() async throws -> Double? { DisplayBrightness.read() }

    func setBrightness(_ level: Double) async throws {
        guard DisplayBrightness.write(level) else {
            throw ActionError.failed("macOS wouldn't change the brightness. This works on a Mac's built-in screen.")
        }
    }

    func sleepDisplay() async throws {
        let result = try await Self.execute("/usr/bin/pmset", ["displaysleepnow"])
        guard result.status == 0 else { throw ActionError.failed("macOS wouldn't put the display to sleep.") }
    }

    func takeScreenshot() async throws -> String {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Desktop")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let name = "STARK Screenshot \(formatter.string(from: Date())).png"
        let file = desktop.appending(path: name)

        // -x: no sound. The name is made here from the date, never from what the user said.
        let result = try await Self.execute("/usr/sbin/screencapture", ["-x", file.path])
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
        guard result.status == 0, size > 0 else {
            throw ActionError.failed(
                "I couldn't take the screenshot. Check System Settings → Privacy & Security → "
                    + "Screen & System Audio Recording, and allow STARK LAB.")
        }
        return name
    }

    func battery() async throws -> BatteryStatus? {
        let result = try await Self.execute("/usr/bin/pmset", ["-g", "batt"])
        guard result.status == 0 else { return nil }
        return BatteryStatus.parse(result.output)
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

    func playOnNetflix(title: String) async throws -> NetflixPlayResult {
        try await NetflixPlayer(screen: MacScreen(opener: WorkspaceApplicationOpener())).play(title)
    }

    func playOnYouTube(_ query: String) async throws -> YouTubePlayResult {
        try await YouTubePlayer(screen: MacScreen(opener: WorkspaceApplicationOpener())).play(query)
    }

    @MainActor
    func openInBackground(_ url: URL) async throws {
        guard let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") else {
            throw ActionError.failed("I couldn't find Safari.")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false  // Whatever is in front stays there.
        _ = try await NSWorkspace.shared.open([url], withApplicationAt: safari, configuration: configuration)
    }

    func safariLinks(onPage address: String) async throws -> [URL] {
        try await MacScreen(opener: WorkspaceApplicationOpener()).safariLinks(onPage: address)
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
            // 1002: pressing keys needs Accessibility permission.
            if result.errors.contains("(1002)") {
                throw ActionError.failed(
                    "macOS needs to allow STARK LAB to press keys. Turn it on in System Settings → "
                        + "Privacy & Security → Accessibility.")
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
        try await Self.download(
            url, from: [AppleMusicCatalog.searchHost], service: "Apple's song search")
    }

    func weatherData(from url: URL) async throws -> Data {
        try await Self.download(url, from: OpenMeteo.hosts, service: "the weather service")
    }

    /// STARK's only requests of its own: HTTPS, to the named hosts.
    private static func download(
        _ url: URL, from hosts: Set<String>, service: String
    ) async throws -> Data {
        let unreachable = ActionError.failed(
            "I couldn't reach \(service). Check your internet connection.")
        guard url.scheme == "https", let host = url.host(), hosts.contains(host) else {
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
            let name = service.prefix(1).uppercased() + service.dropFirst()
            throw ActionError.failed("\(name) isn't answering right now. Try again shortly.")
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
