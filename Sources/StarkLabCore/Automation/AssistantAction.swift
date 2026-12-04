import Foundation

/// A task STARK knows how to carry out.
///
/// This list is the whole of what a command can do besides opening an app. None
/// of these sends anything to another person or deletes anything. Add a
/// confirmation step before adding one that does.
public enum AssistantAction: Equatable, Sendable {
    case music(MusicAction)
    /// Search the web. `browser` is nil for the default browser.
    case webSearch(query: String, site: SearchSite, browser: String?)
    case website(address: String, browser: String?)
    /// Open Netflix and choose a profile on its "Who's watching?" screen.
    case netflixProfile(name: String, browser: String?)
    /// Search YouTube and play the first video it lists.
    case youTubePlay(query: String, browser: String?)
    /// Find a title on Netflix and press Play.
    case netflixPlay(title: String, browser: String?)
    /// Choose a profile if Netflix asks who's watching, then find a title and press Play.
    case netflixProfileThenPlay(profile: String, title: String, browser: String?)
    case note(text: String)
    case reminder(title: String, due: ReminderTime?)
    case map(place: String, directions: Bool)
    case volume(VolumeChange)
    /// Run one of the user's own Shortcuts.
    case shortcut(name: String)
    /// Set, list, cancel or silence timers and alarms.
    case timer(TimerAction)
    /// Change or read a setting of the Mac itself: brightness, dark mode, locking and so on.
    case system(SystemAction)
    /// Open a file from the one folder the user chose for this. Never anywhere else.
    case openFile(name: String)
    /// Ask Open-Meteo for a city's weather today or tomorrow.
    case weather(WeatherRequest)
}

public enum MusicAction: Equatable, Sendable {
    case resume
    case pause
    case next
    case previous
    /// Any song from the library, shuffled.
    case anything
    case song(title: String, artist: String?)
    case playlist(name: String)
    /// Show Apple Music's catalogue results.
    case search(term: String)
}

public enum SearchSite: Equatable, Sendable {
    case web
    case youTube
}

public enum VolumeChange: Equatable, Sendable {
    case up
    case down
    case set(Int)
    case mute
    case unmute
}
