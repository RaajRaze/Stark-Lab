import Foundation

/// The parts of macOS a task needs. The app supplies the real ones; tests fake them.
public protocol SystemControl: Sendable {
    /// Runs a fixed script with the user's words as arguments, returning its output.
    func run(_ script: AutomationScript, arguments: [String]) async throws -> String
    /// Opens a link, in a particular app if one is given.
    func open(_ url: URL, using application: InstalledApplication?) async throws
    /// Fetches the results of Apple's song search.
    func songSearchResults(from url: URL) async throws -> Data
    /// Fetches a place or a forecast from the weather service.
    func weatherData(from url: URL) async throws -> Data
    /// The links shown on the web page at that address, in a Safari window, in page order.
    func safariLinks(onPage address: String) async throws -> [URL]
    /// Opens a page in Safari without bringing Safari forward.
    func openInBackground(_ url: URL) async throws
    /// If the user has switched it on, double-clicks this song in Music.
    func autoPlay(songTitled title: String) async throws -> AutoPlayAttempt
    /// Presses a profile on Netflix's "Who's watching?" screen in the front browser.
    func chooseNetflixProfile(named name: String) async throws -> ProfileChoice
    /// Presses the title and then Play on Netflix's search page, in the front browser.
    func playOnNetflix(title: String) async throws -> NetflixPlayResult
    /// Presses the first video on YouTube's search page, in the front browser.
    func playOnYouTube(_ query: String) async throws -> YouTubePlayResult
    func shortcutNames() async throws -> [String]
    func runShortcut(named name: String) async throws
    /// The files in the folder the user chose for voice commands, or nil if they haven't
    /// chosen one or have turned this off.
    func chosenFolderFiles() async throws -> [FileEntry]?
    /// Opens one of those files in its usual app. Refuses anything outside the folder.
    func openFile(_ entry: FileEntry) async throws
    /// Starts keeping a timer or alarm, which will go off at `fireDate`.
    func addTimer(kind: StarkTimer.Kind, label: String?, fireDate: Date) async throws -> StarkTimer
    /// The timers and alarms that haven't gone off yet, soonest first.
    func activeTimers() async -> [StarkTimer]
    func cancelTimers(ids: [UUID]) async
    /// Stops anything that is ringing. True if something was.
    func silenceAlerts() async -> Bool
    /// The built-in screen's brightness from 0 to 1, or nil if it can't be read (for example, only an external display).
    func brightness() async throws -> Double?
    func setBrightness(_ level: Double) async throws
    func sleepDisplay() async throws
    /// Saves a picture of the screen on the Desktop and returns its file name.
    func takeScreenshot() async throws -> String
    /// Nil if this Mac has no battery.
    func battery() async throws -> BatteryStatus?
}

extension SystemControl {
    public func playOnNetflix(title: String) async throws -> NetflixPlayResult {
        throw ActionError.failed("I can't play things on Netflix here.")
    }
    public func playOnYouTube(_ query: String) async throws -> YouTubePlayResult {
        throw ActionError.failed("I can't play things on YouTube here.")
    }
    public func weatherData(from url: URL) async throws -> Data {
        throw ActionError.failed("I can't check the weather here.")
    }
    public func openInBackground(_ url: URL) async throws {
        throw ActionError.failed("I can't search in the background here.")
    }
    public func safariLinks(onPage address: String) async throws -> [URL] {
        throw ActionError.failed("I can't read Safari's results here.")
    }
    public func chosenFolderFiles() async throws -> [FileEntry]? { nil }
    public func openFile(_ entry: FileEntry) async throws {
        throw ActionError.failed("I can't open files.")
    }
    public func addTimer(kind: StarkTimer.Kind, label: String?, fireDate: Date) async throws -> StarkTimer {
        throw ActionError.failed("I can't set timers.")
    }
    public func activeTimers() async -> [StarkTimer] { [] }
    public func cancelTimers(ids: [UUID]) async {}
    public func silenceAlerts() async -> Bool { false }
    public func brightness() async throws -> Double? { nil }
    public func setBrightness(_ level: Double) async throws {
        throw ActionError.failed("I can't change the brightness here.")
    }
    public func sleepDisplay() async throws { throw ActionError.failed("I can't put the display to sleep here.") }
    public func takeScreenshot() async throws -> String { throw ActionError.failed("I can't take screenshots here.") }
    public func battery() async throws -> BatteryStatus? { nil }
}

public enum ActionError: LocalizedError, Equatable {
    /// The user hasn't allowed STARK to control that app.
    case notAllowed(app: String)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .notAllowed(let app):
            "I'm not allowed to control \(app). Turn it on in System Settings → "
                + "Privacy & Security → Automation → STARK LAB."
        case .failed(let reason):
            reason
        }
    }
}

/// Carries out a task and says what happened.
///
/// A reply only claims success after the step has succeeded.
public struct ActionPerformer: Sendable {
    private static let volumeStep = 10
    /// How often, and how long apart, to ask Music whether the song has started.
    private static let playbackChecks = 8
    private let checkInterval: Duration

    private let system: any SystemControl
    private let now: @Sendable () -> Date

    public init(
        system: any SystemControl, now: @escaping @Sendable () -> Date = { Date() },
        checkInterval: Duration = .milliseconds(500)
    ) {
        self.system = system
        self.now = now
        self.checkInterval = checkInterval
    }

    public func perform(_ action: AssistantAction, catalog: ApplicationCatalog) async throws -> String {
        // Don't act if the user has already stopped or replaced this request.
        try Task.checkCancellation()
        switch action {
        case .music(let request):
            return try await music(request, catalog: catalog)
        case .webSearch(let query, let site, let browser):
            let place = site == .youTube ? "YouTube" : "the web"
            let used = try await open(WebAddress.search(query, on: site), in: browser, catalog: catalog)
            return "Searching \(place) for “\(query)”\(used)."
        case .website(let address, let browser):
            let used = try await open(WebAddress.site(address), in: browser, catalog: catalog)
            return "Opened \(address)\(used)."
        case .youTubePlay(let query, let browser):
            return try await youTubePlay(query, browser: browser, catalog: catalog)
        case .netflixProfile(let name, let browser):
            return try await netflixProfile(name, browser: browser, catalog: catalog)
        case .netflixPlay(let title, let browser):
            return try await netflixPlay(title, browser: browser, catalog: catalog)
        case .netflixProfileThenPlay(let profile, let title, let browser):
            return try await netflixProfileThenPlay(profile, title, browser: browser, catalog: catalog)
        case .map(let place, let directions):
            try await open(WebAddress.map(place, directions: directions), in: nil, catalog: catalog)
            return directions ? "Showing directions to \(place)." : "Showing \(place) on the map."
        case .note(let text):
            _ = try await system.run(.newNote, arguments: [Self.html(text)])
            return "I made a note: \(text)"
        case .reminder(let title, let due):
            return try await remind(title, due)
        case .volume(let change):
            return try await volume(change)
        case .shortcut(let name):
            return try await shortcut(name)
        case .timer(let request):
            return try await timer(request)
        case .system(let request):
            return try await system(request)
        case .openFile(let name):
            return try await openFile(named: name, explain: true) ?? "I couldn't open that file."
        case .weather(let request):
            return try await weather(request).text
        }
    }

    // MARK: - Weather

    func weather(_ request: WeatherRequest) async throws -> WeatherAnswer {
        try Task.checkCancellation()
        guard request.day != .other else { return WeatherAnswer(text: WeatherWords.onlyTwoDays) }
        guard let asked = request.place else {
            return WeatherAnswer(text: WeatherWords.whichCity, asksForPlace: true)
        }
        let big = WeatherAnswer(text: WeatherWords.tooBig(asked), asksForPlace: true)
        guard !WeatherPlaces.isTooBig(asked) else { return big }  // Nothing is sent.
        guard let place = try await findPlace(asked) else {
            return WeatherAnswer(text: WeatherWords.notFound(asked), asksForPlace: true)
        }
        guard !place.isCountry else { return big }
        let forecast = try await forecast(for: place)
        // A named hour gets that hour's forecast rather than the day's report.
        let text = request.hour.map {
            WeatherWords.answer(.summary, hour: $0, from: forecast, in: place.spoken, day: request.day)
        } ?? WeatherWords.report(forecast, in: place.spoken, day: request.day)
        return WeatherAnswer(text: text, place: place)
    }

    /// A further question about a city already found. The forecast is fetched afresh.
    func weather(
        _ topic: WeatherFollowUp.Topic, hour: Int?, in place: OpenMeteo.Place, day: WeatherDay
    ) async throws -> String {
        let forecast = try await forecast(for: place)
        return WeatherWords.answer(topic, hour: hour, from: forecast, in: place.name, day: day)
    }

    private func forecast(for place: OpenMeteo.Place) async throws -> OpenMeteo.Forecast {
        try Task.checkCancellation()
        guard let url = OpenMeteo.forecastURL(for: place) else {
            throw ActionError.failed("I couldn't make a weather request for that.")
        }
        return try OpenMeteo.forecast(from: await system.weatherData(from: url))
    }

    /// The first place the search offers. The reply names it in full.
    private func findPlace(_ asked: String) async throws -> OpenMeteo.Place? {
        for search in WeatherPlaces.searches(for: asked) {
            try Task.checkCancellation()
            guard let url = OpenMeteo.searchURL(search.name) else { continue }
            let found = try OpenMeteo.places(from: await system.weatherData(from: url))
            if let within = search.within {
                if let match = found.first(where: { $0.isWithin(within) }) { return match }
            } else if let first = found.first {
                return first
            }
        }
        return nil
    }

    // MARK: - The Mac itself

    /// The two Shortcuts that switch Do Not Disturb, because macOS has no public way to do it directly.
    private static let focusOnName = "Do Not Disturb On"
    private static let focusOffName = "Do Not Disturb Off"

    private func system(_ request: SystemAction) async throws -> String {
        switch request {
        case .appearance(let change):
            return try await appearance(change)
        case .brightness(let change):
            return try await brightness(change)
        case .focus(let on):
            return try await focus(on: on)
        case .lockScreen:
            _ = try await system.run(.lockScreen, arguments: [])
            return "Locking the screen."
        case .sleepDisplay:
            try await system.sleepDisplay()
            return "Putting the display to sleep."
        case .screenshot:
            let name = try await system.takeScreenshot()
            return "Saved a screenshot to your Desktop, called \(name)."
        case .battery:
            guard let status = try await system.battery() else { return "This Mac has no battery." }
            return status.spoken
        }
    }

    /// Dark mode is switched and then read back, so the reply says what macOS now reports.
    private func appearance(_ change: AppearanceChange) async throws -> String {
        let wasDark = try await system.run(.darkModeGet, arguments: []) == "true"
        let wantDark: Bool = switch change {
        case .dark: true
        case .light: false
        case .toggle: !wasDark
        }
        if wantDark == wasDark {
            return wantDark ? "Dark mode is already on." : "Light mode is already on."
        }
        try Task.checkCancellation()
        _ = try await system.run(.darkModeSet, arguments: [wantDark ? "true" : "false"])
        let isDark = try await system.run(.darkModeGet, arguments: []) == "true"
        guard isDark == wantDark else {
            return "I asked for \(wantDark ? "dark" : "light") mode, but macOS says it's still \(isDark ? "dark" : "light")."
        }
        return wantDark ? "Dark mode is on." : "Light mode is on."
    }

    /// Brightness is changed and then read back, so the reply says what it really is now.
    private func brightness(_ change: BrightnessChange) async throws -> String {
        guard let current = try await system.brightness() else {
            return "I can't read the brightness here. It works on a Mac's built-in screen."
        }
        let lowest = Double(BrightnessLimits.lowestPercent) / 100
        let target: Double
        var note = ""
        switch change {
        case .query:
            return "Brightness is \(Int((current * 100).rounded())) percent."
        case .up:
            guard current < 0.995 else { return "Brightness is already at the maximum." }
            target = min(current + Double(BrightnessLimits.stepPercent) / 100, 1)
        case .down:
            guard current > lowest + 0.005 else {
                return "Brightness is already as low as I'll set it, \(BrightnessLimits.lowestPercent) percent."
            }
            target = max(current - Double(BrightnessLimits.stepPercent) / 100, lowest)
        case .set(let percent):
            let wanted = Double(max(0, min(percent, 100))) / 100
            if wanted < lowest {
                note = " That is the lowest I'll set, so the screen stays readable."
            }
            target = max(wanted, lowest)
        }
        try Task.checkCancellation()
        try await system.setBrightness(target)
        let now = try await system.brightness() ?? target
        let percent = Int((now * 100).rounded())
        guard abs(now - target) < 0.05 else {
            return "I asked for \(Int((target * 100).rounded())) percent, but the screen is at \(percent) percent."
        }
        return "Brightness is \(percent) percent." + note
    }

    private func focus(on: Bool) async throws -> String {
        let name = on ? Self.focusOnName : Self.focusOffName
        let all = try await system.shortcutNames()
        guard let match = all.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else {
            return "To switch Do Not Disturb by voice, make two Shortcuts in the Shortcuts app named "
                + "“\(Self.focusOnName)” and “\(Self.focusOffName)”, each with one action, Set Focus. "
                + "Then ask me again."
        }
        try Task.checkCancellation()
        try await system.runShortcut(named: match)
        return on ? "Do Not Disturb is on." : "Do Not Disturb is off."
    }

    // MARK: - Timers and alarms

    private static let longestTimer = 86_400

    private func timer(_ request: TimerAction) async throws -> String {
        let start = now()
        switch request {
        case .needsDuration:
            return "How long should the timer run? Say “set a timer for 10 minutes”."
        case .needsAlarmTime:
            return "What time should the alarm go off? Say “set an alarm for 7 am”, or “wake me up at 6:30”."
        case .start(let seconds, let label):
            guard (1...Self.longestTimer).contains(seconds) else {
                return "Timers can run from one second to 24 hours. For a longer wait, set an alarm or a reminder."
            }
            _ = try await system.addTimer(kind: .timer, label: label, fireDate: start.addingTimeInterval(TimeInterval(seconds)))
            return "\(TimerWords.titled(label, "timer")) set for \(TimerWords.duration(seconds))."
        case .alarm(let time, let label):
            guard let fire = time.date(from: start), fire > start else {
                return "That time has already passed, so I haven't set an alarm."
            }
            _ = try await system.addTimer(kind: .alarm, label: label, fireDate: fire)
            return "\(TimerWords.titled(label, "alarm")) set for \(TimerWords.clock(fire)) \(TimerWords.day(of: fire, from: start))."
        case .list:
            let active = await system.activeTimers()
            guard !active.isEmpty else { return "You have no timers or alarms running." }
            let described = active.map { TimerWords.describe($0, now: start) }
            return "You have \(active.count == 1 ? "one" : String(active.count)): " + described.joined(separator: ". ") + "."
        case .cancel(let kind, let label, let all):
            return await cancel(kind: kind, label: label, all: all, now: start)
        case .silence:
            return await system.silenceAlerts() ? "Okay." : "Nothing is ringing. Say “cancel the timer” to cancel one."
        }
    }

    private func cancel(kind: StarkTimer.Kind?, label: String?, all: Bool, now: Date) async -> String {
        let noun = kind == .alarm ? "alarm" : (kind == .timer ? "timer" : "timer or alarm")
        let candidates = await system.activeTimers().filter { kind == nil || $0.kind == kind }
        guard !candidates.isEmpty else { return "You have no \(noun)s running." }

        let chosen: [StarkTimer]
        if all {
            chosen = candidates
        } else if let label {
            chosen = candidates.filter { ($0.label ?? "").lowercased().contains(label) }
            guard !chosen.isEmpty else { return "I couldn't find a \(noun) called “\(label)”." }
        } else if candidates.count == 1 {
            chosen = candidates
        } else {
            let listed = candidates.map { TimerWords.describe($0, now: now) }.joined(separator: ". ")
            return "You have \(candidates.count) running: \(listed). Say “cancel the pasta timer”, for example, or “cancel all timers”."
        }
        await system.cancelTimers(ids: chosen.map(\.id))
        if chosen.count == 1, let only = chosen.first {
            return "Cancelled the \(TimerWords.describe(only, now: now).split(separator: ",").first.map(String.init)?.lowercased() ?? noun)."
        }
        return "Cancelled \(chosen.count) \(kind == nil ? "timers and alarms" : noun + "s")."
    }

    /// Opens a file from the chosen folder. With `explain`, says why when it can't;
    /// otherwise returns nil so the caller can say something else.
    func openFile(named name: String, explain: Bool) async throws -> String? {
        guard let files = try await system.chosenFolderFiles() else {
            return explain
                ? "To open files, choose a folder for them in the control window first." : nil
        }
        switch FileCatalog(entries: files).match(name) {
        case .found(let entry):
            // Don't act if the user has already stopped or replaced this request.
            try Task.checkCancellation()
            try await system.openFile(entry)
            return "Opened \(entry.name)."
        case .ambiguous(let choices):
            let listed = choices.prefix(5).map(\.name).formatted(.list(type: .and))
            let more = choices.count > 5 ? " There are others too." : ""
            return "More than one file matches: \(listed).\(more) Say “open file” and more of the name."
        case .notFound:
            return explain ? "I couldn't find a file called “\(name)” in your files folder." : nil
        }
    }

    /// Returns " in Safari" or nothing, for the reply.
    @discardableResult
    private func open(_ url: URL?, in browser: String?, catalog: ApplicationCatalog) async throws -> String {
        guard let url else { throw ActionError.failed("I couldn't make a link for that.") }
        guard let browser else {
            try await system.open(url, using: nil)
            return ""
        }
        guard case .found(let application) = catalog.match(browser) else {
            throw ActionError.failed("I couldn't find \(browser.capitalized) on this Mac.")
        }
        try await system.open(url, using: application)
        return " in \(application.name)"
    }

    private func music(_ request: MusicAction, catalog: ApplicationCatalog) async throws -> String {
        func run(_ script: AutomationScript, _ arguments: [String] = []) async throws -> String {
            try await system.run(script, arguments: arguments)
        }
        /// "Title<tab>Artist" from a script, as words.
        func described(_ output: String) -> String? {
            let parts = output.split(separator: "\t").map(String.init)
            guard let title = parts.first else { return nil }
            return parts.count > 1 ? "\(title) by \(parts[1])" : title
        }

        switch request {
        case .resume:
            _ = try await run(.musicResume)
            return "Playing."
        case .pause:
            _ = try await run(.musicPause)
            return "Paused."
        case .next:
            _ = try await run(.musicNext)
            return "Skipped to the next song."
        case .previous:
            _ = try await run(.musicPrevious)
            return "Went back a song."
        case .anything:
            let output = try await run(.musicAnything)
            if output == "EMPTY" {
                return "Your Music library has no songs, so I couldn't play one. "
                    + "Add some music to your library first."
            }
            return described(output).map { "Playing \($0)." } ?? "I asked Music to shuffle your library."
        case .song(let title, let artist):
            var song = try await findSong(title: title, artist: artist)
            // "Stand By Me" has "by" in its title, not before an artist.
            if song == nil, let artist {
                song = try await findSong(title: "\(title) by \(artist)", artist: nil)
            }
            if let song {
                try Task.checkCancellation()
                _ = try await run(.musicPlayTrack, [song.id])
                return song.artist.isEmpty ? "Playing \(song.title)." : "Playing \(song.title) by \(song.artist)."
            }
            // Only library songs can be started directly. Others are shown in Music.
            let asked = artist.map { "“\(title)” by “\($0)”" } ?? "“\(title)”"
            guard let listed = try await catalogSong(title: title, artist: artist) else {
                return "I couldn't find \(asked) in your Music library or in Apple's song search."
            }
            try await openInMusic(listed, catalog: catalog)
            return try await startInMusic(listed, asked: asked)
        case .search(let term):
            guard let top = try await searchCatalog(term).first else {
                return "Apple's song search found nothing for “\(term)”."
            }
            try await openInMusic(top, catalog: catalog)
            return "I asked Music to open \(top.title) by \(top.artist), Apple's top match for "
                + "“\(term)”. Press Play there."
        case .playlist(let name):
            let output = try await run(.musicPlaylist, [name])
            return output == "NOTFOUND"
                ? "I couldn't find a playlist called “\(name)”."
                : "Playing the playlist \(output)."
        }
    }

    private func findSong(title: String, artist: String?) async throws -> LibrarySong? {
        let output = try await system.run(.musicFind, arguments: [SongMatcher.searchText(for: title)])
        return SongMatcher.best(among: LibrarySong.list(from: output), title: title, artist: artist)
    }

    private func searchCatalog(_ term: String) async throws -> [CatalogSong] {
        try Task.checkCancellation()
        guard let url = AppleMusicCatalog.searchURL(term: term) else {
            throw ActionError.failed("I couldn't make a song search for that.")
        }
        return try AppleMusicCatalog.songs(from: await system.songSearchResults(from: url))
    }

    /// The catalogue song that was meant. As in the library, a different artist's
    /// song is never substituted.
    private func catalogSong(title: String, artist: String?) async throws -> CatalogSong? {
        func choose(_ songs: [CatalogSong], title: String, artist: String?) -> CatalogSong? {
            let candidates = songs.enumerated().map {
                LibrarySong(id: String($0.offset), title: $0.element.title, artist: $0.element.artist)
            }
            return SongMatcher.best(among: candidates, title: title, artist: artist)
                .flatMap { Int($0.id) }.map { songs[$0] }
        }
        for term in AppleMusicCatalog.searchTerms(title: title, artist: artist) {
            if let song = choose(try await searchCatalog(term), title: title, artist: artist) {
                return song
            }
        }
        // "Stand By Me" has "by" in its title, not before an artist.
        guard let artist else { return nil }
        let whole = "\(title) by \(artist)"
        return choose(try await searchCatalog(whole), title: whole, artist: nil)
    }

    /// Tries to start a catalogue song that Music has been asked to show.
    /// "Playing" is said only if Music reports that this song is playing.
    private func startInMusic(_ song: CatalogSong, asked: String) async throws -> String {
        let name = "\(song.title) by \(song.artist)"
        let opened = "\(asked) isn't in your Music library. I asked Music to open \(name)."
        switch try await system.autoPlay(songTitled: song.title) {
        case .off:
            return "\(opened) Press Play there."
        case .needsPermission:
            return "\(opened) Auto-play needs Accessibility permission, so press Play there."
        case .notClicked(let reason):
            return "\(opened) I couldn't start it automatically: \(reason) Press Play there."
        case .clicked:
            var musicIsPlaying = false
            for _ in 0..<Self.playbackChecks {
                try await Task.sleep(for: checkInterval)
                // Music may refuse to describe a streaming song; that isn't a failure.
                let output = (try? await system.run(.musicNowPlaying, arguments: [])) ?? ""
                try Task.checkCancellation()
                let status = AutoPlay.isPlaying(output, title: song.title)
                if status.thisSong { return "Playing \(name)." }
                musicIsPlaying = status.playing
            }
            return musicIsPlaying
                ? "I double-clicked \(name). Music is playing, but I couldn't confirm it's that song."
                : "I double-clicked \(name), but I couldn't confirm it started. If it didn't, press Play."
        }
    }

    private func openInMusic(_ song: CatalogSong, catalog: ApplicationCatalog) async throws {
        // Naming the app means the link can't open in a browser instead.
        guard case .found(let music) = catalog.match("Music") else {
            throw ActionError.failed("I couldn't find the Music app on this Mac.")
        }
        try Task.checkCancellation()
        try await system.open(song.link, using: music)
    }

    private func netflixProfile(
        _ name: String, browser: String?, catalog: ApplicationCatalog
    ) async throws -> String {
        guard let page = URL(string: NetflixProfile.address) else {
            throw ActionError.failed("I couldn't make a Netflix link.")
        }
        let used = try await open(page, in: browser, catalog: catalog)
        let opened = "I opened Netflix\(used)."
        switch try await system.chooseNetflixProfile(named: name) {
        case .selected:
            return "Opened Netflix\(used) and selected the profile “\(name)”."
        case .unconfirmed:
            return "\(opened) I pressed “\(name)”, but the profile screen is still showing, "
                + "so I can't confirm it worked."
        case .notFound(let seen):
            return "\(opened) I couldn't find a profile called “\(name)” on the screen, so please "
                + "choose it yourself. \(seen)"
        case .noPicker:
            return "\(opened) It didn't ask who's watching, so it's already in a profile, "
                + "or it may be asking you to sign in."
        case .needsPermission:
            return "\(opened) Choosing a profile needs Accessibility permission, so please choose “\(name)” yourself."
        case .off:
            return "\(opened) Choosing profiles is switched off, so please choose “\(name)” yourself."
        }
    }

    /// Plays only once Netflix is past "Who's watching?": with the profile chosen, or because it
    /// didn't ask. It never plays when the screen is there and the profile couldn't be chosen.
    private func netflixProfileThenPlay(
        _ profile: String, _ title: String, browser: String?, catalog: ApplicationCatalog
    ) async throws -> String {
        guard let page = URL(string: NetflixProfile.address) else {
            throw ActionError.failed("I couldn't make a Netflix link.")
        }
        let used = try await open(page, in: browser, catalog: catalog)
        let opened = "I opened Netflix\(used)."
        let lead: String
        switch try await system.chooseNetflixProfile(named: profile) {
        case .selected:
            lead = "I chose the profile “\(profile)”."
        case .noPicker:
            lead = "Netflix didn't ask who's watching, so I used the profile it's already in."
        case .off:
            lead = "Choosing profiles is switched off."  // Playing stops if Netflix still asks.
        case .unconfirmed:
            return "\(opened) I pressed “\(profile)”, but the profile screen is still showing, "
                + "so I haven't played anything."
        case .notFound(let seen):
            return "\(opened) I couldn't choose the profile “\(profile)”, so I haven't played anything. \(seen)"
        case .needsPermission:
            return "\(opened) Choosing a profile and pressing Play need Accessibility permission."
        }
        try Task.checkCancellation()
        return "\(lead) \(try await netflixPlay(title, browser: browser, catalog: catalog))"
    }

    private func youTubePlay(
        _ query: String, browser: String?, catalog: ApplicationCatalog
    ) async throws -> String {
        let used = try await open(WebAddress.search(query, on: .youTube), in: browser, catalog: catalog)
        switch try await system.playOnYouTube(query) {
        case .playing(let title):
            return "Playing “\(title)” on YouTube\(used)."
        case .opened(let title):
            return "I opened “\(title)” on YouTube, but I couldn't confirm it's playing."
        case .noVideo:
            return "I searched YouTube for “\(query)”, but I couldn't pick a video. Choose one there."
        case .needsPermission:
            return "I searched YouTube for “\(query)”. Pressing a video needs Accessibility permission, "
                + "so please choose it yourself."
        case .noBrowser:
            return "I asked for YouTube's search, but the browser didn't stay in front, so I stopped."
        }
    }

    private func netflixPlay(
        _ title: String, browser: String?, catalog: ApplicationCatalog
    ) async throws -> String {
        let used = try await open(NetflixPlayer.searchURL(title), in: browser, catalog: catalog)
        switch try await system.playOnNetflix(title: title) {
        case .playing:
            return "Playing \(title) on Netflix\(used)."
        case .unconfirmed:
            return "I pressed Play for \(title), but I couldn't confirm it started."
        case .noTitle:
            return "I opened Netflix's search, but I couldn't see a title called “\(title)”. "
                + "Choose it there, or say its full name."
        case .noPlayButton:
            return "I opened \(title) on Netflix, but I couldn't find its Play button."
        case .whoIsWatching:
            return "Netflix is asking who's watching. Say “go to Netflix profile” and your name first."
        case .needsPermission:
            return "I searched Netflix for \(title). Pressing Play needs Accessibility permission, "
                + "so please choose it yourself."
        case .noBrowser:
            return "I asked for Netflix's search, but the browser didn't stay in front, so I stopped."
        }
    }

    private func remind(_ title: String, _ due: ReminderTime?) async throws -> String {
        let moment = now()
        guard let due, let date = due.date(from: moment) else {
            _ = try await system.run(.newReminder, arguments: [title, ""])
            return "I added the reminder “\(title)” with no alert time."
        }
        let seconds = max(Int(date.timeIntervalSince(moment).rounded()), 1)
        _ = try await system.run(.newReminder, arguments: [title, String(seconds)])
        let when = date.formatted(.dateTime.weekday(.wide).hour().minute())
        return "I'll remind you: \(title), \(when)."
    }

    private func volume(_ change: VolumeChange) async throws -> String {
        switch change {
        case .up, .down:
            let step = change == .up ? Self.volumeStep : -Self.volumeStep
            let level = try await system.run(.volumeStep, arguments: [String(step)])
            return "Volume \(level) percent."
        case .set(let level):
            _ = try await system.run(.volumeSet, arguments: [String(level)])
            return "Volume set to \(level) percent."
        case .mute:
            _ = try await system.run(.volumeMute, arguments: ["true"])
            return "Muted."
        case .unmute:
            _ = try await system.run(.volumeMute, arguments: ["false"])
            return "Sound is back on."
        }
    }

    private func shortcut(_ name: String) async throws -> String {
        let all = try await system.shortcutNames()
        // Whole names only; case doesn't matter.
        guard let match = all.first(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else {
            return "I couldn't find a shortcut called “\(name)”. Check its name in the Shortcuts app."
        }
        try Task.checkCancellation()
        try await system.runShortcut(named: match)
        return "Ran the shortcut \(match)."
    }

    /// Notes treats a note's body as HTML.
    static func html(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
