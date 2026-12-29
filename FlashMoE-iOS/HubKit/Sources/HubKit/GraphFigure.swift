/*
 * GraphFigure.swift — figures as a graph in a reply: a line, an area, bars, points or the parts
 * of a whole, with one or more series. It's a piece of a touch card like the others, and a card
 * of its own when the model writes it in a ```chart block. Small models write it every which
 * way, Chart.js's too; all of that is read.
 */

import Foundation

public struct GraphFigure: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case line, area, bars, points, parts }

    public struct Dot: Equatable, Sendable {
        /// Where it stands: its own number, or the place of its label.
        public let x: Double
        public let label: String
        public let y: Double
    }
    public struct Series: Equatable, Sendable {
        public let name: String
        public let dots: [Dot]
    }

    public let kind: Kind
    public let title: String?
    /// What stands along the bottom, in order. Empty when it's numbers.
    public let labels: [String]
    public let series: [Series]
    public let unit: String?
    /// What the numbers along the bottom are of.
    public let along: String?

    /// More than this in one graph can't be told apart.
    public static let mostSeries = 6

    /// The lowest and highest of what's shown.
    public var span: ClosedRange<Double> {
        let all = series.flatMap { $0.dots.map(\.y) }
        let a = all.min() ?? 0, b = all.max() ?? 1
        return a...max(a, b)
    }

    /// How far up and down it's drawn. Bars and areas stand on zero; a line that stays far from
    /// it is shown closer up.
    public var scale: ClosedRange<Double> {
        let (a, b) = (span.lowerBound, span.upperBound)
        if kind == .bars || kind == .area || a <= 0 && b >= 0 || abs(b - a) > 0.4 * max(abs(a), abs(b)) { return min(0, a)...max(0, b, min(0, a) + 1e-9) }
        let room = max((b - a) * 0.15, abs(b) * 0.002, 1e-9)
        return (a - room)...(b + room)
    }

    /// The places along the bottom that have room for their name: the first, the last, some between.
    public func marks(_ most: Int = 5) -> [(x: Double, label: String)] {
        guard !labels.isEmpty, most > 1 else { return [] }
        // long names need more room
        let long = labels.map(\.count).max() ?? 0, n = max(2, min(most, long > 12 ? 2 : long > 7 ? 3 : most))
        if labels.count <= n { return labels.enumerated().map { (Double($0.offset), $0.element) } }
        let step = Double(labels.count - 1) / Double(n - 1)
        return (0..<n).map { let i = Int((Double($0) * step).rounded()); return (Double(i), labels[i]) }
    }

    /// One row of bars reads best lying down, with its names and amounts written out.
    public var rows: BarFigure? {
        guard kind == .bars, series.count == 1, let d = series.first?.dots, d.count <= 12, d.allSatisfy({ $0.y >= 0 }), let top = d.map(\.y).max(), top > 0 else { return nil }
        return BarFigure(bars: d.map { .init(name: $0.label, label: TouchCard.number($0.y, unit: unit), value: $0.y, share: $0.y / top) })
    }

    /// What there is at one place, for a finger on the graph: the nearest place to it, and each
    /// series' amount there.
    public func nearest(_ x: Double) -> (dot: Dot, all: [(name: String, y: Double)])? {
        guard let d = series.flatMap(\.dots).min(by: { abs($0.x - x) < abs($1.x - x) }) else { return nil }
        return (d, series.compactMap { s in s.dots.first { $0.x == d.x }.map { (s.name, $0.y) } })
    }

    /// Parts of a whole: name, amount, 0...1 of all of it. The small ones at the end go together.
    public var parts: [(name: String, value: Double, share: Double)] {
        guard let s = series.first else { return [] }
        var all = s.dots.filter { $0.y > 0 }.map { ($0.label, $0.y) }
        let sum = all.reduce(0) { $0 + $1.1 }
        guard sum > 0 else { return [] }
        if all.count > Self.mostSeries {
            let sorted = all.sorted { $0.1 > $1.1 }, rest = sorted.dropFirst(Self.mostSeries - 1).reduce(0) { $0 + $1.1 }
            all = Array(sorted.prefix(Self.mostSeries - 1)) + [("Other", rest)]
        }
        return all.map { ($0.0, $0.1, $0.1 / sum) }
    }

    /// "Rain. Berlin: 12 to 58 mm, highest in Jul." for who can't see it.
    public var spoken: String {
        func n(_ y: Double) -> String { TouchCard.number(y, unit: unit) }
        if kind == .parts { return parts.map { "\($0.name): \(Int(($0.share * 100).rounded()))%" }.joined(separator: ", ") }
        return series.prefix(Self.mostSeries).compactMap { s in
            guard let a = s.dots.min(by: { $0.y < $1.y }), let b = s.dots.max(by: { $0.y < $1.y }) else { return nil }
            let who = s.name.isEmpty ? "" : s.name + ": "
            if s.dots.count <= 4 { return who + s.dots.map { "\($0.label) \(n($0.y))" }.joined(separator: ", ") }
            return who + "\(n(a.y)) to \(n(b.y))" + (b.label.isEmpty ? "" : ", highest at \(b.label)")
        }.joined(separator: ". ")
    }

    // MARK: reading it

    /// The block goes by one of these.
    public static func isGraph(_ language: String) -> Bool {
        ["chart", "graph", "plot", "json chart", "chart json", "chartjs", "chart.js", "linechart", "barchart", "piechart"].contains(language.lowercased().trimmingCharacters(in: .whitespaces))
    }

    private static let kinds: [(Kind, [String])] = [
        (.line, ["line", "lines", "curve", "spline", "trend", "linechart", "timeseries"]),
        (.area, ["area", "areas", "filled", "stackedarea", "areachart"]),
        (.bars, ["bars", "bar", "column", "columns", "histogram", "barchart", "horizontalbar", "groupedbar", "stackedbar"]),
        (.points, ["points", "point", "scatter", "dots", "bubble", "scatterplot"]),
        (.parts, ["parts", "part", "pie", "donut", "doughnut", "share", "shares", "piechart", "whole"]),
    ]
    static func kind(_ s: String?) -> Kind? {
        guard let w = s?.lowercased().filter(\.isLetter), !w.isEmpty else { return nil }
        return kinds.first { $0.1.contains(w) }?.0 ?? (w.hasSuffix("chart") || w.hasSuffix("graph") || w.hasSuffix("plot") ? kind(String(w.dropLast(w.hasSuffix("plot") ? 4 : 5))) : nil)
    }

    public init?(_ text: String) {
        guard let j = LooseJSON.read(text) else { return nil }
        self.init(j)
    }

    public init?(_ j: JSONValue) {
        guard let top = j.objectValue else { return nil }
        // Chart.js keeps it one level down
        var o = top
        for k in ["data", "chart", "graph", "options"] { if let inner = top[k]?.objectValue, inner["labels"] != nil || inner["datasets"] != nil || inner["series"] != nil || inner["values"] != nil { o.merge(inner) { a, _ in a }; if k == "data" { o["data"] = nil } } }
        func s(_ keys: String...) -> String? { keys.lazy.compactMap { o[$0]?.stringValue }.first { !$0.isEmpty } }
        let said = ["kind", "type", "chart", "graph", "plot", "chartType", "style"].lazy.compactMap { Self.kind(o[$0]?.stringValue) }.first
        let axis = o["xAxis"]?.objectValue ?? o["x_axis"]?.objectValue ?? o["xaxis"]?.objectValue

        var names = (["labels", "categories", "xLabels", "x_labels", "x"].lazy.compactMap { o[$0]?.arrayValue }.first ?? ["data", "categories", "labels"].lazy.compactMap { axis?[$0]?.arrayValue }.first)?
            .map { Self.word($0) }
        var unit = s("unit", "units", "suffix"), read: [(String, [Raw])] = []
        let keys: [String] = ["series", "datasets", "lines", "data", "values", "bars", "parts", "slices", "segments", "points", "areas", "columns", "y", "rows"]
        guard let key = keys.first(where: { o[$0]?.arrayValue?.isEmpty == false || o[$0]?.objectValue?.isEmpty == false }), let list = o[key] else { return nil }

        if let d = list.objectValue {
            // {"Berlin": [1, 2], "Rome": [3, 4]} or {"Rent": 900, "Food": 400}
            let sorted = d.keys.sorted()
            if d.values.allSatisfy({ $0.arrayValue != nil }) { read = sorted.compactMap { k in Self.row(d[k]!.arrayValue!).map { (k, $0) } } }
            else if let row = Self.row(sorted.map { ["label": .string($0), "value": d[$0]!] }) { read = [("", row)] }
        } else if let a = list.arrayValue {
            if a.allSatisfy({ $0.arrayValue != nil }), !(said == .points && a.allSatisfy { $0.arrayValue!.count == 2 && $0.arrayValue!.allSatisfy { $0.doubleValue != nil } }) || a.allSatisfy({ ($0.arrayValue?.count ?? 0) > 2 }) {
                if a.allSatisfy({ $0.arrayValue!.count == 2 && Self.amount($0.arrayValue![0]) == nil && Self.amount($0.arrayValue![1]) != nil }) {   // [["Rent", 900], …]
                    if let row = Self.row(a.map { ["label": $0.arrayValue![0], "value": $0.arrayValue![1]] }) { read = [("", row)] }
                } else { read = a.compactMap { Self.row($0.arrayValue!) }.map { ("", $0) } }
            } else if let inner = Self.sets(a) {
                read = inner
                if unit == nil { unit = a.lazy.compactMap { $0["unit"]?.stringValue }.first }
            } else if let rows = Self.table(a) { read = rows } else if let row = Self.row(a) { read = [(s("name") ?? "", row)] }
        }
        // names of the series on their own: {"series": [[…], […]], "names": […]}
        if let n = (o["names"] ?? o["legend"])?.arrayValue?.compactMap(\.stringValue), n.count == read.count { read = zip(n, read).map { ($0.0, $0.1.1) } }
        read = read.filter { !$0.1.allSatisfy { $0.y == nil } }
        guard !read.isEmpty else { return nil }
        if unit == nil { unit = read.lazy.flatMap(\.1).compactMap(\.unit).first }

        // where they stand: their own numbers, the labels' places, or labels that are numbers. Bars
        // and parts stand side by side, whatever they're called
        let isRow = said == .bars || said == .parts || said == nil && ["bars", "parts", "slices"].contains(key)
        let own = !isRow && read.allSatisfy { $0.1.allSatisfy { r in r.y == nil || r.x.map { abs($0) < 1e15 } == true } }
        if names == nil, !own { names = read.max { $0.1.count < $1.1.count }?.1.map { $0.label ?? "" } }
        let most = read.map(\.1.count).max() ?? 0
        var places: [Double]?
        if let n = names, !own {
            let v = n.compactMap { Double($0) }
            // 2010, 2015, 2022: not the same distance
            if v.count == n.count, v.count > 1, !isRow, said != nil || most > 8, v.allSatisfy({ abs($0) < 1e15 }), zip(v, v.dropFirst()).allSatisfy({ $0 < $1 }), Self.uneven(v) || said == .points { places = v }
        }
        series = read.prefix(Self.mostSeries).map { name, row in
            var dots = row.enumerated().compactMap { k, r -> Dot? in
                guard let y = r.y, y.isFinite, abs(y) < 1e15 else { return nil }
                let label = names.flatMap { $0.indices.contains(k) ? $0[k] : nil } ?? r.label ?? r.x.map { TouchCard.number($0) } ?? ""
                return Dot(x: own ? r.x! : places.flatMap { $0.indices.contains(k) ? $0[k] : nil } ?? Double(k), label: own ? TouchCard.number(r.x!) : label, y: y)
            }
            if own, said != .points { dots.sort { $0.x < $1.x } }
            return Series(name: name, dots: Array(dots.prefix(400)))
        }.filter { !$0.dots.isEmpty }
        guard !series.isEmpty, most > 0 else { return nil }
        labels = own || places != nil ? [] : names.map { Array($0.prefix(400)) } ?? []
        let kind = said ?? (key == "parts" || key == "slices" ? .parts : key == "bars" ? .bars : own || (most > 8) ? .line : .bars)
        // one amount is no graph, and a line needs two ends
        guard kind == .bars && series.count > 1 || series.contains(where: { $0.dots.count > 1 }) else { return nil }
        if kind == .parts, series.first?.dots.contains(where: { $0.y < 0 }) == true || series.first?.dots.allSatisfy({ $0.y == 0 }) == true { return nil }
        self.kind = kind
        self.unit = unit.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
        title = s("title", "label", "caption", "name") ?? top["options"]?["plugins"]?["title"]?["text"]?.stringValue ?? top["options"]?["title"]?["text"]?.stringValue ?? o["title"]?["text"]?.stringValue
        along = s("xLabel", "x_label", "xlabel", "along", "x") ?? axis?["title"]?.stringValue ?? axis?["name"]?.stringValue ?? axis?["label"]?.stringValue
    }

    private struct Raw { var x: Double?, label: String?, y: Double?, unit: String? }

    private static func word(_ j: JSONValue) -> String {
        if let s = j.stringValue { return s }
        guard let d = j.doubleValue else { return "" }
        return d == d.rounded() && abs(d) < 1e12 ? String(Int(d)) : String(d)   // a year has no comma in it
    }

    /// 12, "12", "1,250", "$12.50", "12 %".
    private static func amount(_ j: JSONValue?) -> (Double, String?)? {
        guard let j else { return nil }
        if let d = j.doubleValue { return (d, nil) }
        guard let s = j.stringValue?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        if let d = Double(s) { return (d, nil) }
        return TableNumbers.read(s).flatMap { r in r.unit.count > 8 ? nil : (r.value, r.unit.isEmpty ? nil : r.unit) }
    }

    /// One series: numbers, pairs, or things with a name and an amount.
    private static func row(_ a: [JSONValue]) -> [Raw]? {
        var found = 0
        let out = a.map { v -> Raw in
            if let n = amount(v) { found += 1; return Raw(y: n.0, unit: n.1) }
            if let p = v.arrayValue, p.count == 2, let y = amount(p[1]) {
                found += 1
                return Raw(x: p[0].doubleValue, label: word(p[0]), y: y.0, unit: y.1)
            }
            guard let o = v.objectValue else { return Raw() }
            guard let y = ["value", "y", "amount", "count", "v", "percent", "percentage", "share", "size", "total"].lazy.compactMap({ amount(o[$0]) }).first else { return Raw() }
            found += 1
            let name = ["label", "name", "x", "category", "title", "key", "date", "month", "year", "day"].lazy.compactMap { o[$0] }.first
            return Raw(x: o["label"] == nil && o["name"] == nil ? o["x"]?.doubleValue : nil, label: name.map(word), y: y.0, unit: y.1)
        }
        return found > 0 && found * 2 >= a.count ? out : nil
    }

    /// [{"name": "Berlin", "values": [1, 2]}, …]
    private static func sets(_ a: [JSONValue]) -> [(String, [Raw])]? {
        let all = a.compactMap { v -> (String, [Raw])? in
            guard let o = v.objectValue, let list = ["values", "data", "y", "points", "amounts", "dots"].lazy.compactMap({ o[$0]?.arrayValue }).first else { return nil }
            // {"name": …, "x": [2010, 2015], "y": [1, 2]}
            var row = Self.row(list)
            if let xs = o["x"]?.arrayValue, xs.count == row?.count { for k in xs.indices { row?[k].x = xs[k].doubleValue; row?[k].label = word(xs[k]) } }
            return row.map { (["name", "label", "title", "id"].lazy.compactMap { o[$0]?.stringValue }.first ?? "", $0) }
        }
        return all.isEmpty || all.count * 2 < a.count ? nil : all
    }

    /// [{"month": "Jan", "Berlin": 3, "Rome": 5}, …]
    private static func table(_ a: [JSONValue]) -> [(String, [Raw])]? {
        let rows = a.compactMap(\.objectValue)
        guard rows.count == a.count, rows.count > 1, let first = rows.first else { return nil }
        let names = first.keys.filter { k in rows.allSatisfy { $0[k]?.stringValue != nil && amount($0[k]) == nil } }.sorted()
        let head = names.first ?? ["year", "x", "date", "month", "day", "time"].first { first[$0] != nil }
        let columns = first.keys.filter { k in k != head && rows.allSatisfy { amount($0[k]) != nil } }.sorted()
        guard let head, columns.count > 1 else { return nil }
        return columns.map { c in (c, rows.map { r in let n = amount(r[c]); return Raw(label: r[head].map(word), y: n?.0, unit: n?.1) }) }
    }

    private static func uneven(_ v: [Double]) -> Bool {
        let d = zip(v, v.dropFirst()).map { $1 - $0 }
        guard let a = d.min(), let b = d.max() else { return false }
        return b - a > max(1e-9, a * 0.01)
    }
}

/// JSON the way small models write it: with commas too many, quotes of every kind, comments, bare
/// names, and sometimes without its end.
public enum LooseJSON {
    public static func read(_ text: String) -> JSONValue? {
        if let j = JSONValue.parse(text) { return j }
        // words around it, or a second try after it
        guard let from = text.firstIndex(where: { $0 == "{" || $0 == "[" }) else { return nil }
        return JSONValue.parse(mended(String(text[from...])))
    }

    static func mended(_ s: String) -> String {
        var out = "", open: [Character] = [], quote: Character?, k = s.startIndex
        let straight = s.replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"").replacingOccurrences(of: "„", with: "\"")
        let t = straight
        k = t.startIndex
        func next(_ i: String.Index) -> Character? { let n = t.index(after: i); return n < t.endIndex ? t[n] : nil }
        while k < t.endIndex {
            let c = t[k]
            if let q = quote {
                if c == "\\" {
                    if let n = next(k) { out += n == "'" ? "'" : "\\\(n)"; k = t.index(k, offsetBy: 2) } else { k = t.endIndex }
                    continue
                }
                if c == q { out.append("\""); quote = nil } else if c == "\"" { out += "\\\"" } else if c.isNewline { out += "\\n" } else { out.append(c) }
                k = t.index(after: k)
                continue
            }
            switch c {
            case "\"", "'", "`", "‘", "’": quote = c == "‘" ? "’" : c; out.append("\"")
            case "/" where next(k) == "/": while k < t.endIndex, !t[k].isNewline { k = t.index(after: k) }; continue
            case "/" where next(k) == "*": k = t.range(of: "*/", range: k..<t.endIndex)?.upperBound ?? t.endIndex; continue
            case "#": while k < t.endIndex, !t[k].isNewline { k = t.index(after: k) }; continue
            case "{", "[": open.append(c == "{" ? "}" : "]"); out.append(c)
            case "}", "]":
                guard open.contains(c) else { break }
                while let o = open.popLast() { trim(&out, o); out.append(o); if o == c { break } }
                if open.isEmpty { return out }
            case "e", "E" where out.last?.isNumber == true: out.append(c)
            case _ where c.isLetter || c == "_" || c == "$":
                var e = k
                while e < t.endIndex, t[e].isLetter || t[e].isNumber || t[e] == "_" || t[e] == "$" || t[e] == "-" { e = t.index(after: e) }
                let w = String(t[k..<e])
                switch w {
                case "true", "false", "null": out += w
                case "True": out += "true"
                case "False": out += "false"
                case "None", "undefined", "NaN", "nan", "Infinity": out += "null"
                default: out += "\"\(w)\""
                }
                k = e
                continue
            case ".": out += out.last?.isNumber == true ? "." : "0."
            case "+": break
            default: out.append(c)
            }
            k = t.index(after: k)
        }
        if quote != nil { out.append("\"") }
        while let o = open.popLast() { trim(&out, o); out.append(o) }
        return out
    }

    /// Before a bracket closes: no comma, no name that has nothing after it.
    private static func trim(_ out: inout String, _ close: Character) {
        while let l = out.last, l.isWhitespace || l == "," { out.removeLast() }
        guard close == "}" else { return }
        if out.last == ":" { out += "null" } else if let r = out.range(of: #"[{,]\s*"[^"]*"$"#, options: .regularExpression) {
            out.removeSubrange((out[r.lowerBound] == "{" ? out.index(after: r.lowerBound) : r.lowerBound)...)
        }
    }
}
