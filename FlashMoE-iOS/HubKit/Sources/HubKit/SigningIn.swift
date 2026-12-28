/*
 * SigningIn.swift — an account you sign in to in place of pasting a key: ChatGPT, whose plan then
 * pays for the replies, and OpenRouter, which hands the app a key. Both go through a page of
 * theirs and come back to an address on this phone (OAuth with PKCE, no secret in the app).
 *
 * This is what's sent and what comes back, nothing that opens a page or a port; the app's part is
 * Hub/Accounts/SignIn.swift. How it goes is from
 *   https://developers.openai.com/siwc/token-sharing-open-source/sign-in
 *   https://openrouter.ai/docs/guides/overview/auth/oauth
 */

import Foundation

public enum SigningIn {
    /// Where the page comes back to. ChatGPT wants the number, never "localhost", and the same path every time.
    public static func home(_ port: Int) -> String { "http://127.0.0.1:\(port)/auth/callback" }
    public static let ports = [1455, 1457, 1459, 1461]

    /// What only this one try knows.
    public struct Try: Equatable, Sendable {
        public var verifier: String
        public var challenge: String
        public var state: String
        public var nonce: String
        public var redirect: String

        /// `random` gives that many random bytes, `sha256` the digest of some.
        public init(port: Int, random: (Int) -> Data, sha256: (Data) -> Data) {
            verifier = SigningIn.base64URL(random(48))
            challenge = SigningIn.base64URL(sha256(Data(verifier.utf8)))
            state = SigningIn.base64URL(random(24))
            nonce = SigningIn.base64URL(random(24))
            redirect = SigningIn.home(port)
        }
    }

    public struct Wrong: LocalizedError, Equatable, Sendable {
        public let words: String
        public init(_ words: String) { self.words = words }
        public var errorDescription: String? { words }
    }

    static func base64URL(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// "/auth/callback?code=…&state=…" as its parts; nil when it's some other request (the page's icon).
    public static func parts(of target: String) -> [String: String]? {
        guard let c = URLComponents(string: "http://127.0.0.1" + target), c.path == "/auth/callback" else { return nil }
        var out: [String: String] = [:]
        for q in c.queryItems ?? [] { out[q.name] = q.value ?? "" }
        return out
    }

    /// The first line of a request: "GET /auth/callback?code=… HTTP/1.1".
    public static func target(ofRequest head: String) -> String? {
        let words = head.prefix { $0 != "\r" && $0 != "\n" }.split(separator: " ")
        return words.count >= 2 && words[0] == "GET" ? String(words[1]) : nil
    }

    private static func form(_ pairs: [(String, String)]) -> Data {
        var ok = CharacterSet.alphanumerics
        ok.insert(charactersIn: "-._~")
        return Data(pairs.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: ok) ?? "")" }.joined(separator: "&").utf8)
    }

    private static func address(_ base: String, _ pairs: [(String, String)]) -> URL {
        URL(string: base + "?" + String(decoding: form(pairs), as: UTF8.self))!
    }

    private static func post(_ url: String, _ body: Data, _ type: String) -> URLRequest {
        var r = URLRequest(url: URL(string: url)!)
        r.httpMethod = "POST"
        r.setValue(type, forHTTPHeaderField: "Content-Type")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.httpBody = body
        r.timeoutInterval = 30
        return r
    }

    // MARK: ChatGPT

    public enum ChatGPT {
        public static let id = "chatgpt"
        /// stands in for a client id until OpenAI has given this phone its own
        public static let newcomer = "dynamic_agent_client"
        static let page = "https://auth.openai.com/api/accounts/authorize"
        static let tokens = "https://auth.openai.com/api/accounts/oauth/token"
        public static let about = "https://auth.openai.com/.well-known/openid-configuration"
        static let resource = "https://api.openai.com/v1"
        static let scopes = "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct"
        static let plan = "chatgpt.tokens.use.direct"

        /// `client`: the id OpenAI gave this phone the first time; `host`: a name for this phone that never changes.
        public static func page(_ t: Try, client: String?, host: String, app: String) -> URL {
            var q = [("client_id", client ?? newcomer), ("response_type", "code"), ("redirect_uri", t.redirect), ("scope", scopes), ("resource", resource),
                     ("state", t.state), ("nonce", t.nonce), ("code_challenge", t.challenge), ("code_challenge_method", "S256")]
            if client == nil { q += [("agent_name_hint", app), ("ext_agent_host_id", host)] }
            return address(page, q)
        }

        /// What came back: the code to trade, and whose client this is from now on.
        public static func code(in parts: [String: String], of t: Try, client: String?) throws -> (code: String, client: String) {
            if let e = parts["error"] { throw Wrong(e == "access_denied" ? "Sign-in was cancelled" : parts["error_description"].flatMap { $0.isEmpty ? nil : $0 } ?? "ChatGPT said \(e)") }
            guard parts["state"] == t.state else { throw Wrong("This answer belongs to another sign-in") }
            guard let code = parts["code"], !code.isEmpty else { throw Wrong("ChatGPT didn’t send a code") }
            let given = parts["client_id"].flatMap { $0.isEmpty || $0 == newcomer ? nil : $0 }
            if let client, let given, client != given { throw Wrong("This answer is for another app") }
            guard let mine = client ?? given else { throw Wrong("ChatGPT didn’t register the app") }
            return (code, mine)
        }

        public static func trade(_ code: String, client: String, _ t: Try) -> URLRequest {
            post(tokens, form([("grant_type", "authorization_code"), ("client_id", client), ("code", code), ("code_verifier", t.verifier),
                               ("redirect_uri", t.redirect), ("resource", resource)]), "application/x-www-form-urlencoded")
        }

        public static func renew(_ refresh: String, client: String) -> URLRequest {
            post(tokens, form([("grant_type", "refresh_token"), ("client_id", client), ("refresh_token", refresh), ("resource", resource)]),
                 "application/x-www-form-urlencoded")
        }

        /// Signs out at OpenAI too. `endpoint`: "revocation_endpoint" in `about`.
        public static func end(_ refresh: String, client: String, at endpoint: String) -> URLRequest? {
            guard let u = URL(string: endpoint), u.scheme == "https", u.host()?.hasSuffix("openai.com") == true else { return nil }
            return post(endpoint, form([("token", refresh), ("token_type_hint", "refresh_token"), ("client_id", client)]), "application/x-www-form-urlencoded")
        }
    }

    /// What a signed-in account keeps (in the Keychain, never in a file).
    public struct Pass: Codable, Equatable, Sendable {
        public var access: String
        public var refresh: String
        public var client: String
        public var ends: Date

        /// It's renewed a few minutes early, so none runs out in the middle of a reply.
        public func isGood(_ now: Date = Date()) -> Bool { ends.timeIntervalSince(now) > 300 }

        /// From the answer to `trade` or `renew`. The old refresh token stays when no new one came.
        public static func read(_ data: Data, client: String, before: Pass? = nil, now: Date = Date()) throws -> Pass {
            guard let j = JSONValue.parse(data) else { throw Wrong("ChatGPT’s answer can’t be read") }
            guard let access = j["access_token"]?.stringValue, !access.isEmpty else { throw Wrong(Wire.errorMessage(from: data)) }
            guard let refresh = j["refresh_token"]?.stringValue ?? before?.refresh else { throw Wrong("ChatGPT didn’t allow staying signed in") }
            if let s = j["scope"]?.stringValue, !s.split(separator: " ").contains(Substring(ChatGPT.plan)) {
                throw Wrong("This ChatGPT account doesn’t allow using its plan here")
            }
            return Pass(access: access, refresh: refresh, client: client, ends: now.addingTimeInterval(j["expires_in"]?.doubleValue ?? 3600))
        }
    }

    // MARK: OpenRouter

    public enum OpenRouter {
        public static func page(_ t: Try) -> URL {
            address("https://openrouter.ai/auth", [("callback_url", t.redirect), ("code_challenge", t.challenge), ("code_challenge_method", "S256")])
        }

        public static func trade(_ code: String, _ t: Try) -> URLRequest {
            let body: JSONValue = ["code": .string(code), "code_verifier": .string(t.verifier), "code_challenge_method": "S256"]
            return post("https://openrouter.ai/api/v1/auth/keys", Data(body.jsonString.utf8), "application/json")
        }

        public static func code(in parts: [String: String]) throws -> String {
            guard let c = parts["code"], !c.isEmpty else { throw Wrong(parts["error"] == nil ? "OpenRouter didn’t send a code" : "Sign-in was cancelled") }
            return c
        }

        public static func key(_ data: Data) throws -> String {
            guard let k = JSONValue.parse(data)?["key"]?.stringValue, !k.isEmpty else { throw Wrong(Wire.errorMessage(from: data)) }
            return k
        }
    }
}
