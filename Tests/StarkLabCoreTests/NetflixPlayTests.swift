import Foundation
import Testing

@testable import StarkLabCore

private func action(_ sentence: String) -> AssistantAction? {
    guard case .perform(let action) = CommandParser().parse(sentence) else { return nil }
    return action
}

@Suite struct NetflixPlayParsingTests {
    @Test(arguments: [
        "open Netflix and play The Middle", "Open Netflix and play The Middle.", "play The Middle on Netflix",
        "watch The Middle on Netflix", "go to Netflix and play The Middle", "hey stark, play The Middle on Netflix please",
        "play the show The Middle on Netflix",
    ])
    func findsTheTitle(sentence: String) {
        #expect(action(sentence) == .netflixPlay(title: "The Middle", browser: nil), "\(sentence)")
    }

    @Test func theBrowserCanBeNamed() {
        #expect(action("play Dark on Netflix in Safari") == .netflixPlay(title: "Dark", browser: "safari"))
    }

    @Test func otherSentencesAreUnchanged() {
        #expect(action("play Believer by Imagine Dragons") == .music(.song(title: "Believer", artist: "Imagine Dragons")))
        #expect(action("go to netflix profile Raaj") == .netflixProfile(name: "Raaj", browser: nil))
        #expect(action("go to Netflix") == .website(address: "netflix.com", browser: nil))
        if case .netflixPlay = action("open netflix and play something") { Issue.record("not a title") }
        if case .netflixPlay = action("don't play The Middle on Netflix") { Issue.record("must begin with a command") }
    }
}

private func link(_ label: String, id: Int, popup: Bool = false) -> ScreenElement {
    ScreenElement(id: id, role: "link", label: label, canPress: true, inPopup: popup)
}

/// A pretend browser showing Netflix, which changes as things are pressed.
private actor Netflix: MacOperating {
    var front = FrontApp(name: "Safari", bundleID: "com.apple.Safari")
    var address = "https://www.netflix.com/search?q=The%20Middle"
    var results: [ScreenElement]
    var popup: [ScreenElement]
    let playStarts: Bool
    var opened = false
    private(set) var pressed: [String] = []

    init(results: [ScreenElement] = [link("Malcolm in the Middle", id: 1), link("The Middle", id: 2)],
         popup: [ScreenElement] = [link("Resume", id: 10, popup: true), link("Play", id: 11, popup: true)],
         playStarts: Bool = true) {
        self.results = results
        self.popup = popup
        self.playStarts = playStarts
    }

    func leave() { front = FrontApp(name: "Mail", bundleID: "com.apple.mail") }
    func isAllowedToControl() async -> Bool { true }
    func frontApp() async -> FrontApp? { front }
    func pageAddress() async -> String? { address }
    func look() async throws -> ScreenSnapshot {
        // The front page's own big Play button must never be pressed.
        ScreenSnapshot(app: front, windowTitle: "Netflix",
                       elements: (opened ? popup : []) + [link("Play", id: 90)] + results)
    }
    func click(_ element: ScreenElement) async throws {
        pressed.append("\(element.label)#\(element.id)")
        if !opened { opened = true } else if playStarts { address = "https://www.netflix.com/watch/70155618" }
    }
    func focusedElement() async -> ScreenElement? { nil }
    func open(_ application: InstalledApplication) async throws {}
    func openWebsite(_ url: URL) async throws {}
    func type(_ text: String, into element: ScreenElement) async throws -> Bool { false }
    func press(_ key: ControlKey) async throws {}
}

private func play(_ netflix: Netflix, _ title: String = "the middle") async throws -> NetflixPlayResult {
    try await NetflixPlayer(screen: netflix, pause: .milliseconds(1)).play(title)
}

@Suite struct NetflixPlayerTests {
    @Test func pressesTheTitleThenResume() async throws {
        let netflix = Netflix()
        #expect(try await play(netflix) == .playing)
        #expect(await netflix.pressed == ["The Middle#2", "Resume#10"])
    }

    @Test func aDifferentTitleIsNeverSubstituted() async throws {
        let netflix = Netflix(results: [link("Malcolm in the Middle", id: 1), link("The Middle Man", id: 3)])
        #expect(try await play(netflix) == .noTitle)
        #expect(await netflix.pressed.isEmpty)
    }

    @Test func theFrontPagesOwnPlayButtonIsNeverPressed() async throws {
        let netflix = Netflix(popup: [])
        #expect(try await play(netflix) == .noPlayButton)
        #expect(await netflix.pressed == ["The Middle#2"])
    }

    @Test func playingIsOnlyClaimedWhenThePlayerShows() async throws {
        #expect(try await play(Netflix(playStarts: false)) == .unconfirmed)
        #expect(NetflixPlayer.isPlayer("https://www.netflix.com/watch/1"))
        #expect(!NetflixPlayer.isPlayer("https://evil.com/watch/1"))
        #expect(!NetflixPlayer.isPlayer("https://www.netflix.com/search?q=watch"))
    }

    @Test func itStopsIfAnotherAppIsInFront() async throws {
        let netflix = Netflix()
        await netflix.leave()
        #expect(try await play(netflix) == .noBrowser)
        #expect(await netflix.pressed.isEmpty)
    }

    @Test func whoIsWatchingIsReported() async throws {
        let netflix = Netflix(results: [ScreenElement(id: 1, role: "heading", value: "Who’s watching?")])
        #expect(try await play(netflix) == .whoIsWatching)
    }

    @Test func theSearchAddressCarriesOnlyTheTitle() {
        #expect(NetflixPlayer.searchURL("Tom & Jerry")?.absoluteString == "https://www.netflix.com/search?q=Tom%20%26%20Jerry")
    }
}

/// A Netflix that answers the profile question one way and then plays.
private actor AskingNetflix: SystemControl {
    let choice: ProfileChoice
    private(set) var done: [String] = []
    init(_ choice: ProfileChoice) { self.choice = choice }

    func chooseNetflixProfile(named name: String) async throws -> ProfileChoice {
        done.append("profile \(name)")
        return choice
    }
    func playOnNetflix(title: String) async throws -> NetflixPlayResult {
        done.append("play \(title)")
        return .playing
    }
    func open(_ url: URL, using application: InstalledApplication?) async throws {}
    func run(_ script: AutomationScript, arguments: [String]) async throws -> String { "" }
    func songSearchResults(from url: URL) async throws -> Data { Data() }
    func autoPlay(songTitled title: String) async throws -> AutoPlayAttempt { .off }
    func shortcutNames() async throws -> [String] { [] }
    func runShortcut(named name: String) async throws {}
}

private struct NoApplications: ApplicationOpening {
    func open(_ application: InstalledApplication) async throws {}
}

@Suite struct NetflixProfileThenPlayTests {
    private func say(_ text: String, _ netflix: AskingNetflix) async throws -> String {
        let responder = CommandResponder(
            opener: NoApplications(), performer: ActionPerformer(system: netflix), installed: { [] })
        return try await responder.reply(to: [ConversationMessage(role: .user, text: text)])
    }

    @Test(arguments: [
        "Go to Netflix profile Raaj and play fight club",
        "go to netflix profile Raaj then play fight club",
        "open netflix as Raaj and watch the movie fight club",
        "switch to netflix profile Raaj and then play fight club on netflix",
    ])
    func theProfileAndTheTitleAreToldApart(sentence: String) {
        #expect(CommandParser().parse(sentence)
            == .perform(.netflixProfileThenPlay(profile: "Raaj", title: "fight club", browser: nil)), "\(sentence)")
    }

    @Test func aProfileAloneOrAVagueTitleStaysAProfile() {
        #expect(CommandParser().parse("go to netflix profile Raaj")
            == .perform(.netflixProfile(name: "Raaj", browser: nil)))
        #expect(CommandParser().parse("go to netflix profile Raaj and play something")
            == .perform(.netflixProfile(name: "Raaj", browser: nil)))
    }

    @Test(arguments: [ProfileChoice.selected, .noPicker])
    func itPlaysOnceNetflixIsPastTheProfileScreen(choice: ProfileChoice) async throws {
        let netflix = AskingNetflix(choice)
        let reply = try await say("go to netflix profile Raaj and play fight club", netflix)
        #expect(await netflix.done == ["profile Raaj", "play fight club"])
        #expect(reply.hasSuffix("Playing fight club on Netflix."), "\(reply)")
    }

    @Test(arguments: [ProfileChoice.unconfirmed, .notFound("No such name."), .needsPermission])
    func itDoesNotPlayWhenTheProfileCouldNotBeChosen(choice: ProfileChoice) async throws {
        let netflix = AskingNetflix(choice)
        _ = try await say("go to netflix profile Raaj and play fight club", netflix)
        #expect(await netflix.done == ["profile Raaj"])
    }
}
