import StarkLabCore
import SwiftUI

/// The cinematic main display.
struct StageView: View {
    var body: some View {
        GeometryReader { proxy in
            let layout = StageLayout(size: proxy.size)
            VStack(spacing: layout.margin * 0.7) {
                StageHeader()
                content(layout)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                StageFooterRow(showsShortcuts: layout.mode != .stacked)
            }
            .padding(.horizontal, layout.margin)
            .padding(.bottom, layout.margin * 0.6)
            // A window's title bar already provides headroom; full screen has none.
            .padding(.top, max(layout.margin * 0.75 - proxy.safeAreaInsets.top, layout.margin * 0.2))
            .environment(\.interfaceScale, layout.scale)
        }
        .background(BackdropView())
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func content(_ layout: StageLayout) -> some View {
        switch layout.mode {
        case .wide:
            HStack(spacing: layout.margin) {
                TelemetryColumn().frame(width: layout.sidebarWidth)
                ReactorStage()
                ConversationPanel().frame(width: layout.sidebarWidth)
            }
        case .compact:
            HStack(spacing: layout.margin) {
                ReactorStage()
                ConversationPanel().frame(width: layout.sidebarWidth)
            }
        case .stacked:
            VStack(spacing: layout.margin * 0.5) {
                ReactorStage().frame(maxHeight: .infinity)
                ConversationPanel().frame(minHeight: 230, maxHeight: .infinity)
            }
        }
    }
}

/// The reactor with its state readout.
private struct ReactorStage: View {
    @Environment(AssistantSession.self) private var session
    @Environment(StageStyle.self) private var style
    @Environment(WindowActivity.self) private var activity
    @Environment(VoiceSignal.self) private var voice
    @Environment(\.interfaceScale) private var scale
    /// False once the window has been out of sight for a while. That releases the 3D page and
    /// the memory it holds; it loads again, in about a second, when the window can be seen.
    @State private var keeps3DPage = true

    /// Long enough that glancing at another app and back never reloads the page.
    private static let unseenGrace: Duration = .seconds(60)

    var body: some View {
        VStack(spacing: 14 * scale) {
            Group {
                if style.isShowing3D && !keeps3DPage {
                    Color.clear
                } else if style.isShowing3D {
                    Reactor3DView(state: session.state, isActive: activity.isVisible, voice: voice) { status in
                        switch status {
                        case .ready: style.markAvailable()
                        case .unavailable(let reason): style.markUnavailable(reason)
                        }
                    }
                    .accessibilityElement()
                    .accessibilityLabel("Assistant reactor, in 3D: \(session.state.rawValue)")
                } else {
                    ReactorView(state: session.state)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: activity.isVisible) {
                guard !activity.isVisible else {
                    keeps3DPage = true
                    return
                }
                try? await Task.sleep(for: Self.unseenGrace)
                if !Task.isCancelled { keeps3DPage = false }
            }
            StateReadout(
                state: session.state, isPreviewing: session.isPreviewing,
                transcript: session.liveTranscript)
        }
    }
}

private struct StateReadout: View {
    let state: AssistantState
    let isPreviewing: Bool
    let transcript: String
    @Environment(\.interfaceScale) private var scale

    private var caption: String {
        if isPreviewing { return "Animation preview · simulated signal" }
        if state == .listening {
            return transcript.isEmpty ? "Speak now · pause or press ⌘L to send" : "“\(transcript)”"
        }
        return state.caption
    }

    var body: some View {
        VStack(spacing: 10 * scale) {
            Text(state.title)
                .font(Theme.display(30 * scale, weight: .thin))
                .tracking(12 * scale)
                .padding(.leading, 12 * scale)  // Balances the trailing tracking.
                .foregroundStyle(Theme.textPrimary)
                .shadow(color: Theme.cyan.opacity(0.8), radius: 10 * scale)
                .contentTransition(.opacity)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(caption)
                .font(Theme.readout(11 * scale))
                .tracking(1.5 * scale)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.head)  // Keeps the newest words visible.
            HStack(spacing: 6 * scale) {
                ForEach(AssistantState.allCases) { item in
                    Capsule()
                        .fill(item == state ? Theme.cyan : Theme.electricBlue.opacity(0.22))
                        .frame(width: (item == state ? 38 : 18) * scale, height: 3 * scale)
                }
            }
            .accessibilityHidden(true)
        }
        .animation(.easeInOut(duration: 0.35), value: state)
        .accessibilityElement(children: .combine)
    }
}
