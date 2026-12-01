import Foundation

/// The tunable "feel" of the reactor in one state.
public struct ReactorProfile: Equatable, Sendable {
    /// Ring rotation, in radians per second.
    public var spin: Double
    /// Core breathing, in cycles per second.
    public var pulseRate: Double
    /// Core breathing strength, 0...1.
    public var pulseDepth: Double
    /// Overall brightness, 0...1.
    public var glow: Double
    /// Height of the radial signal bars, 0...1.
    public var signal: Double
    /// Visibility of the orbiting "processing" arcs, 0...1.
    public var orbit: Double
    /// Visibility of the travelling energy rings, 0...1.
    public var ripple: Double
    /// Energy ring travel in cycles per second. Negative moves inward.
    public var rippleSpeed: Double
    /// Particle drift multiplier.
    public var drift: Double

    public static func profile(for state: AssistantState) -> ReactorProfile {
        switch state {
        case .idle:
            ReactorProfile(spin: 0.12, pulseRate: 0.22, pulseDepth: 0.30, glow: 0.55,
                           signal: 0.06, orbit: 0, ripple: 0.18, rippleSpeed: 0.12, drift: 1)
        case .listening:
            ReactorProfile(spin: 0.24, pulseRate: 0.55, pulseDepth: 0.40, glow: 0.80,
                           signal: 0.65, orbit: 0, ripple: 0.80, rippleSpeed: -0.45, drift: 1.4)
        case .thinking:
            ReactorProfile(spin: 0.95, pulseRate: 0.90, pulseDepth: 0.22, glow: 0.72,
                           signal: 0.12, orbit: 1, ripple: 0.25, rippleSpeed: 0.30, drift: 2.4)
        case .speaking:
            ReactorProfile(spin: 0.30, pulseRate: 1.30, pulseDepth: 0.55, glow: 1.0,
                           signal: 1.0, orbit: 0, ripple: 1.0, rippleSpeed: 0.55, drift: 1.7)
        }
    }

    /// Linear interpolation between two profiles.
    public func blended(toward target: ReactorProfile, amount t: Double) -> ReactorProfile {
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
        return ReactorProfile(
            spin: mix(spin, target.spin),
            pulseRate: mix(pulseRate, target.pulseRate),
            pulseDepth: mix(pulseDepth, target.pulseDepth),
            glow: mix(glow, target.glow),
            signal: mix(signal, target.signal),
            orbit: mix(orbit, target.orbit),
            ripple: mix(ripple, target.ripple),
            rippleSpeed: mix(rippleSpeed, target.rippleSpeed),
            drift: mix(drift, target.drift))
    }
}

/// One moment of animation, ready to draw.
public struct ReactorFrame: Equatable, Sendable {
    public var profile: ReactorProfile
    /// Accumulated ring rotation, in radians.
    public var rotation: Double
    /// Accumulated breathing phase, in cycles.
    public var pulsePhase: Double
    /// Accumulated energy ring travel, in cycles. May decrease.
    public var ripplePhase: Double
    /// Accumulated particle time, in seconds.
    public var driftTime: Double
    /// Wall-clock animation time, in seconds.
    public var time: Double
    /// Signal strength, 0...1. Follows the voice during real recording and
    /// speech; synthesised for previews.
    public var level: Double

    /// Current core breathing value, 0...1.
    public var breath: Double { 0.5 + 0.5 * sin(pulsePhase * 2 * .pi) }
}

/// Integrates motion over time.
///
/// Phases are accumulated rather than computed as `time × speed`. That way a
/// change of speed between states eases in without the rings jumping.
public struct ReactorDynamics: Sendable {
    public private(set) var frame: ReactorFrame
    private var lastTimestamp: Double?

    /// How quickly the reactor eases into a new state (higher is snappier).
    private static let responsiveness = 4.0
    /// Longest step applied at once, so resuming after a pause doesn't lurch.
    private static let maximumStep = 0.1

    public init(state: AssistantState = .idle) {
        frame = ReactorFrame(
            profile: .profile(for: state), rotation: 0, pulsePhase: 0,
            ripplePhase: 0, driftTime: 0, time: 0, level: 0)
    }

    /// Advances to `timestamp` (seconds, monotonic within a session).
    /// `measuredLevel` is a real voice level, when there is one.
    @discardableResult
    public mutating func advance(
        to timestamp: Double, state: AssistantState, measuredLevel: Double? = nil
    ) -> ReactorFrame {
        let step = min(max(timestamp - (lastTimestamp ?? timestamp), 0), Self.maximumStep)
        lastTimestamp = timestamp

        let ease = 1 - exp(-step * Self.responsiveness)
        frame.profile = frame.profile.blended(toward: .profile(for: state), amount: ease)

        frame.time += step
        frame.rotation += step * frame.profile.spin
        frame.pulsePhase += step * frame.profile.pulseRate
        frame.ripplePhase += step * frame.profile.rippleSpeed
        frame.driftTime += step * frame.profile.drift
        if let measuredLevel {
            // Boosted so a normal voice is clearly visible while listening.
            frame.level = min(max(measuredLevel, 0), 1) * min(frame.profile.signal * 1.5, 1)
        } else {
            frame.level = Self.simulatedLevel(at: frame.time) * frame.profile.signal
        }
        return frame
    }

    /// A speech-like envelope built from a few unrelated sine waves.
    public static func simulatedLevel(at time: Double) -> Double {
        let syllables = abs(sin(time * 7.3))
        let phrasing = 0.55 + 0.45 * sin(time * 1.9 + 0.8)
        let texture = 0.5 + 0.5 * sin(time * 17.1 + sin(time * 3.1))
        return min(max(0.15 + 0.85 * syllables * phrasing * (0.6 + 0.4 * texture), 0), 1)
    }
}
