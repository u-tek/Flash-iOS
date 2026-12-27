import XCTest
@testable import HubKit

final class ModelListingTests: XCTestCase {
    private func m(_ name: String, gb: Double? = nil, speed: Double? = nil, runs: Bool? = true, wit: Double = 0, _ goodFor: [String] = []) -> ModelListing {
        ModelListing(id: name, name: name, goodFor: goodFor, format: "GGUF", bytes: gb.map { $0 * 1e9 }, speed: speed, runs: runs, wit: wit)
    }

    func testThreeOrders() {
        let all = [m("a", gb: 5, speed: 10, wit: 4), m("b", gb: 1, speed: 60, wit: 1), m("c", gb: 48, runs: false, wit: 9), m("d", gb: nil, speed: nil, runs: nil, wit: 2)]
        XCTAssertEqual(ModelListing.sorted(all, by: .fastest).map(\.id), ["b", "a", "d", "c"])
        XCTAssertEqual(ModelListing.sorted(all, by: .smartest).map(\.id), ["a", "d", "b", "c"], "what can't run is last, however clever")
        XCTAssertEqual(ModelListing.sorted(all, by: .smallest).map(\.id), ["b", "a", "d", "c"])
        XCTAssertEqual(ModelOrder.fastest.next.next.next, .fastest)
    }

    func testTheSameStaysInOrder() {
        let all = [m("x", speed: 5), m("y", speed: 5), m("z", speed: 5)]
        XCTAssertEqual(ModelListing.sorted(all, by: .fastest).map(\.id), ["x", "y", "z"])
    }

    func testSearch() {
        let q = ModelListing(id: "1", name: "Qwen3.5 4B", owner: "mlx-community", goodFor: ["Photos", "Everyday chats"], format: "MLX", vision: true, speed: 30)
        for hit in ["qwen", "4b", "qwen photos", "mlx", "quick", "Qwen3.5-4B", ""] { XCTAssertTrue(q.matches(hit), hit) }
        for miss in ["gguf", "qwen code", "9b"] { XCTAssertFalse(q.matches(miss), miss) }
    }

    func testWhatItsGoodFor() {
        XCTAssertTrue(m("Mellum 2.1 12B").uses.contains(.code))
        XCTAssertFalse(m("Qwen4-Coder-30B").uses.contains(.chats))
        XCTAssertTrue(m("Some 7B").uses.contains(.chats))
        XCTAssertTrue(m("Small", speed: 40).uses.contains(.quick))
        XCTAssertFalse(m("Slow", speed: 8).uses.contains(.quick))
        XCTAssertTrue(m("Big", wit: 4).uses.contains(.hard))
        XCTAssertTrue(ModelListing(id: "v", name: "V", format: "MLX", vision: true).uses.contains(.photos))
    }

    func testWitGoesUpWithSizeAndDownWithLoss() {
        func w(_ name: String, bits: Double? = nil, active: Double? = nil) -> Double {
            let p = ModelFit.params(fromName: name)
            return ModelWit.of(name: name, spec: ModelSpec(runtime: .gguf, totalParams: p.total, activeParams: active ?? p.active, bitsPerWeight: bits))
        }
        XCTAssertGreaterThan(w("Qwen4 35B-A3B"), w("Qwen3.5 9B"))
        XCTAssertGreaterThan(w("Qwen3.5 9B"), w("Qwen3.5 4B"))
        XCTAssertGreaterThan(w("X 27B"), w("X 35B-A3B"), "all of a dense model works on every word")
        XCTAssertGreaterThan(w("X 9B", bits: 4.85), w("X 9B", bits: 2.7))
        XCTAssertGreaterThan(ModelWit.of(name: "New 7B", year: 2026), ModelWit.of(name: "Old 7B", year: 2023))
        XCTAssertEqual(ModelWit.of(name: "No size"), 0)
    }

    func testPublishedResultsMoveIt() {
        let lfm = "LiquidAI/LFM3-1.7B-GGUF"
        XCTAssertGreaterThan(ModelWit.of(repo: lfm, name: "LFM3 1.7B"), ModelWit.of(name: "LFM3 1.7B"), "it beats bigger ones in its table")
        XCTAssertLessThan(abs(ModelWit.of(repo: lfm, name: "LFM3 1.7B") - ModelWit.of(name: "LFM3 1.7B")), 1.3)
    }

    func testAComputersSpeedCarriesOver() throws {
        let file = "Qwen3.5-9B-Q4_K_M"
        let bw = try XCTUnwrap(ModelFit.bandwidth(of: file, writing: 50))
        func there(_ name: String, _ r: ModelRuntime = .gguf) -> Double? {
            let p = ModelFit.params(fromName: name)
            return ModelFit.speed(ModelSpec(runtime: r, totalParams: p.total, activeParams: p.active, weightBytes: r == .flashMoE ? 32_000_000_000 : nil, bitsPerWeight: 4.85), at: bw)
        }
        XCTAssertEqual(try XCTUnwrap(there(file)), 50, accuracy: 0.01)
        XCTAssertGreaterThan(try XCTUnwrap(there("Qwen3.5-4B")), 100)
        XCTAssertGreaterThan(try XCTUnwrap(there("Qwen4-35B-A3B", .flashMoE)), 50, "few of its weights work on each word")
        XCTAssertNil(ModelFit.bandwidth(of: "mystery", writing: 50))
    }
}
