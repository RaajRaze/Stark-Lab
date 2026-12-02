import Foundation
import Testing

@testable import StarkLabCore

@Suite struct DurationParserTests {
    private func seconds(_ text: String) -> Int? {
        DurationParser.first(in: Words(text).lower)?.seconds
    }

    @Test(arguments: [
        ("10 minutes", 600), ("a minute", 60), ("an hour", 3600), ("90 seconds", 90), ("ninety seconds", 90),
        ("1 hour 30 minutes", 5400), ("1 hour and 30 minutes", 5400), ("an hour and a half", 5400),
        ("2 and a half hours", 9000), ("half an hour", 1800), ("quarter of an hour", 900), ("half a minute", 30),
        ("twenty five minutes", 1500), ("twenty-five minutes", 1500), ("1.5 hours", 5400), ("45 secs", 45),
        ("five mins", 300), ("2 hrs", 7200),
    ])
    func readsLengthsOfTime(text: String, expected: Int) {
        #expect(seconds(text) == expected)
    }

    @Test(arguments: ["pasta", "10", "banana minutes", "hello", ""])
    func ignoresWordsThatAreNotALength(text: String) {
        #expect(seconds(text) == nil)
    }

    @Test func reportsWhichWordsWereTheDuration() throws {
        let words = Words("set a timer for 10 minutes for pasta").lower
        let found = try #require(DurationParser.first(in: words))
        #expect(Array(words[found.range]) == ["10", "minutes"])
    }
}

@Suite struct TimerParsingTests {
    private let parser = CommandParser()

    private func action(_ text: String) -> TimerAction? {
        if case .perform(.timer(let action))? = parser.parse(text) { return action }
        return nil
    }

    @Test(arguments: [
        ("set a timer for 10 minutes", 600, nil as String?),
        ("Set a timer for ten minutes.", 600, nil),
        ("start a timer for an hour and a half", 5400, nil),
        ("set a 5 minute timer", 300, nil),
        ("set a ten minute timer please", 600, nil),
        ("timer for 90 seconds", 90, nil),
        ("set a timer for 2 hours 30 minutes", 9000, nil),
        ("set a timer for half an hour", 1800, nil),
        ("set a timer for 10", 600, nil),
        ("set a timer for 10 minutes for pasta", 600, "pasta"),
        ("set a 10 minute timer for the pasta", 600, "pasta"),
        ("set a timer called tea for 3 minutes", 180, "tea"),
        ("could you set a timer for twenty five minutes", 1500, nil),
        ("create a countdown for 20 minutes", 1200, nil),
    ])
    func readsTimers(text: String, seconds: Int, label: String?) {
        #expect(action(text) == .start(seconds: seconds, label: label))
    }

    @Test func aTimerWithNoLengthAsksForOne() {
        #expect(action("set a timer") == .needsDuration)
        #expect(action("timer") == .needsDuration)
        #expect(action("start a timer for pasta") == .needsDuration)
    }

    @Test(arguments: [
        ("set an alarm for 7 am", ReminderTime.clock(hour: 7, minute: 0, isAfternoon: false, tomorrow: false)),
        ("wake me up at 6:30 pm", .clock(hour: 6, minute: 30, isAfternoon: true, tomorrow: false)),
        ("wake me at 6 30 am", .clock(hour: 6, minute: 30, isAfternoon: false, tomorrow: false)),
        ("set an alarm for 7", .clock(hour: 7, minute: 0, isAfternoon: nil, tomorrow: false)),
        ("set an alarm for 7 am tomorrow", .clock(hour: 7, minute: 0, isAfternoon: false, tomorrow: true)),
        ("set an alarm for tomorrow at 9", .clock(hour: 9, minute: 0, isAfternoon: nil, tomorrow: true)),
        ("set an alarm in 30 minutes", .after(seconds: 1800)),
        ("set an alarm at 5:15 p.m.", .clock(hour: 5, minute: 15, isAfternoon: true, tomorrow: false)),
    ])
    func readsAlarms(text: String, time: ReminderTime) {
        #expect(action(text) == .alarm(time, label: nil))
    }

    @Test func readsAnAlarmsName() {
        #expect(action("set an alarm for 7 am called gym")
            == .alarm(.clock(hour: 7, minute: 0, isAfternoon: false, tomorrow: false), label: "gym"))
    }

    @Test func anAlarmWithNoTimeAsksForOne() {
        #expect(action("set an alarm") == .needsAlarmTime)
        #expect(action("set an alarm for later") == .needsAlarmTime)
    }

    @Test(arguments: [
        ("cancel the timer", StarkTimer.Kind.timer, nil as String?, false),
        ("cancel my alarm", .alarm, nil, false),
        ("cancel all timers", .timer, nil, true),
        ("delete every alarm", .alarm, nil, true),
        ("cancel the pasta timer", .timer, "pasta", false),
        ("cancel my timers", .timer, nil, true),
        ("remove the gym alarm", .alarm, "gym", false),
    ])
    func readsCancellations(text: String, kind: StarkTimer.Kind, label: String?, all: Bool) {
        #expect(action(text) == .cancel(kind: kind, label: label, all: all))
    }

    @Test(arguments: [
        "how long is left on my timer", "how much time is left", "what timers do I have", "list my timers",
        "show my alarms", "do I have any timers", "how long until my alarm", "any timers running",
        "time left",
    ])
    func readsQuestionsAboutTimers(text: String) {
        #expect(action(text) == .list)
    }

    @Test(arguments: ["stop", "Stop the alarm", "silence", "dismiss the timer", "turn off the alarm"])
    func readsStopping(text: String) {
        #expect(action(text) == .silence)
    }

    @Test(arguments: [
        "what is a timer", "I set a timer yesterday", "remind me to set a timer in 5 minutes",
        "don't set a timer", "how do I set an alarm", "tell me about alarms", "the timer is broken",
        "stop talking about it please",
    ])
    func ignoresSentencesThatOnlyMentionTimers(text: String) {
        #expect(action(text) == nil)
    }

    @Test func openingTheTimerAppStaysAnAppRequest() {
        #expect(parser.parse("open timer") == .openApplication(names: ["timer"]))
    }
}

// MARK: - Carrying them out

private actor TimerSystem: SystemControl {
    private(set) var timers: [StarkTimer] = []
    private(set) var silenced = 0
    private let ringing: Bool
    private let failure: ActionError?

    init(timers: [StarkTimer] = [], ringing: Bool = false, failure: ActionError? = nil) {
        self.timers = timers
        self.ringing = ringing
        self.failure = failure
    }

    func addTimer(kind: StarkTimer.Kind, label: String?, fireDate: Date) async throws -> StarkTimer {
        if let failure { throw failure }
        let timer = StarkTimer(kind: kind, label: label, fireDate: fireDate)
        timers.append(timer)
        return timer
    }
    func activeTimers() async -> [StarkTimer] { timers.sorted { $0.fireDate < $1.fireDate } }
    func cancelTimers(ids: [UUID]) async { timers.removeAll { ids.contains($0.id) } }
    func silenceAlerts() async -> Bool { silenced += 1; return ringing }

    func run(_ script: AutomationScript, arguments: [String]) async throws -> String { "" }
    func open(_ url: URL, using application: InstalledApplication?) async throws {}
    func songSearchResults(from url: URL) async throws -> Data { Data() }
    func autoPlay(songTitled title: String) async throws -> AutoPlayAttempt { .off }
    func chooseNetflixProfile(named name: String) async throws -> ProfileChoice { .off }
    func shortcutNames() async throws -> [String] { [] }
    func runShortcut(named name: String) async throws {}
}

private let calendar = Calendar.current
/// Wednesday 2 December 2026, 2:05 pm.
private let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 14, minute: 5))!

private func perform(_ action: TimerAction, on system: TimerSystem) async throws -> String {
    try await ActionPerformer(system: system, now: { now })
        .perform(.timer(action), catalog: ApplicationCatalog(applications: []))
}

@Suite struct TimerPerformingTests {
    @Test func startsATimerAndSaysSoOnlyAfterwards() async throws {
        let system = TimerSystem()
        let reply = try await perform(.start(seconds: 600, label: nil), on: system)
        #expect(reply == "Timer set for 10 minutes.")
        let timers = await system.timers
        #expect(timers.count == 1)
        #expect(timers[0].kind == .timer)
        #expect(timers[0].fireDate == now.addingTimeInterval(600))
    }

    @Test func namesATimerAfterItsLabel() async throws {
        let reply = try await perform(.start(seconds: 5400, label: "pasta"), on: TimerSystem())
        #expect(reply == "Pasta timer set for 1 hour 30 minutes.")
    }

    @Test func doesNotClaimSuccessWhenStartingFails() async {
        let system = TimerSystem(failure: .failed("No room."))
        await #expect(throws: ActionError.failed("No room.")) {
            _ = try await perform(.start(seconds: 60, label: nil), on: system)
        }
    }

    @Test func refusesTimersThatAreTooShortOrTooLong() async throws {
        let system = TimerSystem()
        for seconds in [0, -5, 86_401] {
            #expect(try await perform(.start(seconds: seconds, label: nil), on: system).hasPrefix("Timers can run from one second"))
        }
        #expect(await system.timers.isEmpty)
        #expect(try await perform(.start(seconds: 86_400, label: nil), on: system) == "Timer set for 24 hours.")
    }

    @Test func setsAnAlarmForTheNextTimeThatClockReadingComes() async throws {
        let system = TimerSystem()
        let morning = try await perform(.alarm(.clock(hour: 7, minute: 0, isAfternoon: false, tomorrow: false), label: nil), on: system)
        #expect(morning == "Alarm set for 7:00 am tomorrow.")
        let evening = try await perform(.alarm(.clock(hour: 6, minute: 30, isAfternoon: true, tomorrow: false), label: "gym"), on: system)
        #expect(evening == "Gym alarm set for 6:30 pm today.")
        // No am or pm: the next 7 o'clock, which is this evening.
        let either = try await perform(.alarm(.clock(hour: 7, minute: 0, isAfternoon: nil, tomorrow: false), label: nil), on: system)
        #expect(either == "Alarm set for 7:00 pm today.")
        #expect(await system.timers.count == 3)
        #expect(await system.timers.allSatisfy { $0.kind == .alarm })
    }

    @Test func analarmInAWhileGivesTheClockTime() async throws {
        let reply = try await perform(.alarm(.after(seconds: 1800), label: nil), on: TimerSystem())
        #expect(reply == "Alarm set for 2:35 pm today.")
    }

    @Test func asksForMissingDetails() async throws {
        let system = TimerSystem()
        #expect(try await perform(.needsDuration, on: system).hasPrefix("How long should the timer run?"))
        #expect(try await perform(.needsAlarmTime, on: system).hasPrefix("What time should the alarm go off?"))
        #expect(await system.timers.isEmpty)
    }

    @Test func listsWhatIsRunning() async throws {
        let system = TimerSystem(timers: [
            StarkTimer(kind: .alarm, label: nil, fireDate: calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 7))!),
            StarkTimer(kind: .timer, label: "pasta", fireDate: now.addingTimeInterval(270)),
        ])
        #expect(try await perform(.list, on: system)
            == "You have 2: Pasta timer, 4 minutes 30 seconds left. Alarm for 7:00 am tomorrow.")
        #expect(try await perform(.list, on: TimerSystem()) == "You have no timers or alarms running.")
    }

    @Test func cancelsTheOnlyTimerWithoutBeingTold() async throws {
        let system = TimerSystem(timers: [StarkTimer(kind: .timer, label: nil, fireDate: now.addingTimeInterval(600))])
        let reply = try await perform(.cancel(kind: .timer, label: nil, all: false), on: system)
        #expect(reply == "Cancelled the timer.")
        #expect(await system.timers.isEmpty)
    }

    @Test func asksWhichOneWhenSeveralAreRunning() async throws {
        let system = TimerSystem(timers: [
            StarkTimer(kind: .timer, label: "pasta", fireDate: now.addingTimeInterval(600)),
            StarkTimer(kind: .timer, label: "tea", fireDate: now.addingTimeInterval(180)),
        ])
        let reply = try await perform(.cancel(kind: .timer, label: nil, all: false), on: system)
        #expect(reply.hasPrefix("You have 2 running:"))
        #expect(await system.timers.count == 2)  // Nothing was cancelled on a guess.
    }

    @Test func cancelsByNameOrAllOfAKind() async throws {
        let alarm = StarkTimer(kind: .alarm, label: nil, fireDate: now.addingTimeInterval(7200))
        let system = TimerSystem(timers: [
            StarkTimer(kind: .timer, label: "pasta", fireDate: now.addingTimeInterval(600)),
            StarkTimer(kind: .timer, label: "tea", fireDate: now.addingTimeInterval(180)),
            alarm,
        ])
        #expect(try await perform(.cancel(kind: .timer, label: "tea", all: false), on: system) == "Cancelled the tea timer.")
        #expect(try await perform(.cancel(kind: .timer, label: "coffee", all: false), on: system)
            == "I couldn't find a timer called “coffee”.")
        #expect(try await perform(.cancel(kind: .timer, label: nil, all: true), on: system) == "Cancelled the pasta timer.")
        #expect(await system.timers == [alarm])  // The alarm was not touched.
        #expect(try await perform(.cancel(kind: .timer, label: nil, all: true), on: system) == "You have no timers running.")
    }

    @Test func silencingReportsWhetherAnythingWasRinging() async throws {
        #expect(try await perform(.silence, on: TimerSystem(ringing: true)) == "Okay.")
        #expect(try await perform(.silence, on: TimerSystem(ringing: false)).hasPrefix("Nothing is ringing."))
    }
}

@Suite struct TimerWordsTests {
    @Test(arguments: [(1, "1 second"), (45, "45 seconds"), (60, "1 minute"), (90, "1 minute 30 seconds"),
                      (600, "10 minutes"), (605, "10 minutes"), (3600, "1 hour"), (3660, "1 hour 1 minute"),
                      (7200, "2 hours"), (86_400, "24 hours")])
    func describesLengths(seconds: Int, text: String) {
        #expect(TimerWords.duration(seconds) == text)
    }

    @Test func formatsTheClockInWords() {
        let midnight = calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 0, minute: 5))!
        let noon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 12, minute: 0))!
        #expect(TimerWords.clock(midnight) == "12:05 am")
        #expect(TimerWords.clock(noon) == "12:00 pm")
        #expect(TimerWords.day(of: midnight, from: now) == "tomorrow")
        #expect(TimerWords.day(of: now.addingTimeInterval(60), from: now) == "today")
    }
}
