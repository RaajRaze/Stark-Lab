import AppKit
import Observation
import StarkLabCore

/// The one folder STARK may open files from, chosen by the user.
///
/// STARK reads only the names of files here, on this Mac, and never sends them anywhere.
/// A file is opened only if it is a plain file inside this folder and isn't a program
/// or script. Links are never followed, so nothing can lead outside the folder.
@MainActor
@Observable
final class FileFolder {
    private static let enabledKey = "openFilesFromFolder"
    private static let pathKey = "filesFolderPath"
    private static let cacheLifetime: TimeInterval = 30

    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            forget()
        }
    }

    private(set) var folder: URL?
    /// How many files were found the last time the folder was read.
    private(set) var fileCount: Int?
    private(set) var problem: String?
    /// File names that speech recognition should expect, drawn from the last scan.
    private(set) var recognitionPhrases: [String] = []

    @ObservationIgnored private var cache: (date: Date, entries: [FileEntry])?

    init() {
        let defaults = UserDefaults.standard
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        folder = defaults.string(forKey: Self.pathKey).map { URL(filePath: $0, directoryHint: .isDirectory) }
    }

    var displayPath: String? {
        folder.map { ($0.path as NSString).abbreviatingWithTildeInPath }
    }

    // MARK: - Choosing

    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "Choose"
        panel.message = "Choose the one folder STARK may open files from."
        if let folder { panel.directoryURL = folder }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        UserDefaults.standard.set(url.path, forKey: Self.pathKey)
        folder = url
        forget()
        refresh()
    }

    func clear() {
        UserDefaults.standard.removeObject(forKey: Self.pathKey)
        folder = nil
        fileCount = nil
        problem = nil
        recognitionPhrases = []
        forget()
    }

    /// Reads the folder now, so the count shown is current.
    func refresh() {
        Task { _ = try? await files() }
    }

    private func forget() { cache = nil }

    // MARK: - Reading

    /// The files in the folder, or nil if no folder is chosen or this is switched off.
    func files() async throws -> [FileEntry]? {
        guard isEnabled, let folder else { return nil }
        if let cache, Date().timeIntervalSince(cache.date) < Self.cacheLifetime { return cache.entries }

        let result = await Task.detached(priority: .userInitiated) { FolderScanner.scan(folder) }.value
        switch result {
        case .failure(let reason):
            let message = reason == .missing
                ? "The folder you chose isn't there any more. Choose it again in the control window."
                : "I couldn't read that folder. Check System Settings → Privacy & Security → Files and Folders."
            problem = message
            fileCount = nil
            throw ActionError.failed(message)
        case .success(let entries):
            problem = nil
            fileCount = entries.count
            cache = (Date(), entries)
            recognitionPhrases = entries.prefix(60).map { ($0.name as NSString).deletingPathExtension }
            return entries
        }
    }

    // MARK: - Opening

    func open(_ entry: FileEntry) async throws {
        guard isEnabled, let folder else { throw ActionError.failed("No files folder is chosen.") }
        let url = folder.appending(path: entry.relativePath, directoryHint: .notDirectory)
        // Checked again here, at the moment of opening, in case the folder changed since the scan.
        guard FileSafety.isInside(url, folder: folder), FolderScanner.isOpenable(url) else {
            throw ActionError.failed("I won't open \(entry.name). It isn't a plain file in your files folder.")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        _ = try await NSWorkspace.shared.open(url, configuration: configuration)
    }
}
