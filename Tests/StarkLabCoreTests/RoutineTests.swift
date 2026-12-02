import Foundation
import Testing

@testable import StarkLabCore

private let study = Routine(name: "Study mode", steps: ["set volume to 30", "open Notes"])
private let apps = sampleApplications + [
    InstalledApplication(name: "Notes", url: URL(filePath: "/Applications/Notes.app"))
]
private let catalog = ApplicationCatalog(applications: apps)

private func problems(_ name: String, _ steps: [String], others: [Routine] = []) -> [String] {
    RoutineRules.problems(in: Routine(name: name, steps: steps), others: others, catalog: catalog)
}

@Suite struct RoutineRulesTests {
    @Test(arguments: [
        "study mode", "Study Mode.", "start study mode", "run my study mode", "activate study mode",
        "turn on study mode", "begin the study mode routine", "Hey Stark, can you start study mode please?",
        "study mode routine",
    ])
    func theWholeNameRunsTheRoutine(sentence: String) {
        #expect(RoutineRules.match(sentence, in: [study]) == study)
    }

    @Test(arguments: [
        "don't start study mode", "what is study mode", "stop study mode", "study", "start study",
        "start study mode and delete everything", "how do I start study mode", "",
    ])
    func anythingElseDoesNot(sentence: String) {
        #expect(RoutineRules.match(sentence, in: [study]) == nil)
    }

    @Test func theStarterRoutineIsValid() {
        for routine in Routine.starters {
            #expect(RoutineRules.problems(in: routine, others: [], catalog: catalog).isEmpty)
        }
    }

    @Test func acceptsEverySortOfBuiltInCommand() {
        let steps = [
            "open Notes", "open Safari and search for owls", "play my Focus playlist", "volume up",
            "make a note started studying", "remind me in 25 minutes to take a break",
            "run shortcut Study Mode", "go to wikipedia.org", "open YouTube", "search for tides",
        ]
        #expect(problems("Everything", steps).isEmpty)
    }

    @Test func acceptsWellKnownSites() {
        #expect(problems("Movies", ["open Google Chrome and go to Netflix", "open Netflix"]).isEmpty)
    }

    @Test(arguments: [
        ("delete my files", "doesn't know this command"),
        ("why is the sky blue", "doesn't know this command"),
        ("open Photoshop", "no installed app"),
        ("open utility", "more than one app"),
        ("open Notes and delete everything", "can't do that in this app"),
        ("open Photoshop and play music", "no installed app"),
    ])
    func rejectsAStepItCannotRun(step: String, reason: String) {
        let found = problems("Test", [step])
        #expect(found.count == 1 && found[0].contains(step) && found[0].contains(reason))
    }

    @Test func aRoutineCannotContainAnotherRoutine() {
        #expect(!problems("Evening", ["start study mode"], others: [study]).isEmpty)
    }

    @Test(arguments: ["pause", "mute", "open Safari", "play a song", "volume up", "skip", "next"])
    func aNameCannotTakeOverABuiltInCommand(name: String) {
        #expect(problems(name, ["open Notes"]).contains { $0.contains("clashes") })
    }

    @Test func aNameCannotTakeOverACommandAfterAStartWord() {
        // "run shortcut x" is a built-in command.
        #expect(problems("shortcut x", ["open Notes"]).contains { $0.contains("clashes") })
    }

    @Test func namesMustBeUniqueButARoutineCanKeepItsOwn() {
        #expect(problems("STUDY MODE", ["open Notes"], others: [study]).contains { $0.contains("Another") })
        #expect(problems("start study mode", ["open Notes"], others: [study]).contains { $0.contains("Another") })
        #expect(RoutineRules.problems(in: study, others: [study], catalog: catalog).isEmpty)
    }

    @Test(arguments: ["", "   ", "123", "!!!", String(repeating: "a", count: 41)])
    func rejectsAPoorName(name: String) {
        #expect(!problems(name, ["open Notes"]).isEmpty)
    }

    @Test func limitsTheNumberOfSteps() {
        #expect(!problems("Empty", []).isEmpty)
        #expect(problems("Ten", Array(repeating: "volume up", count: 10)).isEmpty)
        #expect(!problems("Eleven", Array(repeating: "volume up", count: 11)).isEmpty)
    }

    @Test func readsOneStepPerLine() {
        #expect(Routine.steps(from: "  open Notes \n\n volume up\n   \n") == ["open Notes", "volume up"])
    }

    @Test func survivesBeingSaved() throws {
        let data = try JSONEncoder().encode([study])
        #expect(try JSONDecoder().decode([Routine].self, from: data) == [study])
    }
}

/// Records what happened, in order.
private actor Recorder: SystemControl, ApplicationOpening {
    private(set) var events: [String] = []
    private let failScripts: Bool

    init(failScripts: Bool = false) { self.failScripts = failScripts }

    func open(_ application: InstalledApplication) async throws { events.append("app \(application.name)") }
    func run(_ script: AutomationScript, arguments: [String]) async throws -> String {
        if failScripts { throw ActionError.failed("No permission.") }
        events.append("script \(script.rawValue) \(arguments.joined(separator: ","))")
        return ""
    }
    func open(_ url: URL, using application: InstalledApplication?) async throws { events.append("link") }
    func songSearchResults(from url: URL) async throws -> Data { Data() }
    func autoPlay(songTitled title: String) async throws -> AutoPlayAttempt { .off }
    func chooseNetflixProfile(named name: String) async throws -> ProfileChoice { events.append("profile \(name)"); return .selected }
    func shortcutNames() async throws -> [String] { [] }
    func runShortcut(named name: String) async throws {}
}

private struct Fallback: AssistantResponder {
    var text = "fallback"
    func reply(to history: [ConversationMessage]) async throws -> String { text }
}

@Suite struct RoutineRunningTests {
    private func responder(
        _ recorder: Recorder, routines: [Routine] = [study], fallback: Fallback = Fallback()
    ) -> CommandResponder {
        CommandResponder(
            opener: recorder, performer: ActionPerformer(system: recorder), installed: { apps },
            routines: { routines }, fallback: fallback)
    }

    private func say(
        _ text: String, to responder: CommandResponder, role: ConversationMessage.Role = .user
    ) async throws -> String {
        try await responder.reply(to: [ConversationMessage(role: role, text: text)])
    }

    @Test func runsEveryStepInOrderAndReportsEach() async throws {
        let recorder = Recorder()
        let reply = try await say("start study mode", to: responder(recorder))
        #expect(reply == "Study mode: Volume set to 30 percent. Opened Notes.")
        #expect(await recorder.events == ["script volumeSet 30", "app Notes"])
    }

    @Test func aFailedStepIsReportedAndTheRestStillRun() async throws {
        let recorder = Recorder(failScripts: true)
        let reply = try await say("study mode", to: responder(recorder))
        #expect(reply == "Study mode: “set volume to 30” failed: No permission. Opened Notes.")
        #expect(!reply.contains("Volume set"))
        #expect(await recorder.events == ["app Notes"])
    }

    /// A saved step that has since become invalid must not reach the model.
    @Test func skipsAStepThatIsNotACommand() async throws {
        let recorder = Recorder()
        let broken = Routine(name: "Broken", steps: ["start study mode", "open Notes"])
        let reply = try await say("broken", to: responder(recorder, routines: [study, broken]))
        #expect(reply.contains("I skipped “start study mode”"))
        #expect(await recorder.events == ["app Notes"])
    }

    @Test(arguments: [ConversationMessage.Role.assistant, .system])
    func onlyTheUserCanStartARoutine(role: ConversationMessage.Role) async throws {
        let recorder = Recorder()
        #expect(try await say("study mode", to: responder(recorder), role: role) == "fallback")
        #expect(await recorder.events.isEmpty)
    }

    @MainActor
    @Test func aModelReplyNamingARoutineDoesNothing() async throws {
        let recorder = Recorder()
        let session = AssistantSession(
            responder: responder(recorder, fallback: Fallback(text: "start study mode")),
            voice: TimedSpeechOutput(duration: { _ in .zero }))
        session.send("say something")
        await session.waitUntilSettled()
        session.send("thanks")
        await session.waitUntilSettled()
        #expect(await recorder.events.isEmpty)
    }

    @Test func stoppingEndsTheRoutineBetweenSteps() async throws {
        let recorder = Recorder()
        let gate = CancellingOpener()
        let responder = CommandResponder(
            opener: gate, performer: ActionPerformer(system: recorder), installed: { apps },
            routines: { [Routine(name: "Two", steps: ["open Notes", "volume up"])] })
        let task = Task { try await responder.reply(to: [ConversationMessage(role: .user, text: "two")]) }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await recorder.events.isEmpty)
    }

    @Test func withNoRoutinesTheNameIsOrdinaryChat() async throws {
        #expect(try await say("study mode", to: responder(Recorder(), routines: [])) == "fallback")
    }
}

/// Behaves as if Stop was pressed while the first step was running.
private struct CancellingOpener: ApplicationOpening {
    func open(_ application: InstalledApplication) async throws {
        withUnsafeCurrentTask { $0?.cancel() }
    }
}
