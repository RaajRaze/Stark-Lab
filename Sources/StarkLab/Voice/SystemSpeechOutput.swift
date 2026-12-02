import AVFoundation
import Observation
import StarkLabCore

/// Speaks replies with the voices built into macOS.
@MainActor
@Observable
final class SystemSpeechOutput: NSObject, SpeechOutput {
    private static let enabledKey = "speakReplies"
    private static let voiceKey = "voiceIdentifier"
    private static let rateKey = "voiceRate"
    private static let pitchKey = "voicePitch"

    /// Speed and pitch ranges offered in the control window.
    static let rateRange: ClosedRange<Float> = 0.35...0.60
    static let pitchRange: ClosedRange<Float> = 0.60...1.30
    /// A calm, measured delivery: a little slower and lower than normal speech.
    static let calmRate: Float = 0.46
    static let calmPitch: Float = 0.86

    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled { stopSpeaking() }
        }
    }

    var voiceIdentifier: String {
        didSet { UserDefaults.standard.set(voiceIdentifier, forKey: Self.voiceKey) }
    }

    /// How fast replies are spoken. 0.5 is the system's normal speed.
    var rate: Float {
        didSet { UserDefaults.standard.set(rate, forKey: Self.rateKey) }
    }

    /// How high or low the voice is. 1 is the voice's own pitch.
    var pitch: Float {
        didSet { UserDefaults.standard.set(pitch, forKey: Self.pitchKey) }
    }

    /// Natural-sounding English voices installed on this Mac.
    let voices: [AVSpeechSynthesisVoice]

    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
    @ObservationIgnored private let signal: VoiceSignal
    @ObservationIgnored private let silent = TimedSpeechOutput()
    /// The utterance being waited on. Identified so that a late callback for a
    /// stopped utterance can't end the next one.
    @ObservationIgnored private var pending: (id: ObjectIdentifier, done: CheckedContinuation<Void, Never>)?

    init(signal: VoiceSignal) {
        self.signal = signal
        // "com.apple.voice." excludes the novelty and robotic voices.
        voices = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") && $0.identifier.hasPrefix("com.apple.voice.") }
            .sorted { ($0.name, $0.language) < ($1.name, $1.language) }

        let defaults = UserDefaults.standard
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        let saved = defaults.string(forKey: Self.voiceKey)
        voiceIdentifier = voices.first { $0.identifier == saved }?.identifier
            ?? Self.preferredVoice(from: voices)?.identifier ?? ""

        rate = (defaults.object(forKey: Self.rateKey) as? Float).map { min(max($0, Self.rateRange.lowerBound), Self.rateRange.upperBound) }
            ?? AVSpeechUtteranceDefaultSpeechRate
        pitch = (defaults.object(forKey: Self.pitchKey) as? Float).map { min(max($0, Self.pitchRange.lowerBound), Self.pitchRange.upperBound) }
            ?? 1.0

        super.init()
        synthesizer.delegate = self
    }

    /// The best-quality British male voice installed, spoken calmly and a little low.
    func applyCalmBritishStyle() {
        if let voice = Self.preferredVoice(from: voices) { voiceIdentifier = voice.identifier }
        rate = Self.calmRate
        pitch = Self.calmPitch
    }

    func resetStyle() {
        rate = AVSpeechUtteranceDefaultSpeechRate
        pitch = 1.0
    }

    /// Says a short line so the settings can be judged by ear.
    func speakSample() async {
        await speak("Good evening, Rev Global. All systems are online, and standing by.")
    }

    /// A British voice suits the character; take the best quality installed.
    private static func preferredVoice(from voices: [AVSpeechSynthesisVoice]) -> AVSpeechSynthesisVoice? {
        func best(_ matches: [AVSpeechSynthesisVoice]) -> AVSpeechSynthesisVoice? {
            matches.max { $0.quality.rawValue < $1.quality.rawValue }
        }
        return best(voices.filter { $0.language == "en-GB" && $0.name.hasPrefix("Daniel") })
            ?? best(voices.filter { $0.language == "en-GB" })
            ?? best(voices)
    }

    func speak(_ text: String) async {
        stop()
        guard isEnabled else {
            await silent.speak(text)
            return
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(identifier: voiceIdentifier)
        utterance.rate = rate
        utterance.pitchMultiplier = pitch
        await withCheckedContinuation { continuation in
            pending = (ObjectIdentifier(utterance), continuation)
            synthesizer.speak(utterance)
        }
    }

    func stop() {
        silent.stop()
        stopSpeaking()
    }

    private func stopSpeaking() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        finishPending()
    }

    private func finishPending() {
        signal.reset()
        pending?.done.resume()
        pending = nil
    }

    private func utteranceEnded(_ id: ObjectIdentifier) {
        guard pending?.id == id else { return }
        finishPending()
    }

    private func wordStarted(_ id: ObjectIdentifier) {
        guard pending?.id == id else { return }
        signal.wordSpoken()
    }
}

// The synthesizer may call these off the main thread.
extension SystemSpeechOutput: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.wordStarted(id) }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
    ) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.utteranceEnded(id) }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
    ) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.utteranceEnded(id) }
    }
}
