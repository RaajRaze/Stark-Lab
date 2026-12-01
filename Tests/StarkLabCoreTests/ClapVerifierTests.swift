import Foundation
import Testing

@testable import StarkLabCore

@Suite struct ClapVerifierTests {
    private func judge(
        _ scores: [String: Double]?, _ sensitivity: ClapDetector.Sensitivity = .medium
    ) -> ClapVerifier.Verdict {
        ClapVerifier.judge(scores: scores, sensitivity: sensitivity)
    }

    /// Scores Apple's classifier gave for one of its own isolated clap loops.
    @Test func acceptsWhatTheClassifierSaidAboutARealisticClap() {
        let scores = ["slap_smack": 0.67, "gunshot_gunfire": 0.60, "clapping": 0.51,
                      "finger_snapping": 0.31, "tap": 0.20, "thump_thud": 0.17]
        #expect(judge(scores) == .clap(confidence: 0.51))
    }

    @Test(arguments: ["knock", "tap", "thump_thud", "typing", "typing_computer_keyboard", "door"])
    func rejectsASoundThatRivalsClapping(label: String) {
        let verdict = judge(["clapping": 0.4, label: 0.41])
        #expect(verdict == .soundsLike(label: label, confidence: 0.41, clapping: 0.4))
        #expect(!verdict.isClap)
    }

    @Test func rejectsSoundsThatAreNotClearlyClapping() {
        #expect(judge(["hammer": 0.8, "clapping": 0.1]) == .unsure(clapping: 0.1))
        #expect(judge(["music": 0.9]) == .unsure(clapping: 0))
    }

    @Test func sensitivityChangesHowSureItMustBe() {
        let scores = ["clapping": 0.3]
        #expect(!judge(scores, .low).isClap)
        #expect(judge(scores, .medium).isClap)
        #expect(judge(["clapping": 0.2], .high).isClap)
        #expect(!judge(["clapping": 0.2], .medium).isClap)
    }

    @Test func doesNothingIfTheSoundCannotBeChecked() {
        #expect(judge(nil) == .unchecked)
        #expect(!judge(nil).isClap)
    }

    /// Two spacebar taps: the second key press is more recent than the first sound.
    @Test(arguments: [0.05, 0.5, 0.9, 1.1])
    func aKeyUsedDuringOrJustBeforeTheSoundsRulesThemOut(sinceKey: Double) {
        #expect(ClapVerifier.coincidesWithInput(secondsSinceInput: sinceKey, secondsSinceFirstSound: 0.9))
    }

    @Test(arguments: [1.2, 5, 600])
    func anEarlierKeyDoesNotMatter(sinceKey: Double) {
        #expect(!ClapVerifier.coincidesWithInput(secondsSinceInput: sinceKey, secondsSinceFirstSound: 0.9))
    }

    @Test func rejectionsExplainThemselves() {
        #expect(judge(["knock": 0.64, "clapping": 0.12]).explanation
            == "Ignored: sounded like knocking 64%, clapping 12%.")
    }
}

@Suite struct ClapPairTests {
    @Test func theDetectorReportsWhenEachSoundStarted() throws {
        var samples = [Float](repeating: 0, count: 3 * 48_000)
        var seed: UInt64 = 7
        for start in [1.0, 1.4] {
            for offset in 0..<4000 {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1
                let noise = Float(seed >> 33) / Float(1 << 30) - 1
                samples[Int(start * 48_000) + offset] = noise * 0.7 * Float(exp(-Double(offset) / 576))
            }
        }
        var detector = ClapDetector(sampleRate: 48_000)
        #expect(detector.process(samples).contains(.doubleClap))
        let pair = try #require(detector.lastPair)
        #expect(abs(pair.first - 1.0) < 0.01 && abs(pair.second - 1.4) < 0.01)
        #expect(abs(detector.processedDuration - 3) < 0.01)
    }
}
