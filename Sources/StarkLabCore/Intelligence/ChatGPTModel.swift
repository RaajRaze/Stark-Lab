import Foundation

/// One model the signed-in account can use.
public struct ChatGPTModelChoice: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }

    /// The models OpenAI means to be shown, in its order.
    public static func list(from data: Data) -> [ChatGPTModelChoice] {
        struct Response: Decodable {
            struct Item: Decodable { let slug: String; let display_name: String?; let visibility: String? }
            let models: [Item]
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else { return [] }
        return response.models.filter { $0.visibility == "list" }.map {
            ChatGPTModelChoice(id: $0.slug, name: $0.display_name ?? $0.slug)
        }
    }

    /// The saved choice if it is still offered. Otherwise a small one if there is one,
    /// which answers sooner and uses less of the plan; otherwise OpenAI's first.
    public static func pick(saved: String?, from choices: [ChatGPTModelChoice]) -> String? {
        if let saved, choices.contains(where: { $0.id == saved }) { return saved }
        let small = choices.first { choice in
            ["luna", "mini", "nano"].contains { choice.id.lowercased().contains($0) }
        }
        return (small ?? choices.first)?.id
    }
}

/// The app supplies the sign-in and the network; tests supply fakes.
public protocol ChatGPTConnection: Sendable {
    /// A current access token and the model to use. Throws `LanguageModelError.unavailable`.
    func credentials() async throws -> (token: String, model: String)
    /// Sends the request and returns the status with the reply's lines as they arrive.
    func send(_ request: URLRequest) async throws -> (status: Int, lines: AsyncThrowingStream<String, Error>)
}

/// Answers through the user's ChatGPT plan, using OpenAI's Responses API.
///
/// Like the on-device model, it only produces text. It is given no tools.
public struct ChatGPTModel: LanguageModel {
    static let address = "https://api.openai.com/v1/responses"

    private let connection: any ChatGPTConnection

    public init(connection: any ChatGPTConnection) {
        self.connection = connection
    }

    public func generate(instructions: String, context: ConversationContext) async throws -> String {
        var last = ""
        for try await text in stream(instructions: instructions, context: context) { last = text }
        return last
    }

    static func body(model: String, instructions: String, context: ConversationContext) throws -> Data {
        var input: [[String: String]] = []
        for exchange in context.earlier {
            input.append(["role": "user", "content": exchange.user])
            input.append(["role": "assistant", "content": exchange.assistant])
        }
        input.append(["role": "user", "content": context.prompt])
        // This route requires store off and stream on, and rejects temperature and token limits.
        return try JSONSerialization.data(withJSONObject: [
            "model": model, "instructions": instructions, "input": input, "store": false, "stream": true,
        ])
    }

    static func request(token: String, body: Data) throws -> URLRequest {
        guard let url = URL(string: address) else {
            throw LanguageModelError.unavailable("I couldn't make the ChatGPT request.")
        }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = body
        return request
    }

    /// A finished item of the reply, such as a request to use a tool.
    static func outputItem(_ line: String) -> [String: Any]? {
        guard line.hasPrefix("data:"),
              let object = try? JSONSerialization.jsonObject(
                with: Data(line.dropFirst(5).trimmingCharacters(in: .whitespaces).utf8)) as? [String: Any],
              object["type"] as? String == "response.output_item.done" else { return nil }
        return object["item"] as? [String: Any]
    }

    public func stream(instructions: String, context: ConversationContext) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (token, model) = try await connection.credentials()
                    let request = try Self.request(
                        token: token, body: Self.body(model: model, instructions: instructions, context: context))

                    let (status, lines) = try await connection.send(request)
                    guard status == 200 else {
                        var body = ""
                        for try await line in lines where body.count < 4000 { body += line }
                        throw Self.refusal(status: status, code: ChatGPTSignIn.errorCode(in: Data(body.utf8)))
                    }

                    var text = ""
                    var finished = false
                    for try await line in lines {
                        try Task.checkCancellation()
                        switch Self.event(line) {
                        case .text(let more):
                            text += more
                            continuation.yield(text)
                        case .done:
                            finished = true
                        case .cutShort:
                            if !text.isEmpty { continuation.yield(text + "…"); finished = true }
                        case .failed(let code):
                            throw Self.refusal(status: nil, code: code)
                        case nil:
                            continue
                        }
                        if finished { break }
                    }
                    // Only a completed answer counts.
                    guard finished else {
                        throw LanguageModelError.unavailable("The answer from ChatGPT was interrupted.")
                    }
                    guard !text.isEmpty else { throw LanguageModelError.emptyReply }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    enum Event: Equatable {
        case text(String)
        case done
        case cutShort
        case failed(String?)
    }

    /// One line of the event stream. Only `data:` lines matter.
    static func event(_ line: String) -> Event? {
        guard line.hasPrefix("data:"),
              let object = try? JSONSerialization.jsonObject(
                with: Data(line.dropFirst(5).trimmingCharacters(in: .whitespaces).utf8)) as? [String: Any],
              let type = object["type"] as? String else { return nil }
        switch type {
        case "response.output_text.delta", "response.refusal.delta":
            return (object["delta"] as? String).map(Event.text)
        case "response.completed":
            return .done
        case "response.incomplete":
            return .cutShort
        case "response.failed":
            let response = object["response"] as? [String: Any]
            return .failed((response?["error"] as? [String: Any])?["code"] as? String)
        case "error":
            return .failed(object["code"] as? String)
        default:
            return nil
        }
    }

    /// OpenAI's refusals in plain words. It never switches to another way of paying by itself.
    static func refusal(status: Int?, code: String?) -> LanguageModelError {
        let reason: String
        switch (code, status) {
        case ("subscription_sharing_usage_limit_exceeded", _), (_, 429):
            reason = "You've reached a ChatGPT usage limit. Check Usage in ChatGPT's settings."
        case ("subscription_sharing_user_not_eligible", _):
            reason = "Your ChatGPT account isn't allowed to use its plan in other apps."
        case ("subscription_sharing_usage_unavailable", _), ("subscription_sharing_user_unavailable", _), (_, 503):
            reason = "ChatGPT isn't available just now. Try again shortly."
        case ("model_not_found", _):
            reason = "Your plan doesn't include that model. Choose another in the control window."
        case ("subscription_sharing_invalid_user", _), (_, 401):
            reason = "ChatGPT didn't accept the sign-in. Sign in again in the control window."
        case (_, 403):
            reason = "ChatGPT refused the request. It may not be offered where you are."
        default:
            let detail = code.map { " (\($0.prefix(60)))" } ?? status.map { " (status \($0))" } ?? ""
            reason = "ChatGPT couldn't answer\(detail)."
        }
        return .unavailable(reason)
    }
}

/// Sends each question to one of two responders, as the user has chosen at that moment.
public struct SelectingResponder: AssistantResponder {
    private let usesSecond: @Sendable () async -> Bool
    private let first: any AssistantResponder
    private let second: any AssistantResponder

    public init(
        first: any AssistantResponder, second: any AssistantResponder,
        usesSecond: @escaping @Sendable () async -> Bool
    ) {
        self.first = first
        self.second = second
        self.usesSecond = usesSecond
    }

    private func chosen() async -> any AssistantResponder {
        await usesSecond() ? second : first
    }

    public func reply(to history: [ConversationMessage]) async throws -> String {
        try await chosen().reply(to: history)
    }

    public func replyStream(to history: [ConversationMessage]) -> AsyncThrowingStream<ReplyProgress, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await progress in await chosen().replyStream(to: history) {
                        continuation.yield(progress)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Only the chosen one gets ready, so the on-device model isn't loaded for nothing.
    public func prepare() async {
        await chosen().prepare()
    }
}
