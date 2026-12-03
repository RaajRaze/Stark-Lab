import Foundation
import Testing

@testable import StarkLabCore

@Suite struct NameSpellingTests {
    @Test(arguments: [
        ("go to netflix profile Raj", "go to netflix profile Raaj"),
        ("go to Netflix profile raj.", "go to Netflix profile Raaj."),
        ("RAJ", "Raaj"),
        ("open Raj's notes", "open Raaj's notes"),
        ("Raaj stays Raaj", "Raaj stays Raaj"),
        ("weather in Rajasthan and Rajkot", "weather in Rajasthan and Rajkot"),
        ("the Raja of Mirzapur", "the Raja of Mirzapur"),
        ("Suraj", "Suraj"),
    ])
    func onlyTheWholeName(heard: String, meant: String) {
        #expect(NameSpelling.correct(heard) == meant)
    }

    @MainActor
    @Test func whatIsSentIsCorrected() async {
        let session = AssistantSession(voice: TimedSpeechOutput())
        session.send("go to netflix profile Raj")
        #expect(session.messages.last?.text == "go to netflix profile Raaj")
        session.stop()
    }
}
