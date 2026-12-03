import Foundation
import Testing

@testable import StarkLabCore

/// A model that keeps asking for another key press for as long as it is allowed to.
private actor Endless: ChatGPTConnection {
    private var turn = 0
    func credentials() async throws -> (token: String, model: String) { ("t", "m") }
    func send(_ request: URLRequest) async throws -> (status: Int, lines: AsyncThrowingStream<String, Error>) {
        turn += 1
        let item = #"data: {"type":"response.output_item.done","item":{"type":"function_call","call_id":"c\#(turn)","name":"press_key","arguments":"{\"key\":\"down\"}"}}"#
        return (200, AsyncThrowingStream { continuation in
            continuation.yield(item)
            continuation.yield(#"data: {"type":"response.completed"}"#)
            continuation.finish()
        })
    }
}

/// Each press takes a moment, as a real one does.
private actor SlowMac: MacOperating {
    private(set) var presses = 0
    func isAllowedToControl() async -> Bool { true }
    func frontApp() async -> FrontApp? { FrontApp(name: "TextEdit", bundleID: "com.apple.TextEdit") }
    func press(_ key: ControlKey) async throws {
        presses += 1
        try await Task.sleep(for: .milliseconds(40))
    }
    func look() async throws -> ScreenSnapshot { throw CancellationError() }
    func focusedElement() async -> ScreenElement? { nil }
    func open(_ application: InstalledApplication) async throws {}
    func openWebsite(_ url: URL) async throws {}
    func click(_ element: ScreenElement) async throws {}
    func type(_ text: String, into element: ScreenElement) async throws -> Bool { false }
}

private actor Quiet: ControlPrompting {
    private(set) var step: String?
    func confirm(_ question: String) async -> Bool { true }
    func show(_ step: String?) async { self.step = step }
}

@MainActor
private final class OpenMicrophone: SpeechInput {
    private var continuation: CheckedContinuation<String, Error>?
    func listen(onPartial: @escaping @MainActor (String) -> Void) async throws -> String {
        try await withCheckedThrowingContinuation { continuation = $0 }
    }
    func finish() { continuation?.resume(returning: ""); continuation = nil }
    func cancel() { continuation?.resume(throwing: CancellationError()); continuation = nil }
}

private struct NoApps: ApplicationOpening {
    func open(_ application: InstalledApplication) async throws {}
}

@MainActor
@Suite struct StoppingATaskTests {
    /// The same layers the app puts around a control task.
    private func session(_ mac: SlowMac, _ prompts: Quiet) -> AssistantSession {
        let control = ControlResponder(connection: Endless(), mac: mac, prompts: prompts, installed: { [] })
        let responder = CommandResponder(
            opener: NoApps(), installed: { [] },
            fallback: SelectingResponder(
                first: OfflineResponder(),
                second: SelectingResponder(first: OfflineResponder(), second: control, usesSecond: { true }),
                usesSecond: { true }),
            fallbackCanAct: { true })
        return AssistantSession(responder: responder, input: OpenMicrophone())
    }

    private func check(stoppingWith stop: (AssistantSession) -> Void) async throws {
        let mac = SlowMac(), prompts = Quiet()
        let session = session(mac, prompts)
        session.send("scroll down the page for me")
        while await mac.presses < 3 { try await Task.sleep(for: .milliseconds(10)) }
        stop(session)
        try await Task.sleep(for: .milliseconds(150))
        let afterStop = await mac.presses
        try await Task.sleep(for: .milliseconds(300))
        #expect(await mac.presses == afterStop)
        #expect(afterStop < ControlResponder.maximumSteps)
        #expect(await prompts.step == nil)
        session.stop()
    }

    @Test func theStopButtonEndsIt() async throws {
        try await check { $0.stop() }
    }

    /// ⌃⌥Space does exactly this.
    @Test func theTalkShortcutEndsIt() async throws {
        try await check { $0.toggleListening() }
    }
}
