import Foundation

/// What happened when STARK tried to start a song shown in Music.
public enum AutoPlayAttempt: Equatable, Sendable {
    /// The user hasn't switched auto-play on.
    case off
    case needsPermission
    /// The song was double-clicked. Whether it started still has to be checked.
    case clicked
    /// Nothing was clicked; the text says why.
    case notClicked(String)
}

/// A piece of text on the Music screen that matches the wanted title.
public struct TitleOnScreen: Equatable, Sendable {
    /// Part of a list row, as songs in a track list are.
    public let isInRow: Bool
    /// Highlighted, as the song named by a link may be.
    public let isSelected: Bool

    public init(isInRow: Bool, isSelected: Bool) {
        self.isInRow = isInRow
        self.isSelected = isSelected
    }
}

/// The rules for auto-play, kept apart from the screen code so they can be tested.
public enum AutoPlay {
    /// Which match to double-click, or nil if it isn't clear. Clicking nothing is
    /// better than starting the wrong song.
    public static func choose(among matches: [TitleOnScreen]) -> Int? {
        let preferences: [(TitleOnScreen) -> Bool] = [
            { $0.isInRow && $0.isSelected },
            { $0.isSelected },
            { $0.isInRow },
            { _ in true },
        ]
        for fits in preferences {
            let indexes = matches.indices.filter { fits(matches[$0]) }
            if indexes.count == 1 { return indexes[0] }
            if indexes.count > 1 { return nil }
        }
        return nil
    }

    /// True if on-screen text is exactly this song's title. A catalogue title may
    /// end "(feat. …)", which a track list can leave out.
    public static func isTitle(_ text: String, of title: String) -> Bool {
        func key(_ value: String) -> String {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .filter { $0.isLetter || $0.isNumber }
        }
        let withoutFeature = title.replacingOccurrences(
            of: #"\s*[\(\[](feat|ft|with)\b.*?[\)\]]"#, with: "",
            options: [.regularExpression, .caseInsensitive])
        let shown = key(text)
        return !shown.isEmpty && (shown == key(title) || shown == key(withoutFeature))
    }

    /// Reads "state<tab>track name" from Music.
    static func isPlaying(_ output: String, title: String) -> (playing: Bool, thisSong: Bool) {
        let parts = output.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        let playing = parts.first == "playing"
        let thisSong = playing && parts.count > 1 && isTitle(parts[1], of: title)
        return (playing, thisSong)
    }
}
