import Foundation
import Testing

@testable import StarkLabCore

private let results = "https://www.youtube.com/results?search_query=dune"
private let video = "https://www.youtube.com/watch?v=abc"

private func link(_ label: String, _ url: String, id: Int = 1) -> ScreenElement {
    ScreenElement(id: id, role: "link", label: label, canPress: true, url: url)
}

private func button(_ label: String, id: Int = 9) -> ScreenElement {
    ScreenElement(id: id, role: "button", label: label, canPress: true)
}

/// A pretend browser on YouTube: pressing the video goes to its page.
private actor Browser: MacOperating {
    private var address = results
    private let listing: [ScreenElement]
    private var player: [ScreenElement]
    private let front: String
    private(set) var clicked: [String] = []

    init(_ listing: [ScreenElement], player: [ScreenElement] = [button("Pause (k)")], front: String = "com.apple.Safari") {
        self.listing = listing
        self.player = player
        self.front = front
    }

    func isAllowedToControl() async -> Bool { true }
    func frontApp() async -> FrontApp? { FrontApp(name: "Browser", bundleID: front) }
    func look() async throws -> ScreenSnapshot {
        ScreenSnapshot(
            app: FrontApp(name: "Browser", bundleID: front), windowTitle: "",
            elements: address == results ? listing : player)
    }
    func pageAddress() async -> String? { address }
    func focusedElement() async -> ScreenElement? { nil }
    func open(_ application: InstalledApplication) async throws {}
    func openWebsite(_ url: URL) async throws {}
    func click(_ element: ScreenElement) async throws {
        clicked.append(element.label)
        if element.role == "link" { address = video } else { player = [button("Pause (k)")] }
    }
    func type(_ text: String, into element: ScreenElement) async throws -> Bool { false }
    func press(_ key: ControlKey) async throws {}
}

private let marked = "&pp=ygULbG8tZmkgYmVhdHM%3D"
private let advert = [
    link("Buy tickets", "https://www.googleadservices.com/pagead/aclk?x=1", id: 1),
    // The advert's own button is an ordinary video link, without the search mark.
    link("Watch", "https://www.youtube.com/watch?v=fOr2icDasfI", id: 2),
    link("Make the track fit your edit", "https://www.youtube.com/watch?v=fOr2icDasfI", id: 3),
]
private let listing = advert + [
    link("Shorts about Dune", "https://www.youtube.com/shorts/xyz", id: 4),
    link("Dune playlist", "https://www.youtube.com/watch?v=a&list=PL123" + marked, id: 5),
    link("Mix – Dune", "https://www.youtube.com/watch?v=a&list=RDa&start_radio=1" + marked, id: 6),
    link("2:312:31Now playing", "https://www.youtube.com/watch?v=abc" + marked, id: 7),
    link("Now playing", "https://www.youtube.com/watch?v=abc" + marked, id: 8),
    link("Dune: Official Trailer 2 minutes, 31 seconds",
         "https://www.youtube.com/watch?v=abc&list=RDabc&start_radio=1" + marked, id: 9),
    link("Dune review", "https://www.youtube.com/watch?v=def" + marked, id: 10),
]

private func play(_ browser: Browser, _ query: String = "dune") async throws -> YouTubePlayResult {
    try await YouTubePlayer(screen: browser, pause: .milliseconds(1)).play(query)
}

@Suite struct YouTubePlayTests {
    @Test(arguments: [
        ("play the Dune trailer on YouTube", "the Dune trailer"),
        ("watch lo-fi beats on YouTube", "lo-fi beats"),
        ("open YouTube and play Kishore Kumar songs", "Kishore Kumar songs"),
        ("go to YouTube and watch how to make dal", "how to make dal"),
        ("hey stark, play a video about black holes on YouTube please", "black holes"),
        ("play Despacito by Luis Fonsi on youtube", "Despacito by Luis Fonsi"),
    ])
    func findsWhatToPlay(sentence: String, query: String) {
        #expect(CommandParser().parse(sentence) == .perform(.youTubePlay(query: query, browser: nil)), "\(sentence)")
    }

    @Test func otherSentencesKeepTheirMeaning() {
        #expect(CommandParser().parse("play Dune on YouTube in Chrome")
            == .perform(.youTubePlay(query: "Dune", browser: "chrome")))
        #expect(CommandParser().parse("search YouTube for lo-fi")
            == .perform(.webSearch(query: "lo-fi", site: .youTube, browser: nil)))
        #expect(CommandParser().parse("open YouTube and play something")
            == .perform(.website(address: "youtube.com", browser: nil)))
        #expect(CommandParser().parse("play Despacito") == .perform(.music(.song(title: "Despacito", artist: nil))))
        #expect(CommandParser().parse("play The Middle on Netflix")
            == .perform(.netflixPlay(title: "The Middle", browser: nil)))
        #expect(CommandParser().parse("don't play Dune on YouTube") == nil)
    }

    @Test func theFirstRealVideoIsPressed() async throws {
        let browser = Browser(listing)
        #expect(try await play(browser) == .playing(title: "Dune: Official Trailer"))
        #expect(await browser.clicked == ["Dune: Official Trailer 2 minutes, 31 seconds"])
    }

    private func result(_ title: String, _ video: String) -> ScreenElement {
        link(title, "https://www.youtube.com/watch?v=\(video)" + marked, id: video.hashValue)
    }

    @Test func aTitleWithMoreOfTheWordsWinsAndYouTubesOrderDecidesTies() {
        let results = [
            result("Tum Hi Ho unplugged cover", "a"), result("Tum Hi Ho Arijit Singh lyrics", "b"),
            result("Arijit Singh Tum Hi Ho official", "c"),
        ]
        func chosen(_ query: String) -> String? { YouTubePlayer.bestVideo(for: query, in: results)?.url }
        #expect(chosen("Tum Hi Ho by Arijit Singh")?.contains("v=b&") == true)
        #expect(chosen("the Tum Hi Ho song")?.contains("v=a&") == true)
        #expect(chosen("something unrelated")?.contains("v=a&") == true)
    }

    @Test func onlyTheFirstFewAreCompared() {
        let many = (1...5).map { result("Other video \($0)", "o\($0)") } + [result("Exact words wanted", "z")]
        #expect(YouTubePlayer.bestVideo(for: "exact words wanted", in: many)?.label == "Other video 1")
    }

    @Test func aPausedPlayerIsStartedOnce() async throws {
        let browser = Browser(listing, player: [button("Play (k)")])
        #expect(try await play(browser) == .playing(title: "Dune: Official Trailer"))
        #expect(await browser.clicked == ["Dune: Official Trailer 2 minutes, 31 seconds", "Play (k)"])
    }

    @Test func playingIsNotClaimedWithoutSeeingIt() async throws {
        let browser = Browser(listing, player: [button("Play"), button("Pause notifications")])
        #expect(try await play(browser) == .opened(title: "Dune: Official Trailer"))
        #expect(await browser.clicked.count == 1)
    }

    @Test func anAdvertIsNeverPressed() async throws {
        #expect(YouTubePlayer.bestVideo(for: "make the track fit your edit", in: advert) == nil)
        #expect(YouTubePlayer.spokenTitle("Chill mix 1 hour, 44 minutes") == "Chill mix")
        let browser = Browser(advert)
        #expect(try await play(browser) == .noVideo)
        #expect(await browser.clicked.isEmpty)
    }

    @Test func noVideoMeansNothingIsPressed() async throws {
        let browser = Browser(Array(listing.prefix(8)))
        #expect(try await play(browser) == .noVideo)
        #expect(await browser.clicked.isEmpty)
    }

    @Test func somethingElseInFrontIsLeftAlone() async throws {
        let browser = Browser(listing, front: "com.apple.Terminal")
        #expect(try await play(browser) == .noBrowser)
        #expect(await browser.clicked.isEmpty)
    }

    @Test func linkAddressesAreNotShownToTheModel() {
        let snapshot = ScreenSnapshot(
            app: FrontApp(name: "Safari", bundleID: "com.apple.Safari"), windowTitle: "w",
            elements: [link("A page", "https://example.org/private?token=abc")])
        #expect(!ControlResponder.describe(snapshot).contains("token=abc"))
    }
}
