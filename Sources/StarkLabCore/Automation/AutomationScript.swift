/// The only AppleScripts STARK runs. Each is fixed text.
///
/// **Never build a script by inserting what the user said.** Words are passed as
/// arguments, which AppleScript treats purely as data.
public enum AutomationScript: String, CaseIterable, Sendable {
    case musicResume, musicPause, musicNext, musicPrevious, musicAnything, musicPlaylist
    case musicFind, musicPlayTrack, musicNowPlaying
    case newNote, newReminder
    case volumeStep, volumeSet, volumeMute
    case darkModeGet, darkModeSet, lockScreen
    case safariResearchWindow, safariResearchTab, safariResearchRead
    case safariLookupRead, safariLookupClose

    /// The app this script controls, which macOS asks permission for.
    public var controlledApp: String? {
        switch self {
        case .musicResume, .musicPause, .musicNext, .musicPrevious, .musicAnything, .musicPlaylist,
             .musicFind, .musicPlayTrack, .musicNowPlaying: "Music"
        case .newNote: "Notes"
        case .newReminder: "Reminders"
        case .volumeStep, .volumeSet, .volumeMute: nil
        case .darkModeGet, .darkModeSet, .lockScreen: "System Events"
        case .safariResearchWindow, .safariResearchTab, .safariResearchRead,
             .safariLookupRead, .safariLookupClose: "Safari"
        }
    }

    public var source: String {
        switch self {
        case .musicResume: Self.music("play")
        case .musicPause: Self.music("pause")
        case .musicNext: Self.music("next track")
        case .musicPrevious: Self.music("previous track")
        case .musicAnything:
            """
            on run argv
                tell application "Music"
                    if (count of tracks of library playlist 1) is 0 then return "EMPTY"
                    set shuffle enabled to true
                    play library playlist 1
                    delay 1
                    try
                        return (name of current track) & tab & (artist of current track)
                    end try
                    return ""
                end tell
            end run
            """
        case .musicFind:
            // Argument: text from a title. Returns "id<tab>title<tab>artist" lines.
            """
            on run argv
                set searchText to item 1 of argv
                set foundLines to {}
                tell application "Music"
                    set matches to (every track of library playlist 1 whose name contains searchText)
                    repeat with candidate in matches
                        set end of foundLines to (persistent ID of candidate) & tab & (name of candidate) & tab & (artist of candidate)
                        if (count of foundLines) is 200 then exit repeat
                    end repeat
                end tell
                set AppleScript's text item delimiters to linefeed
                return foundLines as text
            end run
            """
        case .musicPlayTrack:
            // Argument: a persistent ID returned by musicFind.
            """
            on run argv
                set wantedID to item 1 of argv
                tell application "Music"
                    play (first track of library playlist 1 whose persistent ID is wantedID)
                end tell
            end run
            """
        case .musicNowPlaying:
            // Returns "state<tab>track name"; the name is empty if Music won't say.
            """
            on run argv
                tell application "Music"
                    set stateText to (player state as text)
                    set trackName to ""
                    try
                        set trackName to name of current track
                    end try
                end tell
                return stateText & tab & trackName
            end run
            """
        case .musicPlaylist:
            """
            on run argv
                set wanted to item 1 of argv
                tell application "Music"
                    set matches to (every user playlist whose name is wanted)
                    if (count of matches) is 0 then set matches to (every user playlist whose name contains wanted)
                    if (count of matches) is 0 then return "NOTFOUND"
                    set chosen to item 1 of matches
                    play chosen
                    return name of chosen
                end tell
            end run
            """
        case .newNote:
            // Argument: the note's body, already escaped as HTML.
            """
            on run argv
                tell application "Notes"
                    set created to make new note with properties {body:item 1 of argv}
                    show created
                    activate
                end tell
            end run
            """
        case .newReminder:
            // Arguments: title, seconds from now (empty for no alert).
            """
            on run argv
                set reminderTitle to item 1 of argv
                set delayText to item 2 of argv
                tell application "Reminders"
                    if delayText is "" then
                        make new reminder with properties {name:reminderTitle}
                    else
                        set alertDate to (current date) + (delayText as integer)
                        make new reminder with properties {name:reminderTitle, remind me date:alertDate}
                    end if
                end tell
            end run
            """
        case .volumeStep:
            // Argument: the change, such as 10 or -10. Returns the new level.
            """
            on run argv
                set newLevel to (output volume of (get volume settings)) + ((item 1 of argv) as integer)
                if newLevel > 100 then set newLevel to 100
                if newLevel < 0 then set newLevel to 0
                set volume output volume newLevel
                return newLevel as text
            end run
            """
        case .volumeSet:
            """
            on run argv
                set volume output volume ((item 1 of argv) as integer)
            end run
            """
        case .volumeMute:
            // Argument: "true" or "false".
            """
            on run argv
                set volume output muted ((item 1 of argv) is "true")
            end run
            """
        case .darkModeGet:
            // Returns "true" or "false".
            """
            on run argv
                tell application "System Events" to tell appearance preferences to return (dark mode as text)
            end run
            """
        case .darkModeSet:
            // Argument: "true" for dark, "false" for light.
            """
            on run argv
                tell application "System Events" to tell appearance preferences to set dark mode to ((item 1 of argv) is "true")
            end run
            """
        case .lockScreen:
            // The Lock Screen shortcut (control-command-Q), which needs Accessibility permission.
            """
            on run argv
                tell application "System Events" to keystroke "q" using {control down, command down}
            end run
            """
        case .safariLookupRead:
            // Argument: the mark in the tab's address. Waits up to about 12 seconds for that tab's
            // text to settle and returns it, or nothing.
            """
            on run argv
                set tabMark to item 1 of argv
                set content to ""
                set lastLength to -1
                repeat 24 times
                    delay 0.5
                    try
                        with timeout of 5 seconds
                            tell application "Safari"
                                repeat with theWindow in windows
                                    repeat with theTab in tabs of theWindow
                                        if (URL of theTab) contains tabMark then set content to text of theTab
                                    end repeat
                                end repeat
                            end tell
                        end timeout
                    end try
                    set newLength to length of content
                    set change to newLength - lastLength
                    if change < 0 then set change to -change
                    if newLength > 600 and change * 50 < newLength then exit repeat
                    set lastLength to newLength
                end repeat
                if length of content > 60000 then set content to text 1 thru 60000 of content
                return content
            end run
            """
        case .safariLookupClose:
            // Argument: the mark. Closes only tabs whose address carries it.
            """
            on run argv
                set tabMark to item 1 of argv
                with timeout of 8 seconds
                    tell application "Safari"
                        repeat with theWindow in windows
                            set doomed to (every tab of theWindow whose URL contains tabMark)
                            repeat with theTab in doomed
                                close theTab
                            end repeat
                        end repeat
                    end tell
                end timeout
            end run
            """
        case .safariResearchWindow:
            // Argument: what to search for. Searches in a new window with whichever search
            // engine Safari is set to use, and returns the window's number.
            """
            on run argv
                tell application "Safari"
                    make new document
                    activate
                    delay 0.5
                    search the web in current tab of front window for (item 1 of argv)
                    delay 1
                    return (id of front window) as text
                end tell
            end run
            """
        case .safariResearchTab:
            // Arguments: the window's number and an address. Returns the new tab's position.
            """
            on run argv
                set windowNumber to (item 1 of argv) as integer
                with timeout of 8 seconds
                    tell application "Safari"
                        tell window id windowNumber
                            make new tab at end of tabs with properties {URL:item 2 of argv}
                            return (count of tabs) as text
                        end tell
                    end tell
                end timeout
            end run
            """
        case .safariResearchRead:
            // Arguments: the window's number and the tab's position.
            // Waits about 10 seconds at most for the page to stop growing. Returns the address, a
            // line break, then the content.
            """
            on run argv
                set windowNumber to (item 1 of argv) as integer
                set tabNumber to (item 2 of argv) as integer
                set content to ""
                set address to ""
                set lastLength to -1
                repeat 20 times
                    delay 0.5
                    try
                        with timeout of 5 seconds
                            tell application "Safari"
                                set page to tab tabNumber of window id windowNumber
                                set content to text of page
                                set address to URL of page
                            end tell
                        end timeout
                    on error number errorNumber
                        -- Safari isn't answering: stop, rather than wait again and again.
                        if errorNumber is -1712 then exit repeat
                    end try
                    set newLength to length of content
                    set change to newLength - lastLength
                    if change < 0 then set change to -change
                    if newLength > 300 and change * 50 < newLength then exit repeat
                    set lastLength to newLength
                end repeat
                if length of content > 200000 then set content to text 1 thru 200000 of content
                return address & linefeed & content
            end run
            """
        }
    }

    private static func music(_ command: String) -> String {
        """
        on run argv
            tell application "Music" to \(command)
        end run
        """
    }
}
