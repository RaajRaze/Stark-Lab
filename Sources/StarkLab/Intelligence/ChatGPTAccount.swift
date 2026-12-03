import AppKit
import Observation
import Security
import StarkLabCore

/// The ChatGPT sign-in: its state for the interface, the tokens in the Keychain, and the network.
@MainActor
@Observable
final class ChatGPTAccount {
    enum Phase: Equatable {
        case signedOut
        case signingIn
        case signedIn(email: String)
    }

    private static let useKey = "useChatGPT"
    private static let modelKey = "chatGPTModel"
    private static let hostKey = "chatGPTHostID"
    private static let welcomeKey = "chatGPTWelcomed"
    private static let controlKey = "chatGPTControlsMac"
    private static let signInWait: Duration = .seconds(180)

    private(set) var phase = Phase.signedOut
    private(set) var problem: String?
    private(set) var models: [ChatGPTModelChoice] = []
    /// Shown once, after the first sign-in.
    private(set) var showsWelcome = false

    /// Whether questions go to ChatGPT. Off until chosen; never switched on behind the user's back.
    var answersWithChatGPT: Bool {
        didSet { UserDefaults.standard.set(answersWithChatGPT, forKey: Self.useKey) }
    }

    /// Whether ChatGPT may operate the Mac. Off unless the user turns it on.
    var controlsMac: Bool {
        didSet { UserDefaults.standard.set(controlsMac, forKey: Self.controlKey) }
    }

    var canControlMac: Bool { answersWithChatGPT && controlsMac }

    var selectedModel: String {
        didSet { UserDefaults.standard.set(selectedModel, forKey: Self.modelKey) }
    }

    @ObservationIgnored private var credential: ChatGPTCredential?
    @ObservationIgnored private var signInTask: Task<Void, Never>?
    @ObservationIgnored private var refreshing: Task<Void, Error>?

    init() {
        answersWithChatGPT = UserDefaults.standard.bool(forKey: Self.useKey)
        controlsMac = UserDefaults.standard.bool(forKey: Self.controlKey)
        selectedModel = UserDefaults.standard.string(forKey: Self.modelKey) ?? ""
        credential = Keychain.read().flatMap { try? JSONDecoder().decode(ChatGPTCredential.self, from: $0) }
        showCurrent()
    }

    var isSignedIn: Bool { credential?.isSignedIn == true }

    private func showCurrent() {
        if let credential, credential.isSignedIn {
            phase = .signedIn(email: credential.email)
        } else {
            phase = .signedOut
        }
    }

    private func save(_ new: ChatGPTCredential?) {
        credential = new
        guard let new, let data = try? JSONEncoder().encode(new) else {
            Keychain.delete()
            return
        }
        if !Keychain.write(data) {
            problem = "macOS wouldn't save the sign-in in your Keychain, so it will be lost when you quit."
        }
    }

    // MARK: - Signing in and out

    func signIn() {
        guard phase != .signingIn else { return }
        problem = nil
        phase = .signingIn
        signInTask = Task {
            do {
                try await authorise()
            } catch is CancellationError {
                // CANCEL has already updated the panel, and a new attempt may have begun.
                if Task.isCancelled { return }
                problem = "Sign-in timed out. Press the button to try again."
            } catch let failure as ChatGPTSignIn.Failure {
                // A saved registration that can't work any more is dropped, so the next try starts afresh.
                if failure == .differentAccount || failure.errorDescription?.contains("invalid_client") == true {
                    save(nil)
                }
                problem = failure.errorDescription
            } catch {
                problem = "I couldn't sign in. \(error.localizedDescription)"
            }
            showCurrent()
        }
    }

    func cancelSignIn() {
        signInTask?.cancel()
        showCurrent()
    }

    private func authorise() async throws {
        let hostID = Self.hostID()
        let attempt = ChatGPTSignIn.Attempt()
        let registered = credential

        var listener = LoopbackCallback(expectedState: attempt.state)
        let port: UInt16
        do {
            port = try await listener.start(port: ChatGPTSignIn.preferredPort)
        } catch {
            // Another app is using the usual port.
            listener = LoopbackCallback(expectedState: attempt.state)
            port = try await listener.start(port: 0)
        }
        defer { listener.stop() }

        guard let page = ChatGPTSignIn.authorizeURL(
            attempt: attempt, port: port, hostID: hostID, registered: registered)
        else { throw ChatGPTSignIn.Failure.server("I couldn't make the sign-in address.") }
        NSWorkspace.shared.open(page)

        let timeout = Task { [listener] in
            try await Task.sleep(for: Self.signInWait)
            listener.stop()
        }
        defer { timeout.cancel() }
        let query = try await listener.reply()
        try Task.checkCancellation()

        let (code, clientID) = try ChatGPTSignIn.callback(
            query, attempt: attempt, registeredID: registered?.clientID)
        // Keep the registration even if what follows fails.
        if registered == nil { save(ChatGPTCredential(clientID: clientID, subject: "", email: "")) }

        let (data, status) = try await Self.post(
            ChatGPTSignIn.tokenAddress,
            ChatGPTSignIn.exchangeForm(code: code, clientID: clientID, attempt: attempt, port: port))
        let tokens = try ChatGPTSignIn.tokens(from: data, status: status)
        guard let idToken = tokens.idToken else { throw ChatGPTSignIn.Failure.badIdentity }
        let keys = try await Self.get(ChatGPTSignIn.keysAddress, token: nil)
        let who = try ChatGPTSignIn.identity(
            idToken: idToken, keys: keys, clientID: clientID, nonce: attempt.nonce)
        if let registered, !registered.subject.isEmpty, registered.subject != who.subject {
            throw ChatGPTSignIn.Failure.differentAccount
        }
        try Task.checkCancellation()

        var signedIn = ChatGPTCredential(clientID: clientID, subject: who.subject, email: who.email)
        signedIn.apply(tokens, at: Date())
        guard signedIn.scopes.contains(ChatGPTSignIn.planScope) else {
            throw ChatGPTSignIn.Failure.planNotAllowed
        }
        save(signedIn)
        answersWithChatGPT = true
        showsWelcome = !UserDefaults.standard.bool(forKey: Self.welcomeKey)
        showCurrent()
        NSApp.activate()
        await loadModels()
    }

    func dismissWelcome() {
        showsWelcome = false
        UserDefaults.standard.set(true, forKey: Self.welcomeKey)
    }

    func signOut() {
        guard let current = credential else { return }
        answersWithChatGPT = false
        controlsMac = false
        showsWelcome = false
        models = []
        problem = nil
        var signedOut = current
        signedOut.signOut()
        save(signedOut)
        showCurrent()
        guard let refreshToken = current.refreshToken else { return }
        Task {
            let form = ChatGPTSignIn.revokeForm(refreshToken: refreshToken, clientID: current.clientID)
            for wait in [0, 1, 3] {
                try? await Task.sleep(for: .seconds(wait))
                if (try? await Self.post(ChatGPTSignIn.revokeAddress, form))?.1 == 200 { return }
            }
            problem = "Signed out on this Mac, but OpenAI didn't confirm it. You can disconnect STARK LAB in ChatGPT's settings."
        }
    }

    // MARK: - Tokens and models

    /// A token that is still good, renewing it first if need be.
    private func accessToken() async throws -> String {
        guard let current = credential, current.isSignedIn else {
            throw LanguageModelError.unavailable("Sign in to ChatGPT in the control window first.")
        }
        if current.needsRefresh(at: Date()) {
            // One renewal at a time: each one replaces the refresh token.
            let task = refreshing ?? Task { try await refresh() }
            refreshing = task
            defer { refreshing = nil }
            try await task.value
        }
        guard let token = credential?.accessToken else {
            throw LanguageModelError.unavailable("Sign in to ChatGPT again in the control window.")
        }
        return token
    }

    private func refresh() async throws {
        guard var current = credential, let refreshToken = current.refreshToken else { return }
        do {
            let (data, status) = try await Self.post(
                ChatGPTSignIn.tokenAddress,
                ChatGPTSignIn.refreshForm(refreshToken: refreshToken, clientID: current.clientID))
            current.apply(try ChatGPTSignIn.tokens(from: data, status: status), at: Date())
            // Signing out while this was under way must stay signed out.
            guard credential?.refreshToken == refreshToken else { return }
            save(current)
        } catch ChatGPTSignIn.Failure.expired {
            current.signOut()
            save(current)
            problem = ChatGPTSignIn.Failure.expired.errorDescription
            showCurrent()
            throw LanguageModelError.unavailable("The ChatGPT sign-in has expired. Sign in again in the control window.")
        } catch {
            // A passing network problem must not erase the sign-in.
            throw LanguageModelError.unavailable("I couldn't renew the ChatGPT sign-in. Check your internet connection.")
        }
    }

    func loadModels() async {
        guard isSignedIn else { return }
        do {
            let token = try await accessToken()
            let data = try await Self.get("\(ChatGPTSignIn.resource)/models", token: token)
            models = ChatGPTModelChoice.list(from: data)
            selectedModel = ChatGPTModelChoice.pick(saved: selectedModel, from: models) ?? ""
            if models.isEmpty { problem = "ChatGPT didn't list any models for your account." }
        } catch {
            problem = "I couldn't get the list of models. \(error.localizedDescription)"
        }
    }

    fileprivate func currentCredentials() async throws -> (token: String, model: String) {
        let token = try await accessToken()
        if selectedModel.isEmpty { await loadModels() }
        guard !selectedModel.isEmpty else {
            throw LanguageModelError.unavailable("I don't have a ChatGPT model to use. Open the control window.")
        }
        return (token, selectedModel)
    }

    private static func hostID() -> String {
        if let saved = UserDefaults.standard.string(forKey: hostKey) { return saved }
        let new = "urn:uuid:\(UUID().uuidString.lowercased())"
        UserDefaults.standard.set(new, forKey: hostKey)
        return new
    }

    // MARK: - Network

    /// Only HTTPS to OpenAI's two hosts, and never following a redirect elsewhere.
    private static func request(_ address: String) throws -> URLRequest {
        guard let url = URL(string: address), url.scheme == "https",
              let host = url.host(), ChatGPTSignIn.hosts.contains(host) else {
            throw ChatGPTSignIn.Failure.server("Refused to contact that address.")
        }
        return URLRequest(url: url, timeoutInterval: 30)
    }

    private static func post(_ address: String, _ form: [(String, String)]) async throws -> (Data, Int) {
        var request = try request(address)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = ChatGPTSignIn.form(form)
        let (data, response) = try await OpenAISession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private static func get(_ address: String, token: String?) async throws -> Data {
        var request = try request(address)
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await OpenAISession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw ChatGPTSignIn.Failure.server("OpenAI answered with status \(status).")
        }
        return data
    }
}

extension ChatGPTAccount: ChatGPTConnection {
    nonisolated func credentials() async throws -> (token: String, model: String) {
        try await currentCredentials()
    }

    nonisolated func send(_ request: URLRequest) async throws -> (status: Int, lines: AsyncThrowingStream<String, Error>) {
        let unreachable = LanguageModelError.unavailable("I couldn't reach OpenAI. Check your internet connection.")
        guard request.url?.scheme == "https", let host = request.url?.host(), ChatGPTSignIn.hosts.contains(host) else {
            throw unreachable
        }
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await OpenAISession.shared.bytes(for: request)
        } catch {
            try Task.checkCancellation()
            throw unreachable
        }
        let lines = AsyncThrowingStream<String, Error> { continuation in
            let task = Task {
                do {
                    for try await line in bytes.lines { continuation.yield(line) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: unreachable)
                }
            }
            // Stop ends the download.
            continuation.onTermination = { _ in
                task.cancel()
                bytes.task.cancel()
            }
        }
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, lines)
    }
}

/// No cookies, cache or other history, and redirects are refused.
private enum OpenAISession {
    static let shared = URLSession(configuration: .ephemeral, delegate: NoRedirects(), delegateQueue: nil)

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}

/// One item in the login Keychain, readable by STARK LAB.
private enum Keychain {
    private static var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.starklab.assistant.chatgpt",
         kSecAttrAccount: "sign-in"]
    }

    static func read() -> Data? {
        var wanted = query
        wanted[kSecReturnData] = true
        var found: CFTypeRef?
        return SecItemCopyMatching(wanted as CFDictionary, &found) == errSecSuccess ? found as? Data : nil
    }

    static func write(_ data: Data) -> Bool {
        let update = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if update == errSecSuccess { return true }
        var item = query
        item[kSecValueData] = data
        item[kSecAttrLabel] = "STARK LAB ChatGPT sign-in"
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func delete() {
        SecItemDelete(query as CFDictionary)
    }
}
