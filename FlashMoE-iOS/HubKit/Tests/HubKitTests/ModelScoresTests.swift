import XCTest
@testable import HubKit

final class ModelScoresTests: XCTestCase {
    func testTablesAreWhole() {
        XCTAssertEqual(Set(ModelScores.tables.map(\.id)).count, ModelScores.tables.count)
        for t in ModelScores.tables {
            XCTAssertFalse(t.lines.isEmpty, t.id)
            XCTAssertNotNil(URL(string: t.page), t.id)
            XCTAssertTrue(t.page.hasPrefix("https://"), t.id)
            XCTAssertEqual(Set(t.tests).count, t.tests.count, t.id)
            XCTAssertEqual(Set(t.lines.map(\.repo)).count, t.lines.count, t.id)
            for l in t.lines {
                XCTAssertEqual(l.scores.count, t.tests.count, "\(t.id) \(l.name)")
                for case let s? in l.scores { XCTAssertTrue((0...100).contains(s), "\(t.id) \(l.name) \(s)") }
            }
            // the very file can only be one model's
            if t.tested == .download { XCTAssertEqual(t.lines.count, 1, t.id) }
        }
    }

    func testAModelsTablesAndRanking() throws {
        let lfm = "LiquidAI/LFM3-1.7B-GGUF"
        XCTAssertEqual(ModelScores.of(lfm).map(\.id), ["aa", "liquid", "nanbeige"])
        XCTAssertTrue(ModelScores.of("someone/unknown").isEmpty)
        let liquid = try XCTUnwrap(ModelScores.tables.first { $0.id == "liquid" })
        XCTAssertEqual(liquid.line(lfm)?.own, true)
        XCTAssertEqual(liquid.ranked(0).map(\.name), ["Qwen3.5 9B", "Qwen3.5 4B", "MiniCPM5 2B", "LFM3 1.7B"])
        XCTAssertTrue(liquid.ranked(99).isEmpty)
    }

    func testNumbers() {
        XCTAssertEqual(ModelScores.format(69), "69")
        XCTAssertEqual(ModelScores.format(63.37), "63.4")
    }

    /// A looped model runs its layers again for each token: half as fast, twice the cache.
    func testLoopedModel() {
        let phone = DeviceSpec(name: "Duo", ramBytes: 12 << 30, appMemoryLimitBytes: 6_442_450_944, bandwidthGBps: 96, freeDiskBytes: 100 << 30)
        let once = ModelSpec(runtime: .gguf, totalParams: 4e9, weightBytes: 2_790_000_000)
        let twice = ModelSpec(runtime: .gguf, totalParams: 4e9, weightBytes: 2_790_000_000, passes: 2)
        XCTAssertEqual(ModelFit.tokensPerSecond(twice, on: phone)! * 2, ModelFit.tokensPerSecond(once, on: phone)!, accuracy: 0.001)
    }
}
