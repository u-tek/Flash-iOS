/*
 * Formula.swift — a sum with names in it ("width * height / 10"), worked out for the values
 * they have now. Only arithmetic: nothing a model writes in here can do anything else.
 */

import Foundation

public struct Formula: Equatable, Sendable {
    indirect enum Node: Equatable, Sendable {
        case number(Double), name(String)
        case op(String, Node, Node), minus(Node), not(Node)
        case pick(Node, Node, Node)
        case call(String, [Node])
    }

    public let source: String
    let node: Node

    public init?(_ s: String) {
        source = s
        var p = Parser(s)
        guard let n = p.whole() else { return nil }
        node = n
    }

    /// The names it needs.
    public var names: Set<String> {
        func all(_ n: Node) -> Set<String> {
            switch n {
            case .number: []
            case .name(let s): [s]
            case .op(_, let a, let b): all(a).union(all(b))
            case .minus(let a), .not(let a): all(a)
            case .pick(let a, let b, let c): all(a).union(all(b)).union(all(c))
            case .call(_, let a): a.reduce(into: []) { $0.formUnion(all($1)) }
            }
        }
        return all(node)
    }

    /// Nil when a name has no value, or there's no such number (1 / 0).
    public func value(_ v: [String: Double]) -> Double? {
        let r = Self.value(node, v)
        return r.flatMap { $0.isFinite ? $0 : nil }
    }

    private static func value(_ n: Node, _ v: [String: Double]) -> Double? {
        switch n {
        case .number(let x): return x
        case .name(let s): return v[s] ?? (s == "pi" ? .pi : s == "e" ? M_E : nil)
        case .minus(let a): return value(a, v).map { -$0 }
        case .not(let a): return value(a, v).map { $0 == 0 ? 1 : 0 }
        case .pick(let c, let a, let b): return value(c, v).flatMap { value($0 != 0 ? a : b, v) }
        case .op(let o, let l, let r):
            guard let a = value(l, v), let b = value(r, v) else { return nil }
            switch o {
            case "+": return a + b
            case "-": return a - b
            case "*": return a * b
            case "/": return a / b
            case "%": return a.truncatingRemainder(dividingBy: b)
            case "^": return pow(a, b)
            case "<": return a < b ? 1 : 0
            case ">": return a > b ? 1 : 0
            case "<=": return a <= b ? 1 : 0
            case ">=": return a >= b ? 1 : 0
            case "==": return a == b ? 1 : 0
            case "!=": return a != b ? 1 : 0
            case "&&": return a != 0 && b != 0 ? 1 : 0
            case "||": return a != 0 || b != 0 ? 1 : 0
            default: return nil
            }
        case .call(let f, let list):
            if f == "if", list.count == 3 { return value(.pick(list[0], list[1], list[2]), v) }
            let a = list.compactMap { value($0, v) }
            guard a.count == list.count, let x = a.first else { return nil }
            switch f {
            case "round": let k = pow(10, a.count > 1 ? a[1] : 0); return (x * k).rounded() / k
            case "ceil", "roundup": return x.rounded(.up)
            case "floor", "rounddown", "int", "trunc": return x.rounded(.down)
            case "abs": return abs(x)
            case "sqrt": return x.squareRoot()
            case "min": return a.min()
            case "max": return a.max()
            case "sum": return a.reduce(0, +)
            case "avg", "average", "mean": return a.reduce(0, +) / Double(a.count)
            case "pow": return a.count > 1 ? pow(x, a[1]) : nil
            case "exp": return exp(x)
            case "ln": return log(x)
            case "log": return a.count > 1 ? log(x) / log(a[1]) : log(x)
            case "log10": return log10(x)
            case "log2": return log2(x)
            case "sin": return sin(x)
            case "cos": return cos(x)
            case "tan": return tan(x)
            case "mod": return a.count > 1 ? x.truncatingRemainder(dividingBy: a[1]) : nil
            default: return nil
            }
        }
    }

    // MARK: reading it

    private struct Parser {
        var c: [Character]
        var i = 0
        var deep = 0

        init(_ s: String) {
            // "Math.round(a × b)", "=a·b", "{a}*{b}"
            var t = s.replacingOccurrences(of: "Math.", with: "").replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "·", with: "*")
                .replacingOccurrences(of: "÷", with: "/").replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "**", with: "^").replacingOccurrences(of: "===", with: "==").replacingOccurrences(of: "!==", with: "!=")
            t.removeAll { $0 == "{" || $0 == "}" || $0 == "$" || $0 == ";" }
            c = Array(t.trimmingCharacters(in: .whitespaces))
            if c.first == "=" { c.removeFirst() }
            if c.count > 600 { c = [] }
        }

        private mutating func skip() { while i < c.count, c[i].isWhitespace { i += 1 } }
        private mutating func take(_ s: String) -> Bool {
            skip()
            let a = Array(s)
            guard i + a.count <= c.count, Array(c[i..<i + a.count]) == a else { return false }
            i += a.count
            return true
        }

        mutating func whole() -> Node? {
            guard let n = pick() else { return nil }
            skip()
            return i == c.count ? n : nil
        }

        private mutating func pick() -> Node? {
            deep += 1
            defer { deep -= 1 }
            guard deep < 60, let a = level(0) else { return nil }
            guard take("?") else { return a }
            guard let b = pick(), take(":"), let d = pick() else { return nil }
            return .pick(a, b, d)
        }

        private static let levels: [[String]] = [["||"], ["&&"], ["==", "!=", "<=", ">=", "<", ">"], ["+", "-"], ["*", "/", "%"]]

        private mutating func level(_ k: Int) -> Node? {
            guard k < Self.levels.count else { return sign() }
            guard var a = level(k + 1) else { return nil }
            while let o = Self.levels[k].first(where: { take($0) }) {
                guard let b = level(k + 1) else { return nil }
                a = .op(o, a, b)
            }
            return a
        }

        private mutating func sign() -> Node? {
            deep += 1
            defer { deep -= 1 }
            guard deep < 60 else { return nil }
            if take("-") { return sign().map { .minus($0) } }
            if take("+") { return sign() }
            if take("!") { return sign().map { .not($0) } }
            return power()
        }

        private mutating func power() -> Node? {
            guard let a = one() else { return nil }
            guard take("^") else { return a }
            return sign().map { .op("^", a, $0) }
        }

        private mutating func one() -> Node? {
            skip()
            guard i < c.count else { return nil }
            if take("(") { guard let n = pick(), take(")") else { return nil }; return n }
            if c[i].isNumber || c[i] == "." {
                let from = i
                while i < c.count, c[i].isNumber || c[i] == "." { i += 1 }
                if i < c.count, c[i] == "e" || c[i] == "E", i + 1 < c.count, c[i + 1].isNumber || (c[i + 1] == "-" && i + 2 < c.count && c[i + 2].isNumber) {
                    i += 2
                    while i < c.count, c[i].isNumber { i += 1 }
                }
                guard let x = Double(String(c[from..<i])) else { return nil }
                if i < c.count, c[i] == "%", !(i + 1 < c.count && (c[i + 1] == " " || c[i + 1].isNumber || c[i + 1].isLetter || c[i + 1] == "(")) { i += 1; return .number(x / 100) }   // "19%"
                return .number(x)
            }
            guard c[i].isLetter || c[i] == "_" else { return nil }
            let from = i
            while i < c.count, c[i].isLetter || c[i].isNumber || c[i] == "_" { i += 1 }
            let name = String(c[from..<i])
            guard take("(") else { return .name(name) }
            var list: [Node] = []
            if take(")") { return .call(name.lowercased(), list) }
            repeat { guard let n = pick() else { return nil }; list.append(n) } while take(",")
            return take(")") ? .call(name.lowercased(), list) : nil
        }
    }
}
