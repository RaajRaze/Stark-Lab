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
    @ObservationIgnored private var marker: NSPanel?
    @ObservationIgnored private var waiting: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var expiry: Task<Void, Never>?

    private static let patience: Duration = .seconds(60)

    func update(_ step: String?) {
        self.step = step
    }

    /// `spot` is in screen coordinates measured from the top left, as Accessibility gives them.
    func ask(_ question: String, marking spot: CGPoint? = nil) async -> Bool {
        answer(false)  // An older question can't still be open, but never leave one hanging.
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { return continuation.resume(returning: false) }
                waiting = continuation
                present(question, marking: spot)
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
        marker?.orderOut(nil)
        marker = nil
        waiting?.resume(returning: allowed)
        waiting = nil
    }

    /// A ring around the spot a question is about. Clicks pass straight through it.
    private func mark(_ point: CGPoint) {
        let size: CGFloat = 46
        let ring = NSPanel(
            contentRect: NSRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        ring.level = .modalPanel
        ring.backgroundColor = .clear
        ring.isOpaque = false
        ring.ignoresMouseEvents = true
        ring.hidesOnDeactivate = false
        ring.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        ring.contentView = NSHostingView(rootView: ZStack {
            Circle().stroke(Theme.warning, lineWidth: 3).padding(3)
            Circle().fill(Theme.warning).frame(width: 6, height: 6)
        })
        ring.orderFrontRegardless()
        marker = ring
    }

    private func present(_ question: String, marking spot: CGPoint?) {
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
        // Screen coordinates here count up from the bottom of the first screen.
        let marked = spot.flatMap { point in
            NSScreen.screens.first.map { CGPoint(x: point.x, y: $0.frame.maxY - point.y) }
        }
        if let area = NSScreen.main?.visibleFrame {
            var y = area.midY
            // Keep the question clear of the spot it is asking about.
            if let marked { y = marked.y > area.midY ? area.minY + 90 : area.maxY - size.height - 120 }
            panel.setFrameOrigin(NSPoint(x: area.midX - size.width / 2, y: y))
        }
        if let marked { mark(marked) }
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
    nonisolated func confirm(_ question: String, marking spot: CGPoint) async -> Bool {
        await ask(question, marking: spot)
    }
    nonisolated func show(_ step: String?) async { await update(step) }
}
