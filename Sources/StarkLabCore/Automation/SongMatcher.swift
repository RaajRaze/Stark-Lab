import Foundation

/// A song in the user's Music library.
public struct LibrarySong: Equatable, Sendable {
    /// Music's permanent identifier for the track.
    public let id: String
    public let title: String
    public let artist: String

    public init(id: String, title: String, artist: String) {
        self.id = id
        self.title = title
        self.artist = artist
    }

    /// One "id<tab>title<tab>artist" line per song, as the script returns them.
    static func list(from output: String) -> [LibrarySong] {
        output.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2, !parts[0].isEmpty else { return nil }
            return LibrarySong(id: parts[0], title: parts[1], artist: parts.count > 2 ? parts[2] : "")
        }
    }
}

/// Picks the song that was meant.
///
/// People rarely say a track's full credit exactly: "Drake and Central C" for
/// "Drake & Central Cee", or only one of two artists. So **one** named artist
/// matching in full is enough. If none does, nothing is chosen.
public enum SongMatcher {
    /// Words that separate one artist from another.
    private static let separators: Set<String> = ["and", "feat", "ft", "featuring", "with", "x", "vs"]

    /// The part of a title to search the library for. Apostrophes are written
    /// several ways, so the search uses the longest stretch without one.
    public static func searchText(for title: String) -> String {
        let longest = title.split { "'’‘".contains($0) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .max { $0.count < $1.count }
        return longest ?? title
    }

    public static func best(
        among songs: [LibrarySong], title: String, artist: String?
    ) -> LibrarySong? {
        let wantedTitle = words(title).joined()
        guard !wantedTitle.isEmpty else { return nil }

        let ranked = songs.enumerated().compactMap { index, song -> (Int, Int, Int, LibrarySong)? in
            guard let titleRank = titleRank(song.title, wanted: wantedTitle) else { return nil }
            var artistRank = 0
            if let artist {
                guard let rank = Self.artistRank(song, wanted: artist) else { return nil }
                artistRank = rank
            }
            return (artistRank, titleRank, -index, song)
        }
        // Best artist match, then closest title, then the library's order.
        return ranked.max { ($0.0, $0.1, $0.2) < ($1.0, $1.1, $1.2) }?.3
    }

    /// "Drake and Central Cee" → ["drake", "central cee"].
    static func artistNames(in credit: String) -> [String] {
        splitNames(credit).map { $0.joined(separator: " ") }
    }

    private static func splitNames(_ credit: String) -> [[String]] {
        var names: [[String]] = [[]]
        for word in words(credit.replacingOccurrences(of: ",", with: " and ")
            .replacingOccurrences(of: "+", with: " and ")) {
            if separators.contains(word) {
                names.append([])
            } else {
                names[names.count - 1].append(word)
            }
        }
        return names.filter { !$0.isEmpty && $0 != ["the"] }
    }

    /// Higher is closer; nil if the title doesn't contain what was asked for.
    private static func titleRank(_ title: String, wanted: String) -> Int? {
        // "Which One (feat. Central Cee)" is exactly "Which One".
        let plain = title.replacingOccurrences(
            of: #"\s*[\(\[].*?[\)\]]"#, with: "", options: .regularExpression)
        let full = words(title).joined()
        if words(plain).joined() == wanted || full == wanted { return 3 }
        if full.hasPrefix(wanted) { return 2 }
        return full.contains(wanted) ? 1 : nil
    }

    /// Nil if no named artist is credited. Featured artists are often named only
    /// in the title, so both are searched.
    private static func artistRank(_ song: LibrarySong, wanted: String) -> Int? {
        let credit = words(song.artist + " " + song.title)
        let artistOnly = words(song.artist)
        let everything = words(wanted).filter { !separators.contains($0) }
        let names = splitNames(wanted)

        func credited(_ name: [String], in text: [String]) -> Bool {
            guard !name.isEmpty, text.count >= name.count else { return false }
            return (0...(text.count - name.count)).contains { Array(text[$0..<($0 + name.count)]) == name }
        }
        let matched = names.filter { credited($0, in: credit) }.count
        // Compares "Mumford and Sons" with "Mumford & Sons" as a whole.
        let isWholeCredit = !everything.isEmpty
            && artistOnly.filter { !separators.contains($0) } == everything
        if isWholeCredit { return 100 }
        guard matched > 0 else { return nil }
        let byMainArtist = names.contains { credited($0, in: artistOnly) }
        return matched * 2 + (byMainArtist ? 1 : 0)
    }

    private static func words(_ text: String) -> [String] {
        text.replacingOccurrences(of: "&", with: " and ")
            .replacingOccurrences(of: "['’‘]", with: "", options: .regularExpression)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }
}
