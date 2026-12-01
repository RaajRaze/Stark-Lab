import Testing

@testable import StarkLabCore

private func match(row: Bool = false, selected: Bool = false) -> TitleOnScreen {
    TitleOnScreen(isInRow: row, isSelected: selected)
}

@Suite struct AutoPlayTests {
    @Test func prefersAHighlightedRowThenHighlightThenRow() {
        #expect(AutoPlay.choose(among: [match(), match(row: true), match(row: true, selected: true)]) == 2)
        #expect(AutoPlay.choose(among: [match(row: true), match(selected: true)]) == 1)
        #expect(AutoPlay.choose(among: [match(), match(row: true)]) == 1)
        #expect(AutoPlay.choose(among: [match()]) == 0)
    }

    @Test func clicksNothingWhenUnsure() {
        #expect(AutoPlay.choose(among: []) == nil)
        #expect(AutoPlay.choose(among: [match(), match()]) == nil)
        #expect(AutoPlay.choose(among: [match(row: true), match(row: true)]) == nil)
        #expect(AutoPlay.choose(among: [match(selected: true), match(selected: true), match(row: true)]) == nil)
    }

    @Test func onlyTheWholeTitleMatches() {
        #expect(AutoPlay.isTitle("Which One", of: "Which One"))
        #expect(AutoPlay.isTitle("WHICH ONE", of: "which one"))
        #expect(AutoPlay.isTitle("One Dance", of: "One Dance (feat. Wizkid & Kyla)"))
        #expect(!AutoPlay.isTitle("Which One - Single", of: "Which One"))
        #expect(!AutoPlay.isTitle("Which", of: "Which One"))
        #expect(!AutoPlay.isTitle("Play", of: "Loser"))
        // A remix is a different song.
        #expect(!AutoPlay.isTitle("Halo", of: "Halo (Remix)"))
        #expect(!AutoPlay.isTitle("…", of: "!!!"))
    }

    @Test func readsMusicsState() {
        #expect(AutoPlay.isPlaying("playing\tLoser", title: "Loser") == (true, true))
        #expect(AutoPlay.isPlaying("paused\tLoser", title: "Loser") == (false, false))
        #expect(AutoPlay.isPlaying("playing\t", title: "Loser") == (true, false))
    }
}
