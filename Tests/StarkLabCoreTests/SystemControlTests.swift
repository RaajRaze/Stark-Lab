import Foundation
import Testing

@testable import StarkLabCore

@Suite struct SystemCommandParsingTests {
    private let parser = CommandParser()

    private func system(_ text: String) -> SystemAction? {
        if case .perform(.system(let action))? = parser.parse(text) { return action }
        return nil
    }

    @Test(arguments: [
        ("turn on dark mode", AppearanceChange.dark), ("Enable dark mode please", .dark), ("dark mode", .dark),
        ("switch to dark mode", .dark), ("go dark", .dark),
        ("turn off dark mode", .light), ("light mode", .light), ("switch to light mode", .light),
        ("toggle dark mode", .toggle), ("could you switch dark mode", .toggle),
    ])
    func readsAppearance(text: String, change: AppearanceChange) {
        #expect(system(text) == .appearance(change))
    }

    @Test(arguments: [
        ("brightness up", BrightnessChange.up), ("make it brighter", .up), ("turn the brightness up", .up),
        ("increase the brightness", .up), ("brighter", .up),
        ("brightness down", .down), ("dim the screen", .down), ("turn down the brightness", .down),
        ("make the screen dimmer", .down),
        ("what's the brightness", .query), ("how bright is the screen", .query),
        ("set the brightness to 50", .set(50)), ("set brightness to 80 percent", .set(80)),
        ("brightness 30", .set(30)), ("set the brightness to 70%", .set(70)),
        ("set the brightness to maximum", .set(100)), ("set the brightness to full", .set(100)),
        ("set the brightness to half", .set(50)), ("set the brightness to fifty", .set(50)),
        ("set the brightness to the lowest", .set(BrightnessLimits.lowestPercent)),
    ])
    func readsBrightness(text: String, change: BrightnessChange) {
        #expect(system(text) == .brightness(change))
    }

    @Test(arguments: ["set the brightness to 150", "set the brightness to banana", "set the brightness to 50.5",
                      "set the brightness to 20 30"])
    func ignoresBrightnessLevelsThatAreNotAPercentage(text: String) {
        #expect(system(text) == nil)
    }

    @Test(arguments: [
        ("turn on do not disturb", true), ("enable do not disturb", true), ("do not disturb on", true),
        ("turn on dnd", true), ("turn off do not disturb", false), ("disable dnd", false),
        ("turn do not disturb off", false),
    ])
    func readsDoNotDisturb(text: String, on: Bool) {
        #expect(system(text) == .focus(on: on))
    }

    @Test func readsTheRest() {
        for text in ["lock the screen", "lock my mac", "Lock the computer"] { #expect(system(text) == .lockScreen) }
        for text in ["turn off the screen", "put the display to sleep"] { #expect(system(text) == .sleepDisplay) }
        for text in ["take a screenshot", "screenshot", "capture the screen"] { #expect(system(text) == .screenshot) }
        for text in ["what's my battery", "how much battery do I have", "battery level", "battery"] {
            #expect(system(text) == .battery)
        }
    }

    @Test(arguments: [
        "how do I turn on dark mode", "don't lock the screen", "what is dark mode", "I like dark mode",
        "tell me about the battery", "my screenshot is blurry", "turn on the lights", "dim the lights",
        "lock the door", "shut down", "restart the mac", "log out", "put the mac to sleep", "sleep",
    ])
    func ignoresSentencesThatOnlyMentionThese(text: String) {
        #expect(system(text) == nil)
    }

    @Test func neverOffersShutdownRestartLogoutOrSleepingTheMac() {
        for text in ["shut down", "shut down the mac", "restart", "restart the mac", "reboot", "log out",
                     "sign out", "put the mac to sleep", "sleep the mac", "go to sleep", "power off"] {
            #expect(parser.parse(text) == nil, "\(text)")
        }
    }

    @Test func openingAnAppNamedLikeASettingIsStillAnApp() {
        #expect(parser.parse("open battery") == .openApplication(names: ["battery"]))
    }
}

@Suite struct BatteryStatusTests {
    @Test func readsADischargingBatteryWithAnEstimate() throws {
        let text = "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=4653155)\t82%; discharging; 4:12 remaining present: true"
        let status = try #require(BatteryStatus.parse(text))
        #expect(status == BatteryStatus(percent: 82, state: .discharging, minutesRemaining: 252))
        #expect(status.spoken == "Battery is at 82 percent, with about 4 hours 12 minutes left.")
    }

    @Test func readsACharger() throws {
        let charging = try #require(BatteryStatus.parse(
            "Now drawing from 'AC Power'\n -InternalBattery-0 (id=1)\t45%; charging; 1:30 remaining present: true"))
        #expect(charging.state == .charging)
        #expect(charging.spoken == "Battery is at 45 percent and charging, about 1 hour 30 minutes until full.")

        let full = try #require(BatteryStatus.parse(
            "Now drawing from 'AC Power'\n -InternalBattery-0 (id=1)\t100%; charged; 0:00 remaining present: true"))
        #expect(full.state == .charged)
        #expect(full.spoken == "Battery is at 100 percent and fully charged.")

        let held = try #require(BatteryStatus.parse(
            "Now drawing from 'AC Power'\n -InternalBattery-0 (id=1)\t80%; AC attached; not charging present: true"))
        #expect(held.state == .pluggedIn)
        #expect(held.spoken == "Battery is at 80 percent, plugged in and not charging.")
    }

    @Test func copesWithNoEstimate() throws {
        let status = try #require(BatteryStatus.parse(
            "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1)\t61%; discharging; (no estimate) present: true"))
        #expect(status == BatteryStatus(percent: 61, state: .discharging, minutesRemaining: nil))
        #expect(status.spoken == "Battery is at 61 percent and not charging.")
    }

    @Test func aMacWithNoBatteryHasNoStatus() {
        #expect(BatteryStatus.parse("Now drawing from 'AC Power'\n") == nil)
        #expect(BatteryStatus.parse("") == nil)
    }
}

/// A Mac the test can inspect and make misbehave.
private actor FakeMac: SystemControl {
    var dark = false
    var darkStuck = false
    var level: Double?
    var brightnessStuck = false
    var batteryStatus: BatteryStatus?
    var shortcuts: [String] = []
    var screenshotFailure: ActionError?

    private(set) var ranShortcuts: [String] = []
    private(set) var locks = 0
    private(set) var displaySleeps = 0
    private(set) var brightnessSets: [Double] = []
    private(set) var scriptsRun: [AutomationScript] = []

    init(dark: Bool = false, level: Double? = 0.5, darkStuck: Bool = false, brightnessStuck: Bool = false,
         battery: BatteryStatus? = nil, shortcuts: [String] = []) {
        self.dark = dark
        self.level = level
        self.darkStuck = darkStuck
        self.brightnessStuck = brightnessStuck
        self.batteryStatus = battery
        self.shortcuts = shortcuts
    }

    func run(_ script: AutomationScript, arguments: [String]) async throws -> String {
        scriptsRun.append(script)
        switch script {
        case .darkModeGet: return dark ? "true" : "false"
        case .darkModeSet:
            if !darkStuck { dark = arguments.first == "true" }
            return ""
        case .lockScreen: locks += 1; return ""
        default: return ""
        }
    }

    func brightness() async throws -> Double? { level }
    func setBrightness(_ value: Double) async throws {
        brightnessSets.append(value)
        if !brightnessStuck { level = value }
    }
    func sleepDisplay() async throws { displaySleeps += 1 }
    func takeScreenshot() async throws -> String {
        if let screenshotFailure { throw screenshotFailure }
        return "STARK Screenshot 2026-12-02 at 14.05.00.png"
    }
    func battery() async throws -> BatteryStatus? { batteryStatus }
    func shortcutNames() async throws -> [String] { shortcuts }
    func runShortcut(named name: String) async throws { ranShortcuts.append(name) }

    func open(_ url: URL, using application: InstalledApplication?) async throws {}
    func songSearchResults(from url: URL) async throws -> Data { Data() }
    func autoPlay(songTitled title: String) async throws -> AutoPlayAttempt { .off }
    func chooseNetflixProfile(named name: String) async throws -> ProfileChoice { .off }
}

private func perform(_ action: SystemAction, on mac: FakeMac) async throws -> String {
    try await ActionPerformer(system: mac).perform(.system(action), catalog: ApplicationCatalog(applications: []))
}

@Suite struct SystemPerformingTests {
    @Test func switchesDarkModeAndReportsWhatMacOSNowSays() async throws {
        let mac = FakeMac(dark: false)
        #expect(try await perform(.appearance(.dark), on: mac) == "Dark mode is on.")
        #expect(await mac.dark)
        #expect(try await perform(.appearance(.light), on: mac) == "Light mode is on.")
        #expect(!(await mac.dark))
    }

    @Test func doesNothingWhenAlreadyInThatMode() async throws {
        let mac = FakeMac(dark: true)
        #expect(try await perform(.appearance(.dark), on: mac) == "Dark mode is already on.")
        #expect(!(await mac.scriptsRun.contains(.darkModeSet)))
    }

    @Test func togglesDarkMode() async throws {
        let mac = FakeMac(dark: true)
        #expect(try await perform(.appearance(.toggle), on: mac) == "Light mode is on.")
        #expect(try await perform(.appearance(.toggle), on: mac) == "Dark mode is on.")
    }

    @Test func doesNotClaimSuccessWhenDarkModeDidNotChange() async throws {
        let mac = FakeMac(dark: false, darkStuck: true)
        let reply = try await perform(.appearance(.dark), on: mac)
        #expect(reply == "I asked for dark mode, but macOS says it's still light.")
    }

    @Test func movesBrightnessInStepsAndReportsTheRealLevel() async throws {
        let mac = FakeMac(level: 0.5)
        #expect(try await perform(.brightness(.up), on: mac) == "Brightness is 60 percent.")
        #expect(try await perform(.brightness(.down), on: mac) == "Brightness is 50 percent.")
        #expect(try await perform(.brightness(.query), on: mac) == "Brightness is 50 percent.")
    }

    @Test func setsBrightnessToAPercentage() async throws {
        let mac = FakeMac(level: 0.5)
        #expect(try await perform(.brightness(.set(80)), on: mac) == "Brightness is 80 percent.")
        #expect(try await perform(.brightness(.set(100)), on: mac) == "Brightness is 100 percent.")
        #expect(try await perform(.brightness(.up), on: mac) == "Brightness is already at the maximum.")
    }

    @Test func neverMakesTheScreenTooDarkToSee() async throws {
        let mac = FakeMac(level: 0.5)
        let reply = try await perform(.brightness(.set(0)), on: mac)
        #expect(reply == "Brightness is 5 percent. That is the lowest I'll set, so the screen stays readable.")
        let sets = await mac.brightnessSets
        #expect(sets.allSatisfy { $0 >= Double(BrightnessLimits.lowestPercent) / 100 })
        #expect(try await perform(.brightness(.down), on: mac)
            == "Brightness is already as low as I'll set it, 5 percent.")
        #expect(await mac.brightnessSets.count == 1)  // The second request set nothing.
    }

    @Test func stepsStopAtTheLimitsRatherThanOvershooting() async throws {
        let high = FakeMac(level: 0.95)
        #expect(try await perform(.brightness(.up), on: high) == "Brightness is 100 percent.")
        let low = FakeMac(level: 0.12)
        #expect(try await perform(.brightness(.down), on: low) == "Brightness is 5 percent.")
    }

    @Test func doesNotClaimSuccessWhenBrightnessDidNotChange() async throws {
        let mac = FakeMac(level: 0.5, brightnessStuck: true)
        let reply = try await perform(.brightness(.set(90)), on: mac)
        #expect(reply == "I asked for 90 percent, but the screen is at 50 percent.")
    }

    @Test func saysWhenBrightnessCannotBeRead() async throws {
        let mac = FakeMac(level: nil)
        #expect(try await perform(.brightness(.up), on: mac).hasPrefix("I can't read the brightness here."))
        #expect(await mac.brightnessSets.isEmpty)
    }

    @Test func runsTheDoNotDisturbShortcutsWhenTheyExist() async throws {
        let mac = FakeMac(shortcuts: ["Something Else", "do not disturb on", "Do Not Disturb Off"])
        #expect(try await perform(.focus(on: true), on: mac) == "Do Not Disturb is on.")
        #expect(try await perform(.focus(on: false), on: mac) == "Do Not Disturb is off.")
        #expect(await mac.ranShortcuts == ["do not disturb on", "Do Not Disturb Off"])
    }

    @Test func explainsHowToSetUpDoNotDisturbWhenTheShortcutsAreMissing() async throws {
        let mac = FakeMac(shortcuts: ["Something Else"])
        let reply = try await perform(.focus(on: true), on: mac)
        #expect(reply.contains("“Do Not Disturb On” and “Do Not Disturb Off”"))
        #expect(reply.contains("Set Focus"))
        #expect(await mac.ranShortcuts.isEmpty)
    }

    @Test func locksSleepsAndPhotographsTheScreen() async throws {
        let mac = FakeMac()
        #expect(try await perform(.lockScreen, on: mac) == "Locking the screen.")
        #expect(await mac.locks == 1)
        #expect(try await perform(.sleepDisplay, on: mac) == "Putting the display to sleep.")
        #expect(await mac.displaySleeps == 1)
        #expect(try await perform(.screenshot, on: mac)
            == "Saved a screenshot to your Desktop, called STARK Screenshot 2026-12-02 at 14.05.00.png.")
    }

    @Test func doesNotClaimASavedScreenshotWhenItFailed() async {
        let mac = FakeMac()
        await mac.failScreenshots(.failed("No permission."))
        await #expect(throws: ActionError.failed("No permission.")) {
            _ = try await perform(.screenshot, on: mac)
        }
    }

    @Test func reportsTheBatteryOrItsAbsence() async throws {
        let withBattery = FakeMac(battery: BatteryStatus(percent: 82, state: .charging, minutesRemaining: nil))
        #expect(try await perform(.battery, on: withBattery) == "Battery is at 82 percent and charging.")
        #expect(try await perform(.battery, on: FakeMac(battery: nil)) == "This Mac has no battery.")
    }

    @Test func aModelReplyNeverChangesASetting() async throws {
        let mac = FakeMac()
        let responder = CommandResponder(
            opener: NoopOpener(), performer: ActionPerformer(system: mac), installed: { [] },
            fallback: EchoModel())
        let reply = try await responder.reply(to: [
            ConversationMessage(role: .user, text: "hello"),
            ConversationMessage(role: .assistant, text: "turn on dark mode"),
        ])
        #expect(reply == "model")
        #expect(await mac.scriptsRun.isEmpty)
        #expect(await mac.locks == 0)
    }
}

extension FakeMac {
    fileprivate func failScreenshots(_ error: ActionError) { screenshotFailure = error }
}

private struct NoopOpener: ApplicationOpening {
    func open(_ application: InstalledApplication) async throws {}
}

private struct EchoModel: AssistantResponder {
    func reply(to history: [ConversationMessage]) async throws -> String { "model" }
}
