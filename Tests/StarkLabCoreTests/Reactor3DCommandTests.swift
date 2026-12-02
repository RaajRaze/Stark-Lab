import Foundation
import Testing

@testable import StarkLabCore

@Suite struct Reactor3DCommandTests {
    @Test func everyStateHasTheNameThePageExpects() {
        // The page (Reactor3D/src/params.js) knows exactly these four.
        #expect(Set(AssistantState.allCases.map(\.rawValue)) == ["idle", "listening", "thinking", "speaking"])
        for state in AssistantState.allCases {
            #expect(Reactor3DCommand.state(state).script == "STARK.setState(\"\(state.rawValue)\")")
        }
    }

    @Test func eachCommandIsAFixedLine() {
        #expect(Reactor3DCommand.level(0.5).script == "STARK.setLevel(0.500)")
        #expect(Reactor3DCommand.level(nil).script == "STARK.clearLevel()")
        #expect(Reactor3DCommand.pulse(1).script == "STARK.pulse(1.000)")
        #expect(Reactor3DCommand.active(true).script == "STARK.setActive(true)")
        #expect(Reactor3DCommand.active(false).script == "STARK.setActive(false)")
    }

    @Test(arguments: [Double.nan, .infinity, -.infinity, -3, 7, 1e300, -1e300, 0.4444444, .leastNonzeroMagnitude])
    func numbersAreAlwaysSafe(value: Double) {
        for command in [Reactor3DCommand.level(value), .pulse(value)] {
            #expect(Reactor3DCommand.isAllowed(command.script), "\(command.script)")
        }
    }

    @Test func numbersUseAPointWhateverTheMacsLanguage() {
        // A Mac set to German or French would write 0,5 with String(describing:); this never does.
        #expect(Reactor3DCommand.number(0.5) == "0.500")
        #expect(!Reactor3DCommand.number(0.25).contains(","))
    }

    @Test func everyLineItMakesIsAllowed() {
        var commands: [Reactor3DCommand] = AssistantState.allCases.map { .state($0) }
        commands += [.level(nil), .level(0), .level(1), .level(0.123), .pulse(0.7), .active(true), .active(false)]
        for command in commands { #expect(Reactor3DCommand.isAllowed(command.script), "\(command.script)") }
    }

    @Test(arguments: [
        "alert(1)", "STARK.setState(\"idle\"); alert(1)", "STARK.setState(\"x\")", "STARK.setLevel(1; alert(1))",
        "STARK.setLevel(\"0.5\")", "STARK.setLevel(5)", "STARK.setActive(1)", "STARK.setState('idle')",
        "document.title", "STARK.setState(\"idle\")\nalert(1)", "", "STARK.setLevel(0.5)//",
    ])
    func anythingElseIsRefused(script: String) {
        #expect(!Reactor3DCommand.isAllowed(script))
    }
}
