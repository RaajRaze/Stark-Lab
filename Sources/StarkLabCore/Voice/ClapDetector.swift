/// Finds a double clap in live audio.
///
/// A clap is a loud, bright sound that starts suddenly and dies away quickly.
/// A double clap is exactly two of them, a short moment apart, with quiet before
/// and after. That last rule is what stops a run of keystrokes from counting.
///
/// Time is measured by counting samples, so results don't depend on how the
/// audio is split into chunks.
public struct ClapDetector: Sendable {
    public enum Sensitivity: String, CaseIterable, Sendable, Identifiable {
        case low, medium, high

        public var id: String { rawValue }

        /// The quietest peak that can count, where 1 is the loudest possible.
        public var minimumPeak: Float {
            switch self {
            case .low: 0.35
            case .medium: 0.18
            case .high: 0.08
            }
        }
    }

    public enum Event: Equatable, Sendable {
        /// One clap-like sound. Useful for showing that claps are being heard.
        case clap
        case doubleClap
    }

    /// Allowed time from the first clap to the second.
    public static let gap = 0.15...0.8
    private static let quietBefore = 0.5
    private static let quietAfter = 0.45
    /// How long after a double clap everything is ignored.
    private static let rest = 1.5

    private static let frameDuration = 0.005
    /// How long a sound is watched to see whether it dies away.
    private static let decayDuration = 0.12
    /// A loud frame is one above this share of the sound's loudest frame.
    private static let loudShare: Float = 0.3
    private static let longestLoudDuration = 0.05
    private static let fadedShare: Float = 0.2
    /// How many times louder than the background a clap must be.
    private static let riseOverBackground: Float = 5
    /// Rejects dull thuds. Higher means more high-frequency content.
    private static let minimumBrightness: Float = 0.12

    private struct Candidate: Sendable {
        let start: Double
        var levels: [Float]
    }

    /// When the two sounds of a pair started, in seconds of audio processed.
    public struct Pair: Equatable, Sendable {
        public let first: Double
        public let second: Double
    }

    public var sensitivity: Sensitivity
    /// The most recent pair reported as `doubleClap`.
    public private(set) var lastPair: Pair?
    /// Seconds of audio examined so far.
    public var processedDuration: Double { Double(framesProcessed) * secondsPerFrame }
    private let frameLength: Int
    private let secondsPerFrame: Double

    private var frame: [Float] = []
    private var previousSample: Float = 0
    private var framesProcessed = 0
    private var background: Float = 0.001
    private var candidate: Candidate?

    private var firstClap: Double?
    private var secondClap: Double?
    private var lastSound = -Double.infinity
    private var restingUntil = -Double.infinity

    public init(sampleRate: Double, sensitivity: Sensitivity = .medium) {
        frameLength = max(Int(sampleRate * Self.frameDuration), 1)
        secondsPerFrame = Double(frameLength) / sampleRate
        self.sensitivity = sensitivity
        frame.reserveCapacity(frameLength)
    }

    public mutating func process(_ samples: some Sequence<Float>) -> [Event] {
        var events: [Event] = []
        for sample in samples {
            frame.append(sample)
            if frame.count == frameLength {
                processFrame(into: &events)
                frame.removeAll(keepingCapacity: true)
            }
        }
        return events
    }

    private mutating func processFrame(into events: inout [Event]) {
        var peak: Float = 0
        var energy: Float = 0
        var changeEnergy: Float = 0
        for sample in frame {
            peak = max(peak, abs(sample))
            energy += sample * sample
            let change = sample - previousSample
            changeEnergy += change * change
            previousSample = sample
        }
        let level = (energy / Float(frameLength)).squareRoot()
        let brightness = energy > 0 ? (changeEnergy / energy).squareRoot() : 0

        let now = Double(framesProcessed) * secondsPerFrame
        framesProcessed += 1

        if candidate != nil {
            candidate?.levels.append(level)
            if let current = candidate, now - current.start >= Self.decayDuration {
                candidate = nil
                judge(current, into: &events)
            }
        } else if now >= restingUntil, startsSharply(peak: peak, level: level, brightness: brightness) {
            candidate = Candidate(start: now, levels: [level])
        } else {
            // Follows the room's noise level over roughly a tenth of a second.
            background += (level - background) * 0.05
        }

        finishSequence(at: now, into: &events)
    }

    private func startsSharply(peak: Float, level: Float, brightness: Float) -> Bool {
        peak >= sensitivity.minimumPeak
            && level >= sensitivity.minimumPeak * 0.12
            && level >= background * Self.riseOverBackground
            && brightness >= Self.minimumBrightness
    }

    /// Decides whether a sudden sound died away like a clap.
    private mutating func judge(_ sound: Candidate, into events: inout [Event]) {
        let loudest = sound.levels.max() ?? 0
        let loudDuration = Double(sound.levels.count { $0 > loudest * Self.loudShare }) * secondsPerFrame
        let tail = sound.levels.suffix(4)
        let ending = tail.reduce(0, +) / Float(max(tail.count, 1))

        let quietLongEnough = sound.start - lastSound >= Self.quietBefore
        lastSound = sound.start

        guard loudDuration <= Self.longestLoudDuration, ending < loudest * Self.fadedShare else {
            // Something longer, such as speech or music: not part of a pattern.
            // If it's still going, it is now background noise. Otherwise its
            // last moments would look like a new, short sound.
            background = max(background, ending)
            firstClap = nil
            secondClap = nil
            return
        }
        events.append(.clap)

        if secondClap != nil {
            // A third sharp sound: typing, applause or knocking.
            firstClap = nil
            secondClap = nil
        } else if let first = firstClap {
            let interval = sound.start - first
            if Self.gap.contains(interval) {
                secondClap = sound.start
            } else {
                firstClap = nil
            }
        } else if quietLongEnough {
            firstClap = sound.start
        }
    }

    private mutating func finishSequence(at now: Double, into events: inout [Event]) {
        guard candidate == nil else { return }
        if let second = secondClap {
            if now - second >= Self.quietAfter {
                if let first = firstClap { lastPair = Pair(first: first, second: second) }
                events.append(.doubleClap)
                firstClap = nil
                secondClap = nil
                restingUntil = now + Self.rest
            }
        } else if let first = firstClap, now - first > Self.gap.upperBound + Self.decayDuration {
            firstClap = nil
        }
    }
}
