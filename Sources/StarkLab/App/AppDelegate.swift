import AppKit
import StarkLabCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let voiceSignal = VoiceSignal()
    private let clapListener = ClapListener()
    private let autoPlayer = MusicAutoPlayer()
    private let profilePicker = NetflixProfilePicker()
    private let routineStore = RoutineStore()
    private let fileFolder = FileFolder()
    private let timerStore = TimerStore()
    private let loginItem = LoginItem()
    private let stageStyle = StageStyle()
    private let chatGPT = ChatGPTAccount()
    private let controlPrompter = ControlPrompter()
    private var menuBarItem: MenuBarItem?
    private var timerAlerts: TimerAlerts?
    private let talkShortcut = GlobalTalkShortcut()
    private lazy var speechOutput = SystemSpeechOutput(signal: voiceSignal)
    private lazy var speechInput = SystemSpeechInput(signal: voiceSignal)
    private lazy var session = AssistantSession(
        // Commands are matched first; anything else goes to the on-device model, or to ChatGPT
        // when the user has signed in and chosen it.
        responder: CommandResponder(
            opener: WorkspaceApplicationOpener(),
            performer: ActionPerformer(system: MacSystemControl(autoPlayer: autoPlayer, profilePicker: profilePicker, fileFolder: fileFolder, timerStore: timerStore)),
            installed: { ApplicationScanner.standard.scan() },
            routines: { [routineStore] in await routineStore.routines },
            // Fixed rules pick the on-device model or ChatGPT for each question.
            fallback: RoutingResponder(
                apple: ModelResponder(model: AppleLanguageModel(), throwsWhenUnavailable: true),
                chatGPT: SelectingResponder(
                    first: ModelResponder(
                        model: ChatGPTModel(connection: chatGPT),
                        instructions: { ModelResponder.chatGPTInstructions(on: $0) },
                        historyBudget: 24_000, throwsWhenUnavailable: true),
                    // Only with the control switch on is the model offered any way to act.
                    second: ControlResponder(
                        connection: chatGPT, mac: MacScreen(opener: WorkspaceApplicationOpener()),
                        prompts: controlPrompter, installed: { ApplicationScanner.standard.scan() },
                        throwsWhenUnavailable: true),
                    usesSecond: { [chatGPT] in await chatGPT.controlsMac }),
                answersWithChatGPT: { [chatGPT] in await chatGPT.answersWithChatGPT },
                controlsMac: { [chatGPT] in await chatGPT.controlsMac },
                // News, scores and prices: a background Google search, answered on this Mac.
                lookup: LiveLookupResponder(
                    system: MacSystemControl(autoPlayer: autoPlayer, profilePicker: profilePicker, fileFolder: fileFolder, timerStore: timerStore),
                    model: AppleLanguageModel(), progress: controlPrompter)),
            fallbackCanAct: { [chatGPT] in await chatGPT.canControlMac },
            researcher: ResearchResponder(
                system: MacSystemControl(autoPlayer: autoPlayer, profilePicker: profilePicker, fileFolder: fileFolder, timerStore: timerStore),
                model: ChatGPTModel(connection: chatGPT),
                maySummarise: { [chatGPT] in await chatGPT.canControlMac },
                progress: controlPrompter)),
        voice: speechOutput, input: speechInput)
    private lazy var listeningIndicator = ListeningIndicator(session: session, signal: voiceSignal, control: controlPrompter)
    private let intelligence = IntelligenceMonitor()
    private let monitor = SystemMonitor()
    private let displays = DisplayCoordinator()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Started by macOS at login: stay out of the way until asked for.
        let quietStart = LoginItem.launchedAtLogin
        session.listensForFollowUp = UserDefaults.standard.object(forKey: "listenForFollowUp") as? Bool ?? true
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.mainMenu = MainMenu.make(target: self)

        displays.start(
            stage: StageView()
                .environment(session)
                .environment(monitor)
                .environment(intelligence)
                .environment(speechInput)
                .environment(speechOutput)
                .environment(voiceSignal)
                .environment(clapListener)
                .environment(stageStyle)
                .environment(chatGPT)
                .environment(displays.stageActivity),
            control: ControlPanelView()
                .environment(session)
                .environment(displays)
                .environment(intelligence)
                .environment(speechInput)
                .environment(speechOutput)
                .environment(voiceSignal)
                .environment(clapListener)
                .environment(autoPlayer)
                .environment(profilePicker)
                .environment(routineStore)
                .environment(fileFolder)
                .environment(timerStore)
                .environment(talkShortcut)
                .environment(loginItem)
                .environment(stageStyle)
                .environment(chatGPT)
                .environment(displays.controlActivity),
            showWindows: !quietStart)
        monitor.start()
        clapListener.onDoubleClap = { [displays] in displays.bringForward() }
        // Push-to-talk and clap listening take turns with the microphone.
        speechInput.onCaptureChange = { [clapListener] in clapListener.setPaused(.recording, $0) }
        clapListener.start()
        // No claps are needed while STARK is what you're using. The control window doesn't
        // count, so claps can still be tried and tuned there.
        displays.onStageFocusChange = { [clapListener] in clapListener.setPaused(.stageInFront, $0) }
        talkShortcut.onPress = { [weak self] in self?.session.toggleListening() }
        talkShortcut.start()
        listeningIndicator.onOpen = { [displays] in displays.bringForward() }
        listeningIndicator.start()
        timerAlerts = TimerAlerts(store: timerStore) { [weak self] text in self?.session.announce(text) }
        session.onStop = { [timerStore] in timerStore.silence() }
        timerStore.start()
        session.prepare()  // Loads the on-device model so the first answer isn't slow.
        // Helps speech recognition hear routine names.
        speechInput.extraPhrases = { [routineStore, fileFolder] in ["Raaj"] + routineStore.routines.map(\.name) + fileFolder.recognitionPhrases }
        fileFolder.refresh()  // So the file names are known to speech recognition from the start.
        menuBarItem = MenuBarItem(
            session: session, loginItem: loginItem,
            showStage: { [displays] in displays.bringForward() },
            showControl: { [displays] in
                displays.showControlPanel()
                NSApp.activate()
            })
        if !quietStart { NSApp.activate() }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // Permissions may have been changed in System Settings.
        speechInput.refreshAvailability()
        clapListener.userIsPresent()
        autoPlayer.refreshPermission()
        profilePicker.refreshPermission()
        loginItem.refresh()
        intelligence.refresh()
    }

    /// Closing the windows hides STARK instead of quitting it, so timers, the clap
    /// listener and the shortcut keep working. Quit from the menu bar item or with ⌘Q.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { displays.showStage() }
        return true
    }

    // MARK: - Menu actions

    @objc func previewState(_ sender: NSMenuItem) {
        guard let state = sender.representedObject as? String,
              let value = AssistantState(rawValue: state) else { return }
        session.preview(value)
    }

    @objc func talk(_ sender: Any?) { session.toggleListening() }
    @objc func toggle3DReactor(_ sender: Any?) { stageStyle.use3D.toggle() }
    @objc func stopAssistant(_ sender: Any?) { session.stop() }
    @objc func clearConversation(_ sender: Any?) { session.clearConversation() }
    @objc func toggleStageFullScreen(_ sender: Any?) { displays.toggleStageFullScreen() }
    @objc func moveStageToNextDisplay(_ sender: Any?) { displays.moveStageToNextDisplay() }
    @objc func arrangeWindows(_ sender: Any?) { displays.arrange() }
    @objc func showStage(_ sender: Any?) { displays.bringForward() }
    @objc func showControlPanel(_ sender: Any?) {
        displays.showControlPanel()
        NSApp.activate()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(moveStageToNextDisplay) {
            return displays.displays.count > 1
        }
        if menuItem.action == #selector(toggle3DReactor) {
            menuItem.state = stageStyle.use3D ? .on : .off
        }
        if menuItem.action == #selector(previewState) {
            menuItem.state = menuItem.representedObject as? String == session.state.rawValue ? .on : .off
        }
        return true
    }
}
