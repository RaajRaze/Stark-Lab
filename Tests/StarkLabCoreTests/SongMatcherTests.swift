import Testing

@testable import StarkLabCore

private func song(_ id: String, _ title: String, _ artist: String) -> LibrarySong {
    LibrarySong(id: id, title: title, artist: artist)
}

private func chosen(_ songs: [LibrarySong], _ title: String, _ artist: String? = nil) -> String? {
    SongMatcher.best(among: songs, title: title, artist: artist)?.id
}

@Suite struct SongMatcherTests {
    /// The user's real request, against the ways such a track could be credited.
    @Test(arguments: [
        song("a", "Which One", "Drake & Central Cee"),
        song("a", "WHICH ONE", "Drake, Central Cee"),
        song("a", "Which One", "Drake"),
        song("a", "Which One (feat. Central Cee)", "Drake"),
        song("a", "Which One", "Central Cee & Drake"),
    ])
    func findsDrakeAndCentralC(track: LibrarySong) {
        #expect(chosen([track], "which one", "Drake and Central C") == "a")
    }

    @Test func oneArtistMatchingIsEnoughButNoneIsNot() {
        let songs = [song("a", "Loser", "Tame Impala")]
        #expect(chosen(songs, "loser", "tame Impala") == "a")
        #expect(chosen(songs, "loser", "Beck") == nil)
        #expect(chosen(songs, "loser", "Tame") == "a")
        #expect(chosen(songs, "loser", "Impalas") == nil)
        // Part of a word is not a match.
        #expect(chosen([song("b", "Loser", "Drakeford")], "loser", "Drake") == nil)
    }

    @Test func prefersTheFullerCredit() {
        let songs = [song("solo", "Which One", "Drake"), song("both", "Which One", "Drake & Central Cee")]
        #expect(chosen(songs, "which one", "Drake and Central Cee") == "both")
    }

    @Test func prefersTheExactTitle() {
        let songs = [song("1", "Losers", "A"), song("2", "The Loser", "A"), song("3", "Loser", "A")]
        #expect(chosen(songs, "loser") == "3")
        #expect(chosen(Array(songs.dropLast()), "loser") == "1")
        #expect(chosen(songs, "winner") == nil)
    }

    @Test func handlesBandNamesContainingAnd() {
        #expect(chosen([song("a", "The Cave", "Mumford & Sons")], "the cave", "Mumford and Sons") == "a")
        #expect(chosen([song("b", "Dog Days", "Florence + The Machine")], "dog days", "Florence and the Machine") == "b")
        #expect(chosen([song("c", "Hello", "The Weeknd")], "hello", "Simon and the") == nil)
    }

    @Test func ignoresAccentsAndApostropheStyles() {
        let songs = [song("a", "Don’t Stop Me Now", "Queen"), song("b", "Halo", "Beyoncé")]
        #expect(chosen(songs, "don't stop me now", "queen") == "a")
        #expect(chosen(songs, "dont stop me now") == "a")
        #expect(chosen(songs, "halo", "Beyonce") == "b")
        #expect(SongMatcher.searchText(for: "don't stop me now") == "t stop me now")
        #expect(SongMatcher.searchText(for: "which one") == "which one")
    }

    @Test func readsTheScriptOutput() {
        let output = "A1\tWhich One\tDrake\nB2\tNo Artist\t\n\nbroken line"
        #expect(LibrarySong.list(from: output)
            == [song("A1", "Which One", "Drake"), song("B2", "No Artist", "")])
    }
}
