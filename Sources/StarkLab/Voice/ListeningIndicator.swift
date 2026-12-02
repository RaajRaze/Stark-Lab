import AppKit
import Observation
import StarkLabCore
import SwiftUI

/// A small floating badge that shows when STARK is listening or thinking while
/// another app is in front, so you know whether it can hear you.
///
/// It appears over every app and Space, never takes focus, and ignores the mouse.
/// A soft sound marks the start and the end of listening. When STARK LAB itself is
/// the active app the reactor already shows this, so the badge stays hidden.
@MainActor
final class ListeningIndicator {
    private let session: AssistantSession
    private let signal: VoiceSignal
    private var panel: NSPanel?
    private var wasRecording = false

    private static let size = NSSize(width: 380, height: 76)

    init(session: AssistantSession, signal: VoiceSignal) {
        self.session = session
        self.signal = signal
    }

    func start() { track() }

    private func track() {
        withObservationTracking {
            _ = session.state
            _ = session.isRecording
        } onChange: { [weak self] in
            // Runs just before the change lands; look again on the next turn.
            Task { @MainActor in
                self?.update()
                self?.track()
            }
        }
    }

    private func update() {
        let recording = session.isRecording
        let thinking = session.state == .thinking && !recording
        let inBackground = !NSApp.isActive

        if recording != wasRecording {
            wasRecording = recording
            if inBackground { play(recording ? "Tink" : "Pop") }
        }

        if inBackground, recording || thinking {
            present()
        } else {
            panel?.orderOut(nil)
        }
    }

    private func play(_ name: String) {
        guard let sound = NSSound(named: NSSound.Name(name)) else { return }
        sound.volume = 0.4
        sound.play()
    }

    private func present() {
        let panel = panel ?? makePanel()
        self.panel = panel
        if let screen = NSScreen.main {
            let area = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(
                x: area.midX - Self.size.width / 2,
                y: area.maxY - Self.size.height - 14))
        }
        panel.orderFrontRegardless()  // In front without making STARK the active app.
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(
            rootView: ListeningBadge(session: session, signal: signal)
                .frame(width: Self.size.width, height: Self.size.height))
        return panel
    }
}

private struct ListeningBadge: View {
    let session: AssistantSession
    let signal: VoiceSignal

    var body: some View {
        HStack(spacing: 14) {
            if session.isRecording {
                LevelBars(signal: signal)
            } else {
                ProgressView().controlSize(.small).tint(Theme.cyan)
                    .frame(width: 34)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(session.isRecording ? "LISTENING" : "THINKING")
                    .font(Theme.readout(11, weight: .semibold))
                    .tracking(2)
                    .foregroundStyle(Theme.cyan)
                Text(detail)
                    .font(Theme.body(13))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Theme.background.opacity(0.94))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.cyan.opacity(0.6), lineWidth: 1)))
    }

    private var detail: String {
        if !session.isRecording { return "Working on it…" }
        return session.liveTranscript.isEmpty
            ? "Speak now. Press ⌃⌥Space to send."
            : "“\(session.liveTranscript)”"
    }
}

/// Bars that move with the microphone, so you can see your voice being heard.
private struct LevelBars: View {
    let signal: VoiceSignal

    var body: some View {
        TimelineView(.animation) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let level = signal.level(at: time) ?? 0.1
            HStack(alignment: .center, spacing: 3) {
                ForEach(0..<5, id: \.self) { index in
                    let wobble = 0.55 + 0.45 * sin(time * 9 + Double(index) * 1.3)
                    Capsule()
                        .fill(Theme.cyan)
                        .frame(width: 4, height: 8 + 30 * min(max(level, 0), 1) * wobble)
                }
            }
            .frame(width: 34, height: 40)
        }
    }
}
