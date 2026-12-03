import AppKit
import os
import Observation
import StarkLabCore
import SwiftUI

/// A small floating badge that shows what STARK is doing while another app is in front:
/// listening (with your words), thinking, and then the reply as it is spoken.
///
/// It appears over every app and Space and never takes focus. While it shows a reply it can
/// be clicked, which brings STARK LAB forward so the whole reply can be read in the
/// conversation; a long reply is cut to three lines and says so. A soft sound marks the start
/// and end of listening. When STARK LAB itself is the active app the interface already shows
/// all of this, so the badge stays hidden.
@MainActor
final class ListeningIndicator {
    /// What the badge shows. Changed only by the indicator.
    @MainActor
    @Observable
    final class Model {
        enum Mode { case listening, thinking, reply }
        var mode: Mode = .listening
        var reply = ""
        var isTruncated = false
    }

    /// Called when the badge is clicked.
    var onOpen: (() -> Void)?

    private let session: AssistantSession
    private let signal: VoiceSignal
    private let control: ControlPrompter
    private let model = Model()
    private var panel: NSPanel?
    private var wasRecording = false
    private var lingering: Task<Void, Never>?
    /// Where the badge went and why, never what was said. For when it goes missing.
    private static let log = Logger(subsystem: "com.starklab.assistant", category: "badge")

    private static let width: CGFloat = 380
    private static let shortHeight: CGFloat = 76
    private static let maximumLines = 3
    private static let font = NSFont.systemFont(ofSize: 13)
    /// The room a reply's text has: the badge less its padding and the bars beside it.
    // A little narrower than the real room, so a long reply is never wrongly counted as short.
    private static let textWidth = width - 36 - 34 - 14 - 8
    private static let lineHeight: CGFloat = 17
    private static let shortLinger: Duration = .seconds(5)
    /// A long reply stays longer, so there is time to click it.
    private static let longLinger: Duration = .seconds(12)

    init(session: AssistantSession, signal: VoiceSignal, control: ControlPrompter) {
        self.session = session
        self.signal = signal
        self.control = control
    }

    func start() {
        track()
        // Once STARK comes forward (by clicking the badge or otherwise) the badge isn't needed.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
    }

    private func track() {
        withObservationTracking {
            _ = session.state
            _ = session.isRecording
            _ = session.messages.last?.text
            _ = control.step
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
        // A control task shows its steps even while its first words are being said.
        let operating = control.step != nil && !recording
        let thinking = (session.state == .thinking && !recording) || operating
        let speaking = session.state == .speaking && !session.isPreviewing
        // Only a STARK window that is really being used here makes the badge unnecessary.
        // Being the active app isn't enough: its windows may be closed or on another Space.
        let inUse = NSApp.isActive && (NSApp.keyWindow.map { $0 !== panel && $0.isVisible && $0.isOnActiveSpace } ?? false)
        let inBackground = !inUse

        if recording != wasRecording {
            Self.log.notice("""
                Recording \(recording ? "began" : "ended", privacy: .public): app active \
                \(NSApp.isActive, privacy: .public), STARK window in use \(inUse, privacy: .public)
                """)
            wasRecording = recording
            if inBackground { play(recording ? "Tink" : "Pop") }
        }
        guard inBackground else { return hide() }

        if recording {
            show(.listening)
        } else if thinking {
            show(.thinking)
        } else if speaking, let last = session.messages.last, last.role == .assistant {
            show(.reply, text: last.text)
        } else if model.mode == .reply, panel?.isVisible == true {
            linger()  // The reply has been said; leave it up for a while.
        } else {
            hide()
        }
    }

    private func play(_ name: String) {
        guard let sound = NSSound(named: NSSound.Name(name)) else { return }
        sound.volume = 0.4
        sound.play()
    }

    // MARK: - Showing

    private func show(_ mode: Model.Mode, text: String = "") {
        lingering?.cancel()
        lingering = nil
        model.mode = mode
        var height = Self.shortHeight
        if mode == .reply {
            let (lines, truncated) = Self.measure(text)
            model.reply = text
            model.isTruncated = truncated
            height = 46 + CGFloat(lines) * Self.lineHeight + (truncated ? 18 : 0)
        }
        present(height: height, clickable: mode == .reply)
    }

    /// How many lines the text takes (at most the limit), and whether it needs more.
    private static func measure(_ text: String) -> (lines: Int, truncated: Bool) {
        let box = (text as NSString).boundingRect(
            with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font])
        let natural = NSLayoutManager().defaultLineHeight(for: font)
        let lines = max(1, Int((box.height / natural).rounded(.up)))
        return (min(lines, maximumLines), lines > maximumLines)
    }

    private func linger() {
        guard lingering == nil else { return }
        let duration = model.isTruncated ? Self.longLinger : Self.shortLinger
        lingering = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    private func hide() {
        lingering?.cancel()
        lingering = nil
        panel?.orderOut(nil)
        // A new one is made next time. A panel kept and reused can stay tied to one Space.
        panel = nil
    }

    private func present(height: CGFloat, clickable: Bool) {
        let isNew = self.panel == nil
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.ignoresMouseEvents = !clickable  // Only a reply can be clicked; the rest never gets in the way.
        panel.setContentSize(NSSize(width: Self.width, height: height))
        if let screen = NSScreen.main {
            let area = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: area.midX - Self.width / 2, y: area.maxY - height - 14))
        }
        panel.orderFrontRegardless()  // In front without making STARK the active app.
        if isNew {
            Self.log.notice("""
                Badge shown: on the current Space \(panel.isOnActiveSpace, privacy: .public), \
                visible \(panel.isVisible, privacy: .public)
                """)
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.shortHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        // The last one lets it float over other apps' full-screen and Stage Manager spaces.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .canJoinAllApplications]
        let view = ClickableHostingView(rootView: Badge(model: model, session: session, signal: signal, control: control))
        view.onClick = { [weak self] in
            self?.hide()
            self?.onOpen?()
        }
        panel.contentView = view
        return panel
    }
}

/// Reports a click, even the first one on a window that isn't active.
private final class ClickableHostingView<Content: View>: NSHostingView<Content> {
    var onClick: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { onClick?() }
}

private struct Badge: View {
    let model: ListeningIndicator.Model
    let session: AssistantSession
    let signal: VoiceSignal
    let control: ControlPrompter

    var body: some View {
        HStack(spacing: 14) {
            if model.mode == .thinking {
                ProgressView().controlSize(.small).tint(Theme.cyan)
                    .frame(width: 34)
            } else {
                LevelBars(signal: signal)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(Theme.readout(11, weight: .semibold))
                    .tracking(2)
                    .foregroundStyle(Theme.cyan)
                Text(detail)
                    .font(Theme.body(13))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(model.mode == .reply ? 3 : 2)
                    .fixedSize(horizontal: false, vertical: true)
                if model.mode == .reply, model.isTruncated {
                    Text("Click to read the full reply")
                        .font(Theme.readout(10))
                        .foregroundStyle(Theme.cyan.opacity(0.8))
                }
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

    private var title: String {
        switch model.mode {
        case .listening: session.isFollowUp && session.liveTranscript.isEmpty ? "LISTENING FOR A REPLY" : "LISTENING"
        case .thinking: "THINKING"
        case .reply: "STARK"
        }
    }

    private var detail: String {
        switch model.mode {
        case .listening:
            session.liveTranscript.isEmpty
                ? (session.isFollowUp ? "Go ahead, or stay quiet to finish." : "Speak now. Press ⌃⌥Space to send.")
                : "“\(session.liveTranscript)”"
        case .thinking:
            control.step.map { "\($0)… ⌃⌥Space stops." } ?? "Working on it…"
        case .reply:
            model.reply
        }
    }
}

/// Bars that move with the voice: yours while listening, STARK's while it speaks.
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
