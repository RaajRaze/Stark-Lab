import Foundation
import Network
import StarkLabCore

/// Waits, on this Mac only, for the one reply the browser brings back after signing in.
///
/// It is bound to 127.0.0.1, so nothing outside the Mac can reach it, answers only the callback
/// path carrying this attempt's random value, and closes as soon as that arrives.
final class LoopbackCallback: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.starklab.assistant.signin")
    private let expectedState: String
    // Everything below is touched only on `queue`.
    private var listener: NWListener?
    private var waiting: CheckedContinuation<[String: String], Error>?
    private var result: Result<[String: String], Error>?

    init(expectedState: String) {
        self.expectedState = expectedState
    }

    /// Starts listening and returns the port. Zero asks for any free one.
    func start(port: UInt16) async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(
            host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        return try await withCheckedThrowingContinuation { continuation in
            let once = Once()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.claim() { continuation.resume(returning: listener.port?.rawValue ?? port) }
                case .failed(let error):
                    listener.cancel()
                    if once.claim() { continuation.resume(throwing: error) }
                case .cancelled:
                    if once.claim() { continuation.resume(throwing: CancellationError()) }
                default:
                    break
                }
            }
            queue.async { self.listener = listener }
            listener.start(queue: queue)
        }
    }

    /// The query of the callback, once the browser delivers it.
    func reply() async throws -> [String: String] {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    if let result = self.result {
                        continuation.resume(with: result)
                    } else {
                        self.waiting = continuation
                    }
                }
            }
        } onCancel: {
            self.stop()
        }
    }

    func stop() {
        queue.async {
            self.finish(.failure(CancellationError()))
        }
    }

    /// On `queue`. Only the first result counts.
    private func finish(_ outcome: Result<[String: String], Error>) {
        listener?.cancel()
        listener = nil
        guard result == nil else { return }
        result = outcome
        waiting?.resume(with: outcome)
        waiting = nil
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, soFar: Data())
    }

    private func read(_ connection: NWConnection, soFar: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, done, error in
            guard let self else { return }
            let request = soFar + (data ?? Data())
            let text = String(decoding: request, as: UTF8.self)
            if let end = text.range(of: "\r\n") {
                self.answer(connection, requestLine: String(text[..<end.lowerBound]))
            } else if done || error != nil || request.count > 32_768 {
                connection.cancel()
            } else {
                self.read(connection, soFar: request)
            }
        }
    }

    private func answer(_ connection: NWConnection, requestLine: String) {
        let parts = requestLine.split(separator: " ")
        var query: [String: String] = [:]
        var isOurs = false
        if parts.count >= 2, parts[0] == "GET",
           let url = URLComponents(string: "http://127.0.0.1" + parts[1]), url.path == ChatGPTSignIn.callbackPath {
            for item in url.queryItems ?? [] { query[item.name] = item.value ?? "" }
            isOurs = query["state"] == expectedState
        }
        let page = isOurs
            ? "<h2>STARK LAB</h2><p>You can close this window and go back to STARK LAB.</p>"
            : "<p>Nothing here.</p>"
        let body = "<!doctype html><meta charset=\"utf-8\"><body style=\"font-family:-apple-system\">\(page)</body>"
        let response = "HTTP/1.1 \(isOurs ? "200 OK" : "404 Not Found")\r\n"
            + "Content-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\n"
            + "Cache-Control: no-store\r\nConnection: close\r\n\r\n\(body)"
        let arrived = isOurs ? query : nil
        connection.send(content: Data(response.utf8), completion: .contentProcessed { [weak self] _ in
            connection.cancel()
            if let arrived { self?.finish(.success(arrived)) }
        })
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var used = false
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if used { return false }
            used = true
            return true
        }
    }
}
