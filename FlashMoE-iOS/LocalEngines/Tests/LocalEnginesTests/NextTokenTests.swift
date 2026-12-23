import XCTest
@testable import LocalEngines

/// The quick picker against the same steps done the long way (sorting everything).
final class NextTokenTests: XCTestCase {
    private func longWay(_ row: [Float], _ s: NextToken.Settings, _ written: [Int]) -> [(id: Int, odds: Double)] {
        var row = row
        if s.penalty != 1 { for i in Set(written.suffix(s.penaltyLast)) { row[i] = row[i] > 0 ? row[i] / s.penalty : row[i] * s.penalty } }
        var list = row.enumerated().map { (id: $0.offset, score: $0.element) }.sorted { $0.score > $1.score }
        if s.temperature <= 0 { return [(list[0].id, 1)] }
        if s.topK > 0 { list = Array(list.prefix(s.topK)) }
        let best = list[0].score
        let sum = list.reduce(0.0) { $0 + exp(Double($1.score - best)) }
        var kept: [(id: Int, score: Float)] = [], so = 0.0
        for t in list {
            kept.append(t)
            so += exp(Double(t.score - best)) / sum
            if so >= Double(s.topP) { break }
        }
        if s.minP > 0 { kept = kept.filter { exp($0.score - best) >= s.minP } }
        let w = kept.map { exp(Double(($0.score - best) / s.temperature)) }
        let all = w.reduce(0, +)
        return zip(kept, w).map { ($0.id, $1 / all) }
    }

    func testPicksLikeTheLongWay() {
        var g = SystemRandomNumberGenerator()
        func normal() -> Float { (-2 * log(Float.random(in: 1e-7..<1, using: &g))).squareRoot() * cos(2 * .pi * Float.random(in: 0..<1, using: &g)) }
        let kinds: [NextToken.Settings] = [
            .init(), .init(temperature: 0), .init(temperature: 1, topP: 0.8, topK: 20), .init(temperature: 0.3, topP: 1, topK: 64, minP: 0.05),
            .init(temperature: 0.7, topP: 0.95, minP: 0.15, penalty: 1.05), .init(temperature: 0.6, topP: 0.9, topK: 40, penalty: 1.3, penaltyLast: 16),
            .init(temperature: 0, penalty: 1.5)]
        for spread in [Float(0.3), 2.5, 6] {
            for s in kinds {
                let row = (0..<10_007).map { _ in normal() * spread + 1 }
                let order = row.indices.sorted { row[$0] > row[$1] }
                let written = (0..<40).map { _ in order[Int.random(in: 0..<60)] }
                var p = NextToken(s)
                written.forEach { p.wrote($0) }
                row.withUnsafeBufferPointer { b in
                    p.look(b)
                    let got = p.choices(), want = longWay(row, s, written)
                    XCTAssertEqual(got.first?.id, want.first?.id, "\(s)")
                    XCTAssertLessThanOrEqual(abs(got.count - want.count), max(1, want.count / 500), "\(s)")
                    for (a, c) in zip(got, want) { XCTAssertEqual(a.odds, c.odds, accuracy: 1e-3, "\(s)") }
                    let best = row[order[0]], total = row.reduce(0.0) { $0 + exp(Double($1 - best)) }
                    let o = p.odds(order[3], rivals: 5)!
                    XCTAssertEqual(o.probability, exp(Double(row[order[3]] - best)) / total, accuracy: 1e-4)
                    XCTAssertEqual(o.rivals.map(\.id), order.prefix(6).filter { $0 != order[3] })
                }
            }
        }
    }

    func testSpeed() {
        var row = (0..<248_320).map { _ in Float.random(in: -8...4) }
        row[77] = 24; row[99] = 23
        var p = NextToken(.init())
        row.withUnsafeBufferPointer { b in
            let t = Date()
            for _ in 0..<100 { let k = p.pick(b); _ = p.odds(k, rivals: 5) }
            print("CHECK a pick with its odds, 248,320 words: \(String(format: "%.2f", Date().timeIntervalSince(t) * 10)) ms (a debug build)")
        }
    }
}
