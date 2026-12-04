import Foundation

/// Recognises tasks from fixed phrasings.
struct ActionParser: Sendable {
    /// The kind of app a task was asked for in, which settles short phrases
    /// such as "search for cats" or "write buy milk".
    enum Context: Equatable, Sendable {
        case music
        case browser(String)
        case notes
        case reminders
        case maps

        init?(appName: String) {
            switch appName.lowercased() {
            case "music", "apple music": self = .music
            case "safari": self = .browser("safari")
            case "chrome", "google chrome": self = .browser("google chrome")
            case "notes": self = .notes
            case "reminders": self = .reminders
            case "maps", "apple maps": self = .maps
            default: return nil
            }
        }
    }

    private static let browsers = ["safari", "chrome", "google chrome"]

    /// A task asked for inside a named app: "open Notes and write buy milk".
    /// Nil if STARK can't do that task in that app.
    func parse(_ words: Words, in context: Context) -> AssistantAction? {
        switch context {
        case .music:
            // Inside Music, a search means Music's own search, not the web.
            if let term = words.after(["search for", "search", "find", "look up", "look for"]) {
                return .music(.search(term: term.removingEndings(Self.musicPlaces).text))
            }
            return parse(words).flatMap { if case .music = $0 { $0 } else { nil } }
        case .browser(let browser):
            if let action = youTubePlay(words, browser: browser) { return action }
            if let action = netflixPlay(words, browser: browser) { return action }
            if let action = netflixProfile(words, browser: browser) { return action }
            if let action = web(words, browser: browser) { return action }
            if let address = words.after(["go to", "visit", "open", "load"]),
               let site = WebAddress.address(for: address.phrase) {
                return .website(address: site, browser: browser)
            }
            return nil
        case .notes:
            if let action = note(words) { return action }
            return words.after(["write", "write down", "add", "type"]).map {
                .note(text: sentence($0.removingOpenings(["that says", "saying", "a note", "note"])))
            }
        case .reminders:
            if let action = reminder(words) { return action }
            return words.after(["add", "create"]).map { makeReminder($0.removingOpenings(["a reminder to", "to"])) }
        case .maps:
            if let action = map(words) { return action }
            return words.after(["find", "show", "show me", "search for", "search"])
                .map { .map(place: $0.text, directions: false) }
        }
    }

    /// A task asked for directly.
    func parse(_ words: Words) -> AssistantAction? {
        // In order: the first that recognises the sentence wins.
        let readers: [(Words) -> AssistantAction?] = [
            { timer($0) }, { system($0) }, { weather($0) }, { youTubePlay($0) }, { netflixPlay($0) }, { netflixProfile($0, browser: nil) }, { volume($0) },
            { music($0) }, { shortcut($0) }, { note($0) }, { reminder($0) },
            { map($0) }, { web($0, browser: nil) }, { visit($0) },
        ]
        for read in readers {
            if let action = read(words) { return action }
        }
        return nil
    }

    // MARK: - Files

    /// What follows "open": "file budget", "the document called notes". The name is
    /// matched only against the folder the user chose.
    func file(_ rest: Words) -> AssistantAction? {
        rest.removingOpenings(["the", "my", "a"])
            .after(["file", "document", "doc"])
            .map { .openFile(name: $0.removingOpenings(["called", "named", "titled", "the"]).phrase) }
    }

    // MARK: - YouTube

    /// "play lo-fi beats on YouTube", "open YouTube and play the Dune trailer".
    func youTubePlay(_ words: Words, browser: String? = nil) -> AssistantAction? {
        var words = words
        var browser = browser
        for name in Self.browsers {
            if let rest = words.before(["in \(name)", "on \(name)"]) {
                words = rest
                browser = name
                break
            }
        }
        var wanted = words.after([
            "open youtube and play", "open youtube and watch", "go to youtube and play",
            "go to youtube and watch", "open youtube then play", "open youtube and then play",
        ])
        if wanted == nil {
            wanted = words.before(["on youtube", "in youtube", "from youtube"])?.after(["play", "watch"])
        }
        guard var query = wanted?.removingEndings(["on youtube"]) else { return nil }
        query = query.removingOpenings(["me", "the video", "a video of", "a video about", "videos of", "videos about"])
        // Nothing in particular: just open the site.
        if query.isEmpty || query.isAny(of: ["something", "anything", "it", "a video", "some videos", "videos"]) {
            return .website(address: "youtube.com", browser: browser)
        }
        return .youTubePlay(query: query.text, browser: browser)
    }

    // MARK: - Netflix

    /// "go to Netflix profile Alex", "open Netflix as Alex", "watch Netflix as Alex".
    func netflixProfile(_ words: Words, browser: String? = nil) -> AssistantAction? {
        var words = words
        var browser = browser
        for name in Self.browsers {
            if let rest = words.before(["in \(name)", "on \(name)"]) {
                words = rest
                browser = name
                break
            }
        }
        guard let name = words.after([
            "go to netflix profile", "open netflix profile", "netflix profile", "switch to netflix profile",
            "go to netflix as", "open netflix as", "watch netflix as", "go to netflix for",
            "open netflix for", "watch netflix for",
        ]) else { return nil }
        // "... profile Alex and play Dark": the rest says what to play, not who.
        var who = name
        var wanted: Words?
        for joiner in ["and then play", "and then watch", "then play", "then watch", "and play", "and watch",
                       "and resume", "and then resume"] {
            if let (before, after) = name.split(at: joiner), before.count < who.count {
                who = before
                wanted = after
            }
        }
        let profile = who.removingEndings(["profile"]).text
        guard !profile.isEmpty else { return nil }
        if let title = wanted.flatMap(Self.netflixTitle) {
            return .netflixProfileThenPlay(profile: profile, title: title, browser: browser)
        }
        return .netflixProfile(name: profile, browser: browser)
    }

    /// The title to play, or nil if what was said names none.
    private static func netflixTitle(_ words: Words) -> String? {
        // "the show Dark": keep a "the" that belongs to the name, as in "The Middle".
        let name = words.removingEndings(["on netflix", "in netflix"])
            .removingOpenings(["the show", "the series", "the movie", "the film"])
        let vague = ["something", "anything", "it", "a show", "a movie", "a film", "some show"]
        return name.isEmpty || name.isAny(of: vague) ? nil : name.text
    }

    /// "play The Middle on Netflix", "open Netflix and play The Middle".
    func netflixPlay(_ words: Words, browser: String? = nil) -> AssistantAction? {
        var words = words
        var browser = browser
        for name in Self.browsers {
            if let rest = words.before(["in \(name)", "on \(name)"]) {
                words = rest
                browser = name
                break
            }
        }
        var title = words.after([
            "open netflix and play", "open netflix and watch", "go to netflix and play",
            "go to netflix and watch", "open netflix then play", "open netflix and then play",
        ])
        if title == nil {
            title = words.before(["on netflix", "in netflix"])?.after(["play", "watch", "resume"])
        }
        guard let name = title.flatMap(Self.netflixTitle) else { return nil }
        return .netflixPlay(title: name, browser: browser)
    }

    // MARK: - Music

    /// Endings that say where, not what.
    private static let musicPlaces = [
        "on apple music", "in apple music", "on music", "in music", "from my library",
    ]

    private func music(_ words: Words) -> AssistantAction? {
        // "search Apple Music for …", "search for … on Apple Music"
        if let term = words.after(["search apple music for", "search music for"]) {
            return .music(.search(term: term.text))
        }
        if let term = words.before(["on apple music", "in apple music", "in music"])?
            .after(["search for", "search", "find", "look up", "look for"]) {
            return .music(.search(term: term.text))
        }
        var words = words.removingEndings(Self.musicPlaces)
        if words.isAny(of: ["pause", "pause music", "pause the music", "pause the song", "pause song",
                            "stop the music", "stop music", "stop the song", "stop playing"]) {
            return .music(.pause)
        }
        if words.isAny(of: ["play", "resume", "resume music", "resume the music", "resume the song",
                            "continue playing", "unpause"]) {
            return .music(.resume)
        }
        if words.isAny(of: ["next song", "next track", "play the next song", "play next song", "skip",
                            "skip song", "skip this song", "skip the song", "next"]) {
            return .music(.next)
        }
        if words.isAny(of: ["previous song", "previous track", "play the previous song",
                            "play previous song", "last song", "play the last song", "go back a song"]) {
            return .music(.previous)
        }
        if words.isAny(of: ["play music", "play some music", "play a song", "play any song",
                            "play something", "play a random song", "play some songs", "play songs",
                            "play my music", "play a track", "shuffle my music", "shuffle music",
                            "put on some music", "play any music", "play the music"]) {
            return .music(.anything)
        }
        guard let wanted = words.after(["play"]) else { return nil }
        words = wanted
        if let named = words.after(["playlist", "the playlist", "my playlist"]) {
            return .music(.playlist(name: named.text))
        }
        if let named = words.before(["playlist"])?.removingOpenings(["my", "the"]) {
            return .music(.playlist(name: named.text))
        }
        words = words.removingOpenings(["the song", "song", "the track"])
        if let (title, artist) = words.split(at: "by", last: true) {
            return .music(.song(title: title.text, artist: artist.text))
        }
        return .music(.song(title: words.text, artist: nil))
    }

    // MARK: - Web

    private func web(_ words: Words, browser: String?) -> AssistantAction? {
        var words = words
        var browser = browser
        // "search for cats in Safari"
        for name in Self.browsers {
            if let rest = words.before(["in \(name)", "on \(name)", "using \(name)"]) {
                words = rest
                browser = name
                break
            }
        }
        if let query = words.after(["search youtube for", "search on youtube for", "youtube search for",
                                    "find on youtube"]) {
            return .webSearch(query: query.text, site: .youTube, browser: browser)
        }
        if let query = words.before(["on youtube"])?.after(["search for", "search", "look up", "find"]) {
            return .webSearch(query: query.text, site: .youTube, browser: browser)
        }
        if let query = words.after([
            "search the web for", "search the internet for", "search google for", "search online for",
            "search for", "google", "look up", "web search for", "search",
        ]) {
            return .webSearch(query: query.removingEndings(["on google", "online", "on the web"]).text,
                              site: .web, browser: browser)
        }
        return nil
    }

    private func visit(_ words: Words) -> AssistantAction? {
        var words = words
        var browser: String?
        for name in Self.browsers {
            if let rest = words.before(["in \(name)", "on \(name)"]) {
                words = rest
                browser = name
                break
            }
        }
        guard let address = words.after(["go to", "visit"]),
              let site = WebAddress.address(for: address.phrase) else { return nil }
        return .website(address: site, browser: browser)
    }

    // MARK: - Notes, reminders, maps

    private func note(_ words: Words) -> AssistantAction? {
        guard let content = words.after([
            "make a note", "make a new note", "take a note", "create a note", "create a new note",
            "new note", "note down", "write a note", "add a note",
        ]) else { return nil }
        let text = content.removingOpenings(["that says", "saying", "that", "to say", "to"])
        return .note(text: sentence(text))
    }

    private func reminder(_ words: Words) -> AssistantAction? {
        // "remind me tomorrow at 9 to call mum"
        if let rest = words.after(["remind me"]), let (when, what) = rest.split(at: "to") {
            let placeholder = Words("x " + when.text)
            let (leftover, time) = ReminderTime.extract(from: placeholder)
            if leftover.phrase == "x", let time {
                return .reminder(title: sentence(what), due: time)
            }
        }
        guard let content = words.after([
            "remind me to", "set a reminder to", "create a reminder to", "add a reminder to",
            "make a reminder to", "remind me", "set a reminder for", "set a reminder",
        ]) else { return nil }
        return makeReminder(content)
    }

    private func makeReminder(_ content: Words) -> AssistantAction {
        let (title, time) = ReminderTime.extract(from: content)
        return .reminder(title: sentence(title), due: time)
    }

    private func map(_ words: Words) -> AssistantAction? {
        if let place = words.after(["directions to", "get directions to", "give me directions to",
                                    "show me directions to", "navigate to", "take me to"]) {
            return .map(place: place.text, directions: true)
        }
        if let place = words.before(["on the map", "on maps", "in maps", "on apple maps"])?
            .after(["show me", "show", "find", "search for", "search"]) {
            return .map(place: place.text, directions: false)
        }
        return nil
    }

    // MARK: - Volume and shortcuts

    private func volume(_ words: Words) -> AssistantAction? {
        if words.isAny(of: ["volume up", "turn the volume up", "turn volume up", "turn up the volume",
                            "increase the volume", "increase volume", "raise the volume", "louder"]) {
            return .volume(.up)
        }
        if words.isAny(of: ["volume down", "turn the volume down", "turn volume down",
                            "turn down the volume", "decrease the volume", "decrease volume",
                            "lower the volume", "quieter"]) {
            return .volume(.down)
        }
        if words.isAny(of: ["mute", "mute the volume", "mute the sound", "mute my mac"]) {
            return .volume(.mute)
        }
        if words.isAny(of: ["unmute", "unmute the volume", "unmute the sound", "unmute my mac"]) {
            return .volume(.unmute)
        }
        let level = words.removingEndings(["percent"]).after([
            "set volume to", "set the volume to", "volume to", "turn the volume to", "change the volume to",
        ])
        if let level, level.count == 1,
           let value = Int(level.phrase.replacingOccurrences(of: "%", with: "")), (0...100).contains(value) {
            return .volume(.set(value))
        }
        return nil
    }

    private func shortcut(_ words: Words) -> AssistantAction? {
        if let name = words.after(["run shortcut", "run the shortcut", "run my shortcut"]) {
            return .shortcut(name: name.text)
        }
        if let name = words.before(["shortcut"])?.after(["run", "run my", "run the"]) {
            return .shortcut(name: name.text)
        }
        return nil
    }

    private func sentence(_ words: Words) -> String {
        let text = words.text
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}
