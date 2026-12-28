import XCTest
@testable import HubKit

final class SigningInTests: XCTestCase {
    private func aTry(_ port: Int = 1455) -> SigningIn.Try {
        var n: UInt8 = 0
        return SigningIn.Try(port: port, random: { c in n += 1; return Data(repeating: n, count: c) }, sha256: { Data($0.reversed().prefix(32)) })
    }

    private func query(_ u: URL) -> [String: String] {
        Dictionary(uniqueKeysWithValues: URLComponents(url: u, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value ?? "") })
    }

    func testTheFirstSignInRegistersThePhoneAndLaterOnesDont() {
        let t = aTry()
        let first = SigningIn.ChatGPT.page(t, client: nil, host: "phone-1", app: "Flash-MoE")
        XCTAssertEqual(first.host(), "auth.openai.com")
        let q = query(first)
        XCTAssertEqual(q["client_id"], "dynamic_agent_client")
        XCTAssertEqual(q["agent_name_hint"], "Flash-MoE")
        XCTAssertEqual(q["ext_agent_host_id"], "phone-1")
        XCTAssertEqual(q["redirect_uri"], "http://127.0.0.1:1455/auth/callback")
        XCTAssertEqual(q["scope"], "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct")
        XCTAssertEqual(q["resource"], "https://api.openai.com/v1")
        XCTAssertEqual(q["code_challenge_method"], "S256")
        XCTAssertEqual(q["code_challenge"], t.challenge)
        let again = query(SigningIn.ChatGPT.page(t, client: "oaiapp_9", host: "phone-1", app: "Flash-MoE"))
        XCTAssertEqual(again["client_id"], "oaiapp_9")
        XCTAssertNil(again["agent_name_hint"])
        XCTAssertNil(again["ext_agent_host_id"])
    }

    func testWhatComesBackIsChecked() throws {
        let t = aTry(), ok = ["code": "c1", "state": t.state, "client_id": "oaiapp_1"]
        XCTAssertEqual(try SigningIn.ChatGPT.code(in: ok, of: t, client: nil).client, "oaiapp_1")
        XCTAssertEqual(try SigningIn.ChatGPT.code(in: ["code": "c1", "state": t.state], of: t, client: "oaiapp_1").client, "oaiapp_1")
        XCTAssertThrowsError(try SigningIn.ChatGPT.code(in: ["code": "c1", "state": "x", "client_id": "a"], of: t, client: nil))
        XCTAssertThrowsError(try SigningIn.ChatGPT.code(in: ok, of: t, client: "oaiapp_2"))
        XCTAssertThrowsError(try SigningIn.ChatGPT.code(in: ["code": "c1", "state": t.state], of: t, client: nil))
        XCTAssertThrowsError(try SigningIn.ChatGPT.code(in: ["error": "access_denied", "state": t.state], of: t, client: nil)) {
            XCTAssertEqual($0.localizedDescription, "Sign-in was cancelled")
        }
    }

    func testReadsTheRequestThatComesHome() {
        XCTAssertEqual(SigningIn.target(ofRequest: "GET /auth/callback?code=a%2Fb&state=s HTTP/1.1\r\nHost: 127.0.0.1"), "/auth/callback?code=a%2Fb&state=s")
        XCTAssertEqual(SigningIn.parts(of: "/auth/callback?code=a%2Fb&state=s"), ["code": "a/b", "state": "s"])
        XCTAssertNil(SigningIn.parts(of: "/favicon.ico"))
        XCTAssertNil(SigningIn.target(ofRequest: "POST /auth/callback HTTP/1.1"))
    }

    func testThePassLastsAndIsRenewed() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let p = try SigningIn.Pass.read(Data(#"{"access_token":"a","refresh_token":"r","expires_in":3600,"scope":"openid chatgpt.tokens.use.direct"}"#.utf8), client: "c", now: now)
        XCTAssertTrue(p.isGood(now.addingTimeInterval(3000)))
        XCTAssertFalse(p.isGood(now.addingTimeInterval(3400)))
        // no new refresh token: the old one goes on
        XCTAssertEqual(try SigningIn.Pass.read(Data(#"{"access_token":"b"}"#.utf8), client: "c", before: p, now: now).refresh, "r")
        XCTAssertThrowsError(try SigningIn.Pass.read(Data(#"{"access_token":"a","refresh_token":"r","scope":"openid"}"#.utf8), client: "c"))
        XCTAssertThrowsError(try SigningIn.Pass.read(Data(#"{"error":"invalid_grant"}"#.utf8), client: "c", before: p))
        let r = SigningIn.ChatGPT.renew("r+/ 1", client: "c")
        XCTAssertEqual(String(decoding: r.httpBody!, as: UTF8.self), "grant_type=refresh_token&client_id=c&refresh_token=r%2B%2F%201&resource=https%3A%2F%2Fapi.openai.com%2Fv1")
        XCTAssertNil(SigningIn.ChatGPT.end("r", client: "c", at: "https://openai.com.evil.example/revoke"))
    }

    func testOpenRouterHandsOverAKey() throws {
        let t = aTry(1457)
        XCTAssertEqual(query(SigningIn.OpenRouter.page(t))["callback_url"], "http://127.0.0.1:1457/auth/callback")
        XCTAssertEqual(try SigningIn.OpenRouter.key(Data(#"{"key":"sk-or-v1-1","user_id":null}"#.utf8)), "sk-or-v1-1")
        XCTAssertThrowsError(try SigningIn.OpenRouter.key(Data(#"{"error":{"message":"Invalid code"}}"#.utf8)))
        XCTAssertEqual(JSONValue.parse(SigningIn.OpenRouter.trade("c", t).httpBody!)?["code_verifier"]?.stringValue, t.verifier)
    }

    // MARK: the Responses API

    private let here = Endpoint(baseURL: URL(string: "https://api.openai.com/v1")!, apiKey: "tok")

    func testAsksTheResponsesAPI() throws {
        var req = ChatRequest(model: "m", system: "Be kind", messages: [
            Message(role: .user, parts: [.text("Hi")]),
            Message(role: .assistant, parts: [.text("Looking"), .toolCall(ToolCall(id: "c1", name: "look", argumentsJSON: "{}"))]),
            Message(role: .tool, parts: [.toolResult(ToolResult(callId: "c1", name: "look", content: "found"))]),
        ])
        req.reasoning = .low
        req.temperature = 0.4
        let r = try ResponsesWire().makeRequest(req, endpoint: here, loader: { _ in nil })
        XCTAssertEqual(r.url?.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer tok")
        let j = JSONValue.parse(r.httpBody!)!
        XCTAssertEqual(j["store"]?.boolValue, false)
        XCTAssertEqual(j["instructions"]?.stringValue, "Be kind")
        XCTAssertEqual(j["reasoning"]?["effort"]?.stringValue, "low")
        XCTAssertNil(j["temperature"])
        XCTAssertEqual(j["input"]?.arrayValue?.compactMap { $0["type"]?.stringValue }, ["message", "message", "function_call", "function_call_output"])
        XCTAssertEqual(j["input"]?[3]?["output"]?.stringValue, "found")
    }

    func testReadsTheResponsesStream() throws {
        let body = """
        data: {"type":"response.created"}

        data: {"type":"response.reasoning_summary_part.added"}

        data: {"type":"response.reasoning_summary_text.delta","delta":"Hm"}

        data: {"type":"response.output_text.delta","output_index":1,"delta":"Hello"}

        data: {"type":"response.output_item.added","output_index":2,"item":{"type":"function_call","call_id":"c9","name":"look","arguments":""}}

        data: {"type":"response.function_call_arguments.delta","output_index":2,"delta":"{\\"a\\":"}

        data: {"type":"response.function_call_arguments.delta","output_index":2,"delta":"1}"}

        data: {"type":"response.output_item.done","output_index":2,"item":{"type":"function_call","call_id":"c9","name":"look","arguments":"{\\"a\\":1}"}}

        data: {"type":"response.completed","response":{"usage":{"input_tokens":7,"output_tokens":3}}}


        """
        XCTAssertEqual(try decodeSSE(body, with: ResponsesWire().makeDecoder()), [
            .reasoning("Hm"), .text("Hello"), .usage(Usage(inputTokens: 7, outputTokens: 3)),
            .toolCall(ToolCall(id: "c9", name: "look", argumentsJSON: "{\"a\":1}")), .done(.toolUse),
        ])
        XCTAssertThrowsError(try decodeSSE("data: {\"type\":\"response.failed\",\"response\":{\"error\":{\"message\":\"Usage limit reached\"}}}\n\n", with: ResponsesWire().makeDecoder())) {
            XCTAssertEqual(($0 as? ProviderError)?.message, "Usage limit reached")
        }
    }

    // MARK: accounts

    func testAnAccountKnowsItsService() throws {
        XCTAssertTrue(ProviderPreset.chatGPT.makeConfig().isPlan)
        XCTAssertTrue(ProviderPreset.chatGPT.makeConfig().wire is ResponsesWire)
        XCTAssertEqual(ProviderConfig(kind: .openAICompatible, name: "x", baseURL: "https://api.groq.com/openai/v1").knownService, "groq")
        XCTAssertEqual(ProviderConfig(kind: .openAICompatible, name: "x", baseURL: "http://192.168.1.4:11434/v1").knownService, "ollama")
        XCTAssertNil(ProviderConfig(kind: .openAICompatible, name: "x", baseURL: "https://models.example.com/v1").knownService)
        // accounts saved before there were services
        let old = #"{"id":"00000000-0000-0000-0000-00000000000A","kind":"openAICompatible","name":"OpenAI","baseURL":"https://api.openai.com/v1","models":[],"favoriteModels":[],"enabled":true,"extraHeaders":{},"openAIOptions":{"streamUsage":true,"maxTokensField":"max_completion_tokens","supportsReasoningEffort":true},"needsKey":true}"#
        let c = try JSONDecoder().decode(ProviderConfig.self, from: Data(old.utf8))
        XCTAssertEqual(c.knownService, "openai")
        XCTAssertTrue(c.wire is OpenAIWire)
    }

    func testModelsThatArentMeantToBePickedStayOut() {
        let list = #"{"data":[{"id":"a"},{"id":"b","visibility":"hide"},{"id":"c","supported_in_api":false},{"id":"d","visibility":"list"}]}"#
        XCTAssertEqual(ModelLister.parse(Data(list.utf8), kind: .openAICompatible), ["a", "d"])
    }

    func testNewServicesSayThemselvesWhoTheyAre() {
        XCTAssertEqual(AddingThings.service(of: "csk-12"), "cerebras")
        XCTAssertEqual(AddingThings.service(of: "nvapi-12", picked: "openai"), "nvidia")
        XCTAssertEqual(AddingThings.service(of: "hf_12"), "huggingface")
    }
}
