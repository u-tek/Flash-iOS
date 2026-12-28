import XCTest
@testable import HubKit

final class PrivacyShieldTests: XCTestCase {
    private func vault(_ kinds: Set<ShieldKind> = ShieldKind.defaults) -> ShieldVault {
        ShieldVault { ShieldDetector.spans(in: $0, kinds: kinds) }
    }

    func testPatternsAreHiddenAndRestored() {
        let v = vault()
        let text = "Mail me at jane.doe@example.com, card 4111 1111 1111 1111, IBAN GB82 WEST 1234 5698 7654 32, SSN 123-45-6789, server 192.168.1.20."
        let out = v.shield(text, find: true)
        for secret in ["jane.doe@example.com", "4111 1111 1111 1111", "GB82 WEST 1234 5698 7654 32", "123-45-6789", "192.168.1.20"] {
            XCTAssertFalse(out.contains(secret), "\(secret) leaked: \(out)")
        }
        XCTAssertTrue(out.contains("[EMAIL_1]"))
        XCTAssertTrue(out.contains("[CARD_1]"))
        XCTAssertTrue(out.contains("[IBAN_1]"))
        XCTAssertTrue(out.contains("[ID_1]"))
        XCTAssertTrue(out.contains("[IP_1]"))
        XCTAssertEqual(v.restore(out), text)
    }

    func testChecksRejectLookalikes() {
        let v = vault()
        let text = "Order 4111 1111 1111 1112 shipped; ref GB00 WEST 1234 5698 7654 32."
        let out = v.shield(text, find: true)   // bad Luhn, bad IBAN checksum
        XCTAssertFalse(v.entities.contains { $0.kind == .card || $0.kind == .iban }, out)
        XCTAssertTrue(out.contains("GB00 WEST"), out)
    }

    func testNamesFromTheTagger() {
        let v = vault()
        let text = "Please write to Sarah Johnson and tell her the meeting moved to Friday."
        let out = v.shield(text, find: true)
        XCTAssertFalse(out.contains("Sarah"), out)
        XCTAssertTrue(out.contains("[NAME_1]"), out)
        XCTAssertEqual(v.restore(out), text)
    }

    func testPlacesStayUnlessAsked() {
        let text = "What's the weather like in Paris today?"
        XCTAssertEqual(vault().shield(text, find: true), text)
        XCTAssertFalse(vault([.place]).shield(text, find: true).contains("Paris"))
    }

    func testOnlyKnownValuesWithoutFind() {
        let v = vault()
        _ = v.shield("My email is a.b@example.org", find: true)
        // a web page: the known address is hidden, a new one is left alone
        let page = v.shield("Contact a.b@example.org or press@news.example.com", find: false)
        XCTAssertEqual(page, "Contact [EMAIL_1] or press@news.example.com")
    }

    func testWholeWordsOnly() {
        let v = ShieldVault { text in
            text.range(of: "Sam").map { [ShieldSpan(range: $0, kind: .name)] } ?? []
        }
        XCTAssertEqual(v.shield("Sam bought a Samsung", find: true), "[NAME_1] bought a Samsung")
    }

    func testRestoreBareAndUnknownPlaceholders() {
        let v = vault()
        _ = v.shield("x@example.com", find: true)
        XCTAssertEqual(v.restore("Sent to EMAIL_1 and [EMAIL_2]."), "Sent to x@example.com and [EMAIL_2].")
        XCTAssertEqual(v.restore("EMAIL_12"), "EMAIL_12")
    }

    func testStreamRestorerJoinsSplitPlaceholders() {
        let v = vault()
        _ = v.shield("x@example.com", find: true)
        var r = ShieldStreamRestorer(vault: v)
        var out = ""
        for chunk in ["Write to [EM", "AIL", "_1", "] today. Also EMA", "IL_1", " and 2024"] { out += r.feed(chunk) }
        out += r.flush()
        XCTAssertEqual(out, "Write to x@example.com today. Also x@example.com and 2024")
    }

    func testJSONStaysValid() {
        let v = vault()
        _ = v.shield("Tom \"T\" <t@example.com>", find: true)
        let restored = v.restoreJSON(#"{"to":"[EMAIL_1]","count":2}"#)
        XCTAssertEqual(JSONValue.parse(restored)?["to"]?.stringValue, "t@example.com")
        XCTAssertEqual(JSONValue.parse(restored)?["count"]?.intValue, 2)
        XCTAssertEqual(v.shieldJSON(restored), #"{"count":2,"to":"[EMAIL_1]"}"#)
    }

    func testProviderShieldsRequestAndRestoresReply() async throws {
        let inner = ScriptedProvider([[
            .text("I'll email [EMA"), .text("IL_1] now."),
            .toolCall(ToolCall(id: "c1", name: "send", argumentsJSON: #"{"to":"[EMAIL_1]"}"#)),
            .done(.toolUse),
        ]])
        let file = Attachment(kind: .text, mimeType: "text/plain", fileName: "n.txt", displayName: "n.txt", byteCount: 10)
        final class Box: @unchecked Sendable { var entities: [ShieldEntity] = [] }
        let reported = Box()
        let p = ShieldedChatProvider(kinds: ShieldKind.defaults,
                                     loader: { _ in Data("phone me: 415-555-0132".utf8) },
                                     report: { reported.entities = $0 },
                                     make: { _ in inner })
        let req = ChatRequest(model: "m", system: "Be brief.", messages: [
            Message(role: .user, parts: [.attachment(file), .text("Write to bob@example.com please")]),
        ])

        // what leaves the phone
        let (sent, _, files) = p.shield(req)
        XCTAssertEqual(sent.messages[0].text, "Write to [EMAIL_1] please")
        XCTAssertTrue(sent.system!.contains("Privacy note"))
        XCTAssertTrue(sent.system!.hasPrefix("Be brief."))
        let fileText = String(decoding: files[file.id]!, as: UTF8.self)
        XCTAssertFalse(fileText.contains("555"), fileText)

        // what comes back
        var text = ""
        var calls: [ToolCall] = []
        for try await ev in p.stream(req) {
            if case .text(let t) = ev { text += t }
            if case .toolCall(let c) = ev { calls.append(c) }
        }
        XCTAssertEqual(text, "I'll email bob@example.com now.")
        XCTAssertEqual(calls.first?.arguments["to"]?.stringValue, "bob@example.com")
        XCTAssertEqual(inner.requests.last?.messages[0].text, "Write to [EMAIL_1] please")
        XCTAssertTrue(reported.entities.contains { $0.value == "bob@example.com" })
    }

    func testNothingFoundLeavesRequestAlone() {
        let p = ShieldedChatProvider(kinds: ShieldKind.defaults, loader: { _ in nil }, make: { _ in ScriptedProvider([]) })
        let req = ChatRequest(model: "m", system: "Be brief.", messages: [.user("What is 2+2?")])
        let (sent, vault, _) = p.shield(req)
        XCTAssertTrue(vault.entities.isEmpty)
        XCTAssertEqual(sent.system, "Be brief.\n\n" + ShieldedChatProvider.note)   // the same before and after the first name comes up
        XCTAssertEqual(sent.messages[0].text, "What is 2+2?")
    }
}
