/*
 * TouchCard.swift — a part of a reply that can be used: sliders, choices and switches, what
 * comes out of them, a chart, a timer, a list to tick off. The model writes it as a little JSON
 * in a ```touch block; this reads it, forgiving about how it's worded, and works it out.
 */

import Foundation

public struct TouchCard: Equatable, Sendable {
    public struct Option: Equatable, Sendable { public let name: String; public let value: Double }

    public enum Piece: Equatable, Sendable {
        case slider(id: String, label: String, from: Double, to: Double, step: Double, unit: String?)
        case choice(id: String, label: String, options: [Option])
        case flip(id: String, label: String)
        case result(id: String?, label: String, sum: Formula, unit: String?, digits: Int?, big: Bool)
        /// a line of what `sum` is while `over` goes from one end to the other
        case curve(label: String, sum: Formula, over: String, from: Double, to: Double, unit: String?)
        case bars(label: String, all: [Bar], unit: String?)
        /// figures that stay as they are
        case graph(GraphFigure)
        case timer(label: String, seconds: Formula)
        case checks(label: String?, all: [String])
        case words(String)
        /// asks this next
        case ask(title: String, says: String)
    }
    public struct Bar: Equatable, Sendable { public let name: String; public let sum: Formula }

    public let title: String?
    public let pieces: [Piece]
    /// what everything is set to at first
    public let start: [String: Double]

    // MARK: working it out

    /// Everything that has a name, with what it comes to: the results, too.
    public func values(_ set: [String: Double]) -> [String: Double] {
        var v = start.merging(set) { $1 }
        for case .result(let id?, _, let sum, _, _, _) in pieces { v[id] = sum.value(v) }
        return v
    }

    /// "{people} people" with the numbers in it.
    public func fill(_ s: String, _ v: [String: Double]) -> String {
        guard s.contains("{") else { return s }
        var out = "", rest = s[...]
        while let a = rest.firstIndex(of: "{"), let b = rest[a...].firstIndex(of: "}") {
            out += rest[..<a]
            let name = String(rest[rest.index(after: a)..<b])
            out += said(name, v) ?? Formula(name)?.value(v).map { Self.number($0) } ?? "{\(name)}"
            rest = rest[rest.index(after: b)...]
        }
        return out + rest
    }

    /// A value the way it's shown: a choice by its name, a number with its unit.
    public func said(_ id: String, _ v: [String: Double]) -> String? {
        guard let x = v[id] else { return nil }
        for p in pieces {
            switch p {
            case .choice(id, _, let all): return all.first { $0.value == x }?.name ?? Self.number(x)
            case .flip(id, _): return x == 0 ? "no" : "yes"
            case .slider(id, _, _, _, _, let unit): return Self.number(x, unit: unit)
            case .result(id, _, _, let unit, let digits, _): return Self.number(x, unit: unit, digits: digits)
            default: break
            }
        }
        return Self.number(x)
    }

    /// What it's set to now, for the next question: "Wall length 8 m, Coats 2".
    public func state(_ set: [String: Double]) -> String {
        let v = values(set)
        return pieces.compactMap { p in
            switch p {
            case .slider(let id, let l, _, _, _, _), .choice(let id, let l, _), .flip(let id, let l), .result(let id?, let l, _, _, _, _): said(id, v).map { "\(l): \($0)" }
            default: nil
            }
        }.joined(separator: ", ")
    }

    /// "1,250", "$12.50", "8 m"
    public static func number(_ x: Double, unit: String? = nil, digits: Int? = nil) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        let money = unit.map { ["$", "€", "£", "¥", "₹"].contains($0) } ?? false
        let most = digits ?? (money ? (x == x.rounded() ? 0 : 2) : abs(x) >= 100 ? 0 : abs(x) >= 10 ? 1 : 2)
        f.maximumFractionDigits = max(0, min(6, most))
        f.minimumFractionDigits = digits.map { max(0, min(6, $0)) } ?? (money && most > 0 ? 2 : 0)
        let s = f.string(from: NSNumber(value: x == 0 ? 0 : x)) ?? "\(x)"   // no "-0"
        guard let unit, !unit.isEmpty else { return s }
        if money { return s.hasPrefix("-") ? "-\(unit)\(s.dropFirst())" : unit + s }
        return ["%", "°", "°C", "°F", "x", "×"].contains(unit) ? s + unit : "\(s) \(unit)"
    }

    // MARK: reading it

    public static let language = "touch"
    /// The block goes by one of these.
    public static func isCard(_ language: String) -> Bool { GraphFigure.isGraph(language) || ["touch", "json touch", "interactive", "ui"].contains(language.lowercased().trimmingCharacters(in: .whitespaces)) }

    public init?(_ text: String) {
        guard let j = JSONValue.parse(text) ?? JSONValue.parse(Self.mended(text)) ?? LooseJSON.read(text) else { return nil }
        self.init(j)
    }

    /// A graph on its own.
    public init(_ g: GraphFigure) { title = nil; pieces = [.graph(g)]; start = [:] }

    public init?(_ j: JSONValue) {
        if j["items"] == nil, let g = GraphFigure(j), !Self.isSum(j) { title = nil; pieces = [.graph(g)]; start = [:]; return }
        let list = j.arrayValue ?? ["items", "pieces", "controls", "elements", "parts", "ui"].lazy.compactMap { j[$0]?.arrayValue }.first ?? (j.objectValue != nil ? [j] : [])
        var out: [Piece] = [], start: [String: Double] = [:]
        for i in list.prefix(24) { if let p = Self.piece(i, &start) { out.append(p) } }
        guard out.contains(where: { if case .words = $0 { false } else { true } }) else { return nil }
        // a result that needs something nobody sets can never be shown
        var known = Set(start.keys).union(["pi", "e"])
        pieces = out.filter { p in
            switch p {
            case .result(let id, _, let s, _, _, _):
                guard s.names.isSubset(of: known) else { return false }
                if let id { known.insert(id) }
                return true
            case .curve(_, let s, let over, _, _, _): return s.names.isSubset(of: known.union([over]))
            case .bars(_, let all, _): return all.allSatisfy { $0.sum.names.isSubset(of: known) }
            case .timer(_, let s): return s.names.isSubset(of: known)
            default: return true
            }
        }
        guard !pieces.isEmpty else { return nil }
        self.start = start
        title = (j["title"] ?? j["name"])?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Trailing commas and single quotes, which small models like.
    private static func mended(_ s: String) -> String {
        s.replacingOccurrences(of: ",\\s*([}\\]])", with: "$1", options: .regularExpression)
            .replacingOccurrences(of: "“", with: "\"").replacingOccurrences(of: "”", with: "\"")
    }

    /// Whether a chart's amounts are sums that follow the sliders.
    private static func isSum(_ j: JSONValue) -> Bool {
        guard let list = (j["bars"] ?? j["values"] ?? j["data"])?.arrayValue else { return false }
        return list.contains { x in (x["value"] ?? x["y"] ?? x["formula"] ?? x).stringValue.flatMap { Double($0) == nil ? Formula($0) : nil }.map { !$0.names.isEmpty } ?? false }
    }

    private static let kinds: [(String, [String])] = [
        ("slider", ["slider", "range", "number", "stepper", "input"]),
        ("choice", ["choice", "select", "options", "picker", "segmented", "radio", "dropdown"]),
        ("switch", ["switch", "toggle", "checkbox"]),
        ("result", ["result", "output", "value", "formula", "calc", "total"]),
        ("chart", ["chart", "graph", "plot", "curve", "bars"]),
        ("timer", ["timer", "countdown"]),
        ("checks", ["checks", "checklist", "check", "list", "steps", "todo"]),
        ("text", ["text", "note", "words"]),
        ("ask", ["ask", "button", "followup"]),
    ]

    private static func piece(_ j: JSONValue, _ start: inout [String: Double]) -> Piece? {
        guard let o = j.objectValue else { return j.stringValue.map { .words($0) } }
        // {"type": "slider", "id": "width"} or {"slider": "width"}
        var kind: String?, short: JSONValue?
        if let t = (o["type"] ?? o["kind"])?.stringValue?.lowercased() { kind = kinds.first { $0.1.contains(t) }?.0 }
        else { for (k, names) in kinds { if let n = names.first(where: { n in o[n] != nil && !(n == "value" || n == "options" || n == "steps" || n == "number" || n == "formula" || n == "text" && o.count > 2) }) { kind = k; short = o[n]; break } } }
        if kind == nil, GraphFigure.kind((o["type"] ?? o["kind"])?.stringValue) != nil { kind = "chart" }   // {"kind": "line", "series": …}
        if kind == nil { kind = o["formula"] != nil ? "result" : o["options"] != nil ? "choice" : o["min"] != nil ? "slider" : o["text"] != nil ? "text" : nil }
        guard let kind else { return nil }

        func s(_ keys: String...) -> String? { keys.lazy.compactMap { k in o[k]?.stringValue ?? o[k]?.doubleValue.map { number($0) } }.first }
        func n(_ keys: String...) -> Double? { keys.lazy.compactMap { k in o[k]?.doubleValue ?? o[k]?.stringValue.flatMap(Double.init) }.first }
        func sum(_ v: JSONValue?) -> Formula? { v?.doubleValue.flatMap { Formula("\($0)") } ?? v?.stringValue.flatMap { Formula($0) } }
        let id = (s("id", "name", "key", "var", "variable") ?? short?.stringValue).map { $0.replacingOccurrences(of: " ", with: "_") }
        let label = s("label", "title", "caption") ?? (id.map { let w = $0.replacingOccurrences(of: "_", with: " "); return w.prefix(1).uppercased() + w.dropFirst() } ?? "")
        let unit = s("unit", "suffix", "prefix")

        switch kind {
        case "slider":
            guard let id else { return nil }
            let at = n("value", "default", "start", "initial")
            var a = n("min", "from") ?? 0, b = n("max", "to") ?? max(10, (at ?? 5) * 2)
            if a > b { swap(&a, &b) }
            guard b > a else { return nil }
            var step = n("step", "increment") ?? ((b - a) >= 10 && a == a.rounded() && b == b.rounded() && (at ?? 0) == (at ?? 0).rounded() ? 1 : (b - a) / 50)
            if step <= 0 || step > b - a { step = (b - a) / 20 }
            start[id] = min(b, max(a, at ?? a + ((b - a) / 2 / step).rounded() * step))
            return .slider(id: id, label: label, from: a, to: b, step: step, unit: unit)
        case "choice":
            guard let id, let list = (o["options"] ?? o["choices"] ?? o["values"])?.arrayValue else { return nil }
            let all = list.prefix(12).enumerated().compactMap { k, x -> Option? in
                if let d = x.doubleValue { return Option(name: number(d), value: d) }
                if let t = x.stringValue { return Option(name: t, value: Double(t) ?? Double(k)) }
                guard let name = (x["label"] ?? x["name"] ?? x["title"] ?? x["text"])?.stringValue ?? x["value"]?.doubleValue.map({ number($0) }) else { return nil }
                return Option(name: name, value: x["value"]?.doubleValue ?? x["value"]?.stringValue.flatMap(Double.init) ?? Double(k))
            }
            guard all.count > 1, Set(all.map(\.value)).count == all.count else { return nil }
            let v = o["value"] ?? o["default"] ?? o["selected"]
            start[id] = (all.first { $0.name == v?.stringValue } ?? all.first { $0.value == v?.doubleValue } ?? all[0]).value
            return .choice(id: id, label: label, options: all)
        case "switch":
            guard let id else { return nil }
            start[id] = (o["value"] ?? o["default"] ?? o["on"])?.boolValue == true || n("value") == 1 ? 1 : 0
            return .flip(id: id, label: label)
        case "result":
            // {"result": "width * height"} or {"result": "area", "formula": "width * height"}
            guard let f = sum(o["formula"] ?? o["expression"] ?? o["expr"] ?? o["calc"] ?? o["value"] ?? short) else { return nil }
            let named = o["formula"] ?? o["expression"] ?? o["expr"] ?? o["value"]
            return .result(id: s("id", "name", "key") ?? (named == nil || short == named ? nil : short?.stringValue), label: s("label", "title", "caption") ?? (named == nil ? "" : label), sum: f, unit: unit, digits: n("digits", "decimals", "round").map { Int($0) }, big: o["big"]?.boolValue ?? false)
        case "chart":
            let title = s("label", "title", "caption") ?? ""
            if !isSum(j), let g = GraphFigure(j), g.kind != .bars || g.series.count > 1 || g.series[0].dots.count > 12 { return .graph(g) }
            if let list = (o["bars"] ?? o["values"] ?? o["data"])?.arrayValue {
                let bars = list.prefix(12).enumerated().compactMap { k, x -> Bar? in
                    let name = (x["label"] ?? x["name"] ?? x["x"])?.stringValue ?? o["labels"]?[k]?.stringValue ?? ""
                    return sum(x["value"] ?? x["y"] ?? x["formula"] ?? x).map { Bar(name: name, sum: $0) }
                }
                return bars.count > 1 ? .bars(label: title, all: bars, unit: unit) : nil
            }
            guard let f = sum(o["formula"] ?? o["y"] ?? short), let over = s("over", "x", "along") else { return nil }
            // the ends: its own, or the slider's
            return .curve(label: title, sum: f, over: over, from: n("min", "from") ?? .nan, to: n("max", "to") ?? .nan, unit: unit)
        case "timer":
            let secs = sum(o["seconds"] ?? short) ?? n("minutes").flatMap { Formula("\($0 * 60)") } ?? sum(o["duration"] ?? o["value"])
            return secs.map { .timer(label: s("label", "title", "name") ?? "Timer", seconds: $0) }
        case "checks":
            let list = (short ?? o["items"] ?? o["steps"] ?? o["options"])?.arrayValue ?? []
            let all = list.prefix(30).compactMap { $0.stringValue ?? ($0["text"] ?? $0["label"] ?? $0["title"])?.stringValue }
            return all.isEmpty ? nil : .checks(label: s("label", "title"), all: all)
        case "text": return (short?.stringValue ?? s("text", "value", "content")).map { .words($0) }
        case "ask":
            guard let says = s("ask", "says", "prompt", "question", "message") ?? short?.stringValue ?? s("label", "title") else { return nil }
            return .ask(title: s("label", "title", "button") ?? says, says: says)
        default: return nil
        }
    }

    /// Where a curve starts and ends: as written, or its slider's ends.
    public func ends(over id: String, _ from: Double, _ to: Double) -> ClosedRange<Double> {
        var a = 0.0, b = 10.0
        for case .slider(id, _, let x, let y, _, _) in pieces { a = x; b = y }
        if from.isFinite { a = from }
        if to.isFinite { b = to }
        return b > a ? a...b : a...(a + 1)
    }

    public struct Point: Hashable, Sendable { public let x: Double, y: Double }

    /// The points of a curve, for the values as they are.
    public func points(_ sum: Formula, over id: String, _ range: ClosedRange<Double>, _ v: [String: Double], count: Int = 48) -> [Point] {
        (0...count).compactMap { k in
            let x = range.lowerBound + (range.upperBound - range.lowerBound) * Double(k) / Double(count)
            var set = v
            set[id] = x
            // results that depend on it follow
            for case .result(let r?, _, let s, _, _, _) in pieces { set[r] = s.value(set) }
            return sum.value(set).map { Point(x: x, y: $0) }
        }
    }

    // MARK: what a model is told

    /// Whether what was asked has amounts, steps or times in it, where a card can help.
    public static func fits(_ asked: [String]) -> Bool {
        asked.contains { t in
            t.range(of: #"(?i)\d|how (much|many|long|big|fast)|calculat|convert|budget|loan|mortgage|recipe|split|timer|checklist|step by step|per (day|week|month|person)|percent"#, options: .regularExpression) != nil
                // something that follows something else: "how a sine wave changes with its frequency", "wie sich die Rate ändert"
                || t.range(of: #"(?i)\bhow\b.{1,60}\b(changes?|depends?|varies|vary|affects?|influences?|grows?|shrinks?|behaves?|cools?|decays?)\b|\bwhat\b.{1,40}\bdoes to\b|\bwhat happens (when|if|to)\b|\bplay (around )?with\b|\b(sine|cosine|frequency|amplitude|parabola|compound interest|sliders?)\b"#, options: .regularExpression) != nil
                || t.range(of: #"(?i)\bwie(viel| viel| lange| groß| schnell)\b|\bwie\b.{1,60}\b(ändert|verändert|abhängt|wächst|auswirkt)\b|\bberechne|\bumrechn|\bprozent\b|\brezept|\bherumspielen\b|\bsinus|\bschieberegler\b"#, options: .regularExpression) != nil
        }
    }

    public static func guide(short: Bool) -> String {
        short ? """
        When an answer depends on numbers the user may want to change (amounts, plans, conversions, loans), add one ```touch block under it: \
        {"title":"Paint","items":[{"slider":"width","label":"Wall","min":1,"max":20,"value":8,"unit":"m"},{"choice":"coats","options":[1,2,3],"value":2},{"result":"width*2.5*coats/10","label":"Paint","unit":"L"}]}. A curve that follows them: {"chart":"sin(f*x)","over":"x","min":0,"max":6,"label":"Wave"}.
        """ : """
        An answer can hold things to touch. When it depends on numbers the user may want to change (how much paint, a loan, a recipe for more people, a training plan), or has steps to tick off or time, answer in words first, \
        then add one ```touch block with JSON: {"title":"Paint","items":[…]}. Items: \
        {"slider":"width","label":"Wall length","min":1,"max":20,"step":0.5,"value":8,"unit":"m"}, \
        {"choice":"coats","label":"Coats","options":[1,2,3],"value":2} (options may be {"label":"Matt","value":12}), \
        {"switch":"primer","label":"Primer","value":false} (1 or 0 in sums), \
        {"result":"litres","label":"Paint","formula":"width*2.5*coats/10","unit":"L","digits":1,"big":true}, \
        {"chart":"width*2.5/10","over":"width","label":"Litres by length"} or {"chart":"bars","bars":[{"label":"A","value":"litres*9"}]}, \
        {"timer":480,"label":"Pasta"} (seconds), {"checks":["Buy paint","Tape the edges"]}, {"text":"For {litres} L you need {ceil(litres/2.5)} tins"}, \
        {"ask":"Shopping list for {litres} L","label":"Shopping list"}. \
        Sums use the ids with + - * / ^, comparisons, a ? b : c, round, ceil, floor, min, max, sqrt. Use it when it helps, not for plain facts, and don't mention the block.
        """
    }
}
