import XCTest
@testable import HubKit

final class PricingTests: XCTestCase {
    static let sample = """
    {"data":[
     {"id":"openai/gpt-4o","pricing":{"prompt":"0.0000025","completion":"0.00001"}},
     {"id":"openai/gpt-4o-mini","pricing":{"prompt":"0.00000015","completion":"0.0000006"}},
     {"id":"openai/gpt-4o-2024-08-06","pricing":{"prompt":"0.0000025","completion":"0.00001"}},
     {"id":"anthropic/claude-sonnet-4.5","pricing":{"prompt":"0.000003","completion":"0.000015"}},
     {"id":"anthropic/claude-3.5-haiku","pricing":{"prompt":"0.0000008","completion":"0.000004"}},
     {"id":"google/gemini-2.5-flash","pricing":{"prompt":"0.0000003","completion":"0.0000025"}},
     {"id":"x-ai/grok-4","pricing":{"prompt":"0.000003","completion":"0.000015"}},
     {"id":"mistralai/mistral-large","pricing":{"prompt":"0.000002","completion":"0.000006"}},
     {"id":"meta-llama/llama-3.3-70b-instruct","pricing":{"prompt":"0.00000013","completion":"0.0000004"}},
     {"id":"meta-llama/llama-3.3-70b-instruct:free","pricing":{"prompt":"0","completion":"0"}},
     {"id":"openrouter/auto","pricing":{"prompt":"-1","completion":"-1"}}
    ]}
    """

    var book: PriceBook { PriceBook(prices: PriceBook.parseOpenRouter(Data(Self.sample.utf8))) }

    func testParse() {
        let b = book
        XCTAssertEqual(b.prices.count, 10)                       // "auto" has no fixed price
        XCTAssertEqual(b.prices["openai/gpt-4o"]?.inputPerMillion ?? 0, 2.5, accuracy: 1e-9)
    }

    func testProviderIds() {
        let b = book
        XCTAssertEqual(b.price(model: "gpt-4o", host: "api.openai.com")?.outputPerMillion ?? 0, 10, accuracy: 1e-9)
        XCTAssertEqual(b.price(model: "gpt-4o-mini", host: "api.openai.com")?.inputPerMillion ?? 0, 0.15, accuracy: 1e-9)
        XCTAssertEqual(b.price(model: "claude-sonnet-4-5-20250929", host: "api.anthropic.com")?.inputPerMillion ?? 0, 3, accuracy: 1e-9)
        XCTAssertEqual(b.price(model: "claude-3-5-haiku-latest", host: "api.anthropic.com")?.inputPerMillion ?? 0, 0.8, accuracy: 1e-9)
        XCTAssertEqual(b.price(model: "models/gemini-2.5-flash", host: "generativelanguage.googleapis.com")?.outputPerMillion ?? 0, 2.5, accuracy: 1e-9)
        XCTAssertEqual(b.price(model: "grok-4", host: "api.x.ai")?.inputPerMillion ?? 0, 3, accuracy: 1e-9)
        XCTAssertEqual(b.price(model: "mistral-large-latest", host: "api.mistral.ai")?.inputPerMillion ?? 0, 2, accuracy: 1e-9)
        // Groq's name for an open model: matched across vendors, the paid entry before ":free"
        XCTAssertEqual(b.price(model: "llama-3.3-70b-versatile", host: "api.groq.com")?.inputPerMillion ?? 0, 0.13, accuracy: 1e-9)
        // OpenRouter ids as typed, including free variants
        XCTAssertEqual(b.price(model: "meta-llama/llama-3.3-70b-instruct:free", host: "openrouter.ai")?.input, 0)
        XCTAssertNil(b.price(model: "my-finetune", host: "api.openai.com"))
    }

    func testCost() {
        let p = ModelPrice(inputPerMillion: 3, outputPerMillion: 15)
        XCTAssertEqual(p.cost(Usage(inputTokens: 1_000_000, outputTokens: 100_000)), 4.5, accuracy: 1e-9)
    }

    func testMeteredReportsUsage() async throws {
        let inner = ScriptedProvider([[.text("Hi"), .usage(Usage(inputTokens: 120, outputTokens: 0)),
                                       .usage(Usage(inputTokens: 0, outputTokens: 7)), .done(.endTurn)]])
        let box = UsageBox()
        let p = MeteredChatProvider(inner) { model, u, est in box.add(model, u, est) }
        var text = ""
        for try await e in p.stream(ChatRequest(model: "m1", messages: [.user("hello")])) {
            if case .text(let t) = e { text += t }
        }
        XCTAssertEqual(text, "Hi")
        let got = box.items
        XCTAssertEqual(got.count, 1)
        XCTAssertEqual(got.first?.0, "m1")
        XCTAssertEqual(got.first?.1, Usage(inputTokens: 120, outputTokens: 7))
        XCTAssertEqual(got.first?.2, false)
    }

    func testMeteredEstimatesWithoutUsage() async throws {
        let inner = ScriptedProvider([[.text(String(repeating: "a", count: 400)), .done(.endTurn)]])
        let box = UsageBox()
        let p = MeteredChatProvider(inner) { model, u, est in box.add(model, u, est) }
        for try await _ in p.stream(ChatRequest(model: "m2", system: String(repeating: "s", count: 800), messages: [.user("hello")])) {}
        XCTAssertEqual(box.items.first?.1.outputTokens, 100)
        XCTAssertEqual(box.items.first?.1.inputTokens, 201)
        XCTAssertEqual(box.items.first?.2, true)
    }
}

final class UsageBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _items: [(String, Usage, Bool)] = []
    func add(_ m: String, _ u: Usage, _ e: Bool) { lock.lock(); _items.append((m, u, e)); lock.unlock() }
    var items: [(String, Usage, Bool)] { lock.lock(); defer { lock.unlock() }; return _items }
}
