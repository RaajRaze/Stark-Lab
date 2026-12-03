import CryptoKit
import Foundation
import Security

/// "Sign in with ChatGPT" for locally run apps, as OpenAI documents it (read 3 December 2026):
/// https://developers.openai.com/siwc/token-sharing-open-source
///
/// A browser sign-in with PKCE and a loopback callback. There is no client secret or API key: the
/// first sign-in registers STARK LAB, and OpenAI issues a client ID that is reused afterwards.
public enum ChatGPTSignIn {
    public static let issuer = "https://auth.openai.com"
    public static let authorizeAddress = "https://auth.openai.com/api/accounts/authorize"
    public static let tokenAddress = "https://auth.openai.com/api/accounts/oauth/token"
    public static let revokeAddress = "https://auth.openai.com/api/accounts/oauth/revoke"
    public static let keysAddress = "https://auth.openai.com/.well-known/jwks.json"
    public static let resource = "https://api.openai.com/v1"
    /// The only places STARK LAB sends anything for ChatGPT.
    public static let hosts: Set<String> = ["auth.openai.com", "api.openai.com"]
    public static let usagePage = "https://chatgpt.com/settings/usage"

    static let appName = "STARK LAB"
    /// Used once, to register. Never saved or used to exchange a code.
    static let registrationID = "dynamic_agent_client"
    /// The permission to use the user's plan.
    public static let planScope = "chatgpt.tokens.use.direct"
    static let scopes = "openid profile email offline_access resource.invoke \(planScope)"
    public static let callbackPath = "/auth/callback"
    public static let preferredPort: UInt16 = 1455

    public enum Failure: LocalizedError, Equatable {
        case declined
        case planNotAllowed
        case badCallback
        case badIdentity
        case differentAccount
        /// The saved sign-in no longer works and has to be done again.
        case expired
        case server(String)

        public var errorDescription: String? {
            switch self {
            case .declined: "Sign-in was cancelled in the browser."
            case .planNotAllowed: "ChatGPT didn't allow STARK LAB to use your plan. Try again and allow it."
            case .badCallback: "The browser sent back something unexpected, so nothing was saved."
            case .badIdentity: "I couldn't verify who signed in, so nothing was saved."
            case .differentAccount: "That's a different ChatGPT account from the one saved. Try signing in again."
            case .expired: "The ChatGPT sign-in has expired. Sign in again in the control window."
            case .server(let reason): reason
            }
        }
    }

    /// The fresh random values belonging to one attempt.
    public struct Attempt: Equatable, Sendable {
        public let state: String
        public let nonce: String
        public let verifier: String

        public init(state: String, nonce: String, verifier: String) {
            self.state = state
            self.nonce = nonce
            self.verifier = verifier
        }

        public init() {
            self.init(state: Self.random(), nonce: Self.random(), verifier: Self.random())
        }

        var challenge: String {
            Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        }

        private static func random() -> String {
            SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64URL
        }
    }

    public static func redirectAddress(port: UInt16) -> String {
        "http://127.0.0.1:\(port)\(callbackPath)"
    }

    /// The page to open in the browser. `registered` is what was saved from an earlier sign-in.
    public static func authorizeURL(
        attempt: Attempt, port: UInt16, hostID: String, registered: ChatGPTCredential?
    ) -> URL? {
        var items: [(String, String)] = [("client_id", registered?.clientID ?? registrationID)]
        if let registered {
            if !registered.email.isEmpty { items.append(("login_hint", registered.email)) }
        } else {
            items.append(("agent_name_hint", appName))
        }
        items += [
            ("ext_agent_host_id", hostID), ("response_type", "code"),
            ("redirect_uri", redirectAddress(port: port)), ("scope", scopes), ("resource", resource),
            ("state", attempt.state), ("nonce", attempt.nonce),
            ("code_challenge_method", "S256"), ("code_challenge", attempt.challenge),
        ]
        return WebAddress.link(authorizeAddress, items)
    }

    /// Reads what the browser brought back: the code and the client ID to use with it.
    public static func callback(
        _ query: [String: String], attempt: Attempt, registeredID: String?
    ) throws -> (code: String, clientID: String) {
        // Anything not carrying this attempt's state isn't ours.
        guard query["state"] == attempt.state else { throw Failure.badCallback }
        if let error = query["error"] {
            throw error == "access_denied" ? Failure.declined : Failure.server("Sign-in failed: \(error.prefix(80)).")
        }
        guard let code = query["code"], !code.isEmpty else { throw Failure.badCallback }
        if let registeredID {
            if let sent = query["client_id"], sent != registeredID { throw Failure.badCallback }
            return (code, registeredID)
        }
        guard let issued = query["client_id"], !issued.isEmpty, issued != registrationID else {
            throw Failure.badCallback
        }
        return (code, issued)
    }

    public static func exchangeForm(code: String, clientID: String, attempt: Attempt, port: UInt16) -> [(String, String)] {
        [("grant_type", "authorization_code"), ("client_id", clientID), ("code", code),
         ("code_verifier", attempt.verifier), ("redirect_uri", redirectAddress(port: port)),
         ("resource", resource)]
    }

    public static func refreshForm(refreshToken: String, clientID: String) -> [(String, String)] {
        [("grant_type", "refresh_token"), ("client_id", clientID),
         ("refresh_token", refreshToken), ("resource", resource)]
    }

    public static func revokeForm(refreshToken: String, clientID: String) -> [(String, String)] {
        [("token", refreshToken), ("token_type_hint", "refresh_token"), ("client_id", clientID)]
    }

    /// A form body. Everything but unreserved characters is percent-encoded.
    public static func form(_ items: [(String, String)]) -> Data {
        let allowed = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        func encode(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: allowed) ?? "" }
        return Data(items.map { "\(encode($0.0))=\(encode($0.1))" }.joined(separator: "&").utf8)
    }

    public struct Tokens: Equatable, Sendable {
        public let accessToken: String
        public let refreshToken: String?
        public let idToken: String?
        public let lifetime: TimeInterval
        /// Nil if the server didn't say, which on a refresh means unchanged.
        public let scopes: [String]?
    }

    public static func tokens(from data: Data, status: Int) throws -> Tokens {
        struct Response: Decodable {
            let access_token: String?
            let refresh_token: String?
            let id_token: String?
            let expires_in: Double?
            let scope: String?
        }
        guard status == 200 else {
            let code = errorCode(in: data)
            let spent = [
                "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
                "refresh_token_invalidated", "refresh_token_reused",
            ]
            if let code, spent.contains(code) { throw Failure.expired }
            throw Failure.server("OpenAI refused the sign-in (\(code ?? "status \(status)")).")
        }
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              let access = response.access_token, !access.isEmpty else {
            throw Failure.server("OpenAI sent a sign-in reply I couldn't read.")
        }
        return Tokens(
            accessToken: access, refreshToken: response.refresh_token, idToken: response.id_token,
            lifetime: response.expires_in ?? 3600,
            scopes: response.scope.map { $0.split(separator: " ").map(String.init) })
    }

    /// The `error` or `error.code` in a reply, cut short.
    static func errorCode(in data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let code = object["error"] as? String
            ?? (object["error"] as? [String: Any])?["code"] as? String
        return code.map { String($0.prefix(80)) }
    }

    // MARK: - Who signed in

    public struct Identity: Equatable, Sendable {
        public let subject: String
        public let email: String
    }

    /// Checks the ID token's signature against OpenAI's published keys, then who it is for.
    public static func identity(
        idToken: String, keys: Data, clientID: String, nonce: String, now: Date = Date()
    ) throws -> Identity {
        struct Header: Decodable { let alg: String; let kid: String? }
        struct Keys: Decodable {
            struct Key: Decodable { let kid: String?; let kty: String; let n: String?; let e: String? }
            let keys: [Key]
        }
        let parts = idToken.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3,
              let headerData = Data(base64URL: parts[0]), let payload = Data(base64URL: parts[1]),
              let signature = Data(base64URL: parts[2]),
              let header = try? JSONDecoder().decode(Header.self, from: headerData), header.alg == "RS256",
              let published = try? JSONDecoder().decode(Keys.self, from: keys),
              let key = published.keys.first(where: { $0.kty == "RSA" && $0.kid == header.kid }),
              let modulus = key.n.flatMap({ Data(base64URL: $0) }),
              let exponent = key.e.flatMap({ Data(base64URL: $0) }),
              let publicKey = rsaKey(modulus: modulus, exponent: exponent),
              SecKeyVerifySignature(
                publicKey, .rsaSignatureMessagePKCS1v15SHA256,
                Data("\(parts[0]).\(parts[1])".utf8) as CFData, signature as CFData, nil),
              let claims = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              claims["iss"] as? String == issuer,
              let expires = claims["exp"] as? Double, expires + 60 > now.timeIntervalSince1970,
              claims["nonce"] as? String == nonce,
              let subject = claims["sub"] as? String, !subject.isEmpty
        else { throw Failure.badIdentity }

        let audience = (claims["aud"] as? [String]) ?? [claims["aud"] as? String].compactMap { $0 }
        guard audience.contains(clientID) else { throw Failure.badIdentity }
        return Identity(subject: subject, email: String((claims["email"] as? String ?? "").prefix(120)))
    }

    /// An RSA public key from its two numbers, in the DER form macOS reads.
    static func rsaKey(modulus: Data, exponent: Data) -> SecKey? {
        func length(_ count: Int) -> [UInt8] {
            if count < 128 { return [UInt8(count)] }
            var bytes: [UInt8] = []
            var rest = count
            while rest > 0 { bytes.insert(UInt8(rest & 0xff), at: 0); rest >>= 8 }
            return [0x80 | UInt8(bytes.count)] + bytes
        }
        func integer(_ value: Data) -> [UInt8] {
            var bytes = Array(value.drop { $0 == 0 })
            if bytes.first.map({ $0 & 0x80 != 0 }) ?? true { bytes.insert(0, at: 0) }  // Keep it positive.
            return [0x02] + length(bytes.count) + bytes
        }
        let body = integer(modulus) + integer(exponent)
        let der = Data([0x30] + length(body.count) + body)
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        return SecKeyCreateWithData(der as CFData, attributes as CFDictionary, nil)
    }
}

/// What is kept in the Keychain. The registration survives signing out; the tokens don't.
public struct ChatGPTCredential: Codable, Equatable, Sendable {
    public var clientID: String
    public var subject: String
    public var email: String
    public var accessToken: String?
    public var refreshToken: String?
    public var idToken: String?
    public var expires: Date?
    public var scopes: [String]

    public init(
        clientID: String, subject: String, email: String, accessToken: String? = nil,
        refreshToken: String? = nil, idToken: String? = nil, expires: Date? = nil, scopes: [String] = []
    ) {
        self.clientID = clientID
        self.subject = subject
        self.email = email
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.idToken = idToken
        self.expires = expires
        self.scopes = scopes
    }

    public var isSignedIn: Bool {
        accessToken != nil && refreshToken != nil && scopes.contains(ChatGPTSignIn.planScope)
    }

    /// Access tokens last an hour; renew with five minutes to spare.
    public func needsRefresh(at now: Date) -> Bool {
        guard let expires else { return true }
        return expires.timeIntervalSince(now) < 300
    }

    public mutating func apply(_ tokens: ChatGPTSignIn.Tokens, at now: Date) {
        accessToken = tokens.accessToken
        refreshToken = tokens.refreshToken ?? refreshToken
        idToken = tokens.idToken ?? idToken
        expires = now.addingTimeInterval(tokens.lifetime)
        scopes = tokens.scopes ?? scopes
    }

    public mutating func signOut() {
        accessToken = nil
        refreshToken = nil
        idToken = nil
        expires = nil
        scopes = []
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    init?(base64URL text: String) {
        var base = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base.count % 4 != 0 { base += "=" }
        self.init(base64Encoded: base)
    }
}
