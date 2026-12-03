import StarkLabCore
import SwiftUI

/// The companion window for the MacBook screen.
struct ControlPanelView: View {
    @Environment(AssistantSession.self) private var session
    @Environment(DisplayCoordinator.self) private var displays
    @Environment(SystemSpeechInput.self) private var speechInput
    @Environment(SystemSpeechOutput.self) private var speechOutput
    @Environment(ClapListener.self) private var clapListener
    @Environment(MusicAutoPlayer.self) private var autoPlayer
    @Environment(ChatGPTAccount.self) private var chatGPT
    @Environment(NetflixProfilePicker.self) private var profilePicker
    @Environment(GlobalTalkShortcut.self) private var talkShortcut
    @Environment(FileFolder.self) private var fileFolder
    @Environment(TimerStore.self) private var timerStore
    @Environment(LoginItem.self) private var loginItem
    @Environment(StageStyle.self) private var stageStyle
    @Environment(IntelligenceMonitor.self) private var intelligence

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                status
                startupPanel
                aiPanel
                voicePanel
                timersPanel
                weatherPanel
                clapPanel
                autoPlayPanel
                netflixPanel
                filesPanel
                commandPanel
                RoutinesPanel()
                statePanel
                displayPanel
            }
            .padding(16)
        }
        .scrollIndicators(.never)
        .background(
            LinearGradient(colors: [Theme.navy, Theme.background], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    private var status: some View {
        HStack(spacing: 14) {
            ReactorView(state: session.state, framesPerSecond: 20)
                .frame(width: 84, height: 84)
            VStack(alignment: .leading, spacing: 4) {
                Text(session.state.title)
                    .font(Theme.display(18))
                    .tracking(4)
                    .foregroundStyle(Theme.textPrimary)
                Text(session.isPreviewing ? "Animation preview" : session.state.caption)
                    .font(Theme.readout(10.5))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 0)
        }
    }

    private var statePanel: some View {
        HUDPanel(title: "STATE PREVIEW") {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    stateButton(.idle)
                    stateButton(.listening)
                }
                GridRow {
                    stateButton(.thinking)
                    stateButton(.speaking)
                }
            }
        }
    }

    private func stateButton(_ state: AssistantState) -> some View {
        Button {
            session.preview(state)
        } label: {
            Text(state.title).frame(maxWidth: .infinity)
        }
        .buttonStyle(HUDButtonStyle(isSelected: session.state == state))
        .accessibilityAddTraits(session.state == state ? .isSelected : [])
    }

    private var commandPanel: some View {
        HUDPanel(title: "COMMAND INPUT") {
            ComposerView()
            if let last = session.messages.last {
                Text(last.text)
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            note("Try “open Apple Music and play a song”, “search for black holes”, "
                + "“remind me to call mum at 6 pm” or “open Safari”.")
            note(intelligence.status.explanation)
            HStack {
                Spacer(minLength: 8)
                Button("CLEAR", action: session.clearConversation)
                    .buttonStyle(HUDButtonStyle())
                    .disabled(session.messages.isEmpty)
            }
        }
    }

    private var voicePanel: some View {
        @Bindable var speechOutput = speechOutput
        @Bindable var talkShortcut = talkShortcut
        return HUDPanel(title: "VOICE") {
            Button(action: session.toggleListening) {
                Label(session.isRecording ? "SEND  ⌘L" : "TALK  ⌘L",
                      systemImage: session.isRecording ? "mic.fill" : "mic")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(HUDButtonStyle(isSelected: session.isRecording))
            .disabled(!session.canListen)

            if session.isRecording {
                note(session.liveTranscript.isEmpty
                    ? "Speak now. I'll send it when you pause."
                    : "“\(session.liveTranscript)”")
            } else {
                note(voiceHelp)
            }

            Toggle("Keep listening after a reply", isOn: Binding(
                get: { session.listensForFollowUp },
                set: {
                    session.listensForFollowUp = $0
                    UserDefaults.standard.set($0, forKey: "listenForFollowUp")
                }))
                .toggleStyle(.switch)
                .tint(Theme.electricBlue)
            note("After you ask by voice and STARK answers, the microphone opens for about 6 seconds so "
                + "you can reply without pressing Talk. It closes quietly if you say nothing. Typed "
                + "messages, confirmations such as “Opened Safari” and timer alerts never do this.")

            Toggle("Talk from any app (\(GlobalTalkShortcut.label))", isOn: $talkShortcut.isEnabled)
                .toggleStyle(.switch)
                .tint(Theme.electricBlue)
            if case .unavailable(let code) = talkShortcut.status {
                note("macOS wouldn't give STARK \(GlobalTalkShortcut.label) (code \(code)). "
                    + "Another app may be using it.")
            } else if talkShortcut.status == .active {
                note("Press \(GlobalTalkShortcut.label) in any app to start talking, and again to send. "
                    + "STARK stays behind, but a LISTENING badge appears at the top of the screen "
                    + "with your words and a soft sound, and shows THINKING while it works.")
            }

            Toggle("Speak replies aloud", isOn: $speechOutput.isEnabled)
                .toggleStyle(.switch)
                .tint(Theme.electricBlue)
            Picker("Voice", selection: $speechOutput.voiceIdentifier) {
                ForEach(speechOutput.voices, id: \.identifier) { voice in
                    Text("\(voice.name) (\(voice.language))").tag(voice.identifier)
                }
            }
            .disabled(!speechOutput.isEnabled)

            VStack(alignment: .leading, spacing: 4) {
                Text("Speed")
                Slider(value: $speechOutput.rate, in: SystemSpeechOutput.rateRange)
                    .tint(Theme.electricBlue)
                Text("Pitch")
                Slider(value: $speechOutput.pitch, in: SystemSpeechOutput.pitchRange)
                    .tint(Theme.electricBlue)
            }
            .disabled(!speechOutput.isEnabled)

            HStack(spacing: 8) {
                Button("TEST") { Task { await speechOutput.speakSample() } }
                Button("CALM BRITISH") { speechOutput.applyCalmBritishStyle() }
                Button("RESET") { speechOutput.resetStyle() }
            }
            .buttonStyle(HUDButtonStyle())
            .disabled(!speechOutput.isEnabled)
            note("The voice you hear depends on which are installed. Higher-quality versions are free: "
                + "System Settings → Accessibility → Spoken Content → System Voice → Manage Voices, "
                + "choose English (UK) Daniel, then restart STARK LAB and pick it above.")
        }
        .font(Theme.body(12))
        .foregroundStyle(Theme.textPrimary)
    }

    private var startupPanel: some View {
        HUDPanel(title: "STARTUP") {
            Toggle("Open STARK LAB when I log in", isOn: Binding(
                get: { loginItem.isOn }, set: { loginItem.set($0) }))
                .toggleStyle(.switch)
                .tint(Theme.electricBlue)
            switch loginItem.status {
            case .needsApproval:
                note("macOS needs you to approve it. Press the button, then switch STARK LAB on in Login Items.")
                Button("OPEN LOGIN ITEMS") { loginItem.openSystemSettings() }
                    .buttonStyle(HUDButtonStyle())
            case .unavailable:
                note("macOS couldn't find this copy of STARK LAB to start at login. Quit it, open it from where you keep it, and try again.")
            default:
                note("At login STARK starts quietly: no windows. Find it in the menu bar, press "
                    + "\(GlobalTalkShortcut.label) to talk, or click its Dock icon to show it. Closing the "
                    + "windows leaves it running; quit it from the menu bar icon or with ⌘Q.")
            }
            if let problem = loginItem.problem { note(problem) }
        }
        .font(Theme.body(12))
        .foregroundStyle(Theme.textPrimary)
    }

    private var timersPanel: some View {
        HUDPanel(title: "TIMERS AND ALARMS") {
            if timerStore.ringing.isEmpty && timerStore.timers.isEmpty {
                note("None running. Say “set a timer for 10 minutes” or “wake me up at 7 am”.")
            }
            if !timerStore.ringing.isEmpty {
                Button("STOP RINGING") { timerStore.silence() }
                    .buttonStyle(HUDButtonStyle(isSelected: true))
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(timerStore.timers) { timer in
                        HStack {
                            Text(TimerWords.describe(timer, now: context.date))
                                .font(Theme.body(12))
                            Spacer(minLength: 6)
                            Button("CANCEL") { timerStore.cancel(ids: [timer.id]) }
                                .buttonStyle(HUDButtonStyle())
                        }
                    }
                }
            }
            note("Timers and alarms are kept while STARK is open and are remembered if you close it. "
                + "If STARK is closed or the Mac is asleep when one is due, it goes off when you open "
                + "or wake the Mac. Say “stop” to silence one that is ringing.")
        }
        .font(Theme.body(12))
        .foregroundStyle(Theme.textPrimary)
    }

    private var aiPanel: some View {
        @Bindable var chatGPT = chatGPT
        return HUDPanel(title: "AI ANSWERS") {
            switch chatGPT.phase {
            case .signedOut:
                note("Questions are answered by Apple's model on this Mac. You can use your ChatGPT plan "
                    + "instead: your questions and recent conversation are then sent to OpenAI.")
                Button("CONTINUE WITH CHATGPT") { chatGPT.signIn() }
                    .buttonStyle(HUDButtonStyle())
            case .signingIn:
                note("Finish signing in in your browser, then come back here.")
                Button("CANCEL") { chatGPT.cancelSignIn() }
                    .buttonStyle(HUDButtonStyle())
            case .signedIn(let email):
                note("Signed in to ChatGPT" + (email.isEmpty ? "." : " as \(email)."))
                Toggle("Answer with ChatGPT", isOn: $chatGPT.answersWithChatGPT)
                    .toggleStyle(.switch)
                    .tint(Theme.electricBlue)
                note(chatGPT.answersWithChatGPT
                    ? "Using your ChatGPT plan. Questions and recent conversation go to OpenAI. Commands such as timers still work on this Mac."
                    : "Off. Questions are answered on this Mac.")
                if chatGPT.answersWithChatGPT {
                    Toggle("Let STARK control my Mac", isOn: $chatGPT.controlsMac)
                        .toggleStyle(.switch)
                        .tint(Theme.warning)
                    note(chatGPT.controlsMac
                        ? "On. When you ask for something done, what's in the front window goes to OpenAI. STARK asks before sending, deleting or replacing, and never types passwords or payments. For apps it can't read, it may send a picture of that window (Screen Recording permission). ⌃⌥Space or Stop ends a task. Needs Accessibility permission."
                        : "Off. ChatGPT only answers.")
                }
                if chatGPT.showsWelcome {
                    note("You're using your ChatGPT plan. Answers in STARK LAB use it, and you can manage that in your ChatGPT settings.")
                    Button("GOT IT") { chatGPT.dismissWelcome() }
                        .buttonStyle(HUDButtonStyle(isSelected: true))
                }
                if chatGPT.models.isEmpty {
                    Button("LOAD MODELS") { Task { await chatGPT.loadModels() } }
                        .buttonStyle(HUDButtonStyle())
                } else {
                    Picker("Model", selection: $chatGPT.selectedModel) {
                        ForEach(chatGPT.models) { model in
                            Text(model.name).tag(model.id)
                        }
                    }
                }
                if let usage = URL(string: ChatGPTSignIn.usagePage) {
                    Link("Manage usage", destination: usage)
                        .font(Theme.body(11))
                }
                Button("SIGN OUT") { chatGPT.signOut() }
                    .buttonStyle(HUDButtonStyle())
            }
            if let problem = chatGPT.problem { note(problem) }
        }
        .font(Theme.body(12))
        .foregroundStyle(Theme.textPrimary)
        .task { if chatGPT.isSignedIn && chatGPT.models.isEmpty { await chatGPT.loadModels() } }
    }

    private var weatherPanel: some View {
        HUDPanel(title: "WEATHER") {
            note("Say “what's the weather in Toronto” or “will it rain in Pune tomorrow”. STARK sends "
                + "the city you name to Open-Meteo, which also sees your internet address. It never "
                + "uses your Mac's location.")
            if let credit = URL(string: OpenMeteo.credit) {
                Link("Weather data by Open-Meteo.com (CC BY 4.0)", destination: credit)
                    .font(Theme.body(11))
            }
        }
        .font(Theme.body(12))
        .foregroundStyle(Theme.textPrimary)
    }

    private var filesPanel: some View {
        @Bindable var fileFolder = fileFolder
        return HUDPanel(title: "FILES") {
            Toggle("Open files from one folder", isOn: $fileFolder.isEnabled)
                .toggleStyle(.switch)
                .tint(Theme.electricBlue)
            if let path = fileFolder.displayPath {
                note("Folder: \(path)" + (fileFolder.fileCount.map { " (\($0) files)" } ?? ""))
                    .textSelection(.enabled)
            } else {
                note("No folder chosen yet.")
            }
            if let problem = fileFolder.problem { note(problem) }
            HStack(spacing: 8) {
                Button("CHOOSE FOLDER") { fileFolder.choose() }
                if fileFolder.folder != nil {
                    Button("REFRESH") { fileFolder.refresh() }
                    Button("REMOVE") { fileFolder.clear() }
                }
            }
            .buttonStyle(HUDButtonStyle())
            note("Say “open file budget” or “open the document called notes”. STARK opens only plain "
                + "files inside this folder, and never programs, installers or scripts. It reads file "
                + "names on this Mac only. If the folder is in Documents, Desktop or Downloads, macOS "
                + "asks you to allow access the first time.")
        }
        .font(Theme.body(12))
        .foregroundStyle(Theme.textPrimary)
    }

    private var netflixPanel: some View {
        @Bindable var profilePicker = profilePicker
        return HUDPanel(title: "NETFLIX PROFILES") {
            Toggle("Choose the profile I name", isOn: $profilePicker.isEnabled)
                .toggleStyle(.switch)
                .tint(Theme.electricBlue)
            if !profilePicker.isEnabled {
                note("Off. “Go to Netflix profile Alex” opens Netflix and you choose the profile.")
            } else if profilePicker.hasPermission {
                note("On. Say “go to Netflix profile Alex”. STARK presses that name on Netflix's "
                    + "“Who's watching?” screen. It never enters a profile PIN.")
            } else {
                note("Needs Accessibility permission, the same as Music auto-play. The first "
                    + "time you ask for a profile, macOS will offer to open its settings.")
            }
            if let attempt = profilePicker.lastAttempt {
                note("Last attempt: \(attempt)")
                    .textSelection(.enabled)
            }
        }
        .font(Theme.body(12))
        .foregroundStyle(Theme.textPrimary)
    }

    private var autoPlayPanel: some View {
        @Bindable var autoPlayer = autoPlayer
        return HUDPanel(title: "MUSIC AUTO-PLAY") {
            Toggle("Press play in Music for me", isOn: $autoPlayer.isEnabled)
                .toggleStyle(.switch)
                .tint(Theme.electricBlue)
            if !autoPlayer.isEnabled {
                note("Off. Songs outside your library open in Music and you press Play.")
            } else if autoPlayer.hasPermission {
                note("On. STARK double-clicks the song's title in Music. Don't use the mouse for a few seconds.")
            } else {
                note("Needs permission: System Settings → Privacy & Security → Accessibility → STARK LAB. "
                    + "If it's already listed after a rebuild, remove it and add it again.")
            }
            if let attempt = autoPlayer.lastAttempt {
                note("Last attempt: \(attempt)")
                    .textSelection(.enabled)
            }
        }
        .font(Theme.body(12))
        .foregroundStyle(Theme.textPrimary)
    }

    private var clapPanel: some View {
        @Bindable var clapListener = clapListener
        return HUDPanel(title: "CLAP TO RETURN") {
            Toggle("Return when I clap twice", isOn: $clapListener.isEnabled)
                .toggleStyle(.switch)
                .tint(Theme.electricBlue)
            Picker("Sensitivity", selection: $clapListener.sensitivity) {
                ForEach(ClapDetector.Sensitivity.allCases) { level in
                    Text(level.rawValue.capitalized).tag(level)
                }
            }
            .pickerStyle(.segmented)
            .disabled(!clapListener.isEnabled)
            note(clapHelp)
            if clapListener.isEnabled {
                note("Single claps heard: \(clapListener.clapsHeard)")
                    .monospacedDigit()
                if let result = clapListener.lastResult {
                    note("Last double sound: \(result)")
                }
            }
        }
        .font(Theme.body(12))
        .foregroundStyle(Theme.textPrimary)
    }

    private var clapHelp: String {
        switch clapListener.status {
        case .off:
            "Off. Turning this on keeps the microphone open so claps can be heard from any app."
        case .waitingForPermission:
            "Waiting for you to allow the microphone."
        case .listening:
            "The microphone is on. The last few seconds are held in memory to check for claps. Nothing is saved or sent."
        case .paused:
            "Paused while you talk, while STARK's main window is in use, or while the screen is locked or asleep."
        case .notAllowed:
            "The microphone isn't allowed. Check System Settings → Privacy & Security → Microphone."
        case .failed(let reason):
            "Couldn't listen: \(reason) Switch this off and on to try again."
        }
    }

    private var voiceHelp: String {
        switch speechInput.availability {
        case .willAsk:
            "The first time, macOS asks to allow speech recognition and the microphone."
        case .ready:
            "Push-to-talk uses the microphone only while you're talking. Speech is recognised on this Mac."
        case .notAllowed:
            "Voice input isn't allowed. Check System Settings → Privacy & Security → "
                + "Microphone and Speech Recognition."
        case .unavailable:
            "On-device speech recognition isn't available on this Mac."
        }
    }

    private var displayPanel: some View {
        HUDPanel(title: "DISPLAYS", trailing: "\(displays.displays.count) CONNECTED") {
            Toggle("3D reactor", isOn: Binding(get: { stageStyle.use3D }, set: { stageStyle.use3D = $0 }))
                .toggleStyle(.switch)
                .tint(Theme.electricBlue)
            if let reason = stageStyle.unavailableReason, stageStyle.use3D {
                note("\(reason) The flat reactor is shown instead.")
            } else {
                note("Drag the 3D reactor in the main window to turn it. It stops drawing when the window is hidden.")
            }
            ForEach(displays.displays) { display in
                displayRow(display)
            }
            if displays.displays.count < 2 {
                note("Connect an external monitor and the stage will move to it automatically.")
            } else if !NSScreen.screensHaveSeparateSpaces {
                note("“Displays have separate Spaces” is off, so the stage stays windowed.")
            }
            HStack(spacing: 8) {
                Button(action: displays.toggleStageFullScreen) {
                    Text(displays.isStageFullScreen ? "EXIT FULL SCREEN" : "FULL SCREEN")
                        .frame(maxWidth: .infinity)
                }
                Button(action: displays.arrange) {
                    Text("ARRANGE").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(HUDButtonStyle())
            Button(action: displays.showStage) {
                Text("BRING STAGE FORWARD").frame(maxWidth: .infinity)
            }
            .buttonStyle(HUDButtonStyle())
        }
    }

    private func displayRow(_ display: DisplayDescriptor) -> some View {
        let isStage = displays.plan?.stage.id == display.id
        return HStack(spacing: 10) {
            Image(systemName: display.isBuiltIn ? "laptopcomputer" : "display")
                .foregroundStyle(isStage ? Theme.cyan : Theme.textSecondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(display.name)
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text("\(Int(display.frame.width)) × \(Int(display.frame.height)) pt")
                    .font(Theme.readout(10))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 6)
            Button(isStage ? "STAGE" : "USE") {
                displays.moveStage(to: display.id)
            }
            .buttonStyle(HUDButtonStyle(isSelected: isStage))
            .disabled(isStage)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.body(11))
            .foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
