import AppKit
import Observation
import StarkLabCore
import SwiftUI

/// Shows what a control task is doing, and asks before anything that needs a yes.
///
/// The question floats over every app without taking focus, so the app being worked in stays in
/// front. Only a click answers it, and no answer within a minute means no.
@MainActor
@Observable
final class ControlPrompter {
    /// What the task is doing now, for the floating badge. Nil when there is no task.
    private(set) var step: String?

    @ObservationIgnored private var panel: NSPanel?
    @ObservationIgnored private var waiting: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var expiry: Task<Void, Never>?

    private static let patience: Duration = .seconds(60)

    func update(_ step: String?) {
        self.step = step
    }

    func ask(_ question: String) async -> Bool {
        answer(false)  // An older question can't still be open, but never leave one hanging.
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { return continuation.resume(returning: false) }
                waiting = continuation
                present(question)
                expiry = Task { [weak self] in
                    try? await Task.sleep(for: Self.patience)
                    if !Task.isCancelled { self?.answer(false) }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.answer(false) }  // Stop answers no.
        }
    }

    private func answer(_ allowed: Bool) {
        expiry?.cancel()
        expiry = nil
        panel?.orderOut(nil)
        panel = nil
        waiting?.resume(returning: allowed)
        waiting = nil
    }

    private func present(_ question: String) {
        let view = Question(text: question) { [weak self] allowed in self?.answer(allowed) }
        let hosting = FirstClickHostingView(rootView: view)
        let size = hosting.fittingSize
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .modalPanel
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = hosting
        if let area = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: area.midY))
        }
        panel.orderFrontRegardless()
        self.panel = panel
        NSSound(named: NSSound.Name("Funk"))?.play()
    }

    private struct Question: View {
        let text: String
        let answer: (Bool) -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text("STARK IS ASKING")
                    .font(Theme.readout(11, weight: .semibold))
                    .tracking(2)
                    .foregroundStyle(Theme.cyan)
                Text(text)
                    .font(Theme.body(14))
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("CANCEL") { answer(false) }
                        .buttonStyle(HUDButtonStyle(isSelected: true))
                    Button("ALLOW") { answer(true) }
                        .buttonStyle(HUDButtonStyle())
                }
            }
            .padding(18)
            .frame(width: 360, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(Theme.background.opacity(0.97))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.warning.opacity(0.8), lineWidth: 1)))
        }
    }

    private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
}

extension ControlPrompter: ControlPrompting {
    nonisolated func confirm(_ question: String) async -> Bool { await ask(question) }
    nonisolated func show(_ step: String?) async { await update(step) }
}
