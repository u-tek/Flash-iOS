// Figures — when a table in a reply reads better as bars. Only one kind is drawn: names and
// one amount each, all in the same unit. Everything else stays a table.

import Foundation

public struct BarFigure: Hashable, Sendable {
    public struct Bar: Hashable, Sendable {
        public var name: String
        /// The amount as it was written.
        public var label: String
        public var value: Double
        /// 0...1 of the largest.
        public var share: Double
    }
    public var bars: [Bar]

    public init(bars: [Bar]) { self.bars = bars }

    public init?(header: [String], rows: [[String]]) {
        guard header.count == 2, (3...10).contains(rows.count), rows.allSatisfy({ $0.count == 2 }) else { return nil }
        let cells = rows.compactMap { TableNumbers.read($0[1]) }
        guard cells.count == rows.count, let first = cells.first, cells.allSatisfy({ $0.unit == first.unit }) else { return nil }
        // years, ranks and dates are not amounts
        let named = header[1].lowercased()
        if ["year", "date", "opened", "built", "born", "founded", "released", "rank", "since", "when", "no."].contains(where: { named.contains($0) }) { return nil }
        if first.unit.isEmpty, cells.allSatisfy({ $0.value == $0.value.rounded() && (1000...2100).contains($0.value) }) { return nil }
        guard cells.allSatisfy({ $0.value >= 0 }), let top = cells.map(\.value).max(), top > 0 else { return nil }
        bars = zip(rows, cells).map { r, c in Bar(name: r[0], label: r[1], value: c.value, share: c.value / top) }
    }
}

public enum TableNumbers {
    /// "1,149 m" → 1149, "m". "$4.99" → 4.99, "$". Nil for anything that isn't one amount.
    public static func read(_ cell: String) -> (value: Double, unit: String)? {
        let s = AnswerShape.plain(cell).replacingOccurrences(of: "\u{A0}", with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ~≈"))
        let pattern = #"^([$€£¥]?)\s?(-?\d{1,3}(?:,\d{3})+(?:\.\d+)?|-?\d+(?:\.\d+)?)\s?([^\d]{0,14})$"#
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        func part(_ i: Int) -> String { Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
        guard let v = Double(part(2).replacingOccurrences(of: ",", with: "")) else { return nil }
        return (v, (part(1) + part(3)).trimmingCharacters(in: .whitespaces).lowercased())
    }

    /// Whether a column of cells lines up on the right.
    public static func isAmounts(_ cells: [String]) -> Bool {
        let filled = cells.map(AnswerShape.plain).filter { !$0.isEmpty && $0 != "-" && $0 != "–" && $0 != "—" }
        guard !filled.isEmpty else { return false }
        return filled.filter { read($0) != nil }.count * 3 >= filled.count * 2
    }
}
