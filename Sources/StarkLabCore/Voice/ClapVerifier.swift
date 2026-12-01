/// The final check on a pair of sharp sounds that has the timing of a double clap.
///
/// Timing and loudness alone can't tell claps from a spacebar or a knock, so two
/// more things are asked: was a key or button pressed at the same time, and does
/// a sound recogniser hear clapping?
public enum ClapVerifier {
    public enum Verdict: Equatable, Sendable {
        case clap(confidence: Double)
        /// A key or mouse button was pressed as the sounds happened.
        case keyOrClick
        /// The recogniser rated another sound at least as likely as clapping.
        case soundsLike(label: String, confidence: Double, clapping: Double)
        /// Nothing else stood out, but it didn't sound enough like clapping.
        case unsure(clapping: Double)
        /// The sound couldn't be analysed.
        case unchecked

        public var isClap: Bool {
            if case .clap = self { return true }
            return false
        }

        public var explanation: String {
            func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
            return switch self {
            case .clap(let confidence):
                "Accepted: clapping \(percent(confidence))."
            case .keyOrClick:
                "Ignored: a key or mouse button was pressed."
            case .soundsLike(let label, let confidence, let clapping):
                "Ignored: sounded like \(Verdict.readable(label)) \(percent(confidence)), "
                    + "clapping \(percent(clapping))."
            case .unsure(let clapping):
                "Ignored: not enough like clapping (\(percent(clapping)))."
            case .unchecked:
                "Ignored: the sound couldn't be checked."
            }
        }

        private static func readable(_ label: String) -> String {
            switch label {
            case "typing_computer_keyboard", "typing": "typing"
            case "thump_thud": "a thud"
            case "knock": "knocking"
            case "tap": "tapping"
            case "door", "door_slam": "a door"
            default: label.replacingOccurrences(of: "_", with: " ")
            }
        }
    }

    /// Names used by Apple's sound classifier.
    private static let clapLabels = ["clapping", "applause"]
    private static let rivalLabels = [
        "knock", "tap", "thump_thud", "typing", "typing_computer_keyboard", "door", "door_slam",
    ]

    /// Allowance for the key event and its sound arriving at slightly different times.
    private static let inputMargin = 0.25

    public static func minimumConfidence(for sensitivity: ClapDetector.Sensitivity) -> Double {
        switch sensitivity {
        case .low: 0.45
        case .medium: 0.28
        case .high: 0.15
        }
    }

    /// True if a key or button was used during the sounds, or just before them.
    /// Both times are measured back from the same moment.
    public static func coincidesWithInput(secondsSinceInput: Double, secondsSinceFirstSound: Double) -> Bool {
        secondsSinceInput <= secondsSinceFirstSound + inputMargin
    }

    /// `scores` are the classifier's confidences by name; nil if it failed.
    public static func judge(
        scores: [String: Double]?, sensitivity: ClapDetector.Sensitivity
    ) -> Verdict {
        guard let scores else { return .unchecked }
        let clapping = clapLabels.compactMap { scores[$0] }.max() ?? 0
        let rival = rivalLabels.compactMap { label in scores[label].map { (label: label, score: $0) } }
            .max { $0.score < $1.score }

        if let rival, rival.score >= clapping, rival.score > 0.05 {
            return .soundsLike(label: rival.label, confidence: rival.score, clapping: clapping)
        }
        guard clapping >= minimumConfidence(for: sensitivity) else {
            return .unsure(clapping: clapping)
        }
        return .clap(confidence: clapping)
    }
}
