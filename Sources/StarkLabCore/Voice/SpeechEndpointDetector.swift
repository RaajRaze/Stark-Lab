/// Decides when the speaker has finished, based on when the transcript last changed.
/// Times are in seconds on any monotonic clock.
public struct SpeechEndpointDetector: Sendable {
    /// Quiet time after the last new word that ends the sentence.
    public static let pause = 1.6
    /// How long to wait for the first word.
    public static let noSpeechTimeout = 8.0
    /// The longest single recording.
    public static let maximumLength = 45.0

    private let start: Double
    private var lastChange: Double?
    private var transcript = ""

    public init(start: Double) {
        self.start = start
    }

    public mutating func heard(_ newTranscript: String, at time: Double) {
        guard !newTranscript.isEmpty, newTranscript != transcript else { return }
        transcript = newTranscript
        lastChange = time
    }

    public func shouldFinish(at time: Double) -> Bool {
        if time - start >= Self.maximumLength { return true }
        if let lastChange { return time - lastChange >= Self.pause }
        return time - start >= Self.noSpeechTimeout
    }
}
