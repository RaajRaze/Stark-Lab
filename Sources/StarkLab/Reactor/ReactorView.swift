import StarkLabCore
import SwiftUI

/// The animated reactor.
struct ReactorView: View {
    let state: AssistantState
    /// Frame rate cap while active.
    var framesPerSecond: Double = 60

    @Environment(WindowActivity.self) private var activity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(VoiceSignal.self) private var voice
    @State private var animator = ReactorAnimator()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / frameRate, paused: !activity.isVisible)) { timeline in
            let frame = animator.frame(
                at: timeline.date, state: state, measuredLevel: voice.level(),
                reduceMotion: reduceMotion)
            Canvas { context, size in
                ReactorRenderer(frame: frame).draw(in: &context, size: size)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Assistant reactor: \(state.rawValue)")
    }

    /// Idle motion is slow, so it needs fewer frames.
    private var frameRate: Double {
        if reduceMotion { return 12 }
        return state == .idle ? min(framesPerSecond, 24) : framesPerSecond
    }
}

/// Keeps animation phase alive between redraws.
@MainActor
final class ReactorAnimator {
    private var dynamics = ReactorDynamics()

    func frame(
        at date: Date, state: AssistantState, measuredLevel: Double?, reduceMotion: Bool
    ) -> ReactorFrame {
        var frame = dynamics.advance(
            to: date.timeIntervalSinceReferenceDate, state: state, measuredLevel: measuredLevel)
        if reduceMotion {
            // Keep brightness and colour cues; remove travel and rotation.
            frame.rotation = 0
            frame.ripplePhase = 0
            frame.driftTime = 0
            frame.time = 0
            frame.level = 0.3 * frame.profile.signal
        }
        return frame
    }
}
