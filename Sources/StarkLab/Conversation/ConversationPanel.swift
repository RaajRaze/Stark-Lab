import StarkLabCore
import SwiftUI

/// The transcript and message composer.
struct ConversationPanel: View {
    @Environment(AssistantSession.self) private var session
    @Environment(ChatGPTAccount.self) private var chatGPT
    @Environment(\.interfaceScale) private var scale

    var body: some View {
        HUDPanel(title: "CONVERSATION", trailing: "\(session.messages.count) MSG") {
            transcript
            // OpenAI asks apps to say when the plan is being used, near where you type.
            if chatGPT.answersWithChatGPT, let usage = URL(string: ChatGPTSignIn.usagePage) {
                HStack {
                    Text("Using ChatGPT plan")
                    Spacer()
                    Link("Manage usage", destination: usage)
                }
                .font(Theme.body(11 * scale))
                .foregroundStyle(Theme.textSecondary)
            }
            ComposerView()
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14 * scale) {
                    if session.messages.isEmpty {
                        Text("No messages yet.")
                            .font(Theme.body(14 * scale))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    ForEach(session.messages) { message in
                        MessageRow(message: message)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                    if session.state == .thinking && !session.isPreviewing {
                        ThinkingIndicator()
                    }
                    Color.clear.frame(height: 1).id(Anchor.bottom)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.easeOut(duration: 0.3), value: session.messages)
            }
            .scrollIndicators(.never)
            .defaultScrollAnchor(.bottom)
            .onChange(of: session.messages.count) { scrollToBottom(proxy) }
            .onChange(of: session.state) { scrollToBottom(proxy) }
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.3)) {
            proxy.scrollTo(Anchor.bottom, anchor: .bottom)
        }
    }

    private enum Anchor { case bottom }
}

private struct MessageRow: View {
    let message: ConversationMessage
    @Environment(\.interfaceScale) private var scale

    var body: some View {
        VStack(alignment: isUser ? .trailing : .leading, spacing: 5 * scale) {
            Text("\(author)  \(message.timestamp, format: .dateTime.hour().minute())\(tag)")
                .font(Theme.readout(9.5 * scale, weight: .medium))
                .tracking(1.2 * scale)
                .foregroundStyle(accent)
            Text(message.text)
                .font(Theme.body(14 * scale))
                .lineSpacing(3 * scale)
                .foregroundStyle(Theme.textPrimary)
                .textSelection(.enabled)
                .padding(.horizontal, 12 * scale)
                .padding(.vertical, 10 * scale)
                .background(ChamferedRectangle(cut: 9 * scale).fill(accent.opacity(isUser ? 0.16 : 0.07)))
                .overlay(alignment: isUser ? .trailing : .leading) {
                    Rectangle().fill(accent.opacity(0.8)).frame(width: 2)
                        .padding(.vertical, 9 * scale)
                }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
        .padding(isUser ? .leading : .trailing, 22 * scale)
    }

    private var isUser: Bool { message.role == .user }

    /// Which model answered, when there was a choice.
    private var tag: String {
        switch message.answeredBy {
        case .apple: "  ·  APPLE"
        case .chatGPT: "  ·  CHATGPT"
        case nil: ""
        }
    }

    private var author: String {
        switch message.role {
        case .user: "YOU"
        case .assistant: "STARK"
        case .system: "SYSTEM"
        }
    }

    private var accent: Color {
        switch message.role {
        case .user: Theme.electricBlue
        case .assistant: Theme.cyan
        case .system: Theme.warning
        }
    }
}

private struct ThinkingIndicator: View {
    @Environment(\.interfaceScale) private var scale

    var body: some View {
        HStack(spacing: 6 * scale) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(Theme.cyan)
                    .frame(width: 6 * scale, height: 6 * scale)
                    .phaseAnimator([0.2, 1.0]) { dot, opacity in
                        dot.opacity(opacity)
                    } animation: { _ in
                        .easeInOut(duration: 0.45).delay(Double(index) * 0.12)
                    }
            }
        }
        .padding(.leading, 12 * scale)
        .accessibilityElement()
        .accessibilityLabel("Thinking")
    }
}

/// The text field used by both the stage and the control window.
struct ComposerView: View {
    @Environment(AssistantSession.self) private var session
    @Environment(\.interfaceScale) private var scale
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8 * scale) {
            TextField(session.isRecording ? "Listening…" : "Type a message…", text: $draft)
                .textFieldStyle(.plain)
                .font(Theme.body(14 * scale))
                .foregroundStyle(Theme.textPrimary)
                .focused($isFocused)
                .onSubmit(submit)
                .padding(.horizontal, 12 * scale)
                .padding(.vertical, 9 * scale)
                .background(ChamferedRectangle(cut: 8 * scale).fill(Theme.background.opacity(0.8)))
                .overlay(
                    ChamferedRectangle(cut: 8 * scale)
                        .stroke(isFocused ? Theme.cyan.opacity(0.85) : Theme.hairline, lineWidth: 1))
            Button(action: session.toggleListening) {
                Image(systemName: session.isRecording ? "mic.fill" : "mic")
            }
            .buttonStyle(HUDButtonStyle(isSelected: session.isRecording))
            .disabled(!session.canListen)
            .help(session.isRecording ? "Send what you said (⌘L)" : "Talk (⌘L)")
            .accessibilityLabel(session.isRecording ? "Send what you said" : "Talk")
            if session.state == .idle {
                Button(action: submit) {
                    Image(systemName: "arrow.up")
                }
                .buttonStyle(HUDButtonStyle())
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Send message")
                .accessibilityLabel("Send message")
            } else {
                Button(action: session.stop) {
                    Image(systemName: "stop.fill")
                }
                .buttonStyle(HUDButtonStyle())
                .help("Stop (⌘.)")
                .accessibilityLabel("Stop")
            }
        }
    }

    private func submit() {
        if session.send(draft) { draft = "" }
        isFocused = true
    }
}
