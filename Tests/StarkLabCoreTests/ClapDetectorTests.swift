import Foundation
import Testing

@testable import StarkLabCore

/// Builds test audio. These are synthetic stand-ins, not recordings.
private struct Audio {
    let sampleRate: Double
    var samples: [Float]
    private var random: UInt64 = 0x2545_F491_4F6C_DD1D

    init(seconds: Double, sampleRate: Double = 48_000) {
        self.sampleRate = sampleRate
        samples = Array(repeating: 0, count: Int(seconds * sampleRate))
        // A quiet room.
        for index in samples.indices { samples[index] = noise() * 0.002 }
    }

    /// Repeatable noise between -1 and 1.
    private mutating func noise() -> Float {
        random ^= random << 13
        random ^= random >> 7
        random ^= random << 17
        return Float(random % 20_001) / 10_000 - 1
    }

    private mutating func add(at time: Double, lasting duration: Double, _ value: (Double, Float) -> Float) {
        let start = Int(time * sampleRate)
        for offset in 0..<Int(duration * sampleRate) where start + offset < samples.count {
            let sample = value(Double(offset) / sampleRate, noise())
            samples[start + offset] += sample
        }
    }

    /// A sharp burst of noise that fades within a few hundredths of a second.
    mutating func clap(at time: Double, loudness: Float = 0.7) {
        add(at: time, lasting: 0.09) { t, n in n * loudness * Float(exp(-t / 0.012)) }
    }

    /// A low thud, like knocking the desk.
    mutating func thud(at time: Double) {
        add(at: time, lasting: 0.09) { t, _ in
            0.8 * Float(sin(2 * .pi * 90 * t) * exp(-t / 0.02) * min(t / 0.003, 1))
        }
    }

    /// A loud sound that keeps going, like a shout or music.
    mutating func sustained(at time: Double, lasting duration: Double) {
        add(at: time, lasting: duration) { _, n in n * 0.6 }
    }

    func events(sensitivity: ClapDetector.Sensitivity = .medium, chunk: Int = 1024) -> [ClapDetector.Event] {
        var detector = ClapDetector(sampleRate: sampleRate, sensitivity: sensitivity)
        return stride(from: 0, to: samples.count, by: chunk).flatMap {
            detector.process(samples[$0..<min($0 + chunk, samples.count)])
        }
    }

    func doubleClaps(sensitivity: ClapDetector.Sensitivity = .medium, chunk: Int = 1024) -> Int {
        events(sensitivity: sensitivity, chunk: chunk).count { $0 == .doubleClap }
    }
}

@Suite struct ClapDetectorTests {
    @Test(arguments: [0.2, 0.3, 0.45, 0.7])
    func twoClapsAreDetectedAtVariousSpeeds(gap: Double) {
        var audio = Audio(seconds: 3)
        audio.clap(at: 1)
        audio.clap(at: 1 + gap)
        #expect(audio.doubleClaps() == 1)
    }

    @Test(arguments: [(44_100.0, 4410), (48_000.0, 512), (48_000.0, 4800), (16_000.0, 333)])
    func worksAtAnySampleRateAndChunkSize(sampleRate: Double, chunk: Int) {
        var audio = Audio(seconds: 3, sampleRate: sampleRate)
        audio.clap(at: 1)
        audio.clap(at: 1.35)
        #expect(audio.doubleClaps(chunk: chunk) == 1)
    }

    @Test func oneClapDoesNothing() {
        var audio = Audio(seconds: 3)
        audio.clap(at: 1)
        #expect(audio.events() == [.clap])
    }

    @Test(arguments: [1.1, 2.0])
    func clapsTooFarApartDoNothing(gap: Double) {
        var audio = Audio(seconds: 5)
        audio.clap(at: 1)
        audio.clap(at: 1 + gap)
        #expect(audio.doubleClaps() == 0)
    }

    @Test func threeClapsDoNothing() {
        var audio = Audio(seconds: 3)
        for time in [1.0, 1.3, 1.6] { audio.clap(at: time) }
        #expect(audio.doubleClaps() == 0)
    }

    /// Loud, sharp, evenly spaced clicks: the worst case for typing.
    @Test(arguments: [0.16, 0.22, 0.35, 0.42])
    func aRunOfSharpClicksDoesNothing(interval: Double) {
        var audio = Audio(seconds: 6)
        for time in stride(from: 1.0, to: 4.5, by: interval) { audio.clap(at: time, loudness: 0.5) }
        #expect(audio.doubleClaps() == 0)
    }

    @Test func dullThudsDoNotCount() {
        var audio = Audio(seconds: 3)
        audio.thud(at: 1)
        audio.thud(at: 1.35)
        #expect(audio.events().isEmpty)
    }

    @Test func longLoudSoundsDoNotCount() {
        var audio = Audio(seconds: 4)
        audio.sustained(at: 1, lasting: 0.3)
        audio.sustained(at: 1.6, lasting: 0.3)
        #expect(audio.events().isEmpty)
    }

    /// Catches the end of a long sound being mistaken for a clap.
    @Test(arguments: [0.1, 0.13, 0.16, 0.2, 0.25, 0.3, 0.37, 0.5, 0.74, 1.2])
    func aLongSoundOfAnyLengthIsNeverAClap(duration: Double) {
        var audio = Audio(seconds: 4)
        audio.sustained(at: 1, lasting: duration)
        #expect(audio.events().isEmpty)
    }

    @Test func sensitivitySetsHowLoudAClapMustBe() {
        var audio = Audio(seconds: 3)
        audio.clap(at: 1, loudness: 0.14)
        audio.clap(at: 1.35, loudness: 0.14)
        #expect(audio.doubleClaps(sensitivity: .low) == 0)
        #expect(audio.doubleClaps(sensitivity: .medium) == 0)
        #expect(audio.doubleClaps(sensitivity: .high) == 1)
    }

    @Test func canBeUsedAgainAfterAShortRest() {
        var audio = Audio(seconds: 8)
        for time in [1.0, 1.35, 4.5, 4.85] { audio.clap(at: time) }
        #expect(audio.doubleClaps() == 2)
    }

    @Test func silenceDoesNothing() {
        #expect(Audio(seconds: 3).events().isEmpty)
    }
}
