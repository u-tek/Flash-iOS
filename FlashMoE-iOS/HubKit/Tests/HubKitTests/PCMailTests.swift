import XCTest
@testable import HubKit

final class PCMailTests: XCTestCase {
    private let key = String(repeating: "ab", count: 32)

    func testOnlyTailscaleAddressesPair() {
        let a = PCAddress(link: "flashmoe://pc?at=100.90.1.2%3A8799&key=\(key)&name=My+PC")
        XCTAssertEqual(a?.at, "100.90.1.2:8799")
        XCTAssertEqual(a?.name, "My PC")
        XCTAssertNotNil(PCAddress(link: "flashmoe://pc?at=%5Bfd7a%3A115c%3Aa1e0%3A%3A1%5D%3A8799&key=\(key)"))
        for at in ["203.0.113.5:8799", "100.200.1.1:80", "evil.example:80", "100.90.1.2", "100.90.1.2:0", "100.90.1.2:80@evil.example", "100.64.0.1.evil.example:80", "[fd7a:115c:a1e0::1]@evil:80"] {
            var c = URLComponents(string: "flashmoe://pc")!
            c.queryItems = [URLQueryItem(name: "at", value: at), URLQueryItem(name: "key", value: key)]
            XCTAssertNil(PCAddress(link: c.string!), at)
        }
        XCTAssertNil(PCAddress(link: "flashmoe://pc?at=100.90.1.2:8799&key=short"))
        XCTAssertNil(PCAddress(link: "https://pc?at=100.90.1.2:8799&key=\(key)"))
    }

    func testJobAndEvents() throws {
        let body = Data(#"{"model":"m","messages":[{"role":"user","content":"hi"}],"stream":true,"max_tokens":50}"#.utf8)
        let slots = [PCMail.Ahead.Slot(id: "s", ask: "Write.", photo: .init(prompt: "x {scene}", fallback: "at a cafe"))]
        let then = PCMail.Ahead(companion: "c", name: "Mara", system: "s", talk: "t", said: "", quiet: true, slots: slots)
        let job = try JSONSerialization.jsonObject(with: PCMail.job(id: "j", chat: "k", companion: "c", request: body, lively: true, photo: nil, then: then)) as? [String: Any]
        XCTAssertEqual(job?["max_tokens"] as? Int, 50)
        XCTAssertNil(job?["model"])
        let back = job?["then"] as? [String: Any]
        XCTAssertEqual(back?["quiet"] as? Bool, true)
        XCTAssertNotNil(((back?["slots"] as? [[String: Any]])?.first?["photo"] as? [String: Any])?["fallback"])
        XCTAssertEqual(PCMail.event(#"data: {"text":"hey "}"#), .text("hey "))
        XCTAssertEqual(PCMail.event(#"data: {"end":true}"#), .end)
        XCTAssertEqual(PCMail.event(#"data: {"error":"no"}"#), .failed("no"))
        XCTAssertEqual(PCMail.event(#"data: {"call":{"id":"a","name":"f","arguments":"{}"}}"#), .call(ToolCall(id: "a", name: "f", argumentsJSON: "{}")))
        XCTAssertNil(PCMail.event(": here"))
        XCTAssertEqual(PCMail.event(#"data: {"speed":51.3,"text":"hey"}"#), .text("hey"))
        XCTAssertEqual(PCMail.speed(#"data: {"speed":51.3,"text":"hey"}"#), 51.3)
        XCTAssertNil(PCMail.speed(#"data: {"speed":0,"text":"hey"}"#))
        XCTAssertNil(PCMail.speed(#"data: {"text":"the \"speed\" of it"}"#))
        let d = try JSONDecoder().decode(PCMail.Delivery.self, from: Data(#"  {"items":[{"seq":1798087597196,"kind":"photo","job":"j","picture":"aGk=","at":3}]}"#.utf8))
        XCTAssertEqual(d.items[0].picture, Data("hi".utf8))
    }

    func testLateReplyTakesThePlaceOfWhatCameThrough() {
        let asked = Message.user("hello?")
        let half = Message(role: .assistant, parts: [.text("On my")])
        let full = PCMail.placing([.text("On my way!")], after: asked.id, in: [asked, half], label: "PC")
        XCTAssertEqual(full?.map(\.text), ["hello?", "On my way!"])
        XCTAssertNil(PCMail.placing([.text("On my way!")], after: asked.id, in: [asked, half, .user("never mind")], label: "PC"))
    }
}
