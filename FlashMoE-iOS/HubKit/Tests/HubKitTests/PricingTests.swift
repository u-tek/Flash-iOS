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

    /// What was reused is part of the input and has a price of its own.
    func testReusedInput() {
        let listed = PriceBook.parseOpenRouter(Data("""
        {"data":[
         {"id":"anthropic/claude-haiku-5.5","pricing":{"prompt":"0.0000001","completion":"0.0000005","input_cache_read":"0.00000001","input_cache_write":"0.000000125",
          "overrides":[{"min_prompt_tokens":100000,"prompt":"0.0000005","completion":"0.0000025","input_cache_read":"0.00000005","input_cache_write":"0.000000625"},
                       {"utc_start":"16:30","utc_end":"00:30","prompt":"0.00000005","completion":"0.00000025"}]}},
         {"id":"google/gemini-3-flash","pricing":{"prompt":"0.0000005","completion":"0.000003","input_cache_read":"0.00000005","input_cache_write":"0.00000008333"}},
         {"id":"openai/gpt-4o","pricing":{"prompt":"0.0000025","completion":"0.00001"}},
         {"id":"openai/gpt-5.6","pricing":{"prompt":"0.000002","completion":"0.00001"}},
         {"id":"anthropic/claude-opus-5.6","pricing":{"prompt":"0.000004","completion":"0.00002"}},
         {"id":"anthropic/claude-fable-5.2","pricing":{"prompt":"0.000008","completion":"0.00004"}}
        ]}
        """.utf8))
        let book = PriceBook(prices: listed)
        func cost(_ model: String, _ host: String, _ u: Usage) -> Double { book.price(model: model, host: host)!.filled(for: model, host: host).cost(u) }
        let u = Usage(inputTokens: 10_000, outputTokens: 1000, cacheRead: 8000, cacheWrite: 1500)
        // 500 at the full price, 8000 at a tenth of it, 1500 at a quarter more
        XCTAssertEqual(cost("claude-haiku-5-5", "api.anthropic.com", u), (500 + 800 + 1875) * 0.1e-6 + 1000 * 0.5e-6, accuracy: 1e-12)
        // a long question is dearer, all of it
        let long = Usage(inputTokens: 200_000, outputTokens: 1000, cacheRead: 150_000, cacheWrite: 0)
        XCTAssertEqual(cost("claude-haiku-5-5", "api.anthropic.com", long), 50_000 * 0.5e-6 + 150_000 * 0.05e-6 + 1000 * 2.5e-6, accuracy: 1e-12)
        XCTAssertEqual(book.prices["google/gemini-3-flash"]!.cacheWrite!, 0.58333e-6, accuracy: 1e-12)
        // nothing listed: what the service says about itself
        XCTAssertEqual(cost("claude-opus-5-6", "api.anthropic.com", u), (500 + 400 + 1875) * 4e-6 + 1000 * 20e-6, accuracy: 1e-12)
        XCTAssertEqual(cost("anthropic/claude-fable-5.2", "openrouter.ai", u), (500 + 200 + 1875) * 8e-6 + 1000 * 40e-6, accuracy: 1e-12)
        XCTAssertEqual(cost("gpt-5.6", "api.openai.com", u), (500 + 800 + 1875) * 2e-6 + 1000 * 10e-6, accuracy: 1e-12)
        // and nothing known: the full price
        XCTAssertEqual(cost("gpt-4o", "api.openai.com", u), 10_000 * 2.5e-6 + 1000 * 10e-6, accuracy: 1e-12)
        // no more can have been reused than was asked
        XCTAssertEqual(ModelPrice(input: 1, output: 0, cacheRead: 0).cost(Usage(inputTokens: 5, cacheRead: 9, cacheWrite: 9)), 0)
    }

    func testOldPricesAndUsageStillLoad() throws {
        let p = try JSONDecoder().decode(ModelPrice.self, from: Data(#"{"input":1,"output":2}"#.utf8))
        XCTAssertEqual(p, ModelPrice(input: 1, output: 2))
        let u = try JSONDecoder().decode(Usage.self, from: Data(#"{"inputTokens":3,"outputTokens":4}"#.utf8))
        XCTAssertEqual(u, Usage(inputTokens: 3, outputTokens: 4))
        XCTAssertEqual((u + Usage(inputTokens: 1, outputTokens: 1, cacheRead: 5)), Usage(inputTokens: 4, outputTokens: 5, cacheRead: 5))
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
