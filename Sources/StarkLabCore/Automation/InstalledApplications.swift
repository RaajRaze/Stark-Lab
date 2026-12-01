import Foundation

/// An app found in one of the standard application folders.
public struct InstalledApplication: Equatable, Sendable {
    /// The name Finder shows.
    public let name: String
    /// The name of the `.app` file, which sometimes differs.
    public let fileName: String
    public let url: URL

    public init(name: String, fileName: String? = nil, url: URL) {
        self.name = name
        self.fileName = fileName ?? name
        self.url = url
    }
}

/// Finds installed apps. Only these can be opened by a command.
///
/// Apps anywhere else, such as Downloads or the Desktop, are deliberately left
/// out, so a freshly downloaded program can't be started by voice.
public struct ApplicationScanner: Sendable {
    /// Folders to search, in order of preference when two apps share a name.
    public let folders: [URL]
    /// Apps to include that listing their folder doesn't reveal.
    public let additional: [URL]

    /// How far to look into subfolders such as `Utilities`.
    private static let maximumDepth = 2

    public init(folders: [URL], additional: [URL] = []) {
        self.folders = folders
        self.additional = additional
    }

    public static let standard = ApplicationScanner(
        folders: [
            URL(filePath: "/Applications", directoryHint: .isDirectory),
            FileManager.default.homeDirectoryForCurrentUser
                .appending(path: "Applications", directoryHint: .isDirectory),
            URL(filePath: "/System/Applications", directoryHint: .isDirectory),
            URL(filePath: "/System/Library/CoreServices/Applications", directoryHint: .isDirectory),
        ],
        // macOS leaves Safari out of folder listings; Finder lives elsewhere.
        additional: [
            URL(filePath: "/Applications/Safari.app", directoryHint: .isDirectory),
            URL(filePath: "/System/Library/CoreServices/Finder.app", directoryHint: .isDirectory),
        ])

    public func scan() -> [InstalledApplication] {
        let files = FileManager.default
        var found: [URL] = []
        for folder in folders {
            guard let walker = files.enumerator(
                at: folder, includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles, .skipsPackageDescendants])
            else { continue }
            var inFolder: [URL] = []
            for case let url as URL in walker {
                if url.pathExtension == "app" {
                    inFolder.append(url)
                    walker.skipDescendants()
                } else if walker.level >= Self.maximumDepth {
                    walker.skipDescendants()
                }
            }
            found += inFolder.sorted { $0.path < $1.path }
        }
        found += additional.filter { files.fileExists(atPath: $0.path) }

        var seen = Set<String>()
        return found.compactMap { url in
            guard seen.insert(url.standardizedFileURL.path).inserted else { return nil }
            return InstalledApplication(
                name: Self.tidy(files.displayName(atPath: url.path)),
                fileName: Self.tidy(url.lastPathComponent),
                url: url)
        }
    }

    /// Drops `.app` and invisible characters, which some app names contain.
    static func tidy(_ name: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: name.unicodeScalars.filter { $0.properties.generalCategory != .format })
        let visible = String(scalars)
        return visible.hasSuffix(".app") ? String(visible.dropLast(4)) : visible
    }
}

/// Works out which installed app a spoken or typed name means.
///
/// There is no spelling guesswork: a near miss opens nothing.
public struct ApplicationCatalog: Sendable {
    public enum Match: Equatable, Sendable {
        case found(InstalledApplication)
        /// Several different apps fit, so the user must say which.
        case ambiguous([InstalledApplication])
        case notFound
    }

    /// Short names people use that aren't part of the app's name.
    private static let nicknames = [
        "apple music": "Music",
        "settings": "System Settings",
        "system preferences": "System Settings",
        "vs code": "Visual Studio Code",
    ]

    public let applications: [InstalledApplication]

    public init(applications: [InstalledApplication]) {
        self.applications = applications
    }

    public func match(_ phrase: String) -> Match {
        let wanted = Self.key(phrase)
        guard !wanted.isEmpty else { return .notFound }

        // 1. The whole name. Spaces don't matter: "face time" finds FaceTime.
        let exact = applications.filter {
            Self.key($0.name) == wanted || Self.key($0.fileName) == wanted
        }
        if !exact.isEmpty {
            // Prefer an app whose file also has that name.
            let byFile = exact.filter { Self.key($0.fileName) == wanted }
            return Self.resolve(byFile.isEmpty ? exact : byFile)
        }

        // 2. A common nickname.
        if let full = Self.nicknames[phrase.lowercased()] {
            let target = Self.key(full)
            let named = applications.filter { Self.key($0.name) == target }
            if !named.isEmpty { return Self.resolve(named) }
        }

        // 3. The last word or words: "Chrome" finds Google Chrome.
        guard wanted.count >= 3 else { return .notFound }
        let words = Self.words(phrase)
        let ending = applications.filter {
            let name = Self.words($0.name)
            return name.count > words.count && Array(name.suffix(words.count)) == words
        }
        return Self.resolve(ending)
    }

    /// Copies of one app share a name; the first, from the preferred folder, wins.
    private static func resolve(_ matches: [InstalledApplication]) -> Match {
        guard let first = matches.first else { return .notFound }
        var names = Set<String>()
        let distinct = matches.filter { names.insert(key($0.name)).inserted }
        return distinct.count == 1 ? .found(first) : .ambiguous(distinct)
    }

    private static func words(_ text: String) -> [String] {
        text.replacingOccurrences(of: "&", with: " and ")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    /// Letters and digits only. A path keeps its slashes, so it can't match.
    private static func key(_ text: String) -> String {
        if text.contains("/") { return "" }
        return words(text).joined()
    }
}
