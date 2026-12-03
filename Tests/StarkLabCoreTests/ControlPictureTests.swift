import Foundation
import Testing

@testable import StarkLabCore

private let game = FrontApp(name: "Chess", bundleID: "com.apple.Chess")

private actor Script: ChatGPTConnection {
    private var turns: [[String]]
    private var sent: [Data] = []
    init(_ turns: [[String]]) { self.turns = turns }
    func credentials() async throws -> (token: String, model: String) { ("t", "m") }
    func send(_ request: URLRequest) async throws -> (status: Int, lines: AsyncThrowingStream<String, Error>) {
        sent.append(request.httpBody ?? Data())
        let lines = turns.count > 1 ? turns.removeFirst() : (turns.first ?? [])
        return (200, AsyncThrowingStream { continuation in
            for line in lines { continuation.yield(line) }
            continuation.finish()
        })
    }
    /// The last request's tool results, as text.
    func outputs() -> [String] {
        let body = (try? JSONSerialization.jsonObject(with: sent.last ?? Data())) as? [String: Any]
        let input = body?["input"] as? [[String: Any]] ?? []
        return input.filter { $0["type"] as? String == "function_call_output" }.map { item in
            if let text = item["output"] as? String { return text }
            let parts = item["output"] as? [[String: String]] ?? []
            return parts.map { $0["image_url"] ?? $0["text"] ?? "" }.joined(separator: " | ")
        }
    }
}

private func call(_ name: String, _ arguments: String = "{}") -> [String] {
    let item: [String: Any] = ["type": "response.output_item.done", "item": [
        "type": "function_call", "call_id": UUID().uuidString, "name": name, "arguments": arguments,
    ]]
    return ["data: " + String(decoding: try! JSONSerialization.data(withJSONObject: item), as: UTF8.self),
            #"data: {"type":"response.completed"}"#]
}

private let done = [#"data: {"type":"response.output_text.delta","delta":"done"}"#, #"data: {"type":"response.completed"}"#]
private let spot = #"{"x":10,"y":20}"#

private actor Canvas: MacOperating {
    var front: FrontApp
    let allowed: Bool
    let under: ScreenElement?
    private(set) var pictures = 0
    private(set) var clicks: [String] = []

    init(front: FrontApp = game, allowed: Bool = true, under: ScreenElement? = nil) {
        self.front = front
        self.allowed = allowed
        self.under = under
    }

    func switchTo(_ app: FrontApp) { front = app }
    func isAllowedToControl() async -> Bool { true }
    func frontApp() async -> FrontApp? { front }
    func isAllowedToCapture() async -> Bool { allowed }
    func capture() async throws -> WindowPicture {
        pictures += 1
        return WindowPicture(app: front, jpeg: Data("picture\(pictures)".utf8), width: 800, height: 600)
    }
    func spot(x: Int, y: Int) async throws -> (point: CGPoint, element: ScreenElement?) { (CGPoint(x: x, y: y), under) }
    func clickSpot(x: Int, y: Int) async throws { clicks.append("\(x),\(y)") }
    func look() async throws -> ScreenSnapshot { ScreenSnapshot(app: front, windowTitle: "", elements: []) }
    func focusedElement() async -> ScreenElement? { nil }
    func open(_ application: InstalledApplication) async throws {}
    func openWebsite(_ url: URL) async throws {}
    func click(_ element: ScreenElement) async throws {}
    func type(_ text: String, into element: ScreenElement) async throws -> Bool { false }
    func press(_ key: ControlKey) async throws {}
}

private actor Asker: ControlPrompting {
    let answer: Bool
    let during: (@Sendable () async -> Void)?
    private(set) var marked: [CGPoint] = []
    init(_ answer: Bool, during: (@Sendable () async -> Void)? = nil) {
        self.answer = answer
        self.during = during
    }
    func confirm(_ question: String) async -> Bool { answer }
    func confirm(_ question: String, marking spot: CGPoint) async -> Bool {
        marked.append(spot)
        await during?()
        return answer
    }
    func show(_ step: String?) async {}
}

private func run(_ script: Script, _ mac: Canvas, _ asker: Asker) async throws -> String {
    let responder = ControlResponder(connection: script, mac: mac, prompts: asker, installed: { [] })
    return try await responder.reply(to: [ConversationMessage(role: .user, text: "move my pawn")])
}

@Suite struct PictureControlTests {
    @Test func aClickAtAnUnknownSpotAsksAndMarksIt() async throws {
        let mac = Canvas(), asker = Asker(true)
        _ = try await run(Script([call("screenshot"), call("click_at", spot), done]), mac, asker)
        #expect(await asker.marked == [CGPoint(x: 10, y: 20)])
        #expect(await mac.clicks == ["10,20"])
    }

    @Test func sayingNoClicksNothing() async throws {
        let mac = Canvas()
        let reply = try await run(Script([call("screenshot"), call("click_at", spot), done]), mac, Asker(false))
        #expect(await mac.clicks.isEmpty)
        #expect(reply.contains("stopped there"))
    }

    @Test func switchingAppsWhileDecidingCancelsTheClick() async throws {
        let mac = Canvas()
        let asker = Asker(true, during: { await mac.switchTo(FrontApp(name: "Mail", bundleID: "com.apple.mail")) })
        _ = try await run(Script([call("screenshot"), call("click_at", spot), done]), mac, asker)
        #expect(await mac.clicks.isEmpty)
    }

    @Test func noPictureNoClick() async throws {
        let mac = Canvas()
        let script = Script([call("click_at", spot), call("screenshot"), call("click_at", #"{"x":5000,"y":1}"#), done])
        _ = try await run(script, mac, Asker(true))
        #expect(await mac.clicks.isEmpty)
    }

    @Test func aClosedAppIsNeverPictured() async throws {
        let mac = Canvas(front: FrontApp(name: "Passwords", bundleID: "com.apple.Passwords"))
        _ = try await run(Script([call("screenshot"), done]), mac, Asker(true))
        #expect(await mac.pictures == 0)
    }

    @Test func withoutScreenRecordingItSaysSo() async throws {
        let mac = Canvas(allowed: false)
        let reply = try await run(Script([call("screenshot"), done]), mac, Asker(true))
        #expect(await mac.pictures == 0)
        #expect(reply.contains("Screen Recording"))
    }

    @Test func onlyTheNewestPictureIsSentAgain() async throws {
        let script = Script([call("screenshot"), call("screenshot"), done])
        _ = try await run(script, Canvas(), Asker(true))
        let outputs = await script.outputs()
        #expect(outputs.first == ControlResponder.outOfDate)
        #expect(outputs.last?.contains("data:image/jpeg;base64," + Data("picture2".utf8).base64EncodedString()) == true)
    }

    @Test func onlyANamedHarmlessControlIsClickedWithoutAsking() {
        func verdict(_ element: ScreenElement?) -> ControlVerdict { ControlRules.clickSpot(element, in: game) }
        let ask = ControlVerdict.ask("Click the marked spot in Chess?")
        #expect(verdict(nil) == ask)
        #expect(verdict(ScreenElement(id: 0, role: "button", canPress: true)) == ask)
        #expect(verdict(ScreenElement(id: 0, role: "cell", label: "Board", canPress: true)) == ask)
        #expect(verdict(ScreenElement(id: 0, role: "button", label: "New Game", canPress: true)) == .allow)
        if case .ask = verdict(ScreenElement(id: 0, role: "button", label: "Delete", canPress: true)) {} else {
            Issue.record("should ask")
        }
        if case .refuse = verdict(ScreenElement(id: 0, role: "password field", isSecure: true)) {} else {
            Issue.record("should refuse")
        }
    }
}
