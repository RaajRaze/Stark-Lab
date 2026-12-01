import Foundation
import Observation

/// The live voice level the reactor animates to.
///
/// It changes many times a second and the reactor reads it on each frame, so it
/// is deliberately not observed: observing it would redraw whole views.
@MainActor
@Observable
final class VoiceSignal {
    @ObservationIgnored private var microphoneLevel: Double?
    @ObservationIgnored private var lastWord: TimeInterval?

    /// Nil when there's no real voice, e.g. during previews.
    func level(at time: TimeInterval = Date.timeIntervalSinceReferenceDate) -> Double? {
        if let microphoneLevel { return microphoneLevel }
        guard let lastWord else { return nil }
        // A pulse that starts on each spoken word and fades.
        return 0.18 + 0.82 * exp(-max(time - lastWord, 0) * 6)
    }

    func microphone(_ level: Double) {
        lastWord = nil
        // Smoothed so the bars don't flicker.
        microphoneLevel = (microphoneLevel ?? 0) * 0.4 + level * 0.6
    }

    func wordSpoken() {
        microphoneLevel = nil
        lastWord = Date.timeIntervalSinceReferenceDate
    }

    func reset() {
        microphoneLevel = nil
        lastWord = nil
    }
}
