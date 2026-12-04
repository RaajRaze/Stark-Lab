import Foundation

/// What happened when STARK tried to choose a Netflix profile on the screen.
public enum ProfileChoice: Equatable, Sendable {
    /// The user switched profile choosing off.
    case off
    case needsPermission
    /// The profile was pressed and the "Who's watching?" screen went away.
    case selected
    /// The profile was pressed, but the picker is still showing.
    case unconfirmed
    /// Netflix loaded without asking who's watching, so it is already in a profile.
    case noPicker
    /// Nothing was pressed. The text says what was seen.
    case notFound(String)
}

/// Rules for recognising Netflix's "Who's watching?" screen and a profile on it.
public enum NetflixProfile {
    public static let address = "https://www.netflix.com/browse"

    /// The wording of the screen's heading. Pressing is only allowed on a page
    /// that shows it, so a title called "Alex" elsewhere on Netflix isn't pressed.
    public static func isPickerHeading(_ text: String) -> Bool {
        let heading = key(text.replacingOccurrences(of: "’", with: "'"))
        return heading.hasPrefix("whoswatching") || heading.hasPrefix("whoiswatching")
    }

    /// True if on-screen text is exactly this profile's name. Capitals,
    /// punctuation ("Hakim!") and accents don't matter; extra words do.
    public static func isProfile(_ text: String, named name: String) -> Bool {
        let wanted = key(name)
        return !wanted.isEmpty && key(text) == wanted
    }

    private static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }
}
