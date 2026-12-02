import Foundation
import Testing

@testable import StarkLabCore

private let parser = CommandParser()

private func action(_ sentence: String) -> AssistantAction? {
    if case .perform(let action) = parser.parse(sentence) { return action }
    return nil
}

private func andDo(_ sentence: String) -> (app: String, action: AssistantAction?)? {
    if case .openAndDo(_, let app, _, let action) = parser.parse(sentence) { return (app, action) }
    return nil
}

@Suite struct ActionParserTests {
    @Test(arguments: [
        ("play a song", MusicAction.anything), ("Play some music.", .anything),
        ("Hey Stark, can you play something for me?", .anything), ("play music on Apple Music", .anything),
        ("pause", .pause), ("pause the music", .pause), ("stop the music", .pause),
        ("resume", .resume), ("play", .resume), ("next song", .next), ("skip this song", .next),
        ("previous song", .previous),
        ("play Believer", .song(title: "Believer", artist: nil)),
        ("play the song Believer by Imagine Dragons", .song(title: "Believer", artist: "Imagine Dragons")),
        ("play Stand By Me by Ben E King", .song(title: "Stand By Me", artist: "Ben E King")),
        ("play my Gym playlist", .playlist(name: "Gym")),
        ("play playlist Late Night", .playlist(name: "Late Night")),
    ])
    func music(sentence: String, expected: MusicAction) {
        #expect(action(sentence) == .music(expected))
    }

    @Test func webAndMaps() {
        #expect(action("search for black holes") == .webSearch(query: "black holes", site: .web, browser: nil))
        #expect(action("Google the Eiffel Tower") == .webSearch(query: "the Eiffel Tower", site: .web, browser: nil))
        #expect(action("search for cats in Safari") == .webSearch(query: "cats", site: .web, browser: "safari"))
        #expect(action("search YouTube for lo-fi beats") == .webSearch(query: "lo-fi beats", site: .youTube, browser: nil))
        #expect(action("play lo-fi beats on YouTube") == .webSearch(query: "lo-fi beats", site: .youTube, browser: nil))
        #expect(action("go to apple.com") == .website(address: "apple.com", browser: nil))
        #expect(action("open youtube.com") == .website(address: "youtube.com", browser: nil))
        #expect(action("directions to Mumbai Airport") == .map(place: "Mumbai Airport", directions: true))
        #expect(action("find coffee shops on maps") == .map(place: "coffee shops", directions: false))
    }

    @Test func opensWellKnownSitesByName() {
        #expect(action("go to Netflix") == .website(address: "netflix.com", browser: nil))
        #expect(action("visit prime video") == .website(address: "primevideo.com", browser: nil))
        #expect(action("go to netflix in Chrome") == .website(address: "netflix.com", browser: "chrome"))
        #expect(andDo("open Google Chrome and go to Netflix")?.action
            == .website(address: "netflix.com", browser: "google chrome"))
        #expect(andDo("Open Safari and open Disney plus")?.action
            == .website(address: "disneyplus.com", browser: "safari"))
        // Still a search when asked to search.
        #expect(action("open Google Chrome and search for “Netflix”") == nil)
        #expect(andDo("open Google Chrome and search for “Netflix”")?.action
            == .webSearch(query: "Netflix", site: .web, browser: "google chrome"))
        // Not a site: nothing happens.
        #expect(andDo("open Chrome and go to my files")?.action == nil)
        #expect(action("go to the shops") == nil)
    }

    @Test func notesRemindersVolumeAndShortcuts() {
        #expect(action("make a note buy Milk and eggs") == .note(text: "Buy Milk and eggs"))
        #expect(action("take a note that says call the Bank") == .note(text: "Call the Bank"))
        #expect(action("remind me to call mum at 6 pm")
            == .reminder(title: "Call mum", due: .clock(hour: 6, minute: 0, isAfternoon: true, tomorrow: false)))
        #expect(action("remind me in 10 minutes to stretch")
            == .reminder(title: "Stretch", due: .after(seconds: 600)))
        #expect(action("remind me tomorrow at 9 to pay rent")
            == .reminder(title: "Pay rent", due: .clock(hour: 9, minute: 0, isAfternoon: nil, tomorrow: true)))
        #expect(action("remind me to go to the gym at 6:30 p.m. tomorrow")
            == .reminder(title: "Go to the gym", due: .clock(hour: 6, minute: 30, isAfternoon: true, tomorrow: true)))
        // Wording that isn't a time is kept, with no alert.
        #expect(action("remind me to meet Sam at the library") == .reminder(title: "Meet Sam at the library", due: nil))
        #expect(action("remind me to call mum tomorrow") == .reminder(title: "Call mum tomorrow", due: nil))
        #expect(action("volume up") == .volume(.up))
        #expect(action("set the volume to 40 percent") == .volume(.set(40)))
        #expect(action("set volume to 400") == nil)
        #expect(action("mute") == .volume(.mute))
        #expect(action("run shortcut Study Mode") == .shortcut(name: "Study Mode"))
        #expect(action("run my Study Mode shortcut") == .shortcut(name: "Study Mode"))
    }

    @Test(arguments: [
        ("open Apple Music and play a song", "apple music", AssistantAction.music(.anything)),
        ("Open Apple Music and then play Believer", "apple music", .music(.song(title: "Believer", artist: nil))),
        ("open the Music app then pause", "music", .music(.pause)),
        ("open Safari and search for Black Holes", "safari", .webSearch(query: "Black Holes", site: .web, browser: "safari")),
        ("open Chrome and go to apple.com", "chrome", .website(address: "apple.com", browser: "google chrome")),
        ("open Notes and write Buy milk", "notes", .note(text: "Buy milk")),
        ("open Reminders and add water the plants", "reminders", .reminder(title: "Water the plants", due: nil)),
        ("open Maps and find Central Park", "maps", .map(place: "Central Park", directions: false)),
    ])
    func tasksInsideAnApp(sentence: String, app: String, expected: AssistantAction) throws {
        let result = try #require(andDo(sentence))
        #expect(result.app == app)
        #expect(result.action == expected)
    }

    @Test(arguments: [
        "open Chrome and delete my files", "open Calculator and add 2 and 2",
        "open Safari and play a song", "open Terminal and run rm -rf", "open Music and email Sam",
    ])
    func unsupportedTasksHaveNoAction(sentence: String) throws {
        #expect(try #require(andDo(sentence)).action == nil)
    }

    @Test(arguments: [
        "don't play music", "how do I search for files?", "I like to play football", "what is a reminder",
        "should I mute my mac?", "tell me about Apple Music", "send a message to Sam",
        "email my teacher", "delete my notes",
    ])
    func ordinarySentencesAndUnsupportedRequestsAreNotCommands(sentence: String) {
        #expect(parser.parse(sentence) == nil)
    }
}

@Suite struct ReminderTimeTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    private func when(_ hour: Int, _ isAfternoon: Bool? = nil, tomorrow: Bool = false, now: Date) -> Date? {
        ReminderTime.clock(hour: hour, minute: 0, isAfternoon: isAfternoon, tomorrow: tomorrow)
            .date(from: now, calendar: calendar)
    }

    @Test func picksTheNextTimeThatHasNotPassed() {
        let afternoon = date(10, 14)  // 2 pm
        #expect(when(6, true, now: afternoon) == date(10, 18))
        #expect(when(6, false, now: afternoon) == date(11, 6))
        #expect(when(6, now: afternoon) == date(10, 18))
        #expect(when(9, now: date(10, 7)) == date(10, 9))
        #expect(when(12, now: date(10, 9)) == date(10, 12))
        #expect(when(12, now: afternoon) == date(11, 12))
        #expect(when(12, true, now: date(10, 9)) == date(10, 12))
        #expect(when(12, false, now: date(10, 9)) == date(11, 0))
        #expect(when(18, now: afternoon) == date(10, 18))
    }

    @Test func tomorrowAssumesDaytimeWhenNotSaid() {
        let now = date(10, 14)
        #expect(when(9, tomorrow: true, now: now) == date(11, 9))
        #expect(when(3, tomorrow: true, now: now) == date(11, 15))
        #expect(when(12, tomorrow: true, now: now) == date(11, 12))
        #expect(when(9, true, tomorrow: true, now: now) == date(11, 21))
    }

    @Test func countsForwardFromNow() {
        let now = date(10, 14)
        #expect(ReminderTime.after(seconds: 600).date(from: now) == date(10, 14, 10))
    }
}

@Suite struct WebAddressTests {
    @Test func searchTextCannotChangeTheSite() throws {
        let url = try #require(WebAddress.search("a&b=1 #x ?y /..//evil.com C++", on: .web))
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(url.host() == "www.google.com" && parts.path == "/search" && parts.fragment == nil)
        #expect(parts.queryItems == [URLQueryItem(name: "q", value: "a&b=1 #x ?y /..//evil.com C++")])
        #expect(parts.percentEncodedQuery?.contains("C%2B%2B") == true)
    }

    @Test(arguments: [
        "report.pdf", "photo.png", "apple.com/path", "file:///etc/passwd", "apple", ".com",
        "apple..com", "user@apple.com", "apple.com:8080", "аpple.com",
    ])
    func onlyPlainDomainsAreWebsites(text: String) {
        #expect(WebAddress.recognise(text) == nil)
        #expect(WebAddress.site(text) == nil)
    }

    @Test func buildsMapLinks() {
        #expect(WebAddress.map("Central Park", directions: true)?.absoluteString
            == "https://maps.apple.com/?daddr=Central%20Park")
    }
}

/// Replies shaped like Apple's song search.
private enum CatalogStub {
    static func song(_ title: String, _ artist: String, id: Int) -> [String: String] {
        ["trackName": title, "artistName": artist,
         "trackViewUrl": "https://music.apple.com/in/album/x/100?i=\(id)&uo=4"]
    }

    static func reply(_ songs: [[String: String]]) -> Data {
        try! JSONSerialization.data(withJSONObject: ["resultCount": songs.count, "results": songs])
    }
}

/// Records what would have happened.
private actor FakeSystem: SystemControl {
    private(set) var scripts: [(script: AutomationScript, arguments: [String])] = []
    private(set) var links: [(url: String, app: String?)] = []
    private(set) var shortcutsRun: [String] = []
    private(set) var lookups: [String] = []
    private let output: String
    private let failure: ActionError?
    private let catalogFor: @Sendable (String) -> Data
    private(set) var autoPlayed: [String] = []
    private(set) var profilesChosen: [String] = []
    private let profileResult: ProfileChoice
    private let autoPlayResult: AutoPlayAttempt
    private let nowPlaying: String

    init(
        output: String = "", failure: ActionError? = nil, catalog: Data = CatalogStub.reply([]),
        catalogFor: (@Sendable (String) -> Data)? = nil, autoPlay: AutoPlayAttempt = .off,
        nowPlaying: String = "", profile: ProfileChoice = .selected
    ) {
        self.profileResult = profile
        self.autoPlayResult = autoPlay
        self.nowPlaying = nowPlaying
        self.output = output
        self.failure = failure
        self.catalogFor = catalogFor ?? { _ in catalog }
    }

    func autoPlay(songTitled title: String) async throws -> AutoPlayAttempt {
        autoPlayed.append(title)
        return autoPlayResult
    }

    func chooseNetflixProfile(named name: String) async throws -> ProfileChoice {
        profilesChosen.append(name)
        return profileResult
    }

    func songSearchResults(from url: URL) async throws -> Data {
        let term = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "term" }?.value ?? ""
        lookups.append(term)
        return catalogFor(term)
    }

    func run(_ script: AutomationScript, arguments: [String]) async throws -> String {
        if let failure { throw failure }
        scripts.append((script, arguments))
        return script == .musicNowPlaying ? nowPlaying : output
    }

    func open(_ url: URL, using application: InstalledApplication?) async throws {
        links.append((url.absoluteString, application?.name))
    }

    func shortcutNames() async throws -> [String] { ["Study Mode", "Morning"] }
    func runShortcut(named name: String) async throws { shortcutsRun.append(name) }
}

private actor NoOpener: ApplicationOpening {
    private(set) var opened: [String] = []
    func open(_ application: InstalledApplication) async throws { opened.append(application.name) }
}

@Suite struct ActionFlowTests {
    private func ask(
        _ text: String, system: FakeSystem, opener: NoOpener = NoOpener(),
        role: ConversationMessage.Role = .user
    ) async throws -> String {
        let responder = CommandResponder(
            opener: opener, performer: ActionPerformer(system: system, checkInterval: .zero),
            installed: { sampleApplications + [InstalledApplication(name: "Notes", url: URL(filePath: "/n.app"))] })
        return try await responder.reply(to: [ConversationMessage(role: role, text: text)])
    }

    @Test func openMusicAndPlayASong() async throws {
        let system = FakeSystem(output: "Believer\tImagine Dragons")
        #expect(try await ask("open Apple Music and play a song", system: system)
            == "Playing Believer by Imagine Dragons.")
        #expect(await system.scripts.map(\.script) == [.musicAnything])
    }

    @Test func saysSoWhenTheLibraryIsEmpty() async throws {
        let reply = try await ask("play a song", system: FakeSystem(output: "EMPTY"))
        #expect(reply.contains("no songs"))
    }

    private let whichOne = CatalogStub.song("Which One", "Drake & Central Cee", id: 11)

    @Test func aSongOutsideTheLibraryOpensInMusicNotTheBrowser() async throws {
        let system = FakeSystem(output: "", catalog: CatalogStub.reply([whichOne]))
        let reply = try await ask("play which one by Drake and Central C on Apple Music", system: system)
        #expect(reply == "“which one” by “Drake and Central C” isn't in your Music library. "
            + "I asked Music to open Which One by Drake & Central Cee. Press Play there.")
        #expect(await system.links.map(\.url) == ["music://music.apple.com/in/album/x/100?i=11"])
        #expect(await system.links.map(\.app) == ["Music"])
        // Shown, not played: only library lookups ran.
        #expect(await system.scripts.allSatisfy { $0.script == .musicFind })
    }

    private func playWhichOne(
        _ attempt: AutoPlayAttempt, nowPlaying: String = ""
    ) async throws -> (reply: String, system: FakeSystem) {
        let system = FakeSystem(
            output: "", catalog: CatalogStub.reply([whichOne]), autoPlay: attempt, nowPlaying: nowPlaying)
        return (try await ask("play which one by Drake", system: system), system)
    }

    @Test func saysPlayingOnlyWhenMusicReportsThatSong() async throws {
        let result = try await playWhichOne(.clicked, nowPlaying: "playing\tWhich One")
        #expect(result.reply == "Playing Which One by Drake & Central Cee.")
        #expect(await result.system.autoPlayed == ["Which One"])
    }

    @Test(arguments: [
        ("playing\tSome Other Song", "couldn't confirm it's that song"),
        ("playing\t", "couldn't confirm it's that song"),
        ("paused\tWhich One", "couldn't confirm it started"),
        ("stopped\t", "couldn't confirm it started"),
        ("", "couldn't confirm it started"),
    ])
    func neverClaimsSuccessItCannotConfirm(state: String, expected: String) async throws {
        let reply = try await playWhichOne(.clicked, nowPlaying: state).reply
        #expect(reply.contains(expected))
        #expect(!reply.hasPrefix("Playing"))
    }

    @Test(arguments: [
        (AutoPlayAttempt.off, "Press Play there."),
        (.needsPermission, "needs Accessibility permission, so press Play there."),
        (.notClicked("Reason here."), "couldn't start it automatically: Reason here."),
    ])
    func otherwiseTheUserPressesPlay(attempt: AutoPlayAttempt, expected: String) async throws {
        let result = try await playWhichOne(attempt)
        #expect(result.reply.contains(expected))
        #expect(await result.system.scripts.allSatisfy { $0.script == .musicFind })
    }

    @Test func searchingNeverStartsASong() async throws {
        let system = FakeSystem(catalog: CatalogStub.reply([whichOne]), autoPlay: .clicked)
        _ = try await ask("open Apple Music and search for which one", system: system)
        #expect(await system.autoPlayed.isEmpty)
    }

    @Test func playsTheLibraryTrackItMatchedWithoutGoingOnline() async throws {
        let system = FakeSystem(output: "A1\tWhich One\tDrake & Central Cee\nB2\tWhich One\tSomeone Else")
        let reply = try await ask("Play which one by Drake and Central C on Apple Music", system: system)
        #expect(reply == "Playing Which One by Drake & Central Cee.")
        #expect(await system.scripts.map(\.script) == [.musicFind, .musicPlayTrack])
        #expect(await system.scripts.map(\.arguments) == [["which one"], ["A1"]])
        let links = await system.links.count, lookups = await system.lookups.count
        #expect(links == 0 && lookups == 0)
    }

    @Test func neverPlaysOrOpensAnotherArtist() async throws {
        let system = FakeSystem(
            output: "B2\tLoser\tBeck", catalog: CatalogStub.reply([CatalogStub.song("Loser", "Beck", id: 2)]))
        let reply = try await ask("play loser by Tame Impala", system: system)
        #expect(reply.contains("couldn't find"))
        #expect(await system.scripts.allSatisfy { $0.script == .musicFind })
        #expect(await system.links.isEmpty)
    }

    @Test func retriesWithSimplerSearches() async throws {
        // Only the plainest search returns anything.
        let found = whichOne
        let system = FakeSystem(output: "", catalogFor: { $0 == "which one" ? CatalogStub.reply([found]) : CatalogStub.reply([]) })
        _ = try await ask("play which one by Drake and Central C", system: system)
        #expect(await system.lookups == ["which one drake central c", "which one drake", "which one"])
        #expect(await system.links.count == 1)
    }

    @Test(arguments: [
        "open Apple Music and search for which one", "search Apple Music for which one",
        "search for which one on Apple Music", "open Music and find which one",
    ])
    func searchingOpensTheTopMatchInMusic(sentence: String) async throws {
        let system = FakeSystem(catalog: CatalogStub.reply([whichOne]))
        #expect(try await ask(sentence, system: system)
            == "I asked Music to open Which One by Drake & Central Cee, Apple's top match for “which one”. Press Play there.")
        #expect(await system.lookups == ["which one"])
        #expect(await system.links.map(\.app) == ["Music"])
        #expect(await system.scripts.isEmpty)
    }

    @Test func saysWhenAppleFindsNothing() async throws {
        let system = FakeSystem(catalog: CatalogStub.reply([]))
        #expect(try await ask("search Apple Music for zzzz", system: system).contains("found nothing"))
        #expect(await system.links.isEmpty)
    }

    @Test func anUnreadableReplyOpensNothing() async {
        let system = FakeSystem(catalog: Data("<html>".utf8))
        await #expect(throws: ActionError.self) {
            try await ask("search Apple Music for which one", system: system)
        }
        #expect(await system.links.isEmpty)
    }

    /// The words must arrive as data, never as part of a script.
    @Test func spokenTextIsPassedOnlyAsAnArgument() async throws {
        let nasty = #"x" & (do shell script "rm -rf ~") & ""#
        let system = FakeSystem(output: "")
        _ = try await ask("play \(nasty)", system: system)
        let call = try #require(await system.scripts.first)
        #expect(call.arguments[0].contains("do shell script"))
        for script in AutomationScript.allCases {
            #expect(!script.source.contains("do shell script") && !script.source.contains("run script"))
        }
    }

    @Test func notesAreEscaped() async throws {
        let system = FakeSystem()
        _ = try await ask("make a note use <b> & more", system: system)
        #expect(await system.scripts.first?.arguments == ["Use &lt;b&gt; &amp; more"])
    }

    @Test func searchesInTheRequestedBrowser() async throws {
        let system = FakeSystem()
        #expect(try await ask("open Chrome and search for owls", system: system)
            == "Searching the web for “owls” in Google Chrome.")
        #expect(await system.links.first?.app == "Google Chrome")
    }

    @Test func anUnsupportedTaskDoesNothingAtAll() async throws {
        let system = FakeSystem(), opener = NoOpener()
        let reply = try await ask("open Chrome and delete my files", system: system, opener: opener)
        #expect(reply.contains("haven't done anything"))
        let scripts = await system.scripts.count, links = await system.links.count
        #expect(scripts == 0 && links == 0)
        #expect(await opener.opened.isEmpty)
    }

    @Test func anAppWithAndInItsNameStillOpens() async throws {
        let opener = NoOpener()
        #expect(try await ask("open Brother iPrint and Scan", system: FakeSystem(), opener: opener)
            == "Opened Brother iPrint&Scan.")
    }

    @Test func netflixOpensItsSiteInChrome() async throws {
        let system = FakeSystem()
        #expect(try await ask("open Google Chrome and go to Netflix", system: system)
            == "Opened netflix.com in Google Chrome.")
        #expect(await system.links.map(\.url) == ["https://netflix.com"])
        #expect(await system.links.map(\.app) == ["Google Chrome"])
    }

    @Test func aKnownSiteOpensWhenThereIsNoSuchApp() async throws {
        let system = FakeSystem()
        #expect(try await ask("open YouTube", system: system) == "Opened youtube.com.")
        #expect(await system.links.first?.url == "https://youtube.com")
    }

    @Test func onlyWholeShortcutNamesRun() async throws {
        let system = FakeSystem()
        #expect(try await ask("run shortcut study mode", system: system) == "Ran the shortcut Study Mode.")
        #expect(try await ask("run shortcut study", system: system).contains("couldn't find"))
        #expect(await system.shortcutsRun == ["Study Mode"])
    }

    @Test func aRefusedPermissionIsNeverReportedAsSuccess() async {
        let system = FakeSystem(failure: .notAllowed(app: "Music"))
        await #expect(throws: ActionError.notAllowed(app: "Music")) {
            try await ask("pause", system: system)
        }
    }

    @Test(arguments: [ConversationMessage.Role.assistant, .system])
    func repliesCannotRunTasks(role: ConversationMessage.Role) async throws {
        let system = FakeSystem()
        _ = try await ask("make a note hello", system: system, role: role)
        #expect(await system.scripts.isEmpty)
    }

    @Test func stoppingFirstPreventsTheTask() async throws {
        let system = FakeSystem()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await ActionPerformer(system: system)
                .perform(.music(.pause), catalog: ApplicationCatalog(applications: []))
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await system.scripts.isEmpty)
    }
}
