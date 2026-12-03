import Foundation
import Security
import Testing

@testable import StarkLabCore

private func query(_ url: URL) -> [String: String] {
    Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
        .map { ($0.name, $0.value ?? "") })
}

private let attempt = ChatGPTSignIn.Attempt(
    state: "the-state", nonce: "the-nonce", verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1gBqy2UkbLY0V47J")

private let saved = ChatGPTCredential(clientID: "oaiapp_1", subject: "user-1", email: "a@b.test")

@Suite struct ChatGPTSignInTests {
    @Test func theChallengeIsTheHashOfTheVerifier() {
        // The worked example in RFC 7636.
        let example = ChatGPTSignIn.Attempt(
            state: "s", nonce: "n", verifier: "dBjftJeZ4CVP-mB92K27uhbUJU1gYMqmY4PVWCYtK3Q")
        #expect(example.challenge.count == 43)
        #expect(!example.challenge.contains("="))
        let fresh = ChatGPTSignIn.Attempt(), other = ChatGPTSignIn.Attempt()
        #expect(fresh.state != other.state && fresh.verifier != other.verifier && fresh.verifier.count == 43)
    }

    @Test func theFirstSignInRegisters() throws {
        let url = try #require(ChatGPTSignIn.authorizeURL(
            attempt: attempt, port: 1455, hostID: "urn:uuid:abc", registered: nil))
        #expect(url.scheme == "https" && url.host() == "auth.openai.com" && url.path == "/api/accounts/authorize")
        let items = query(url)
        #expect(items["client_id"] == "dynamic_agent_client")
        #expect(items["agent_name_hint"] == "STARK LAB")
        #expect(items["redirect_uri"] == "http://127.0.0.1:1455/auth/callback")
        #expect(items["scope"] == "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct")
        #expect(items["resource"] == "https://api.openai.com/v1")
        #expect(items["code_challenge_method"] == "S256" && items["state"] == "the-state" && items["nonce"] == "the-nonce")
    }

    @Test func laterSignInsReuseTheRegistration() throws {
        let url = try #require(ChatGPTSignIn.authorizeURL(
            attempt: attempt, port: 5000, hostID: "urn:uuid:abc", registered: saved))
        let items = query(url)
        #expect(items["client_id"] == "oaiapp_1" && items["agent_name_hint"] == nil)
        #expect(items["login_hint"] == "a@b.test")
    }

    @Test func theCallbackMustMatchThisAttempt() throws {
        let good = ["state": "the-state", "code": "c1", "client_id": "oaiapp_9"]
        let result = try ChatGPTSignIn.callback(good, attempt: attempt, registeredID: nil)
        #expect(result.code == "c1" && result.clientID == "oaiapp_9")
        #expect(try ChatGPTSignIn.callback(["state": "the-state", "code": "c2"], attempt: attempt, registeredID: "oaiapp_1").clientID == "oaiapp_1")
        for bad in [
            ["state": "other", "code": "c1", "client_id": "oaiapp_9"],
            ["state": "the-state", "client_id": "oaiapp_9"],
            ["state": "the-state", "code": "c1"],
            ["state": "the-state", "code": "c1", "client_id": "dynamic_agent_client"],
        ] {
            #expect(throws: ChatGPTSignIn.Failure.badCallback) {
                try ChatGPTSignIn.callback(bad, attempt: attempt, registeredID: nil)
            }
        }
        #expect(throws: ChatGPTSignIn.Failure.badCallback) {
            try ChatGPTSignIn.callback(good, attempt: attempt, registeredID: "oaiapp_1")
        }
        #expect(throws: ChatGPTSignIn.Failure.declined) {
            try ChatGPTSignIn.callback(["state": "the-state", "error": "access_denied"], attempt: attempt, registeredID: nil)
        }
    }

    @Test func formsEncodeEverythingSpecial() {
        let body = String(decoding: ChatGPTSignIn.form([("a", "x y&z=+/"), ("b", "1")]), as: UTF8.self)
        #expect(body == "a=x%20y%26z%3D%2B%2F&b=1")
        let exchange = ChatGPTSignIn.exchangeForm(code: "c", clientID: "id", attempt: attempt, port: 1455)
        #expect(exchange.contains { $0 == ("grant_type", "authorization_code") })
        #expect(!exchange.contains { $0.0 == "client_secret" })
    }

    @Test func tokensAreReadAndSpentOnesRecognised() throws {
        let reply = Data(#"{"access_token":"a","refresh_token":"r","id_token":"i","expires_in":3600,"scope":"openid chatgpt.tokens.use.direct"}"#.utf8)
        let tokens = try ChatGPTSignIn.tokens(from: reply, status: 200)
        var credential = saved
        let now = Date(timeIntervalSince1970: 1000)
        credential.apply(tokens, at: now)
        #expect(credential.isSignedIn)
        #expect(!credential.needsRefresh(at: now) && credential.needsRefresh(at: now.addingTimeInterval(3400)))
        // A refresh that doesn't repeat the scopes keeps them.
        credential.apply(try ChatGPTSignIn.tokens(from: Data(#"{"access_token":"a2","refresh_token":"r2"}"#.utf8), status: 200), at: now)
        #expect(credential.refreshToken == "r2" && credential.isSignedIn)
        credential.signOut()
        #expect(!credential.isSignedIn && credential.clientID == "oaiapp_1")
        #expect(throws: ChatGPTSignIn.Failure.expired) {
            try ChatGPTSignIn.tokens(from: Data(#"{"error":"invalid_grant"}"#.utf8), status: 400)
        }
        #expect(throws: ChatGPTSignIn.Failure.expired) {
            try ChatGPTSignIn.tokens(from: Data(#"{"error":{"code":"refresh_token_reused"}}"#.utf8), status: 401)
        }
    }

    @Test func withoutThePlanPermissionItIsNotSignedIn() throws {
        var credential = saved
        credential.apply(try ChatGPTSignIn.tokens(
            from: Data(#"{"access_token":"a","refresh_token":"r","scope":"openid email"}"#.utf8), status: 200), at: Date())
        #expect(!credential.isSignedIn)
    }
}

/// A throwaway key that signs ID tokens the way OpenAI does.
private struct Signer {
    let key: SecKey
    let published: Data

    init() throws {
        var error: Unmanaged<CFError>?
        key = try #require(SecKeyCreateRandomKey(
            [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, &error))
        let publicKey = try #require(SecKeyCopyPublicKey(key))
        let der = try #require(SecKeyCopyExternalRepresentation(publicKey, &error)) as Data
        // SEQUENCE { INTEGER n, INTEGER e }
        var index = 0
        let bytes = Array(der)
        func length() -> Int {
            let first = Int(bytes[index]); index += 1
            guard first & 0x80 != 0 else { return first }
            var total = 0
            for _ in 0..<(first & 0x7f) { total = total << 8 | Int(bytes[index]); index += 1 }
            return total
        }
        index = 1
        _ = length()
        func integer() -> Data {
            index += 1
            let count = length()
            defer { index += count }
            return Data(bytes[index..<index + count].drop { $0 == 0 })
        }
        let n = integer(), e = integer()
        published = Data(#"{"keys":[{"kid":"k1","kty":"RSA","n":"\#(n.base64URL)","e":"\#(e.base64URL)"}]}"#.utf8)
    }

    func token(_ claims: [String: Any], algorithm: String = "RS256") throws -> String {
        let head = Data(#"{"alg":"\#(algorithm)","kid":"k1"}"#.utf8).base64URL
        let body = try JSONSerialization.data(withJSONObject: claims).base64URL
        var error: Unmanaged<CFError>?
        let signature = try #require(SecKeyCreateSignature(
            key, .rsaSignatureMessagePKCS1v15SHA256, Data("\(head).\(body)".utf8) as CFData, &error)) as Data
        return "\(head).\(body).\(signature.base64URL)"
    }
}

@Suite struct ChatGPTIdentityTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)
    private var claims: [String: Any] {
        ["iss": "https://auth.openai.com", "aud": "oaiapp_1", "exp": 1_000_600, "nonce": "the-nonce",
         "sub": "user-1", "email": "a@b.test"]
    }

    private func check(_ token: String, _ signer: Signer) throws -> ChatGPTSignIn.Identity {
        try ChatGPTSignIn.identity(
            idToken: token, keys: signer.published, clientID: "oaiapp_1", nonce: "the-nonce", now: now)
    }

    @Test func aProperlySignedTokenIsAccepted() throws {
        let signer = try Signer()
        let who = try check(try signer.token(claims), signer)
        #expect(who == ChatGPTSignIn.Identity(subject: "user-1", email: "a@b.test"))
    }

    @Test func anythingWrongIsRefused() throws {
        let signer = try Signer()
        let changes: [(String, Any)] = [
            ("iss", "https://evil.example"), ("aud", "oaiapp_2"), ("exp", 999_000), ("nonce", "other"), ("sub", ""),
        ]
        for (name, value) in changes {
            var changed = claims
            changed[name] = value
            let token = try signer.token(changed)
            #expect(throws: ChatGPTSignIn.Failure.badIdentity, "\(name)") { try check(token, signer) }
        }
        let unsigned = try signer.token(claims, algorithm: "none")
        #expect(throws: ChatGPTSignIn.Failure.badIdentity) { try check(unsigned, signer) }
        // Signed by someone else's key.
        let forged = try Signer().token(claims)
        #expect(throws: ChatGPTSignIn.Failure.badIdentity) { try check(forged, signer) }
        #expect(throws: ChatGPTSignIn.Failure.badIdentity) { try check("not.a.token", signer) }
    }
}

private actor FakeConnection: ChatGPTConnection {
    let status: Int
    let reply: [String]
    private(set) var requests: [URLRequest] = []

    init(status: Int = 200, reply: [String]) {
        self.status = status
        self.reply = reply
    }

    func credentials() async throws -> (token: String, model: String) { ("secret-token", "gpt-test") }

    func send(_ request: URLRequest) async throws -> (status: Int, lines: AsyncThrowingStream<String, Error>) {
        requests.append(request)
        let reply = reply
        return (status, AsyncThrowingStream { continuation in
            for line in reply { continuation.yield(line) }
            continuation.finish()
        })
    }
}

private func delta(_ text: String) -> String { #"data: {"type":"response.output_text.delta","delta":"\#(text)"}"# }
private let completed = #"data: {"type":"response.completed","response":{}}"#
private let context = ConversationContext(
    earlier: [ConversationExchange(user: "hi", assistant: "hello")], prompt: "why is the sky blue")

@Suite struct ChatGPTModelTests {
    private func snapshots(_ connection: FakeConnection) async throws -> [String] {
        var seen: [String] = []
        for try await text in ChatGPTModel(connection: connection).stream(instructions: "Be brief.", context: context) {
            seen.append(text)
        }
        return seen
    }

    @Test func theAnswerGrowsAsItArrives() async throws {
        let connection = FakeConnection(reply: ["event: x", delta("Light "), delta("scatters."), completed])
        #expect(try await snapshots(connection) == ["Light ", "Light scatters."])
    }

    @Test func theRequestHasOnlyWhatThisRouteAllows() async throws {
        let connection = FakeConnection(reply: [delta("a"), completed])
        _ = try await snapshots(connection)
        let request = try #require(await connection.requests.first)
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/responses")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret-token")
        let body = try #require(try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
        #expect(Set(body.keys) == ["model", "instructions", "input", "store", "stream"])
        #expect(body["store"] as? Bool == false && body["stream"] as? Bool == true)
        let input = try #require(body["input"] as? [[String: String]])
        #expect(input.map { $0["role"] } == ["user", "assistant", "user"])
        #expect(input.last?["content"] == "why is the sky blue")
    }

    @Test func anInterruptedAnswerIsNotCalledComplete() async {
        await #expect(throws: LanguageModelError.unavailable("The answer from ChatGPT was interrupted.")) {
            try await snapshots(FakeConnection(reply: [delta("Half")]))
        }
    }

    @Test func aUsageLimitIsSaidPlainly() async {
        let limit = ChatGPTModel.refusal(status: nil, code: "subscription_sharing_usage_limit_exceeded")
        await #expect(throws: limit) {
            try await snapshots(FakeConnection(reply: [
                #"data: {"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}"#,
            ]))
        }
        await #expect(throws: limit) {
            try await snapshots(FakeConnection(status: 429, reply: [#"{"detail":"slow down"}"#]))
        }
        #expect(limit.errorDescription?.contains("usage limit") == true)
    }

    @Test func withoutControlItPointsToTheSwitch() {
        let text = ModelResponder.chatGPTInstructions(on: Date(timeIntervalSince1970: 0))
        #expect(text.contains("\"Let STARK control my Mac\" is off"))
    }

    @Test func aFailureBecomesAReplyNotACrash() async throws {
        let responder = ModelResponder(
            model: ChatGPTModel(connection: FakeConnection(status: 401, reply: ["{}"])),
            instructions: { ModelResponder.chatGPTInstructions(on: $0) })
        let reply = try await responder.reply(to: [ConversationMessage(role: .user, text: "hi")])
        #expect(reply.contains("Sign in again") && reply.contains("I can still open your apps"))
    }

    @Test func modelsAreFilteredAndASmallOnePreferred() {
        let data = Data(#"{"models":[{"slug":"gpt-big","display_name":"Big","visibility":"list"},{"slug":"hidden","visibility":"hide"},{"slug":"gpt-6-luna","display_name":"Luna","visibility":"list"}]}"#.utf8)
        let models = ChatGPTModelChoice.list(from: data)
        #expect(models.map(\.id) == ["gpt-big", "gpt-6-luna"])
        #expect(ChatGPTModelChoice.pick(saved: nil, from: models) == "gpt-6-luna")
        #expect(ChatGPTModelChoice.pick(saved: "gpt-big", from: models) == "gpt-big")
        #expect(ChatGPTModelChoice.pick(saved: "gone", from: models) == "gpt-6-luna")
        #expect(ChatGPTModelChoice.pick(saved: nil, from: []) == nil)
    }
}

private struct Named: AssistantResponder {
    let name: String
    func reply(to history: [ConversationMessage]) async throws -> String { name }
}

private actor Choice {
    var second = false
    func set(_ value: Bool) { second = value }
}

@Suite struct SelectingResponderTests {
    @Test func theSwitchDecidesWhoAnswers() async throws {
        let choice = Choice()
        let responder = SelectingResponder(
            first: Named(name: "on-device"), second: Named(name: "chatgpt"), usesSecond: { await choice.second })
        let question = [ConversationMessage(role: .user, text: "hello there friend")]
        #expect(try await responder.reply(to: question) == "on-device")
        await choice.set(true)
        #expect(try await responder.reply(to: question) == "chatgpt")
        var streamed = ""
        for try await progress in responder.replyStream(to: question) { streamed = progress.text }
        #expect(streamed == "chatgpt")
    }
}
