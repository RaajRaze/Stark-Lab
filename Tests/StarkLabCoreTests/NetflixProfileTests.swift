import Foundation
import Testing

@testable import StarkLabCore

private let parser = CommandParser()

private func profile(_ sentence: String) -> (name: String, browser: String?)? {
    switch parser.parse(sentence) {
    case .perform(.netflixProfile(let name, let browser)): (name, browser)
    case .openAndDo(_, _, _, .netflixProfile(let name, let browser)?): (name, browser)
    default: nil
    }
}

@Suite struct NetflixProfileParsingTests {
    @Test(arguments: [
        "go to Netflix profile Raaj", "open Netflix profile Raaj", "Netflix profile Raaj",
        "switch to Netflix profile Raaj", "go to Netflix as Raaj", "open Netflix as Raaj",
        "watch Netflix as Raaj", "open Netflix for Raaj", "Hey Stark, can you open Netflix as Raaj please?",
        "go to Netflix as Raaj profile",
    ])
    func findsTheProfileName(sentence: String) throws {
        #expect(try #require(profile(sentence)).name == "Raaj")
    }

    @Test func keepsCapitalsAndMultipleWords() throws {
        #expect(try #require(profile("go to netflix profile Kids Room")).name == "Kids Room")
    }

    @Test func worksInsideAnAppOrAtTheEnd() throws {
        let inChrome = try #require(profile("open Google Chrome and go to Netflix profile Raaj"))
        #expect(inChrome.name == "Raaj" && inChrome.browser == "google chrome")
        let safari = try #require(profile("open Safari and open Netflix as Taher"))
        #expect(safari.name == "Taher" && safari.browser == "safari")
        #expect(try #require(profile("go to Netflix as Raaj in Safari")).browser == "safari")
    }

    @Test(arguments: [
        "go to Netflix", "open Netflix", "go to Netflix profile", "open Netflix as",
        "don't open Netflix as Raaj", "tell me about Netflix profiles", "my Netflix profile is Raaj",
    ])
    func otherSentencesAreNotProfileRequests(sentence: String) {
        #expect(profile(sentence) == nil)
    }

    @Test func aRoutineCanContainOne() {
        let catalog = ApplicationCatalog(applications: sampleApplications)
        let movie = Routine(name: "Movie mode", steps: ["open Google Chrome and go to Netflix profile Raaj"])
        #expect(RoutineRules.problems(in: movie, others: [], catalog: catalog).isEmpty)
    }
}

@Suite struct NetflixScreenRulesTests {
    @Test(arguments: ["Who's watching?", "Who’s watching?", "WHO'S WATCHING", "Who is watching?"])
    func recognisesTheHeading(text: String) {
        #expect(NetflixProfile.isPickerHeading(text))
    }

    @Test(arguments: ["Watching now", "Who", "Continue watching for Raaj", "Manage Profiles", ""])
    func ignoresOtherText(text: String) {
        #expect(!NetflixProfile.isPickerHeading(text))
    }

    @Test func matchesTheWholeNameOnly() {
        #expect(NetflixProfile.isProfile("Raaj", named: "raaj"))
        #expect(NetflixProfile.isProfile("Hakim!", named: "Hakim"))
        #expect(NetflixProfile.isProfile("Nafisapen", named: "NAFISAPEN"))
        #expect(!NetflixProfile.isProfile("Raaj's list", named: "Raaj"))
        #expect(!NetflixProfile.isProfile("Raaj", named: "Raa"))
        #expect(!NetflixProfile.isProfile("Manage Profiles", named: "Raaj"))
        #expect(!NetflixProfile.isProfile("", named: ""))
        #expect(!NetflixProfile.isProfile("!!!", named: "???"))
    }
}

private actor System: SystemControl {
    private(set) var links: [(String, String?)] = []
    private(set) var chosen: [String] = []
    private let result: ProfileChoice

    init(_ result: ProfileChoice) { self.result = result }

    func run(_ script: AutomationScript, arguments: [String]) async throws -> String { "" }
    func open(_ url: URL, using application: InstalledApplication?) async throws {
        links.append((url.absoluteString, application?.name))
    }
    func songSearchResults(from url: URL) async throws -> Data { Data() }
    func autoPlay(songTitled title: String) async throws -> AutoPlayAttempt { .off }
    func chooseNetflixProfile(named name: String) async throws -> ProfileChoice {
        chosen.append(name)
        return result
    }
    func shortcutNames() async throws -> [String] { [] }
    func runShortcut(named name: String) async throws {}
}

private struct NoOpener: ApplicationOpening {
    func open(_ application: InstalledApplication) async throws {}
}

@Suite struct NetflixProfileFlowTests {
    private func ask(_ sentence: String, _ result: ProfileChoice) async throws -> (String, System) {
        let system = System(result)
        let responder = CommandResponder(
            opener: NoOpener(), performer: ActionPerformer(system: system), installed: { sampleApplications })
        return (try await responder.reply(to: [ConversationMessage(role: .user, text: sentence)]), system)
    }

    @Test func opensNetflixThenChoosesTheProfileInChrome() async throws {
        let (reply, system) = try await ask("open Google Chrome and go to Netflix profile Raaj", .selected)
        #expect(reply == "Opened Netflix in Google Chrome and selected the profile “Raaj”.")
        #expect(await system.links.map(\.0) == ["https://www.netflix.com/browse"])
        #expect(await system.links.map(\.1) == ["Google Chrome"])
        #expect(await system.chosen == ["Raaj"])
    }

    @Test(arguments: [
        (ProfileChoice.unconfirmed, "can't confirm it worked"),
        (.notFound("No such profile."), "couldn't find a profile called “Raaj”"),
        (.needsPermission, "needs Accessibility permission"),
        (.off, "switched off"),
    ])
    func neverClaimsSelectionItCannotConfirm(result: ProfileChoice, expected: String) async throws {
        let (reply, _) = try await ask("go to Netflix profile Raaj", result)
        #expect(reply.hasPrefix("I opened Netflix."))
        #expect(reply.contains(expected) && !reply.contains("selected the profile"))
    }

    @Test func theNameSaidIsTheNamePassedOn() async throws {
        let (_, system) = try await ask("go to netflix as Hakim!", .selected)
        #expect(await system.chosen == ["Hakim"])
    }
}
