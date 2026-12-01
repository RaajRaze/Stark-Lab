import Foundation
import Testing

@testable import StarkLabCore

@Suite struct AppleMusicCatalogTests {
    /// The shape Apple returned for "which one drake".
    @Test func turnsARealSongPageIntoAMusicLink() {
        let page = "https://music.apple.com/in/album/which-one/1828770402?i=1828770410&uo=4"
        #expect(AppleMusicCatalog.appLink(from: page)?.absoluteString
            == "music://music.apple.com/in/album/which-one/1828770402?i=1828770410")
        #expect(AppleMusicCatalog.appLink(from: "https://music.apple.com/us/song/halo/123")?.absoluteString
            == "music://music.apple.com/us/song/halo/123")
    }

    @Test(arguments: [
        "http://music.apple.com/in/album/a/1?i=2",
        "https://evil.com/in/album/a/1?i=2",
        "https://music.apple.com.evil.com/in/album/a/1?i=2",
        "https://user@music.apple.com/in/album/a/1?i=2",
        "https://music.apple.com:8443/in/album/a/1?i=2",
        "file:///Applications/Terminal.app",
        "shortcuts://run-shortcut?name=x",
        "https://music.apple.com/in/artist/drake/271256",
        "https://music.apple.com/in/album/a/1",
        "https://music.apple.com/in/album/a/1?i=2abc",
        "https://music.apple.com/in/album/../../x/1?i=2",
        "https://music.apple.com/in/album/%2E%2E/1?i=2",
        "https://music.apple.com/subscribe",
    ])
    func rejectsAnythingThatIsNotAnAppleMusicSong(page: String) {
        #expect(AppleMusicCatalog.appLink(from: page) == nil)
    }

    @Test func skipsResultsWithoutAUsableLink() throws {
        let json = """
        {"results":[{"trackName":"A","artistName":"B","trackViewUrl":"https://evil.com/x"},
        {"trackName":"C"},{"trackName":"D","artistName":"E","trackViewUrl":"https://music.apple.com/in/album/d/1?i=2"}]}
        """
        #expect(try AppleMusicCatalog.songs(from: Data(json.utf8)).map(\.title) == ["D"])
    }

    @Test func searchesOnlyApplesHostWithTheWordsAsData() throws {
        let url = try #require(AppleMusicCatalog.searchURL(term: "a&country=zz #x", region: "IN"))
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(url.host() == "itunes.apple.com" && parts.path == "/search")
        #expect(parts.queryItems?.first { $0.name == "term" }?.value == "a&country=zz #x")
        #expect(parts.queryItems?.filter { $0.name == "country" }.map(\.value) == ["IN"])
        #expect(AppleMusicCatalog.searchURL(term: "a", region: "001")?.query()?.contains("country=US") == true)
    }

    @Test func triesTheMostSpecificSearchFirst() {
        #expect(AppleMusicCatalog.searchTerms(title: "which one", artist: "Drake and Central C")
            == ["which one drake central c", "which one drake", "which one"])
        #expect(AppleMusicCatalog.searchTerms(title: "loser", artist: "Tame Impala")
            == ["loser tame impala", "loser"])
        #expect(AppleMusicCatalog.searchTerms(title: "halo", artist: nil) == ["halo"])
    }
}
