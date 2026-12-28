/*
 * SVGDrawing.swift — a drawing a model writes as SVG, made safe and whole. It's read tag by tag
 * and written again: what's half there is left out or closed, so it can be shown while it is
 * still being written, and only shapes, text and movement get through. No scripts, no links,
 * nothing from an address.
 */

import Foundation

public struct SVGDrawing: Equatable, Sendable {
    /// The drawing as a file of its own.
    public let code: String
    /// What it calls itself.
    public let title: String?
    public let width: Double, height: Double
    /// It was there to its end.
    public let isWhole: Bool
    /// It moves by itself.
    public let moves: Bool
    /// How much of it there is: grows with every shape.
    public let shapes: Int
    /// What has to be behind it to be seen.
    public let ground: Ground
    /// What stands in it to read, and what its parts are called: for the check on what may be shown.
    public let words: String, names: String

    public enum Ground: String, Sendable { case any, light, dark }

    public var aspect: Double { min(20, max(0.05, width / height)) }

    /// Nil until the `<svg>` tag itself is there, and for what isn't a drawing.
    public init?(_ source: String) {
        var r = SVGReader(Array(source.utf8))
        guard r.read() else { return nil }
        code = String(decoding: r.out, as: UTF8.self)
        title = r.title
        width = r.size.0; height = r.size.1
        isWhole = r.isWhole; moves = r.moves; shapes = r.shapes
        ground = r.ground
        words = r.words.joined(separator: " \n ")
        names = r.names.joined(separator: " \n ")
    }

    /// The same with a name, if it has none.
    public static func titled(_ code: String, _ title: String) -> String {
        guard SVGDrawing(code).map({ $0.title == nil }) == true, let from = code.range(of: "<svg", options: .caseInsensitive), let end = code[from.upperBound...].firstIndex(of: ">") else { return code }
        let t = title.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        return code[...end] + "<title>\(t)</title>" + code[code.index(after: end)...]
    }

    /// Whether a block of code is one, whatever it says it is.
    public static func isDrawing(_ language: String, _ code: String) -> Bool {
        let l = language.lowercased().split(separator: " ").first.map(String.init) ?? ""
        if l == "svg" || l == "image/svg+xml" { return true }
        guard ["", "xml", "html", "markup"].contains(l) else { return false }
        var s = Substring(code.prefix(2000)).drop(while: \.isWhitespace)
        while s.hasPrefix("<?") || s.hasPrefix("<!--") || s.lowercased().hasPrefix("<!doctype svg") {
            guard let end = s.hasPrefix("<!--") ? s.range(of: "-->")?.upperBound : s.firstIndex(of: ">").map({ s.index(after: $0) }) else { return false }
            s = s[end...].drop(while: \.isWhitespace)
        }
        guard s.prefix(5).lowercased().hasPrefix("<svg"), s.dropFirst(4).first.map({ $0.isWhitespace || $0 == ">" }) ?? true else { return false }
        // a page that only starts with one is a page
        if let end = code.range(of: "</svg>", options: [.backwards, .caseInsensitive]) { return code[end.upperBound...].allSatisfy(\.isWhitespace) }
        return true
    }
}

/// Reads one drawing and writes it again.
struct SVGReader {
    private let s: [UInt8]
    private var i = 0
    private(set) var out: [UInt8] = []
    private(set) var title: String?
    private(set) var size: (Double, Double) = (0, 0)
    private(set) var isWhole = false, moves = false
    private(set) var shapes = 0
    private(set) var words: [String] = [], names: [String] = []
    private(set) var ground = SVGDrawing.Ground.any
    private var open: [Open] = []
    private struct Open { let name: String; var fill: String?; var stroke: String?; let hidden: Bool; var id: String? = nil; var load = Load() }
    /// How much there is to draw: the shapes in it, and the parts it shows again.
    private struct Load { var shapes = 0, again: [String] = [] }
    private var loads: [String: Load] = [:]
    private var all = Load()
    /// More than this keeps a phone busy for good: ten lines are enough for a billion shapes.
    private static let most = 50_000

    init(_ s: [UInt8]) { self.s = s; out.reserveCapacity(s.count + 200) }

    // MARK: what gets through

    private static func table(_ names: String) -> [String: String] {
        Dictionary(names.split(separator: " ").map { (String($0).lowercased(), String($0)) }, uniquingKeysWith: { a, _ in a })
    }
    private static let shapesNames: Set<String> = ["path", "rect", "circle", "ellipse", "line", "polyline", "polygon", "text", "use", "image"]
    private static let known = table("""
        svg g defs symbol use title desc path rect circle ellipse line polyline polygon text tspan textPath linearGradient radialGradient stop pattern clipPath mask marker switch \
        filter feBlend feColorMatrix feComponentTransfer feComposite feConvolveMatrix feDiffuseLighting feDisplacementMap feDistantLight feDropShadow feFlood feFuncA feFuncB \
        feFuncG feFuncR feGaussianBlur feMerge feMergeNode feMorphology feOffset fePointLight feSpecularLighting feSpotLight feTile feTurbulence \
        animate animateTransform animateMotion mpath set image
        """.replacingOccurrences(of: "\n", with: " "))
    /// Their insides go with them.
    private static let gone: Set<String> = ["script", "foreignobject", "iframe", "object", "embed", "audio", "video", "canvas", "math", "handler", "listener"]
    /// Attribute names with capitals in them: a file is XML, where that matters.
    private static let attributes = table("""
        viewBox preserveAspectRatio gradientUnits gradientTransform spreadMethod patternUnits patternContentUnits patternTransform clipPathUnits maskUnits maskContentUnits \
        markerWidth markerHeight markerUnits refX refY textLength lengthAdjust startOffset stdDeviation baseFrequency numOctaves stitchTiles tableValues kernelMatrix kernelUnitLength \
        edgeMode preserveAlpha surfaceScale diffuseConstant specularConstant specularExponent limitingConeAngle pointsAtX pointsAtY pointsAtZ primitiveUnits filterUnits xChannelSelector yChannelSelector \
        attributeName attributeType repeatCount repeatDur calcMode keyTimes keySplines keyPoints pathLength targetX targetY
        """.replacingOccurrences(of: "\n", with: " "))
    static let moving: Set<String> = ["animate", "animatetransform", "animatemotion", "set"]
    private static let entities: [String: String] = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "copy": "©", "reg": "®", "trade": "™", "deg": "°", "middot": "·", "bull": "•",
                                                     "times": "×", "divide": "÷", "plusmn": "±", "hellip": "…", "mdash": "—", "ndash": "–", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”",
                                                     "larr": "←", "rarr": "→", "uarr": "↑", "darr": "↓", "star": "☆", "starf": "★", "hearts": "♥", "auml": "ä", "ouml": "ö", "uuml": "ü",
                                                     "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "szlig": "ß", "eacute": "é", "egrave": "è", "sup2": "²", "sup3": "³", "frac12": "½", "infin": "∞"]

    // MARK: reading

    private func at(_ word: String, _ k: Int) -> Bool {
        let w = Array(word.utf8)
        guard k + w.count <= s.count else { return false }
        for n in w.indices where Self.lower(s[k + n]) != w[n] { return false }
        return true
    }
    private static func lower(_ c: UInt8) -> UInt8 { (65...90).contains(c) ? c + 32 : c }
    private static func isSpace(_ c: UInt8) -> Bool { c == 32 || (9...13).contains(c) }
    private static func isName(_ c: UInt8) -> Bool { (97...122).contains(c) || (65...90).contains(c) || (48...57).contains(c) || c == 45 || c == 95 || c == 58 || c == 46 }
    private func find(_ word: String, from: Int) -> Int? {
        var k = from
        while k + word.utf8.count <= s.count { if at(word, k) { return k }; k += 1 }
        return nil
    }
    private func text(_ r: Range<Int>) -> String { String(decoding: s[r], as: UTF8.self) }

    mutating func read() -> Bool {
        // the start of it: after an XML line, a doctype, a comment
        var k = 0, start: Int?
        while let a = find("<svg", from: k) {
            if a + 4 < s.count, Self.isSpace(s[a + 4]) || s[a + 4] == 62 || s[a + 4] == 47 { start = a; break }
            k = a + 4
        }
        guard let start else { return false }
        i = start
        guard let root = tag(), !root.ends else { return false }
        begin(root)
        while i < s.count, !open.isEmpty {
            guard s[i] == 60 else { text(); continue }
            if at("<!--", i) {
                guard let e = find("-->", from: i + 4) else { call(text(i + 4..<s.count)); i = s.count; break }
                call(text(i + 4..<e)); i = e + 3
            } else if at("<![cdata[", i) {
                let e = find("]]>", from: i + 9)
                put(escaped(text(i + 9..<(e ?? s.count)))); i = e.map { $0 + 3 } ?? s.count
            } else if i + 1 < s.count, s[i + 1] == 33 || s[i + 1] == 63 {
                guard let e = s[i...].firstIndex(of: 62) else { i = s.count; break }
                i = e + 1
            } else if i + 1 < s.count, s[i + 1] == 47 {
                var e = i + 2
                while e < s.count, Self.isName(s[e]) { e += 1 }
                let name = text(i + 2..<e).lowercased()
                while e < s.count, s[e] != 62 { e += 1 }
                guard e < s.count else { i = s.count; break }
                i = e + 1
                close(name)
            } else if i + 1 < s.count, Self.isName(s[i + 1]) {
                guard let t = tag() else { i = s.count; break }   // cut off in the middle of it
                if t.name == "style" { style(); continue }
                if Self.gone.contains(t.name) { if !t.ends { skip(t.name) }; continue }
                element(t)
            } else if i + 1 >= s.count { i = s.count } else { put("&lt;"); i += 1 }   // "a < b"
        }
        isWhole = open.isEmpty
        while !open.isEmpty { end() }
        guard isLight() else { return false }
        words.append(contentsOf: [title].compactMap { $0 })
        settleGround()
        return true
    }

    private struct Tag { var name = "", attributes: [(String, String)] = [], ends = false }

    /// The tag at `i`, and `i` after it. Nil when it isn't all there.
    private mutating func tag() -> Tag? {
        var k = i + 1, t = Tag(), seen = Set<String>()
        let n0 = k
        while k < s.count, Self.isName(s[k]) { k += 1 }
        t.name = text(n0..<k).lowercased()
        while true {
            while k < s.count, Self.isSpace(s[k]) || s[k] == 47 { if s[k] == 47 { t.ends = true }; k += 1 }
            guard k < s.count else { return nil }
            if s[k] == 62 { i = k + 1; return t }
            t.ends = false
            let a = k
            while k < s.count, !Self.isSpace(s[k]), s[k] != 61, s[k] != 62, s[k] != 47 { k += 1 }
            let name = text(a..<k)
            if k == a { k += 1; continue }
            while k < s.count, Self.isSpace(s[k]) { k += 1 }
            var value = ""
            if k < s.count, s[k] == 61 {
                k += 1
                while k < s.count, Self.isSpace(s[k]) { k += 1 }
                guard k < s.count else { return nil }
                if s[k] == 34 || s[k] == 39 {
                    let q = s[k], from = k + 1
                    k = from
                    while k < s.count, s[k] != q { k += 1 }
                    guard k < s.count else { return nil }
                    value = text(from..<k); k += 1
                } else {
                    let from = k
                    while k < s.count, !Self.isSpace(s[k]), s[k] != 62 { k += 1 }
                    if k > from, k < s.count, s[k] == 62, s[k - 1] == 47 { k -= 1 }
                    value = text(from..<k)
                }
            }
            if seen.insert(name.lowercased()).inserted { t.attributes.append((name, Self.decoded(value))) }
        }
    }

    /// Past everything up to the end of a tag that doesn't get through.
    private mutating func skip(_ name: String) {
        if let e = find("</" + name, from: i) {
            var g = e
            while g < s.count, s[g] != 62 { g += 1 }
            i = min(s.count, g + 1)
            return
        }
        i = s.count
    }

    private mutating func text() {
        let from = i
        while i < s.count, s[i] != 60 { i += 1 }
        var t = text(from..<i)
        // half an entity at the end: "caf&eac"
        if i == s.count, let a = t.lastIndex(of: "&"), !t[a...].contains(";"), t.distance(from: a, to: t.endIndex) < 9 { t = String(t[..<a]) }
        let said = Self.decoded(t)
        if open.last?.name == "title" {
            if title == nil { title = Self.line(said) }
        } else if open.contains(where: { ["text", "tspan", "textPath", "desc"].contains($0.name) }) { say(said) }
        else { return }   // words outside a <text> aren't shown
        put(escaped(said))
    }

    private static func line(_ t: String) -> String? {
        let l = t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return l.isEmpty ? nil : String(l.prefix(120))
    }

    private mutating func say(_ t: String) { if let l = Self.line(t) { words.append(l) } }
    private mutating func call(_ t: String) { if let l = Self.line(t) { names.append(l) } }

    /// A style sheet, up to its last whole rule.
    private mutating func style() {
        let e = find("</style", from: i)
        var css = text(i..<(e ?? s.count))
        if let e { i = e; while i < s.count, s[i] != 62 { i += 1 }; i = min(s.count, i + 1) } else { i = s.count }
        css = css.replacingOccurrences(of: "<![CDATA[", with: "").replacingOccurrences(of: "]]>", with: "")
        css = Self.rules(Self.safe(css: css))
        guard !css.isEmpty else { return }
        if css.range(of: #"@(-webkit-)?keyframes"#, options: [.regularExpression, .caseInsensitive]) != nil { moves = true }
        put("<style>" + css.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") + "</style>")
    }

    /// What's closed of it: half a rule would swallow what comes after.
    private static func rules(_ css: String) -> String {
        var depth = 0, end = css.startIndex, k = css.startIndex
        while k < css.endIndex {
            if css[k] == "{" { depth += 1 } else if css[k] == "}" { depth -= 1; if depth <= 0 { depth = 0; end = css.index(after: k) } }
            k = css.index(after: k)
        }
        return String(css[..<end])
    }

    /// Nothing from an address, and nothing hidden behind escapes.
    static func safe(css: String) -> String {
        var c = unescaped(css).replacingOccurrences(of: #"/\*[\s\S]*?(\*/|$)"#, with: " ", options: .regularExpression)
        c = c.replacingOccurrences(of: #"@(import|charset|namespace|font-face)\b[^;{}]*(;|\{[^}]*\}?|$)"#, with: " ", options: [.regularExpression, .caseInsensitive])
        c = c.replacingOccurrences(of: #"\burl\(\s*(?!["']?\s*#)[^)]*(\)|$)"#, with: "none", options: [.regularExpression, .caseInsensitive])
        return c.replacingOccurrences(of: #"\b(-webkit-)?(image-set|image|src|expression)\([^)]*(\)|$)"#, with: "none", options: [.regularExpression, .caseInsensitive])
    }

    /// "\\75rl(" is "url(" to a browser.
    private static func unescaped(_ css: String) -> String {
        guard css.contains("\\") else { return css }
        var out = "", rest = css[...]
        while let a = rest.firstIndex(of: "\\") {
            out += rest[..<a]
            rest = rest[rest.index(after: a)...]
            let hex = rest.prefix(6).prefix { $0.isHexDigit && $0.isASCII }
            guard !hex.isEmpty else { continue }
            if let v = UInt32(hex, radix: 16), v >= 32, let u = Unicode.Scalar(v) { out.unicodeScalars.append(u) }
            rest = rest[hex.endIndex...]
            if rest.first?.isWhitespace == true { rest = rest.dropFirst() }
        }
        return (out + rest).replacingOccurrences(of: "\\", with: "")
    }

    // MARK: writing

    private mutating func put(_ t: String) { out.append(contentsOf: t.utf8) }
    private func escaped(_ t: String) -> String {
        t.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    static func decoded(_ t: String) -> String {
        guard t.contains("&") else { return t.contains(where: { $0.unicodeScalars.contains { $0.value < 32 && !($0.value >= 9 && $0.value <= 13) } }) ? String(t.unicodeScalars.filter { $0.value >= 32 || (9...13).contains($0.value) }) : t }
        var out = "", rest = t[...]
        while let a = rest.firstIndex(of: "&") {
            out += rest[..<a]
            let after = rest.index(after: a)
            guard let e = rest[after...].prefix(12).firstIndex(of: ";"), rest[after..<e].allSatisfy({ $0 == "#" || $0.isLetter || $0.isNumber }) else { out += "&"; rest = rest[after...]; continue }
            let name = String(rest[after..<e])
            if name.hasPrefix("#") {
                let n = name.dropFirst(), v = n.lowercased().hasPrefix("x") ? UInt32(n.dropFirst(), radix: 16) : UInt32(n)
                if let v, let u = Unicode.Scalar(v), v >= 32 || (9...13).contains(v) { out.unicodeScalars.append(u) }
            } else if let c = entities[name] { out += c } else { out += "&\(name);" }
            rest = rest[rest.index(after: e)...]
        }
        return out + rest
    }

    /// "M12.5" → 12.5, "100px" → 100; nothing for "50%".
    static func number(_ v: String?) -> Double? {
        guard let v = v?.trimmingCharacters(in: .whitespaces), !v.hasSuffix("%") else { return nil }
        let d = v.prefix { $0.isNumber || ".-+eE".contains($0) }
        return Double(d.hasSuffix("e") ? d.dropLast() : d)
    }

    private mutating func begin(_ t: Tag) {
        func a(_ n: String) -> String? { t.attributes.first { $0.0.lowercased() == n }?.1 }
        let box = (a("viewbox") ?? "").split(whereSeparator: { $0 == "," || $0.isWhitespace }).compactMap { Double($0) }
        var view = box.count == 4 && box[2] > 0 && box[3] > 0 && box.allSatisfy(\.isFinite) ? box : nil
        if view == nil, let w = Self.number(a("width")), let h = Self.number(a("height")), w > 0, h > 0 { view = [0, 0, w, h] }
        let v = view ?? [0, 0, 300, 150]
        size = (v[2], v[3])
        origin = (v[0], v[1])
        func n(_ x: Double) -> String { x == x.rounded() && abs(x) < 1e9 ? String(Int(x)) : String(x) }
        put("<svg xmlns=\"http://www.w3.org/2000/svg\" xmlns:xlink=\"http://www.w3.org/1999/xlink\" viewBox=\"\(v.map(n).joined(separator: " "))\" width=\"\(n(v[2]))\" height=\"\(n(v[3]))\"")
        if let l = a("aria-label") { title = Self.line(l) }
        attributes(t.attributes.filter { !["viewbox", "width", "height", "x", "y"].contains($0.0.lowercased()) && !$0.0.lowercased().hasPrefix("xmlns") }, "svg")
        put(">")
        let look = Self.look(t.attributes)
        if let b = look["background"] ?? look["background-color"], Self.light(b) != nil { grounded = true }
        open.append(Open(name: "svg", fill: look["fill"], stroke: look["stroke"], hidden: false))
    }

    private mutating func element(_ t: Tag) {
        guard let name = Self.known[t.name] else { return }   // <a> and the like: what's in it stays
        if Self.moving.contains(t.name) {
            // it could turn a picture's address into another one
            if t.attributes.contains(where: { $0.0.lowercased() == "attributename" && $0.1.lowercased().contains("href") }) { return }
            moves = true
        }
        if name == "image", !t.attributes.contains(where: { ["href", "xlink:href"].contains($0.0.lowercased()) && Self.isPicture($0.1) }) { return }
        put("<" + name)
        attributes(t.attributes, name)
        let look = Self.look(t.attributes)
        let hidden = open.last?.hidden == true || ["defs", "symbol", "clipPath", "mask", "pattern", "marker"].contains(name)
        var o = Open(name: name, fill: look["fill"] ?? open.last?.fill, stroke: look["stroke"] ?? open.last?.stroke, hidden: hidden)
        for (n, v) in t.attributes {
            let l = n.lowercased()
            if l == "id" { o.id = v } else if l == "href" || l == "xlink:href" { if let id = Self.named(v[...]) { o.load.again.append(id) } } else if v.contains("#"), let u = v.range(of: "url(") { if let id = Self.named(v[u.upperBound...]) { o.load.again.append(id) } }
        }
        if Self.shapesNames.contains(t.name) { o.load.shapes = 1 }
        if Self.shapesNames.contains(t.name), !hidden {
            shapes += 1
            note(name, t, o)
        }
        if t.ends { put("/>"); add(o) } else { put(">"); open.append(o) }
    }

    /// "#cat" and "'#cat')" are cat.
    private static func named(_ v: Substring) -> String? {
        let t = v.drop { $0.isWhitespace || $0 == "\"" || $0 == "'" }
        guard t.first == "#" else { return nil }
        let id = t.dropFirst().prefix { !$0.isWhitespace && !"\"')".contains($0) }
        return id.isEmpty ? nil : String(id)
    }

    private mutating func close(_ name: String) {
        guard let k = open.lastIndex(where: { $0.name.lowercased() == name }) else { return }
        while open.count > k { end() }
    }

    /// Closes the innermost one.
    private mutating func end() {
        let last = open.removeLast()
        put("</\(last.name)>")
        add(last)
    }

    /// What's in `o` counts for what it's in, and wherever its name is used.
    private mutating func add(_ o: Open) {
        // two with one name count together: which of them is shown again is the browser's choice
        if let id = o.id { loads[id, default: Load()].shapes += o.load.shapes; loads[id]!.again += o.load.again }
        if open.isEmpty { all = o.load } else {
            open[open.count - 1].load.shapes += o.load.shapes
            open[open.count - 1].load.again += o.load.again
        }
    }

    private func isLight() -> Bool {
        guard !all.again.isEmpty else { return true }
        var known: [String: Int] = [:], on: Set<String> = []
        func count(_ l: Load) -> Int {
            guard on.count < 100 else { return Self.most + 1 }   // nor one inside the other without end
            var n = l.shapes
            for id in l.again {
                if let k = known[id] { n += k } else if on.insert(id).inserted, let to = loads[id] {   // one that shows itself isn't shown
                    let k = count(to)
                    on.remove(id); known[id] = k; n += k
                }
                if n > Self.most { return Self.most + 1 }
            }
            return n
        }
        return count(all) <= Self.most
    }

    static func isPicture(_ v: String) -> Bool {
        let l = v.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24).lowercased()
        return ["data:image/png", "data:image/jpeg", "data:image/jpg", "data:image/gif", "data:image/webp"].contains(where: l.hasPrefix)
    }

    private mutating func attributes(_ all: [(String, String)], _ element: String) {
        for (raw, v) in all {
            let l = raw.lowercased()
            guard !l.isEmpty, !l.hasPrefix("on"), l.utf8.allSatisfy({ Self.isName($0) }), let f = l.first, f.isLetter, l != "src", l != "style" || !v.isEmpty, !l.hasPrefix("xmlns") else { continue }
            if l.contains(":"), l != "xlink:href", l != "xml:space" { continue }
            var v = v
            if l == "href" || l == "xlink:href" {
                guard element == "image" ? Self.isPicture(v) : v.trimmingCharacters(in: .whitespaces).hasPrefix("#") else { continue }
            } else if l == "style" || v.lowercased().contains("url") || v.contains("\\") { v = Self.safe(css: v) }
            if l == "style", v.range(of: #"animation\s*:"#, options: .regularExpression) != nil { moves = true }
            if l == "aria-label" || l == "aria-description" { say(v) } else if l == "id" || l == "class" { call(Self.apart(v)) }
            put(" \(Self.attributes[l] ?? l)=\"\(escaped(v).replacingOccurrences(of: "\"", with: "&quot;"))\"")
        }
    }

    /// "catBody-left" → "cat Body left"
    private static func apart(_ v: String) -> String {
        v.replacingOccurrences(of: #"([a-z])([A-Z])"#, with: "$1 $2", options: .regularExpression).replacingOccurrences(of: #"[-_]"#, with: " ", options: .regularExpression)
    }

    // MARK: what's behind it

    private var origin = (0.0, 0.0)
    private var grounded = false
    private var dark = 0.0, bright = 0.0

    /// Its colours, wherever they're written.
    private static func look(_ all: [(String, String)]) -> [String: String] {
        var out: [String: String] = [:]
        for (n, v) in all where ["fill", "stroke", "opacity"].contains(n.lowercased()) { out[n.lowercased()] = v }
        for (n, v) in all where n.lowercased() == "style" {
            for d in v.split(separator: ";") {
                let p = d.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if p.count == 2 { out[p[0].lowercased()] = p[1] }
            }
        }
        return out
    }

    /// How light a colour is, 0...1. Nil for none, a gradient or one it doesn't know.
    static func light(_ colour: String?) -> Double? {
        guard let c = colour?.trimmingCharacters(in: .whitespaces).lowercased(), !c.isEmpty else { return nil }
        func l(_ r: Double, _ g: Double, _ b: Double) -> Double { (0.299 * r + 0.587 * g + 0.114 * b) / 255 }
        if c.hasPrefix("#") {
            let h = Array(c.dropFirst())
            let six = h.count == 3 || h.count == 4 ? h.prefix(3).map { "\($0)\($0)" }.joined() : String(h.prefix(6))
            guard six.count == 6, let v = UInt32(six, radix: 16) else { return nil }
            return l(Double(v >> 16 & 255), Double(v >> 8 & 255), Double(v & 255))
        }
        if c.hasPrefix("rgb") {
            let p = c.drop { $0 != "(" }.dropFirst().split(whereSeparator: { ",/ )".contains($0) }).compactMap { Double($0) }
            return p.count >= 3 && !(p.count > 3 && p[3] < 0.3) ? l(p[0], p[1], p[2]) : nil
        }
        return ["black": 0, "white": 1, "navy": 0.06, "darkblue": 0.06, "midnightblue": 0.14, "maroon": 0.15, "darkslategray": 0.26, "darkslategrey": 0.26, "indigo": 0.13, "ivory": 0.99, "snow": 0.98,
                "whitesmoke": 0.96, "ghostwhite": 0.97, "floralwhite": 0.98, "beige": 0.95, "lightyellow": 0.98, "azure": 0.98, "aliceblue": 0.97][c]
    }

    private mutating func note(_ name: String, _ t: Tag, _ o: Open) {
        func a(_ n: String) -> String? { t.attributes.first { $0.0.lowercased() == n }?.1 }
        func n(_ k: String, _ whole: Double) -> Double { let v = a(k); return v?.hasSuffix("%") == true ? (Double(v!.dropLast()) ?? 0) / 100 * whole : Self.number(v) ?? 0 }
        let area = size.0 * size.1
        // something as large as the whole drawing, before most of the rest, is its ground
        if !grounded, shapes <= 3, o.fill != "none" {
            var covers = name == "rect" ? n("width", size.0) * n("height", size.1) / area
                : name == "circle" ? Double.pi * pow(n("r", size.0), 2) / area : name == "ellipse" ? Double.pi * n("rx", size.0) * n("ry", size.1) / area : 0
            if name == "path", shapes == 1, let d = a("d"), d.count < 80, d.lowercased().hasSuffix("z") {
                let p = d.split(whereSeparator: { !($0.isNumber || $0 == "." || $0 == "-") }).compactMap { Double($0) }
                if let m = p.max(), m >= max(size.0, size.1) * 0.95 { covers = 1 }
            }
            if covers > 0.7 { grounded = true; return }
        }
        guard !grounded else { return }
        let fill = o.fill ?? (name == "line" || a("class") != nil ? "none" : "black")
        for c in [fill, o.stroke ?? "none"] { if let l = Self.light(c) { if l < 0.22 { dark += 1 } else if l > 0.86 { bright += 1 } } }
    }

    private mutating func settleGround() {
        ground = grounded ? .any : dark > 0 && dark * 3 >= bright ? .light : bright > 0 ? .dark : .any
    }
}
