import Testing

@testable import StarkLabCore

@Suite struct ReactorDynamicsTests {
    @Test func changingStateNeverMakesTheRingsJump() {
        var dynamics = ReactorDynamics(state: .idle)
        var previous = dynamics.advance(to: 0, state: .idle)
        let fastestSpin = ReactorProfile.profile(for: .thinking).spin

        for tick in 1...600 {
            let state = AssistantState.allCases[(tick / 90) % AssistantState.allCases.count]
            let frame = dynamics.advance(to: Double(tick) / 60, state: state)
            #expect(abs(frame.rotation - previous.rotation) <= fastestSpin / 60 + 1e-9)
            previous = frame
        }
    }

    @Test func profileEasesTowardTheNewState() {
        var dynamics = ReactorDynamics(state: .idle)
        dynamics.advance(to: 0, state: .speaking)
        let early = dynamics.advance(to: 0.05, state: .speaking).profile.glow
        var late = early
        for tick in 2...80 {
            late = dynamics.advance(to: Double(tick) * 0.05, state: .speaking).profile.glow
        }
        let idle = ReactorProfile.profile(for: .idle).glow
        let speaking = ReactorProfile.profile(for: .speaking).glow
        #expect(early > idle && early < speaking)
        #expect(abs(late - speaking) < 0.001)
    }

    @Test func aLongPauseAdvancesOnlyOneSmallStep() {
        var dynamics = ReactorDynamics()
        dynamics.advance(to: 10, state: .idle)
        let frame = dynamics.advance(to: 3600, state: .idle)
        #expect(frame.time <= 0.1 + 1e-9)
    }

    @Test func signalLevelStaysNormalised() {
        for tick in 0..<5000 {
            let level = ReactorDynamics.simulatedLevel(at: Double(tick) * 0.013)
            #expect(level >= 0 && level <= 1)
        }
    }
}
