import Foundation

/// A file inside the folder the user chose for voice commands.
public struct FileEntry: Equatable, Sendable {
    /// The name with its extension, as Finder shows it: "Budget 2026.pdf".
    public let name: String
    /// Where it is, relative to the chosen folder: "Money/Budget 2026.pdf".
    public let relativePath: String

    public init(name: String, relativePath: String? = nil) {
        self.name = name
        self.relativePath = relativePath ?? name
    }
}

public enum FileMatch: Equatable, Sendable {
    case found(FileEntry)
    case ambiguous([FileEntry])
    case notFound
}

/// Finds a file from what was said. Capitals, punctuation and accents don't
/// matter, and the extension may be left out or spoken as "dot pdf".
public struct FileCatalog: Sendable {
    private let entries: [Item]

    private struct Item: Sendable {
        let entry: FileEntry
        /// "budget 2026" and "budget 2026 pdf".
        let stem: String
        let full: String
    }

    public init(entries: [FileEntry]) {
        self.entries = entries.map { entry in
            let stem = (entry.name as NSString).deletingPathExtension
            return Item(entry: entry, stem: Self.key(stem), full: Self.key(entry.name))
        }
    }

    public func match(_ spoken: String) -> FileMatch {
        let wanted = Self.key(spoken.replacingOccurrences(of: " dot ", with: " ", options: .caseInsensitive))
        guard !wanted.isEmpty else { return .notFound }

        let exact = entries.filter { $0.stem == wanted || $0.full == wanted }
        if let only = Self.single(exact) { return only }
        if !exact.isEmpty { return .ambiguous(exact.map(\.entry)) }

        let words = wanted.split(separator: " ").map(String.init)
        let tiers: [[Item]] = [
            entries.filter { $0.stem.hasPrefix(wanted) },
            entries.filter { item in
                let have = Set(item.full.split(separator: " ").map(String.init))
                return words.allSatisfy(have.contains)
            },
        ]
        for tier in tiers where !tier.isEmpty {
            return Self.single(tier) ?? .ambiguous(tier.map(\.entry))
        }
        return closest(to: words)
    }

    /// A last try for typos and misheard words ("texbook" for "textbook"). Every word must be
    /// close to a word in the name, short words must be exact, and one file must clearly win;
    /// otherwise the files tied for best are offered as a choice.
    private func closest(to words: [String]) -> FileMatch {
        var best: [(item: Item, distance: Int)] = []
        for item in entries {
            let have = item.full.split(separator: " ").map(String.init)
            var total = 0
            var matchedAll = true
            for word in words {
                let nearest = have.compactMap { Self.distance(word, $0, allowing: Self.allowedMistakes(in: word)) }.min()
                guard let nearest else { matchedAll = false; break }
                total += nearest
            }
            if matchedAll { best.append((item, total)) }
        }
        guard let lowest = best.map(\.distance).min() else { return .notFound }
        let winners = best.filter { $0.distance == lowest }.map(\.item)
        return Self.single(winners) ?? .ambiguous(winners.map(\.entry))
    }

    /// Words of three letters or fewer must be exact; longer ones may be one or two letters off.
    private static func allowedMistakes(in word: String) -> Int {
        word.count <= 3 ? 0 : (word.count <= 6 ? 1 : 2)
    }

    /// Letters to add, remove, change or swap to turn one word into another; nil if more than `limit`.
    private static func distance(_ a: String, _ b: String, allowing limit: Int) -> Int? {
        let x = Array(a), y = Array(b)
        if abs(x.count - y.count) > limit { return nil }
        var previous2 = [Int](repeating: 0, count: y.count + 1)
        var previous = Array(0...y.count)
        for i in 1...max(x.count, 1) where !x.isEmpty {
            var row = [i] + [Int](repeating: 0, count: y.count)
            for j in 1...max(y.count, 1) where !y.isEmpty {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                row[j] = min(previous[j] + 1, row[j - 1] + 1, previous[j - 1] + cost)
                if i > 1, j > 1, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] {
                    row[j] = min(row[j], previous2[j - 2] + 1)
                }
            }
            previous2 = previous
            previous = row
        }
        let result = previous[y.count]
        return result <= limit ? result : nil
    }

    /// Several copies with the same name in different folders are still ambiguous,
    /// so only a single entry counts as one match.
    private static func single(_ items: [Item]) -> FileMatch? {
        items.count == 1 ? .found(items[0].entry) : nil
    }

    private static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .map { $0.isLetter || $0.isNumber ? $0 : " " }
            .reduce(into: "") { $0.append($1) }
            .split(separator: " ")
            .joined(separator: " ")
    }
}

/// What may never be opened by voice, however it was asked for.
///
/// Opening some files starts a program: a script runs in Terminal, an installer
/// starts, a disk image mounts. So these are refused, the same way apps outside
/// the standard folders are. The app also refuses by file type and by
/// anything a link could lead outside the chosen folder.
public enum FileSafety {
    public static let blockedExtensions: Set<String> = [
        // Programs and installers.
        "app", "command", "tool", "terminal", "workflow", "action", "pkg", "mpkg", "dmg", "iso",
        "exe", "msi", "bat", "cmd", "com", "jar", "scr", "ps1", "vbs", "lnk",
        // Scripts. Some are run by their default app rather than opened in an editor.
        "sh", "zsh", "bash", "csh", "tcsh", "fish", "scpt", "scptd", "applescript", "osascript",
        "py", "pyw", "pl", "rb", "php", "lua",
        // Settings and shortcuts that change the system.
        "mobileconfig", "prefpane", "saver", "plugin", "kext", "dylib",
    ]

    /// True for names that must not be opened.
    public static func isBlocked(name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return blockedExtensions.contains(ext)
    }

    /// True only if `file` is inside `folder` once links and ".." are resolved.
    public static func isInside(_ file: URL, folder: URL) -> Bool {
        let root = folder.resolvingSymlinksInPath().standardizedFileURL.path
        let path = file.resolvingSymlinksInPath().standardizedFileURL.path
        let prefix = root.hasSuffix("/") ? root : root + "/"
        return path.hasPrefix(prefix)
    }
}
