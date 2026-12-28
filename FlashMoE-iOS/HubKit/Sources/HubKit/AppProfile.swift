/*
 * AppProfile.swift — the app as you like it, written down: how it looks, what's on Home, where
 * things are, how it answers, and what you had made for it (buttons, pages, tools, rules). A
 * model makes and changes one by sending only what's different (`changed(by:)`); this reads it,
 * keeps what's right and says what isn't, in words the model can act on.
 *
 * A profile is data. It can't turn off the privacy shield, a lock or an "ask first" switch,
 * hide Settings, or make text too faint to read (ProfilePaint sees to that). Its pages have no
 * internet (PageWall), and what they get of the user's own is asked for page by page (PageData).
 */

import Foundation

public struct AppProfile: Identifiable, Equatable, Sendable {
    /// A colour in light and in dark mode, 0xRRGGBB.
    public struct Tint: Equatable, Hashable, Sendable {
        public var light: UInt32, dark: UInt32
        public init(_ light: UInt32, _ dark: UInt32) { self.light = light; self.dark = dark }
        public init(_ both: UInt32) { light = both; dark = both }
    }

    /// The colours that can be named; the app's other shades are mixed from them.
    public enum Ink: String, CaseIterable, Sendable {
        case background, card, panel, text, quiet, accent, onAccent, line, fill, good, warn, danger
    }

    public enum Motion: String, CaseIterable, Sendable { case still, calm, normal, lively, bouncy }
    public enum Glass: String, CaseIterable, Sendable { case clear, normal, solid }

    /// What's behind every page.
    public struct Backdrop: Equatable, Sendable {
        public enum Kind: String, CaseIterable, Sendable { case plain, gradient, glow, dots, grid, lines, stars, waves, paper, picture }
        public var kind: Kind
        public var colors: [Tint] = []
        /// which way a gradient or lines go, in degrees
        public var angle: Double = 180
        /// how much of it shows, 0 to 1
        public var strength: Double = 0.5
        /// what's on the picture, for whoever makes it
        public var picture: String?
        public init(kind: Kind) { self.kind = kind }
    }

    public struct Look: Equatable, Sendable {
        public var colors: [Ink: Tint] = [:]
        public var glow: [Tint] = []
        /// the light for each thing a model does ("thinking", "writing"…)
        public var states: [String: [Tint]] = [:]
        /// "serif", or the name of a font iOS has
        public var font: String?
        /// steps heavier (or lighter) than the app's own
        public var weight = 0
        /// of the app's own sizes
        public var size: Double = 1, corners: Double = 1, space: Double = 1
        public var motion = Motion.normal
        public var glass = Glass.normal
        public var backdrop: Backdrop?
        public init() {}
    }

    /// What Home shows, from the top.
    public enum Block: Equatable, Hashable, Sendable {
        case greeting, clock, waiting, tiles, places, buttons
        case text(String)
        /// one of the profile's own pages, as a card
        case page(String)

        public var name: String {
            switch self {
            case .greeting: "greeting"
            case .clock: "clock"
            case .waiting: "waiting"
            case .tiles: "tiles"
            case .places: "places"
            case .buttons: "buttons"
            case .text(let t): "text:\(t)"
            case .page(let p): "page:\(p)"
            }
        }
    }

    public struct Home: Equatable, Sendable {
        public enum Align: String, CaseIterable, Sendable { case top, middle, bottom }
        public var greeting: String?
        public var show: [Block]?
        public var align = Align.bottom
        /// where the app opens: a place or one of its own pages
        public var start: String?
        /// what the ask box does first: search, chat, research, image
        public var mode: String?
        public var hint: String?
        public init() {}
    }

    public struct Places: Equatable, Sendable {
        public var order: [String] = []
        public var hide: Set<String> = []
        public var names: [String: String] = [:]
        public var symbols: [String: String] = [:]
        public init() {}
    }

    public struct Chat: Equatable, Sendable {
        /// goes with every chat while the profile is on
        public var instructions: String?
        /// the model for new chats, by name
        public var model: String?
        public init() {}
    }

    /// What a button or a rule does.
    public enum Deed: Equatable, Sendable {
        public enum Then: String, CaseIterable, Sendable { case show, copy, chat, nothing }
        /// asks the model; {answer}, {text}, {date} are filled in
        case ask(String)
        /// goes to a place or a page
        case open(String)
        /// what one would say to the app: "turn on dark mode"
        case say([String])
        /// a script, and what happens with what it returns
        case run(String, then: Then)
    }

    public struct Button: Equatable, Identifiable, Sendable {
        public enum Spot: String, CaseIterable, Sendable { case answer, home, ask }
        public var id: String, title: String, symbol: String?, on: Spot, does: Deed
    }

    /// A page of its own: HTML in the profile's folder.
    public struct Page: Equatable, Identifiable, Sendable {
        public var id: String, title: String, symbol: String?
        /// it's among the places
        public var isPlace: Bool
        /// how tall it is as a card on Home
        public var height: Double
    }

    /// Something new the models can do.
    public struct Tool: Equatable, Identifiable, Sendable {
        public var id: String, says: String
        public var takes: [String: String]
        public var run: String
    }

    public struct Rule: Equatable, Identifiable, Sendable {
        public enum When: Equatable, Sendable {
            /// the app comes to the front
            case opens
            /// an answer is done
            case answer
            /// a place or page opens
            case page(String)
            /// minutes after midnight, on these days (1 is Sunday); none: every day
            case time(Int, days: Set<Int>)
        }
        public var id: String, when: When, does: Deed
    }

    public var id: UUID
    public var name = "New profile"
    public var symbol: String?
    public var about: String?
    public var look = Look()
    public var home = Home()
    public var places = Places()
    public var chat = Chat()
    /// settings that hold while it's on: a switch, or a choice's id
    public var settings: [String: JSONValue] = [:]
    public var buttons: [Button] = []
    public var pages: [Page] = []
    public var tools: [Tool] = []
    public var rules: [Rule] = []
    /// a phrase, and what the app does when it's said
    public var phrases: [String: [String]] = [:]
    /// what its pages and tools may use: "ai", or one of the app's tools that stay on the phone
    /// (PageData.tools). What's the user's own is asked for page by page and isn't written here.
    public var allow: Set<String> = []
    /// what was asked for and can't be done here: for a new version of the app
    public var wishes: [String] = []
    /// all of it as it's written down
    public private(set) var doc: JSONValue = .object([:])

    public init(id: UUID = UUID()) { self.id = id }

    /// What only the app knows.
    public struct Known: Sendable {
        public var isSymbol: @Sendable (String) -> Bool
        public var isFont: @Sendable (String) -> Bool
        /// settings a profile can hold: their choices, or nil for a switch
        public var settings: [String: [String]?]
        public var models: [String]
        public init(isSymbol: @escaping @Sendable (String) -> Bool = { _ in true }, isFont: @escaping @Sendable (String) -> Bool = { _ in true },
                    settings: [String: [String]?] = [:], models: [String] = []) {
            self.isSymbol = isSymbol; self.isFont = isFont; self.settings = settings; self.models = models
        }
    }

    /// Places that can be moved, renamed and put away. Settings always stays.
    public static let placeNames = ["journal", "companions", "create", "learn", "tonight", "browser", "files"]
    private static let goes = AppPlace.allCases.map(\.rawValue)

    // MARK: changing it

    /// With only what's different: a value replaces the one that's there, null takes it out.
    public static func merged(_ old: JSONValue, with new: JSONValue) -> JSONValue {
        guard case .object(let n) = new else { return new }
        var o = old.objectValue ?? [:]
        for (k, v) in n { if case .null = v { o[k] = nil } else { o[k] = merged(o[k] ?? .null, with: v) } }
        return .object(o)
    }

    public func changed(by patch: JSONValue, known: Known = Known()) -> (profile: AppProfile, problems: [String]) {
        var p = patch
        // wrapped in its own name, as models like to do
        for k in ["profile", "change", "patch"] { if let inner = p[k], case .object = inner, p.objectValue?.count == 1 { p = inner } }
        guard case .object = p else { return (self, ["Send the changes as a JSON object."]) }
        return Self.read(Self.merged(doc, with: p), id: id, known: known)
    }

    // MARK: reading it

    public static func read(_ doc: JSONValue, id: UUID = UUID(), known: Known = Known()) -> (profile: AppProfile, problems: [String]) {
        var r = Reader(known: known)
        let p = r.profile(doc, id)
        return (p, r.problems)
    }

    /// "Plant care!" → "plant-care"
    public static func slug(_ s: String) -> String {
        let t = s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        let parts = t.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        return String(parts.joined(separator: "-").prefix(40))
    }

    struct Reader {
        let known: Known
        var problems: [String] = []
        init(known: Known) { self.known = known }

        mutating func wrong(_ s: String) { if problems.count < 14, !problems.contains(s) { problems.append(s) } }

        mutating func profile(_ doc: JSONValue, _ id: UUID) -> AppProfile {
            var p = AppProfile(id: id), out: [String: JSONValue] = [:]
            let all = doc.objectValue ?? [:]
            func words(_ k: String, _ most: Int) -> String? {
                guard let s = all[k]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
                return String(s.prefix(most))
            }
            if let n = words("name", 40) { p.name = n; out["name"] = .string(n) }
            if let a = words("about", 160) { p.about = a; out["about"] = .string(a) }
            if let s = symbol(all["symbol"], "symbol") { p.symbol = s; out["symbol"] = .string(s) }
            // pages first: places, buttons and rules lead to them
            var pages: [String: JSONValue] = [:]
            for (k, v) in (all["pages"]?.objectValue ?? [:]).sorted(by: { $0.key < $1.key }) {
                let key = AppProfile.slug(k)
                guard !key.isEmpty, let o = v.objectValue else { wrong("pages.\(k) has to be an object with a title."); continue }
                guard !AppProfile.goes.contains(key) else { wrong("pages.\(k): there's a place called that already, pick another id."); continue }
                check(o, ["title", "symbol", "place", "height"], "pages.\(k)")
                let title = o["title"]?.stringValue ?? key.replacingOccurrences(of: "-", with: " ").capitalized
                let page = Page(id: key, title: String(title.prefix(30)), symbol: symbol(o["symbol"], "pages.\(k).symbol"),
                                isPlace: o["place"]?.boolValue ?? true, height: min(520, max(80, o["height"]?.doubleValue ?? 200)))
                p.pages.append(page)
                var e: [String: JSONValue] = ["title": .string(page.title), "place": .bool(page.isPlace), "height": .number(page.height)]
                if let s = page.symbol { e["symbol"] = .string(s) }
                pages[key] = .object(e)
            }
            if !pages.isEmpty { out["pages"] = .object(pages) }
            let own = Set(p.pages.map(\.id))
            func isThere(_ s: String) -> Bool { own.contains(s) || AppProfile.goes.contains(s) }

            if let l = all["look"] { out["look"] = look(l, &p) }
            if let h = all["home"] { out["home"] = home(h, &p, own) }
            if let l = all["places"] { out["places"] = placed(l, &p, own) }
            if let c = all["chat"]?.objectValue {
                check(c, ["instructions", "model"], "chat")
                var e: [String: JSONValue] = [:]
                if let i = c["instructions"]?.stringValue, !i.isEmpty { p.chat.instructions = String(i.prefix(2_000)); e["instructions"] = .string(p.chat.instructions!) }
                if let m = c["model"]?.stringValue, !m.isEmpty {
                    if let hit = known.models.first(where: { $0.caseInsensitiveCompare(m) == .orderedSame }) ?? known.models.first(where: { $0.localizedCaseInsensitiveContains(m) }) {
                        p.chat.model = hit; e["model"] = .string(hit)
                    } else if known.models.isEmpty { p.chat.model = m; e["model"] = .string(m) }   // read back from its file: it was checked when it was made
                    else { wrong("chat.model: there's no model called “\(m)”.") }
                }
                if !e.isEmpty { out["chat"] = .object(e) }
            }
            for (k, v) in (all["settings"]?.objectValue ?? [:]).sorted(by: { $0.key < $1.key }) { setting(k, v, &p) }

            var buttons: [String: JSONValue] = [:]
            for (k, v) in (all["buttons"]?.objectValue ?? [:]).sorted(by: { $0.key < $1.key }) {
                let key = AppProfile.slug(k)
                guard !key.isEmpty, let o = v.objectValue, let title = o["title"]?.stringValue, !title.isEmpty else { wrong("buttons.\(k) needs a title and what it does."); continue }
                check(o, ["title", "symbol", "on", "does"], "buttons.\(k)")
                guard let d = deed(o["does"], "buttons.\(k).does", isThere) else { continue }
                let spot = o["on"]?.stringValue.flatMap(Button.Spot.init) ?? .answer
                let b = Button(id: key, title: String(title.prefix(28)), symbol: symbol(o["symbol"], "buttons.\(k).symbol"), on: spot, does: d.0)
                p.buttons.append(b)
                var e: [String: JSONValue] = ["title": .string(b.title), "on": .string(spot.rawValue), "does": d.1]
                if let s = b.symbol { e["symbol"] = .string(s) }
                buttons[key] = .object(e)
            }
            if !buttons.isEmpty { out["buttons"] = .object(buttons) }

            var tools: [String: JSONValue] = [:]
            for (k, v) in (all["tools"]?.objectValue ?? [:]).sorted(by: { $0.key < $1.key }) {
                let key = AppProfile.slug(k).replacingOccurrences(of: "-", with: "_")
                guard !key.isEmpty, let o = v.objectValue, let says = o["says"]?.stringValue, let run = o["run"]?.stringValue, !run.isEmpty else {
                    wrong("tools.\(k) needs says (what it does) and run (JavaScript)."); continue
                }
                check(o, ["says", "takes", "run"], "tools.\(k)")
                let takes = (o["takes"]?.objectValue ?? [:]).compactMapValues(\.stringValue)
                p.tools.append(Tool(id: key, says: String(says.prefix(300)), takes: takes, run: run))
                tools[key] = ["says": .string(String(says.prefix(300))), "takes": .object(takes.mapValues { .string($0) }), "run": .string(run)]
            }
            if !tools.isEmpty { out["tools"] = .object(tools) }

            var rules: [String: JSONValue] = [:]
            for (k, v) in (all["rules"]?.objectValue ?? [:]).sorted(by: { $0.key < $1.key }) {
                guard let o = v.objectValue, let when = when(o, "rules.\(k)", isThere), let d = deed(o["does"], "rules.\(k).does", isThere) else { continue }
                check(o, ["when", "days", "does"], "rules.\(k)")
                let key = AppProfile.slug(k)
                p.rules.append(Rule(id: key, when: when, does: d.0))
                var e: [String: JSONValue] = ["when": o["when"]!, "does": d.1]
                if let days = o["days"] { e["days"] = days }
                rules[key] = .object(e)
            }
            if !rules.isEmpty { out["rules"] = .object(rules) }

            var phrases: [String: JSONValue] = [:]
            for (k, v) in (all["phrases"]?.objectValue ?? [:]).sorted(by: { $0.key < $1.key }) {
                let does = v.stringValue.map { [$0] } ?? (v.arrayValue ?? []).compactMap(\.stringValue)
                guard !does.isEmpty, !k.trimmingCharacters(in: .whitespaces).isEmpty else { wrong("phrases.\(k) needs a list of things to say to the app."); continue }
                p.phrases[k.lowercased()] = does
                phrases[k.lowercased()] = .array(does.map { .string($0) })
            }
            if !phrases.isEmpty { out["phrases"] = .object(phrases) }

            for a in (all["allow"]?.arrayValue ?? []).compactMap(\.stringValue) {
                if a == "ai" || PageData.tools.contains(a) { p.allow.insert(a) }
                else if a == "internet" { wrong("allow: pages have no internet. What they can have is in hub.data.") }
                else if PageData.Kind(called: a) == nil, PageData.kind(ofTool: a) == nil { wrong("allow: a page can't use “\(a)”. It can use: ai, \(PageData.tools.sorted().joined(separator: ", ")).") }
            }
            if !p.allow.isEmpty { out["allow"] = .array(p.allow.sorted().map { .string($0) }) }
            p.wishes = (all["wishes"]?.arrayValue ?? []).compactMap(\.stringValue).map { String($0.prefix(400)) }
            if !p.wishes.isEmpty { out["wishes"] = .array(p.wishes.map { .string($0) }) }
            if !p.settings.isEmpty { out["settings"] = .object(p.settings) }
            check(all, ["name", "about", "symbol", "look", "home", "places", "chat", "settings", "buttons", "pages", "tools", "rules", "phrases", "allow", "wishes"], "")
            p.doc = .object(out)
            return p
        }

        /// Names nobody knows are told, or the model would think they did something.
        mutating func check(_ o: [String: JSONValue], _ known: [String], _ where_: String) {
            let odd = o.keys.filter { !known.contains($0) }.sorted()
            guard !odd.isEmpty else { return }
            let at = where_.isEmpty ? "" : "\(where_)."
            wrong("There's no \(odd.map { "“\(at)\($0)”" }.joined(separator: ", ")). \(where_.isEmpty ? "A profile" : where_) has: \(known.joined(separator: ", ")).")
        }

        mutating func symbol(_ v: JSONValue?, _ at: String) -> String? {
            guard let s = v?.stringValue, !s.isEmpty else { return nil }
            if known.isSymbol(s) { return s }
            wrong("\(at): there's no SF Symbol called “\(s)”.")
            return nil
        }

        mutating func setting(_ id: String, _ v: JSONValue, _ p: inout AppProfile) {
            if known.settings.isEmpty { p.settings[id] = v; return }
            guard let choices = known.settings[id] else { wrong("settings: a profile can't hold “\(id)”."); return }
            if let choices {
                guard let s = v.stringValue?.lowercased(), let c = choices.first(where: { $0.lowercased() == s }) else { wrong("settings.\(id) is one of: \(choices.joined(separator: ", "))."); return }
                p.settings[id] = .string(c)
            } else {
                guard let on = v.boolValue else { wrong("settings.\(id) is true or false."); return }
                if AppGuard.needsTap(.flip(id, on)) { wrong("settings.\(id): only the user can do that, in Settings."); return }
                p.settings[id] = .bool(on)
            }
        }

        // MARK: the look

        mutating func look(_ v: JSONValue, _ p: inout AppProfile) -> JSONValue {
            let o = v.objectValue ?? [:]
            var out: [String: JSONValue] = [:]
            check(o, ["scheme", "colors", "glow", "states", "light", "font", "weight", "size", "corners", "space", "motion", "glass", "backdrop", "messages"], "look")
            func number(_ k: String, _ range: ClosedRange<Double>) -> Double? {
                guard let n = o[k]?.doubleValue else { return nil }
                return min(range.upperBound, max(range.lowerBound, n))
            }
            // these three are settings of the app's: they're kept there, so Settings shows them
            if let s = o["scheme"]?.stringValue { setting("look.scheme", .string(s == "auto" ? "system" : s), &p) }
            if let s = o["messages"]?.stringValue { setting("look.messages", .string(s == "title" ? "heading" : s), &p) }
            if let b = o["light"]?.boolValue { setting("look.glow", .bool(b), &p) }
            if let c = o["colors"]?.objectValue {
                var e: [String: JSONValue] = [:]
                for (k, v) in c.sorted(by: { $0.key < $1.key }) {
                    guard let ink = Ink(rawValue: k) ?? Self.also[k.lowercased()] else { wrong("look.colors has no “\(k)”. It has: \(Ink.allCases.map(\.rawValue).joined(separator: ", "))."); continue }
                    guard let t = Self.tint(v) else { wrong("look.colors.\(k) is a colour like \"#1A2B3C\", or {\"light\": …, \"dark\": …}."); continue }
                    p.look.colors[ink] = t
                    e[ink.rawValue] = Self.json(t)
                }
                if !e.isEmpty { out["colors"] = .object(e) }
            }
            if let g = o["glow"] {
                let t = tints(g)
                if t.isEmpty { wrong("look.glow is one or two colours.") } else { p.look.glow = Array(t.prefix(2)); out["glow"] = .array(p.look.glow.map(Self.json)) }
            }
            if let s = o["states"]?.objectValue {
                let names = ["loading", "reading", "thinking", "writing", "voice", "error", "image", "research"]
                var e: [String: JSONValue] = [:]
                for (k, v) in s.sorted(by: { $0.key < $1.key }) {
                    let t = tints(v)
                    guard names.contains(k), !t.isEmpty else { wrong("look.states has: \(names.joined(separator: ", ")), each with one or two colours."); continue }
                    p.look.states[k] = Array(t.prefix(2)); e[k] = .array(t.prefix(2).map(Self.json))
                }
                if !e.isEmpty { out["states"] = .object(e) }
            }
            if let f = o["font"]?.stringValue, !f.isEmpty {
                switch f.lowercased() {
                case "standard", "default", "system": setting("look.font", "standard", &p)
                case "rounded": setting("look.font", "rounded", &p)
                case "mono", "monospaced": setting("look.font", "mono", &p)
                case "serif": p.look.font = "serif"; out["font"] = "serif"
                default:
                    if known.isFont(f) { p.look.font = f; out["font"] = .string(f) }
                    else { wrong("look.font: iOS has no font called “\(f)”. Use standard, rounded, serif, mono, or one like Avenir Next, Georgia, Futura, Didot, Courier New, American Typewriter, Chalkboard SE, Marker Felt, Copperplate.") }
                }
            }
            if let w = o["weight"]?.stringValue {
                let steps = ["thin": -2, "light": -1, "regular": 0, "normal": 0, "medium": 1, "bold": 2, "heavy": 3]
                if let n = steps[w] { p.look.weight = n; out["weight"] = .string(w) } else { wrong("look.weight is thin, light, regular, medium, bold or heavy.") }
            }
            if let n = number("size", 0.85...1.4) { p.look.size = n; out["size"] = .number(n) }
            if let n = number("corners", 0...2) { p.look.corners = n; out["corners"] = .number(n) }
            if let n = number("space", 0.7...1.5) { p.look.space = n; out["space"] = .number(n) }
            if let m = o["motion"]?.stringValue { if let x = Motion(rawValue: m) { p.look.motion = x; out["motion"] = .string(m) } else { wrong("look.motion is one of: \(Motion.allCases.map(\.rawValue).joined(separator: ", ")).") } }
            if let m = o["glass"]?.stringValue { if let x = Glass(rawValue: m) { p.look.glass = x; out["glass"] = .string(m) } else { wrong("look.glass is one of: \(Glass.allCases.map(\.rawValue).joined(separator: ", ")).") } }
            if let b = o["backdrop"] {
                let kind = b.stringValue ?? b["kind"]?.stringValue ?? ""
                if let k = Backdrop.Kind(rawValue: kind) {
                    var d = Backdrop(kind: k), e: [String: JSONValue] = ["kind": .string(kind)]
                    if let c = b["colors"] { d.colors = Array(tints(c).prefix(4)); if !d.colors.isEmpty { e["colors"] = .array(d.colors.map(Self.json)) } }
                    if let a = b["angle"]?.doubleValue { d.angle = a.truncatingRemainder(dividingBy: 360); e["angle"] = .number(d.angle) }
                    if let s = b["strength"]?.doubleValue { d.strength = min(1, max(0, s)); e["strength"] = .number(d.strength) }
                    if let t = b["picture"]?.stringValue { d.picture = String(t.prefix(400)); e["picture"] = .string(d.picture!) }
                    if k == .gradient, d.colors.count < 2 { wrong("look.backdrop: a gradient needs two to four colors.") }
                    else if k == .picture, d.picture == nil { wrong("look.backdrop: say what's on the picture, in picture.") }
                    else { p.look.backdrop = d; out["backdrop"] = .object(e) }
                } else { wrong("look.backdrop.kind is one of: \(Backdrop.Kind.allCases.map(\.rawValue).joined(separator: ", ")).") }
            }
            return .object(out)
        }

        private static let also: [String: Ink] = ["bg": .background, "page": .background, "foreground": .text, "ink": .text, "secondary": .quiet, "textsecondary": .quiet, "muted": .quiet,
                                                  "primary": .accent, "button": .accent, "border": .line, "hairline": .line, "surface": .fill, "cards": .card, "sheet": .panel, "success": .good, "warning": .warn, "error": .danger]

        static func json(_ t: Tint) -> JSONValue {
            func hex(_ c: UInt32) -> JSONValue { .string("#" + String(repeating: "0", count: max(0, 6 - String(c, radix: 16).count)) + String(c, radix: 16).uppercased()) }
            return t.light == t.dark ? hex(t.light) : ["light": hex(t.light), "dark": hex(t.dark)]
        }

        func tints(_ v: JSONValue) -> [Tint] { v.arrayValue.map { $0.compactMap(Self.tint) } ?? Self.tint(v).map { [$0] } ?? [] }

        static func tint(_ v: JSONValue) -> Tint? {
            if let s = v.stringValue { return color(s).map { Tint($0) } }
            if case .object = v {
                let l = v["light"]?.stringValue.flatMap(color), d = v["dark"]?.stringValue.flatMap(color)
                guard let one = l ?? d else { return nil }
                return Tint(l ?? one, d ?? one)
            }
            return nil
        }

        /// "#1A2B3C", "#abc", "rgb(1, 2, 3)", "black"
        static func color(_ s: String) -> UInt32? {
            var t = s.trimmingCharacters(in: .whitespaces).lowercased()
            if let n = named[t] { return n }
            if t.hasPrefix("rgb") {
                let n = t.split { !$0.isNumber && $0 != "." }.compactMap { Double($0) }
                guard n.count >= 3, n.prefix(3).allSatisfy({ $0 <= 255 }) else { return nil }
                return UInt32(n[0]) << 16 | UInt32(n[1]) << 8 | UInt32(n[2])
            }
            if t.hasPrefix("#") { t.removeFirst() } else if t.hasPrefix("0x") { t.removeFirst(2) }
            guard t.allSatisfy(\.isHexDigit) else { return nil }
            if t.count == 3 { t = t.map { "\($0)\($0)" }.joined() }
            if t.count == 8 { t = String(t.prefix(6)) }   // with an alpha at the end, as in CSS
            return t.count == 6 ? UInt32(t, radix: 16) : nil
        }
        private static let named: [String: UInt32] = [
            "black": 0x000000, "white": 0xFFFFFF, "gray": 0x808080, "grey": 0x808080, "red": 0xE5484D, "orange": 0xF76B15, "yellow": 0xFFC53D, "green": 0x30A46C, "teal": 0x12A594,
            "blue": 0x0090FF, "navy": 0x0B1F3A, "purple": 0x8E4EC6, "pink": 0xE93D82, "brown": 0x8C5A3C, "cream": 0xFBF4E4, "beige": 0xF1E8D6, "gold": 0xD4A72C, "silver": 0xB8BCC4,
        ]

        // MARK: home and places

        mutating func home(_ v: JSONValue, _ p: inout AppProfile, _ own: Set<String>) -> JSONValue {
            let o = v.objectValue ?? [:]
            var out: [String: JSONValue] = [:]
            check(o, ["greeting", "show", "align", "start", "mode", "hint"], "home")
            if let g = o["greeting"]?.stringValue { p.home.greeting = String(g.prefix(80)); out["greeting"] = .string(p.home.greeting!) }
            if let h = o["hint"]?.stringValue, !h.isEmpty { p.home.hint = String(h.prefix(48)); out["hint"] = .string(p.home.hint!) }
            if let a = o["align"]?.stringValue { if let x = Home.Align(rawValue: a) { p.home.align = x; out["align"] = .string(a) } else { wrong("home.align is top, middle or bottom.") } }
            if let s = o["start"]?.stringValue {
                let k = AppProfile.slug(s)
                if own.contains(k) || AppProfile.goes.contains(k) { p.home.start = k; out["start"] = .string(k) }
                else if k != "home" { wrong("home.start: there's no place or page called “\(s)”.") }
            }
            if let m = o["mode"]?.stringValue { if ["search", "chat", "research", "image"].contains(m) { p.home.mode = m; out["mode"] = .string(m) } else { wrong("home.mode is search, chat, research or image.") } }
            if let list = o["show"]?.arrayValue {
                var blocks: [Block] = []
                for b in list.compactMap(\.stringValue) {
                    if let x = block(b, own) { if !blocks.contains(x) { blocks.append(x) } }
                    else { wrong("home.show: “\(b)” isn't one of greeting, clock, waiting, tiles, places, buttons, text:… or page:<one of your pages>.") }
                }
                p.home.show = Array(blocks.prefix(10))
                out["show"] = .array(p.home.show!.map { .string($0.name) })
            }
            return .object(out)
        }

        private func block(_ s: String, _ own: Set<String>) -> Block? {
            switch s.lowercased() {
            case "greeting": return .greeting
            case "clock", "time": return .clock
            case "waiting", "chats": return .waiting
            case "tiles", "suggestions": return .tiles
            case "places": return .places
            case "buttons": return .buttons
            default:
                if s.lowercased().hasPrefix("text:") { return .text(String(s.dropFirst(5).trimmingCharacters(in: .whitespaces).prefix(200))) }
                let k = AppProfile.slug(s.lowercased().hasPrefix("page:") ? String(s.dropFirst(5)) : s)
                return own.contains(k) ? .page(k) : nil
            }
        }

        mutating func placed(_ v: JSONValue, _ p: inout AppProfile, _ own: Set<String>) -> JSONValue {
            let o = v.objectValue ?? [:]
            var out: [String: JSONValue] = [:]
            check(o, ["order", "hide", "names", "symbols"], "places")
            let all = Set(AppProfile.placeNames).union(own)
            func known(_ s: String) -> String? { let k = AppProfile.slug(s); return all.contains(k) ? k : nil }
            var odd: [String] = []
            func list(_ k: String) -> [String] { (o[k]?.arrayValue ?? []).compactMap(\.stringValue).compactMap { s in known(s) ?? { odd.append(s); return nil }() } }
            p.places.order = list("order")
            p.places.hide = Set(list("hide"))
            for (k, v) in o["names"]?.objectValue ?? [:] { if let x = known(k), let s = v.stringValue, !s.isEmpty { p.places.names[x] = String(s.prefix(20)) } else { odd.append(k) } }
            for (k, v) in o["symbols"]?.objectValue ?? [:] { if let x = known(k) { if let s = symbol(v, "places.symbols.\(k)") { p.places.symbols[x] = s } } else { odd.append(k) } }
            if !odd.isEmpty { wrong("places: \(odd.sorted().map { "“\($0)”" }.joined(separator: ", ")) can't be moved or hidden. The places are: \(all.sorted().joined(separator: ", ")).") }
            if !p.places.order.isEmpty { out["order"] = .array(p.places.order.map { .string($0) }) }
            if !p.places.hide.isEmpty { out["hide"] = .array(p.places.hide.sorted().map { .string($0) }) }
            if !p.places.names.isEmpty { out["names"] = .object(p.places.names.mapValues { .string($0) }) }
            if !p.places.symbols.isEmpty { out["symbols"] = .object(p.places.symbols.mapValues { .string($0) }) }
            return .object(out)
        }

        // MARK: what happens

        mutating func deed(_ v: JSONValue?, _ at: String, _ isThere: (String) -> Bool) -> (Deed, JSONValue)? {
            if let s = v?["ask"]?.stringValue, !s.isEmpty { return (.ask(s), ["ask": .string(s)]) }
            if let s = v?["open"]?.stringValue {
                let k = AppProfile.slug(s)
                guard isThere(k) else { wrong("\(at).open: there's no place or page called “\(s)”."); return nil }
                return (.open(k), ["open": .string(k)])
            }
            if let s = v?["say"] {
                let all = s.stringValue.map { [$0] } ?? (s.arrayValue ?? []).compactMap(\.stringValue)
                if !all.isEmpty { return (.say(all), ["say": .array(all.map { .string($0) })]) }
            }
            if let s = v?["run"]?.stringValue, !s.isEmpty {
                let then = v?["then"]?.stringValue.flatMap(Deed.Then.init) ?? .show
                return (.run(s, then: then), ["run": .string(s), "then": .string(then.rawValue)])
            }
            wrong("\(at) is one of {\"ask\": …}, {\"open\": …}, {\"say\": …} or {\"run\": JavaScript, \"then\": \"show\"}.")
            return nil
        }

        mutating func when(_ o: [String: JSONValue], _ at: String, _ isThere: (String) -> Bool) -> Rule.When? {
            let s = (o["when"]?.stringValue ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            if s == "opens" || s == "open" { return .opens }
            if s == "answer" { return .answer }
            if s.hasPrefix("page:") {
                let k = AppProfile.slug(String(s.dropFirst(5)))
                if isThere(k) { return .page(k) }
            }
            let t = s.split(separator: ":").compactMap { Int($0) }
            if t.count == 2, (0..<24).contains(t[0]), (0..<60).contains(t[1]) {
                let names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
                let said = (o["days"]?.arrayValue ?? []).compactMap(\.stringValue) + (o["days"]?.stringValue.map { $0.split { !$0.isLetter }.map(String.init) } ?? [])
                return .time(t[0] * 60 + t[1], days: Set(said.compactMap { d in names.firstIndex { d.lowercased().hasPrefix($0) }.map { $0 + 1 } }))
            }
            wrong("\(at).when is \"opens\", \"answer\", \"page:<place>\" or a time like \"21:30\".")
            return nil
        }
    }
}

extension AppProfile.Rule {
    /// The next time it's due after `now`, for one that goes by the clock.
    public func next(after now: Date, calendar: Calendar = .current) -> Date? {
        guard case .time(let m, let days) = when else { return nil }
        for k in 0...7 {
            guard let day = calendar.date(byAdding: .day, value: k, to: calendar.startOfDay(for: now)),
                  let at = calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: day), at > now else { continue }
            if days.isEmpty || days.contains(calendar.component(.weekday, from: at)) { return at }
        }
        return nil
    }
}
