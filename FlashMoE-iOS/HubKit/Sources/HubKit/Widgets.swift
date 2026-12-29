import Foundation

/*
 * Widgets.swift — a Home Screen widget as data. The model writes and changes a `WidgetDoc`
 * with one tool (`WidgetEditor`), forgiving about how it words things; the app and the widget
 * extension draw it (Shared/WidgetCanvas.swift). What a widget shows from elsewhere (your
 * next event, the weather, a number on a page) is a `WidgetValue`, kept apart from the doc.
 */

public enum WidgetSize: String, Codable, CaseIterable, Sendable {
    case small, medium, large

    static func parse(_ s: String?) -> WidgetSize? {
        switch s?.lowercased() {
        case "small", "s", "square": return .small
        case "medium", "m", "wide": return .medium
        case "large", "l", "big", "tall": return .large
        default: return nil
        }
    }
}

/// A line in a list: a to-do, a reminder, an event.
public struct WidgetRow: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var text: String
    public var detail: String?
    public var done: Bool
    public var date: Date?
    public var end: Date?
    /// for a chat: its picture, where it opens, and the word on the button that says yes to what it asks
    public var symbol: String?
    public var open: String?
    public var button: String?

    public init(id: String = UUID().uuidString, text: String, detail: String? = nil, done: Bool = false, date: Date? = nil, end: Date? = nil,
                symbol: String? = nil, open: String? = nil, button: String? = nil) {
        self.id = id; self.text = text; self.detail = detail; self.done = done; self.date = date; self.end = end
        self.symbol = symbol; self.open = open; self.button = button
    }
}

public struct WidgetItem: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        // drawn from what's written in the item
        case text, number, symbol, image, progress, ring, chart, list, button, space, line, row, column
        case countdown, timer, date
        // filled in from the phone or the web
        case event, reminders, weather, web
        // the app's own
        case ask, resume, spending, download, report, routine, pc, next, journal, companion
    }

    public var kind: Kind
    public var text: String?
    public var label: String?
    public var value: String?
    /// the whole of a progress or ring ("14 of 16")
    public var total: Double?
    public var date: Date?
    /// the place for the weather
    public var place: String?
    /// a symbol, a reminders list, a routine
    public var name: String?
    public var url: String?
    /// what to look for on the page: words before the number, or a path into JSON
    public var find: String?
    public var unit: String?
    public var values: [Double]?
    public var rows: [WidgetRow]?
    public var items: [WidgetItem]?
    public var count: Int?
    public var big: Bool?
    public var color: String?
    public var open: String?

    public init(_ kind: Kind, text: String? = nil, label: String? = nil, value: String? = nil, total: Double? = nil, date: Date? = nil,
                place: String? = nil, name: String? = nil, url: String? = nil, find: String? = nil, unit: String? = nil,
                values: [Double]? = nil, rows: [WidgetRow]? = nil, items: [WidgetItem]? = nil, count: Int? = nil,
                big: Bool? = nil, color: String? = nil, open: String? = nil) {
        self.kind = kind; self.text = text; self.label = label; self.value = value; self.total = total; self.date = date
        self.place = place; self.name = name; self.url = url; self.find = find; self.unit = unit; self.values = values
        self.rows = rows; self.items = items; self.count = count; self.big = big; self.color = color; self.open = open
    }

    /// Where its contents come from, as a key into the saved values; nil when it holds them itself.
    public var source: String? {
        switch kind {
        case .event: return "event"
        case .reminders: return "reminders:\((name ?? "").lowercased())"
        case .weather: return "weather:\((place ?? "").lowercased())"
        case .web: return "web:\(url ?? "")|\(find ?? "")"
        case .image: return "image:\(url ?? "")"
        case .routine: return "routine:\((name ?? "").lowercased())"
        case .companion: return "companion:\((name ?? "").lowercased())"
        case .resume, .spending, .download, .report, .pc, .next, .journal: return kind.rawValue
        default: return nil
        }
    }

    /// Fetched by whoever shows the widget; the app writes the others.
    public var isLive: Bool {
        switch kind {
        case .event, .reminders, .weather, .web, .image: return true
        default: return false
        }
    }

    /// A widget has one of these: adding a second changes the first.
    var isSingle: Bool {
        switch kind {
        case .event, .ask, .resume, .spending, .download, .report, .pc, .next, .journal, .companion: return true
        default: return false
        }
    }

    /// Its number between 0 and 1, for a bar or a ring.
    public var fraction: Double? {
        guard let v = value.flatMap(WidgetNumber.parse) else { return nil }
        if let total, total > 0 { return min(1, max(0, v / total)) }
        if value?.contains("%") == true || v > 1 { return min(1, max(0, v / 100)) }
        return max(0, v)
    }
}

public struct WidgetDoc: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    /// nil: whatever its contents need
    public var size: WidgetSize?
    public var items: [WidgetItem]
    public var background: String?
    /// where a tap goes; nil opens the widget's chat
    public var open: String?
    public var changed: Date

    public init(id: UUID = UUID(), name: String, size: WidgetSize? = nil, items: [WidgetItem] = [], background: String? = nil,
                open: String? = nil, changed: Date = Date()) {
        self.id = id; self.name = name; self.size = size; self.items = items; self.background = background
        self.open = open; self.changed = changed
    }

    enum CodingKeys: String, CodingKey { case id, name, size, items, background, open, changed }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Widget"
        size = try? c.decodeIfPresent(WidgetSize.self, forKey: .size)
        // an item a newer version wrote is left out, not the whole widget
        items = (try? c.decodeIfPresent([Maybe<WidgetItem>].self, forKey: .items))?.compactMap(\.value) ?? []
        background = try c.decodeIfPresent(String.self, forKey: .background)
        open = try c.decodeIfPresent(String.self, forKey: .open)
        changed = try c.decodeIfPresent(Date.self, forKey: .changed) ?? .distantPast
    }

    private struct Maybe<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }

    /// Every item, the ones inside rows and columns too.
    public var allItems: [WidgetItem] {
        func flat(_ list: [WidgetItem]) -> [WidgetItem] { list.flatMap { [$0] + flat($0.items ?? []) } }
        return flat(items)
    }

    /// What to call it when nobody said.
    public var plainName: String {
        guard let i = items.first(where: { $0.kind != .date && $0.kind != .symbol }) else { return "Widget" }
        if let l = (i.label ?? (i.kind == .text ? i.text : nil) ?? i.name ?? i.place), !l.isEmpty { return String(l.prefix(24)) }
        switch i.kind {
        case .event: return "Today"
        case .ask, .resume: return "Ask"
        case .pc: return "Your PC"
        case .next: return "Next"
        case .countdown, .timer: return "Countdown"
        default: return i.kind.rawValue.prefix(1).uppercased() + i.kind.rawValue.dropFirst()
        }
    }

    /// The size it's drawn at: the one asked for, or the smallest its contents fit.
    public var shownSize: WidgetSize { size ?? WidgetFit.natural(items) }
}

/// What a widget shows from somewhere else: an event, the weather, a price, the app's state.
public struct WidgetValue: Codable, Hashable, Sendable {
    /// the big thing: "$612", "14°", "Dentist"
    public var text: String?
    /// the whole after the big thing: "/ 16"
    public var suffix: String?
    /// the line under it: "Flights to Osaka", "December"
    public var title: String?
    /// the quiet line: "was $740", "2.0 of 3.2 GB"
    public var detail: String?
    public var symbol: String?
    /// a coloured dot before the title
    public var dot: String?
    public var fraction: Double?
    /// earlier numbers, oldest first
    public var values: [Double]?
    public var rows: [WidgetRow]?
    public var image: Data?
    public var open: String?
    /// "ask": needs a yes from iOS first
    public var needs: String?
    public var fetched: Date?

    public init(text: String? = nil, suffix: String? = nil, title: String? = nil, detail: String? = nil, symbol: String? = nil, dot: String? = nil,
                fraction: Double? = nil, values: [Double]? = nil, rows: [WidgetRow]? = nil, image: Data? = nil, open: String? = nil,
                needs: String? = nil, fetched: Date? = nil) {
        self.text = text; self.suffix = suffix; self.title = title; self.detail = detail; self.symbol = symbol; self.dot = dot
        self.fraction = fraction; self.values = values; self.rows = rows; self.image = image; self.open = open
        self.needs = needs; self.fetched = fetched
    }
}

// MARK: - what fits

public enum WidgetFit {
    /// a line of a list, at least
    public static let row = 46.0
    /// a chat with its line
    public static let chat = 60.0

    /// Points of height an item takes in a widget at least 300 pt wide.
    static func height(_ i: WidgetItem) -> Double {
        switch i.kind {
        case .event: return 46
        case .weather: return i.big == true ? 60 : 24
        case .countdown, .number, .web, .timer: return i.big == true ? 92 : 58
        case .spending, .download, .pc: return 100
        case .next: return Double(max(1, min(4, i.count ?? 2))) * chat
        case .journal: return 74
        case .companion: return 110
        case .routine: return 64
        case .report: return 116
        case .text: return i.big == true ? 30 : 22
        case .date: return 24
        case .symbol: return 30
        case .image: return 110
        case .progress: return 34
        case .ring: return 72
        case .chart: return 54
        case .list: return Double(max(1, min(i.rows?.count ?? 1, i.count ?? 99))) * row
        case .reminders: return Double(max(1, i.count ?? 3)) * row
        case .button: return 48
        case .space: return 10
        case .line: return 1
        case .ask: return 66
        case .resume: return 26
        case .row: return (i.items ?? []).map(height).max() ?? 0
        case .column: return total(i.items ?? [])
        }
    }

    static func total(_ items: [WidgetItem]) -> Double {
        var h = 0.0
        for (k, i) in items.enumerated() where !(k == 1 && sitsBeside(items)) { h += height(i) + (h > 0 ? 10 : 0) }
        return h
    }

    /// The weather goes at the top right, beside what comes first.
    public static func sitsBeside(_ items: [WidgetItem]) -> Bool {
        guard items.count > 1, items[1].kind == .weather, items[1].big != true else { return false }
        switch items[0].kind {
        case .event, .text, .date, .resume, .countdown, .number, .timer: return true
        default: return false
        }
    }

    /// One thing in the whole widget: its number large on top, its name at the bottom.
    public static func isStat(_ items: [WidgetItem]) -> Bool {
        guard items.count == 1 else { return false }
        switch items[0].kind {
        case .web, .spending, .download, .pc, .countdown, .number, .weather, .progress, .ring, .routine, .timer, .journal, .companion: return true
        default: return false
        }
    }

    static func natural(_ items: [WidgetItem]) -> WidgetSize {
        if items.isEmpty { return .medium }
        if isStat(items) { return .small }
        let h = total(items)
        let wide = items.contains { i in
            switch i.kind {
            case .list, .reminders, .ask, .report, .row, .resume, .button, .next: return true
            case .text: return (i.text?.count ?? 0) > 40
            default: return false
            }
        }
        if !wide, items.count <= 2, h <= 124, !sitsBeside(items) { return .small }
        return h <= room(.medium, items) ? .medium : .large
    }

    /// The room inside each size (the smallest iPhones'). Lists go closer to the edge.
    static func room(_ size: WidgetSize, _ items: [WidgetItem]) -> Double {
        func rows(_ i: WidgetItem?) -> Bool { i?.kind == .list || i?.kind == .reminders || i?.kind == .next }
        return (size == .large ? 306 : 132) + (rows(items.first) ? 12 : 0) + (rows(items.last) ? 10 : 0)
    }

    /// What to draw at this size: lists lose rows first, then whole items drop off the end.
    public static func fitted(_ items: [WidgetItem], _ size: WidgetSize) -> [WidgetItem] {
        var out = items
        while total(out) > room(size, out) {
            if let k = out.lastIndex(where: { ($0.kind == .list && min($0.rows?.count ?? 0, $0.count ?? 99) > 1) || ($0.kind == .reminders && ($0.count ?? 3) > 1) || ($0.kind == .next && ($0.count ?? 2) > 1) }) {
                let now = out[k].kind == .list ? min(out[k].rows?.count ?? 0, out[k].count ?? 99) : (out[k].count ?? (out[k].kind == .next ? 2 : 3))
                out[k].count = now - 1
            } else if let k = out.lastIndex(where: { $0.big == true }) {
                out[k].big = nil
            } else if out.count > 1 {
                out.removeLast()
            } else { break }
        }
        return out
    }
}

// MARK: - reading what a model wrote

enum WidgetParse {
    private static let kinds: [String: WidgetItem.Kind] = [
        "title": .text, "heading": .text, "header": .text, "label": .text, "note": .text, "quote": .text, "paragraph": .text,
        "stat": .number, "metric": .number, "value": .number, "icon": .symbol, "emoji": .symbol, "photo": .image, "picture": .image,
        "bar": .progress, "progressbar": .progress, "gauge": .ring, "circle": .ring, "graph": .chart, "sparkline": .chart, "linechart": .chart,
        "barchart": .chart, "bars": .chart, "checklist": .list, "shoppinglist": .list, "bullets": .list, "habits": .list, "link": .button,
        "spacer": .space, "divider": .line, "separator": .line, "hstack": .row, "columns": .row, "vstack": .column, "stack": .column, "group": .column,
        "calendar": .event, "events": .event, "nextevent": .event, "calendarevent": .event, "agenda": .event, "schedule": .event, "meeting": .event,
        "reminder": .reminders, "todo": .reminders, "todos": .reminders, "tasks": .reminders, "task": .reminders, "todolist": .reminders,
        "forecast": .weather, "temperature": .weather, "daysuntil": .countdown, "daysleft": .countdown, "countdowntimer": .countdown, "until": .countdown,
        "clock": .date, "today": .date, "day": .date, "stopwatch": .timer, "webpage": .web, "website": .web, "watch": .web, "price": .web, "url": .web,
        "input": .ask, "askbox": .ask, "askbar": .ask, "prompt": .ask, "chat": .ask, "search": .ask, "voice": .ask, "continue": .resume,
        "lastchat": .resume, "recentchat": .resume, "spend": .spending, "cost": .spending, "costs": .spending, "budget": .spending, "usage": .spending,
        "downloads": .download, "modeldownload": .download, "research": .report, "brief": .report, "briefing": .report, "routines": .routine,
        "computer": .pc, "agent": .pc, "codingagent": .pc, "build": .pc,
        "waiting": .next, "whatsnext": .next, "nextup": .next, "chats": .next, "inbox": .next, "approvals": .next,
        "diary": .journal, "journalsquares": .journal, "journaling": .journal, "companions": .companion, "companionphoto": .companion,
    ]

    static func kind(_ raw: String?) -> WidgetItem.Kind? {
        guard let raw else { return nil }
        let k = raw.lowercased().filter { $0.isLetter }
        return WidgetItem.Kind(rawValue: k) ?? kinds[k]
    }

    /// Models sometimes send the array or object as a string of JSON.
    static func unwrapped(_ v: JSONValue) -> JSONValue {
        guard case .string(let s) = v else { return v }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("[") || t.hasPrefix("{"), let inner = JSONValue.parse(t) else { return v }
        return inner
    }

    static func list(_ v: JSONValue?) -> [JSONValue] {
        guard let v = v.map(unwrapped) else { return [] }
        switch v {
        case .array(let a): return a.map(unwrapped)
        case .null: return []
        default: return [v]
        }
    }

    static func words(_ v: JSONValue?) -> String? {
        switch v {
        case .string(let s)?: let t = s.trimmingCharacters(in: .whitespacesAndNewlines); return t.isEmpty ? nil : t
        case .number(let n)?: return n.rounded() == n && abs(n) < 1e12 ? String(Int(n)) : String(n)
        case .bool(let b)?: return b ? "yes" : "no"
        default: return nil
        }
    }

    /// The first of these fields that has words in it.
    static func field(_ o: JSONValue, _ keys: String...) -> String? {
        for k in keys { if let s = words(o[k]) { return s } }
        return nil
    }

    static func double(_ v: JSONValue?) -> Double? {
        if let d = v?.doubleValue { return d }
        return v?.stringValue.flatMap(WidgetNumber.parse)
    }

    /// One item, and what's wrong with it. `changing`: only some of its fields are given.
    static func item(_ raw: JSONValue, changing: Bool = false, now: Date) -> (WidgetItem?, String?) {
        let v = unwrapped(raw)
        if case .string(let s) = v {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { return (nil, nil) }
            guard let k = kind(t), t.split(separator: " ").count <= 2 else { return (WidgetItem(.text, text: t), nil) }
            return check(WidgetItem(k), changing: changing)
        }
        guard case .object(let o) = v else { return (nil, "An item is an object with a type.") }
        let named = field(v, "type", "kind", "block", "widget")
        guard let k = kind(named) ?? guess(v) else {
            // {"countdown": {…}}
            if o.count == 1, let (key, inner) = o.first, let k = kind(key), case .object(var fields) = unwrapped(inner) {
                fields["type"] = .string(k.rawValue)
                return item(.object(fields), changing: changing, now: now)
            }
            return (nil, named.map { "There’s no item called “\($0)”." } ?? "An item needs a type.")
        }

        var i = WidgetItem(k)
        i.text = field(v, "text", "title", "heading", "content", "caption")
        i.label = field(v, "label", "subtitle", "detail", "description")
        i.value = field(v, "value", "number", "amount", "progress", "current")
        i.total = double(v["total"]) ?? double(v["goal"]) ?? double(v["max"]) ?? double(v["of"])
        i.place = field(v, "place", "city", "location", "where")
        i.name = field(v, "name", "symbol", "icon", "list_name")
        i.url = field(v, "url", "link", "page", "src", "href")
        i.find = field(v, "find", "path", "selector", "after", "look_for")
        i.unit = field(v, "unit", "units", "currency")
        i.color = field(v, "color", "colour", "tint")
        i.open = field(v, "open", "tap", "action")
        i.count = (double(v["count"]) ?? double(v["limit"]) ?? double(v["rows"])).map { max(1, min(6, Int(min($0, 99)))) }
        if let b = v["big"]?.boolValue { i.big = b }
        if let s = field(v, "size", "style", "font")?.lowercased() {
            i.big = ["big", "large", "huge", "xl", "title", "headline", "bigger"].contains(s) ? true : (["small", "normal", "medium", "smaller"].contains(s) ? false : i.big)
        }
        if named.map({ ["title", "heading", "header"].contains($0.lowercased()) }) == true, i.big == nil { i.big = true }

        var badDate: String?
        if let d = field(v, "date", "to", "until", "when", "day", "end", "time", "target") {
            i.date = WidgetDates.parse(d, now: now)
            if i.date == nil { badDate = d }
        }
        if k == .timer, i.date == nil, let m = double(v["minutes"]) ?? double(v["duration"]) { i.date = now.addingTimeInterval(min(m, 1440) * 60) }

        let nested = list(v["items"] ?? v["children"] ?? v["content"] ?? v["blocks"])
        let lines = v["rows"]?.arrayValue ?? v["values"]?.arrayValue ?? []
        switch k {
        case .row, .column:
            i.items = nested.compactMap { item($0, now: now).0 }
            if i.items?.isEmpty == true { i.items = nil }
        case .list:
            let all = nested.isEmpty ? (lines.isEmpty ? list(v["entries"] ?? v["options"] ?? v["tasks"]) : lines) : nested
            let rows = all.compactMap(row)
            if !rows.isEmpty { i.rows = rows }
        case .chart:
            let given: JSONValue? = ["values", "data", "points", "series"].lazy.compactMap { v[$0] }.first
            let numbers = given == nil ? nested : list(given)
            let n = numbers.compactMap { double($0) ?? double($0["value"]) ?? double($0["y"]) }
            if !n.isEmpty { i.values = Array(n.suffix(60)) }
        default: break
        }
        // the names people use for the same thing
        switch k {
        case .symbol: if i.name == nil { i.name = i.text ?? i.value; i.text = nil }
        case .countdown, .timer:
            // "days to Kyoto": the words beside the number
            if i.label == nil { i.label = i.text ?? field(v, "name", "event", "for"); i.text = nil }
            i.name = nil
        case .weather: if i.place == nil { i.place = i.text ?? i.name; i.text = nil; i.name = nil }
        case .reminders: if i.name == nil { i.name = field(v, "list", "list_name") ?? i.text; i.text = nil }
        case .button: if i.open == nil { i.open = i.url }; if i.text == nil { i.text = i.label ?? i.name; i.label = nil }
        case .text: if i.text == nil { i.text = i.value ?? i.label ?? i.name; i.value = nil; i.label = nil; i.name = nil }
        case .number, .progress, .ring, .web: if i.label == nil { i.label = i.text ?? i.name; i.text = nil; i.name = nil }
        default: break
        }
        if let badDate { return (changing ? i : nil, "“\(badDate)” isn’t a date. Write it like 2027-03-14.") }
        return check(i, changing: changing)
    }

    private static func row(_ v: JSONValue) -> WidgetRow? {
        if let t = words(v) {
            var s = t, done = false
            for (mark, d) in [("[x] ", true), ("[X] ", true), ("[ ] ", false), ("- ", false), ("• ", false)] where s.hasPrefix(mark) {
                s = String(s.dropFirst(mark.count)); done = done || d
            }
            return WidgetRow(text: s, done: done)
        }
        guard let t = field(v, "text", "title", "name", "label", "task", "item") else { return nil }
        return WidgetRow(text: t, detail: field(v, "detail", "value", "note"),
                         done: v["done"]?.boolValue ?? v["checked"]?.boolValue ?? v["completed"]?.boolValue ?? false)
    }

    /// The type a model forgot to write, from the fields it did.
    private static func guess(_ v: JSONValue) -> WidgetItem.Kind? {
        if v["url"] != nil { return v["find"] != nil || v["label"] != nil ? .web : .button }
        if v["date"] != nil || v["until"] != nil { return .countdown }
        if v["place"] != nil || v["city"] != nil { return .weather }
        if v["values"] != nil { return .chart }
        if v["rows"] != nil { return .list }
        if v["value"] != nil || v["number"] != nil { return v["total"] != nil || v["max"] != nil ? .progress : .number }
        if v["text"] != nil || v["title"] != nil { return .text }
        return nil
    }

    /// Whether the item has what it can't do without.
    private static func check(_ i: WidgetItem, changing: Bool) -> (WidgetItem?, String?) {
        if changing { return (i, nil) }
        func missing(_ s: String) -> (WidgetItem?, String?) { (nil, "\(i.kind.rawValue) needs \(s).") }
        switch i.kind {
        case .text where i.text == nil: return missing("text")
        case .number where i.value == nil: return missing("a value")
        case .progress where i.value == nil, .ring where i.value == nil && i.date == nil: return missing("a value")
        case .chart where i.values == nil: return missing("values")
        case .list where i.rows == nil: return missing("items")
        case .countdown where i.date == nil: return missing("a date like 2027-03-14")
        case .timer where i.date == nil: return missing("minutes")
        case .web where !isLink(i.url): return missing("a url that starts with https://")
        case .image where !isLink(i.url): return missing("a url that starts with https://")
        case .row where i.items == nil, .column where i.items == nil: return missing("items")
        case .symbol where i.name == nil: return missing("a name")
        case .button where i.text == nil: return missing("text")
        default: return (i, nil)
        }
    }

    static func isLink(_ s: String?) -> Bool {
        guard let s, let u = URL(string: s), let h = u.host, !h.isEmpty else { return false }
        return u.scheme == "https" || u.scheme == "http"
    }
}

// MARK: - changing a widget

public enum WidgetEditor {
    public enum Action: String, Sendable { case read, new, add, change, remove, replace, undo }

    public struct Outcome: Sendable {
        public var doc: WidgetDoc
        public var changed: Bool
        /// what couldn't be done, for the model to put right
        public var problems: [String]
        public init(doc: WidgetDoc, changed: Bool, problems: [String] = []) {
            self.doc = doc; self.changed = changed; self.problems = problems
        }
    }

    public static func action(_ args: JSONValue) -> Action {
        switch args["action"]?.stringValue?.lowercased() {
        case "read", "get", "show", "list": return .read
        case "new", "create", "make": return .new
        case "add", "insert", "append": return .add
        case "change", "edit", "update", "set", "modify": return .change
        case "remove", "delete": return .remove
        case "replace", "rewrite": return .replace
        case "undo", "revert", "back": return .undo
        default: return args["items"] == nil && args["item"] == nil && args["type"] == nil ? (props(args) ? .change : .read) : .change
        }
    }

    private static func props(_ a: JSONValue) -> Bool { a["name"] != nil || a["size"] != nil || a["background"] != nil }

    /// Everything but `undo` (whoever keeps the widget keeps its past).
    public static func apply(_ args: JSONValue, to old: WidgetDoc, now: Date = Date()) -> Outcome {
        var doc = old
        var problems: [String] = []
        let act = action(args)
        guard act != .read, act != .undo else { return Outcome(doc: old, changed: false, problems: []) }

        var raw = WidgetParse.list(args["items"] ?? args["item"] ?? args["blocks"])
        // the item's fields written straight into the call: then name and size are the item's,
        // unless the whole widget is being written
        let direct = raw.isEmpty && args["type"]?.stringValue != nil && act != .remove
        let whole = act == .new || act == .replace
        if direct {
            var o = args.objectValue ?? [:]
            for k in ["action", "widget", "background"] + (whole ? ["size", "name"] : []) { o[k] = nil }
            raw = [.object(o)]
        }

        switch act {
        case .new, .replace:
            let read = raw.map { WidgetParse.item($0, now: now) }
            problems += read.compactMap(\.1)
            let items = read.compactMap(\.0)
            if !items.isEmpty { doc.items = merged(items) }
            else if problems.isEmpty, !props(args) { problems.append("Give the widget items.") }
        case .add:
            let top = args["position"]?.stringValue?.lowercased() == "top" || args["position"]?.intValue == 0
            var at = 0
            for r in raw {
                let (i, p) = WidgetParse.item(r, now: now)
                if let p { problems.append(p) }
                guard let i else { continue }
                if i.isSingle, let k = doc.items.firstIndex(where: { $0.kind == i.kind }) { doc.items[k] = merge(i, into: doc.items[k]) }
                else if top { doc.items.insert(i, at: min(at, doc.items.count)); at += 1 }
                else if i.kind == .weather, let first = doc.items.first, WidgetFit.sitsBeside([first, i]) { doc.items.insert(i, at: 1) }
                else { doc.items.append(i) }
            }
        case .change:
            for r in raw {
                let (i, p) = WidgetParse.item(r, changing: true, now: now)
                if let p { problems.append(p) }
                guard let i else { continue }
                if let path = find(i, in: doc.items) {
                    update(&doc.items, path) { $0 = merge(i, into: $0) }
                } else {
                    let (whole, q) = WidgetParse.item(r, now: now)
                    if let whole { doc.items.append(whole) } else if let q, q != p { problems.append(q) }
                }
            }
        case .remove:
            var targets = raw.compactMap { v -> (WidgetItem.Kind?, String?) in
                if let s = v.stringValue { return (WidgetParse.kind(s), s) }
                return (WidgetParse.kind(WidgetParse.field(v, "type", "kind")), WidgetParse.field(v, "text", "label", "name", "place", "title"))
            }
            if let t = args["type"]?.stringValue { targets.append((WidgetParse.kind(t), WidgetParse.field(args, "text", "label", "place") ?? t)) }
            if targets.isEmpty { problems.append("Say which type to remove.") }
            for (kind, words) in targets where !remove(kind, words, from: &doc.items) {
                problems.append("There’s no \(words ?? kind?.rawValue ?? "such item") in it. It has: \(list(doc.items)).")
            }
        case .read, .undo: break
        }

        if !direct || whole {
            if act != .remove || args["type"] == nil, let n = WidgetParse.words(args["name"]) { doc.name = String(n.prefix(40)) }
            if let z = WidgetSize.parse(args["size"]?.stringValue) { doc.size = z }
            else if args["size"]?.stringValue?.lowercased() == "auto" { doc.size = nil }
        }
        if let b = WidgetParse.words(args["background"]) {
            if let known = WidgetColour.named(b) { doc.background = known } else { problems.append("Backgrounds: \(WidgetColour.names.joined(separator: ", ")) or a #colour.") }
        }
        if doc.items.count > 12 { doc.items = Array(doc.items.prefix(12)) }
        let same = doc == old
        if !same { doc.changed = now }
        return Outcome(doc: doc, changed: !same, problems: problems)
    }

    /// Two of a kind that a widget only has one of become one.
    private static func merged(_ items: [WidgetItem]) -> [WidgetItem] {
        items.reduce(into: []) { out, i in
            if i.isSingle, let k = out.firstIndex(where: { $0.kind == i.kind }) { out[k] = merge(i, into: out[k]) } else { out.append(i) }
        }
    }

    /// The fields the change gives win; the rest stay.
    static func merge(_ new: WidgetItem, into old: WidgetItem) -> WidgetItem {
        var o = old
        o.text = new.text ?? o.text; o.label = new.label ?? o.label; o.value = new.value ?? o.value; o.total = new.total ?? o.total
        o.date = new.date ?? o.date; o.place = new.place ?? o.place; o.name = new.name ?? o.name; o.url = new.url ?? o.url
        o.find = new.find ?? o.find; o.unit = new.unit ?? o.unit; o.values = new.values ?? o.values; o.items = new.items ?? o.items
        o.count = new.count ?? o.count; o.big = new.big ?? o.big; o.color = new.color ?? o.color; o.open = new.open ?? o.open
        if let rows = new.rows {
            // lines that stay keep their tick
            o.rows = rows.map { r in
                guard let was = old.rows?.first(where: { $0.text.lowercased() == r.text.lowercased() }) else { return r }
                return WidgetRow(id: was.id, text: r.text, detail: r.detail ?? was.detail, done: r.done || was.done)
            }
        }
        return o
    }

    /// The item a change is about: the same type, and the same words when there are several.
    private static func find(_ i: WidgetItem, in items: [WidgetItem]) -> [Int]? {
        var all: [([Int], WidgetItem)] = []
        func walk(_ list: [WidgetItem], _ path: [Int]) {
            for (k, x) in list.enumerated() {
                if x.kind == i.kind { all.append((path + [k], x)) }
                walk(x.items ?? [], path + [k])
            }
        }
        walk(items, [])
        if all.count > 1 {
            func same(_ a: String?, _ b: String?) -> Bool { a != nil && a?.lowercased() == b?.lowercased() }
            if let hit = all.first(where: { same(i.label, $0.1.label) || same(i.text, $0.1.text) || same(i.place, $0.1.place) || same(i.name, $0.1.name) || same(i.url, $0.1.url) }) {
                return hit.0
            }
        }
        return all.first?.0
    }

    private static func update(_ items: inout [WidgetItem], _ path: [Int], _ change: (inout WidgetItem) -> Void) {
        guard let k = path.first, items.indices.contains(k) else { return }
        if path.count == 1 { change(&items[k]); return }
        var inner = items[k].items ?? []
        update(&inner, Array(path.dropFirst()), change)
        items[k].items = inner
    }

    private static func remove(_ kind: WidgetItem.Kind?, _ words: String?, from items: inout [WidgetItem]) -> Bool {
        func has(_ i: WidgetItem, _ w: String) -> Bool {
            [i.text, i.label, i.place, i.name, i.value].contains { $0?.lowercased().contains(w) == true }
        }
        let w = words?.lowercased()
        if let w, let k = items.firstIndex(where: { (kind == nil || $0.kind == kind) && has($0, w) }) { items.remove(at: k); return true }
        if let kind, let k = items.firstIndex(where: { $0.kind == kind }) { items.remove(at: k); return true }
        for k in items.indices {
            if let w, let r = items[k].rows?.firstIndex(where: { $0.text.lowercased().contains(w) }) {   // a line of a list
                items[k].rows?.remove(at: r)
                if items[k].rows?.isEmpty == true { items.remove(at: k) }
                return true
            }
            if var inner = items[k].items, remove(kind, words, from: &inner) {
                if inner.isEmpty { items.remove(at: k) } else { items[k].items = inner }
                return true
            }
        }
        return false
    }

    /// A change written out in a reply, from a model that can't call tools: the first JSON
    /// object in it that has something to do with a widget.
    public static func call(in reply: String) -> JSONValue? {
        let c = Array(reply)
        var i = 0
        while let start = c[i...].firstIndex(of: "{") {
            var depth = 0, quoted = false, escaped = false, end: Int?
            for k in start..<c.count {
                if escaped { escaped = false; continue }
                if c[k] == "\\" { escaped = quoted; continue }
                if c[k] == "\"" { quoted.toggle(); continue }
                if quoted { continue }
                if c[k] == "{" { depth += 1 } else if c[k] == "}" { depth -= 1; if depth == 0 { end = k; break } }
            }
            guard let end else { return nil }
            if let v = JSONValue.parse(String(c[start...end])) {
                let inner = v["arguments"] ?? v["widget_edit"] ?? v
                if ["items", "item", "action", "type", "size", "background"].contains(where: { inner[$0] != nil }) { return inner }
            }
            i = end + 1
            if i >= c.count { break }
        }
        return nil
    }

    // MARK: telling the model what's there

    static func list(_ items: [WidgetItem]) -> String { items.isEmpty ? "nothing yet" : items.map(describe).joined(separator: "; ") }

    static func describe(_ i: WidgetItem) -> String {
        var parts = [i.kind.rawValue]
        if let t = i.text { parts.append("“\(t.prefix(60))”") }
        if let l = i.label { parts.append("“\(l.prefix(60))”") }
        if let v = i.value { parts.append(v + (i.total.map { " of \(WidgetNumber.short($0))" } ?? "")) }
        if let p = i.place ?? i.name { parts.append(p) }
        if let d = i.date { parts.append(WidgetDates.write(d)) }
        if let u = i.url { parts.append(u) }
        if let r = i.rows { parts.append("(" + r.map { ($0.done ? "[x] " : "") + $0.text }.joined(separator: ", ") + ")") }
        if let inner = i.items { parts.append("(" + list(inner) + ")") }
        if i.big == true { parts.append("big") }
        return parts.joined(separator: " ")
    }

    /// “My day”, large: event; weather Sydney; countdown “Kyoto” 2027-03-14
    public static func describe(_ d: WidgetDoc) -> String { "“\(d.name)”, \(d.shownSize.rawValue): \(list(d.items))" }
}

// MARK: - colours

public enum WidgetColour {
    /// name → the colour, and the second one its light runs into
    static let glows: [String: (UInt32, UInt32)] = [
        "teal": (0x2ED3C6, 0x2E6BFF), "blue": (0x2E6BFF, 0x7CC4FF), "green": (0x5BE38A, 0x12A89C), "gold": (0xFFC24D, 0xFF7A3D),
        "coral": (0xFF8A5C, 0xFF4FA3), "red": (0xFF5A5A, 0xFF7A4D), "silver": (0xA9AEBD, 0x666D80),
    ]
    public static let names = ["auto", "dark", "light", "teal", "blue", "green", "gold", "coral", "red", "silver"]
    private static let aliases = ["black": "dark", "night": "dark", "white": "light", "paper": "light", "default": "auto", "none": "auto",
                                  "yellow": "gold", "orange": "gold", "amber": "gold", "pink": "coral", "gray": "silver", "grey": "silver",
                                  "cyan": "teal", "turquoise": "teal", "navy": "blue"]

    /// A background as it's kept: one of `names`, or "#rrggbb".
    public static func named(_ s: String) -> String? {
        let t = s.lowercased().trimmingCharacters(in: .whitespaces)
        if names.contains(t) { return t }
        if let a = aliases[t] { return a }
        return hex(t).map { "#" + String(format: "%06x", $0) }
    }

    public static func hex(_ s: String) -> UInt32? {
        var t = s.lowercased()
        guard t.hasPrefix("#") else { return nil }
        t.removeFirst()
        if t.count == 3 { t = t.map { "\($0)\($0)" }.joined() }
        return t.count == 6 ? UInt32(t, radix: 16) : nil
    }

    /// The one or two colours a name stands for.
    public static func pair(_ s: String?) -> (UInt32, UInt32)? {
        guard let s, let n = named(s) else { return nil }
        if let g = glows[n] { return g }
        return hex(n).map { ($0, $0) }
    }

    /// Light enough that text on it has to be dark.
    public static func isPale(_ rgb: UInt32) -> Bool {
        let r = Double((rgb >> 16) & 0xFF), g = Double((rgb >> 8) & 0xFF), b = Double(rgb & 0xFF)
        return (0.299 * r + 0.587 * g + 0.114 * b) > 150
    }
}

// MARK: - dates

public enum WidgetDates {
    /// "2027-03-14", "2027-03-14 18:30", "14 March", "Mar 14, 2027", "12-25", "tomorrow", "Friday".
    /// Without a year it's the next time that day comes round.
    public static func parse(_ s: String, now: Date = Date(), calendar cal: Calendar = .current) -> Date? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: #"(\d)(st|nd|rd|th)\b"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let low = t.lowercased(), today = cal.startOfDay(for: now)
        switch low {
        case "": return nil
        case "today": return today
        case "tomorrow": return cal.date(byAdding: .day, value: 1, to: today)
        case "christmas": return next(12, 25, now, cal)
        case "new year", "new years", "new year's day": return next(1, 1, now, cal)
        default: break
        }
        if let k = weekdays.firstIndex(where: { low == $0 || low == "next \($0)" || low == String($0.prefix(3)) }) {
            var c = DateComponents(); c.weekday = k + 1
            return cal.nextDate(after: now, matching: c, matchingPolicy: .nextTime).map { cal.startOfDay(for: $0) }
        }
        if t.contains("T"), let d = ISO8601DateFormatter().date(from: t) { return d }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = cal; f.timeZone = cal.timeZone; f.isLenient = false
        for fmt in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd", "yyyy/MM/dd",
                    "d MMMM yyyy HH:mm", "d MMMM yyyy", "MMMM d yyyy HH:mm", "MMMM d yyyy", "d MMM yyyy", "MMM d yyyy"] {
            f.dateFormat = fmt
            if let d = f.date(from: t), cal.component(.year, from: d) > 1000 { return d }
        }
        for fmt in ["d MMMM", "MMMM d", "d MMM", "MMM d", "MM-dd", "--MM-dd"] {
            f.dateFormat = fmt
            if let d = f.date(from: t) { return next(cal.component(.month, from: d), cal.component(.day, from: d), now, cal) }
        }
        if t.count >= 4, t.count <= 5 || low.hasSuffix("am") || low.hasSuffix("pm") {   // a time: its next one
            for fmt in ["HH:mm", "h:mm a", "h:mma", "ha", "h a"] {
                f.dateFormat = fmt
                if let d = f.date(from: t.uppercased()) {
                    let c = cal.dateComponents([.hour, .minute], from: d)
                    return cal.nextDate(after: now, matching: c, matchingPolicy: .nextTime)
                }
            }
        }
        return nil
    }

    private static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

    private static func next(_ month: Int, _ day: Int, _ now: Date, _ cal: Calendar) -> Date? {
        var c = DateComponents(); c.month = month; c.day = day; c.hour = 0; c.minute = 0
        let today = cal.startOfDay(for: now)
        return cal.nextDate(after: today.addingTimeInterval(-1), matching: c, matchingPolicy: .nextTime)
    }

    static func write(_ d: Date, calendar cal: Calendar = .current) -> String {
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: d)
        let day = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        return (c.hour ?? 0) == 0 && (c.minute ?? 0) == 0 ? day : day + String(format: " %02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// Whole days from today to that day.
    public static func days(to d: Date, from now: Date = Date(), calendar cal: Calendar = .current) -> Int {
        cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: d)).day ?? 0
    }

    /// The number and the words of a countdown: ("12", "days to Kyoto").
    public static func countdown(_ i: WidgetItem, now: Date = Date(), calendar cal: Calendar = .current) -> (number: String, words: String) {
        guard let d = i.date else { return ("–", i.label ?? "") }
        let n = days(to: d, from: now, calendar: cal)
        let l = i.label?.trimmingCharacters(in: .whitespaces) ?? ""
        // a label that already says it: "days to Kyoto", "sleeps till Christmas"
        let says = l.lowercased().split(separator: " ").contains { ["to", "until", "till", "left", "since", "days", "sleeps"].contains($0) }
        let unit = abs(n) == 1 ? "day" : "days"
        if says {
            let fixed = abs(n) == 1 && l.lowercased().hasPrefix("days ") ? "day " + l.dropFirst(5) : l
            let named = ["days", "day", "sleeps", "sleep"].contains { l.lowercased().hasPrefix($0) }
            return ("\(abs(n))", named ? String(fixed) : "\(unit) \(l)")
        }
        if n < 0 { return ("\(-n)", l.isEmpty ? "\(unit) ago" : "\(unit) since \(l)") }
        return ("\(n)", l.isEmpty ? unit : "\(unit) to \(l)")
    }
}

// MARK: - numbers

public enum WidgetNumber {
    /// The first number in some words: "$1,299.00" → 1299.
    public static func parse(_ s: String) -> Double? {
        guard let r = s.range(of: #"-?\d[\d,]*(\.\d+)?"#, options: .regularExpression) else { return nil }
        return Double(s[r].replacingOccurrences(of: ",", with: ""))
    }

    /// 1299 → "1,299", 6.5 → "6.5", 0.1234 → "0.1234"
    public static func short(_ v: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US")
        f.numberStyle = .decimal
        f.maximumFractionDigits = abs(v) >= 10_000 ? 0 : (abs(v) >= 1 ? 2 : 4)
        return f.string(from: NSNumber(value: v)) ?? "\(v)"
    }

    /// The number on a page, as written there. `find` is a path into JSON ("data.0.price") or
    /// the words before the number; without it, the first price on the page, or first number.
    public static func pick(_ body: String, find: String?) -> String? {
        let find = find?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = body.first(where: { !$0.isWhitespace }), first == "{" || first == "[", let json = JSONValue.parse(body) {
            if let find, !find.isEmpty, let v = walk(json, find) { return v }
            if let find, !find.isEmpty, let v = search(json, find.lowercased()) { return v }
            return find?.isEmpty ?? true ? firstNumber(json) : nil
        }
        let text = plain(body)
        if let find, !find.isEmpty {
            guard let r = text.range(of: find, options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
            let after = String(text[r.upperBound...].prefix(300))
            return match(price, after.count > 120 ? String(after.prefix(120)) : after) ?? match(number, after)
        }
        return match(price, text) ?? match(number, text)
    }

    private static let price = #"(?:[$€£¥₹₩]|USD ?|EUR ?|GBP ?|JPY ?|A\$|US\$)\s?\d[\d,]*(?:\.\d+)?|\d[\d,]*(?:\.\d+)?\s?(?:€|£|¥|₹|₩|USD|EUR|GBP|JPY)"#
    private static let number = #"-?\d[\d,]*(?:\.\d+)?\s?%?"#

    private static func match(_ pattern: String, _ s: String) -> String? {
        s.range(of: pattern, options: .regularExpression).map { s[$0].trimmingCharacters(in: CharacterSet(charactersIn: " ,")) }
    }

    /// A page's words, without its scripts, styles and tags.
    static func plain(_ html: String) -> String {
        guard html.contains("<") else { return html }
        var t = html
        for p in [#"(?is)<(script|style|noscript|svg|head)\b.*?</\1>"#, #"(?s)<!--.*?-->"#, #"(?s)<[^>]*>"#] {
            t = t.replacingOccurrences(of: p, with: " ", options: .regularExpression)
        }
        for (a, b) in [("&nbsp;", " "), ("&#160;", " "), ("&amp;", "&"), ("&pound;", "£"), ("&euro;", "€"), ("&yen;", "¥"), ("&#36;", "$"), ("&dollar;", "$")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private static func words(_ v: JSONValue) -> String? {
        switch v {
        case .string(let s): return s.count <= 40 ? s : match(number, s)
        case .number(let n): return short(n)
        default: return nil
        }
    }

    private static func walk(_ v: JSONValue, _ path: String) -> String? {
        var at = v
        for p in path.replacingOccurrences(of: "$.", with: "").split(whereSeparator: { ".[]/".contains($0) }) {
            if let k = Int(p), let x = at[k] { at = x } else if let x = at[String(p)] { at = x } else { return nil }
        }
        return words(at)
    }

    /// The first field with that name, wherever it is.
    private static func search(_ v: JSONValue, _ key: String) -> String? {
        switch v {
        case .object(let o):
            for (k, x) in o.sorted(by: { $0.key < $1.key }) where k.lowercased() == key { if let w = words(x) { return w } }
            for (_, x) in o.sorted(by: { $0.key < $1.key }) { if let w = search(x, key) { return w } }
        case .array(let a): for x in a { if let w = search(x, key) { return w } }
        default: break
        }
        return nil
    }

    private static func firstNumber(_ v: JSONValue) -> String? {
        switch v {
        case .number(let n): return short(n)
        case .object(let o): for (_, x) in o.sorted(by: { $0.key < $1.key }) { if let w = firstNumber(x) { return w } }
        case .array(let a): for x in a { if let w = firstNumber(x) { return w } }
        default: break
        }
        return nil
    }

    /// A page's number joined to what it was before: the line of past numbers, and "was $740".
    public static func remember(_ found: String, label: String?, after old: WidgetValue?, now: Date = Date()) -> WidgetValue {
        var v = WidgetValue(text: found, title: label, fetched: now)
        var past = old?.values ?? []
        if let n = parse(found) {
            let last = past.last
            if last != n || past.isEmpty { past.append(n) }
            v.values = Array(past.suffix(40))
            if let last, last != n, let was = old?.text { v.detail = "was \(was)" } else { v.detail = old?.detail }
        } else { v.values = past.isEmpty ? nil : past }
        return v
    }
}

// MARK: - weather (open-meteo.com: free, no key, no account)

public enum WidgetWeather {
    public static func placeURL(_ place: String) -> URL? {
        var c = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        c?.queryItems = [URLQueryItem(name: "name", value: place.components(separatedBy: ",").first ?? place), URLQueryItem(name: "count", value: "1")]
        return c?.url
    }

    /// The place's coordinates, to about a kilometre.
    public static func place(_ json: JSONValue) -> (lat: Double, lon: Double, name: String)? {
        guard let r = json["results"]?[0], let lat = r["latitude"]?.doubleValue, let lon = r["longitude"]?.doubleValue else { return nil }
        return ((lat * 100).rounded() / 100, (lon * 100).rounded() / 100, r["name"]?.stringValue ?? "")
    }

    public static func url(lat: Double, lon: Double, fahrenheit: Bool) -> URL? {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        c?.queryItems = [URLQueryItem(name: "latitude", value: "\(lat)"), URLQueryItem(name: "longitude", value: "\(lon)"),
                         URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
                         URLQueryItem(name: "daily", value: "temperature_2m_max,temperature_2m_min,weather_code"),
                         URLQueryItem(name: "forecast_days", value: "1"), URLQueryItem(name: "timezone", value: "auto"),
                         URLQueryItem(name: "temperature_unit", value: fahrenheit ? "fahrenheit" : "celsius")]
        return c?.url
    }

    public static func value(_ json: JSONValue, place: String, now: Date = Date()) -> WidgetValue? {
        guard let now_ = json["current"], let t = now_["temperature_2m"]?.doubleValue else { return nil }
        let sky = sky(now_["weather_code"]?.intValue ?? 0, day: now_["is_day"]?.intValue != 0)
        var v = WidgetValue(text: degrees(t), title: place, detail: sky.words, symbol: sky.symbol, fetched: now)
        if let hi = json["daily"]?["temperature_2m_max"]?[0]?.doubleValue, let lo = json["daily"]?["temperature_2m_min"]?[0]?.doubleValue {
            v.detail = "\(sky.words), \(degrees(lo)) to \(degrees(hi))"
        }
        return v
    }

    static func degrees(_ t: Double) -> String { "\(Int(t.rounded()))°" }

    /// WMO weather codes as an SF Symbol and a word.
    static func sky(_ code: Int, day: Bool) -> (symbol: String, words: String) {
        switch code {
        case 0: return (day ? "sun.max" : "moon.stars", "Clear")
        case 1, 2: return (day ? "cloud.sun" : "cloud.moon", "Some cloud")
        case 3: return ("cloud", "Cloudy")
        case 45, 48: return ("cloud.fog", "Fog")
        case 51...57: return ("cloud.drizzle", "Drizzle")
        case 61...67, 80...82: return ("cloud.rain", "Rain")
        case 71...77, 85, 86: return ("cloud.snow", "Snow")
        case 95...99: return ("cloud.bolt.rain", "Storms")
        default: return ("cloud", "Cloudy")
        }
    }
}

// MARK: - links

/// `flashmoe://…` links in widgets, and what they open.
public enum WidgetLink: Hashable, Sendable {
    case widget(UUID)
    case chat(UUID)
    /// ask, voice, spending, models, research, report, tonight, pc, create
    case page(String)
    case web(URL)
    /// asks iOS for the calendar or reminders
    case allow(String)

    public static let scheme = "flashmoe"

    public var url: URL {
        switch self {
        case .widget(let id): return URL(string: "\(Self.scheme)://widget/\(id.uuidString)")!
        case .chat(let id): return URL(string: "\(Self.scheme)://open/chat/\(id.uuidString)")!
        case .page(let p): return URL(string: "\(Self.scheme)://open/\(p.filter { $0.isLetter && $0.isASCII })")!
        case .allow(let k): return URL(string: "\(Self.scheme)://allow/\(k.filter { $0.isLetter && $0.isASCII })")!
        case .web(let u):
            var c = URLComponents()
            c.scheme = Self.scheme; c.host = "web"; c.queryItems = [URLQueryItem(name: "u", value: u.absoluteString)]
            return c.url ?? URL(string: "\(Self.scheme)://open/ask")!
        }
    }

    public init?(_ url: URL) {
        guard url.scheme == Self.scheme else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        switch url.host {
        case "widget": guard let s = parts.first, let id = UUID(uuidString: s) else { return nil }; self = .widget(id)
        case "open":
            guard let p = parts.first else { return nil }
            if p == "chat", parts.count > 1 { guard let id = UUID(uuidString: parts[1]) else { return nil }; self = .chat(id) } else { self = .page(parts.joined()) }
        case "allow": guard let k = parts.first else { return nil }; self = .allow(k)
        case "web":
            guard let s = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "u" })?.value,
                  WidgetParse.isLink(s), let u = URL(string: s) else { return nil }
            self = .web(u)
        default: return nil
        }
    }

    /// What a model or the app wrote for a tap: a page of the app, or a web address.
    public init?(words: String?) {
        guard let w = words?.trimmingCharacters(in: .whitespaces), !w.isEmpty else { return nil }
        if WidgetParse.isLink(w), let u = URL(string: w) { self = .web(u); return }
        if let u = URL(string: w), let l = WidgetLink(u) { self = l; return }
        if let id = UUID(uuidString: w) { self = .chat(id); return }
        let k = w.lowercased().filter { $0.isLetter }
        let pages = ["ask": "ask", "chat": "ask", "newchat": "ask", "voice": "voice", "talk": "voice", "spending": "spending", "models": "models",
                     "report": "tonight", "tonight": "tonight", "research": "tonight", "create": "create", "files": "files", "chats": "chats",
                     "browser": "browser", "settings": "settings", "pc": "chats", "next": "chats", "camera": "camera", "companions": "companions",
                     "journal": "journal", "journalwrite": "journalwrite", "write": "journalwrite", "learn": "learn"]
        guard let p = pages[k] else { return nil }
        self = .page(p)
    }

    /// Where a tap on an item goes; nil leaves it to the widget.
    public static func of(_ i: WidgetItem, _ v: WidgetValue?) -> WidgetLink? {
        if v?.needs != nil { return .allow(i.kind == .reminders ? "reminders" : "calendar") }
        if let l = WidgetLink(words: i.open ?? v?.open) { return l }
        switch i.kind {
        case .web: return i.url.flatMap(URL.init(string:)).map { .web($0) }
        case .ask: return .page("ask")
        case .spending: return .page("spending")
        case .download: return .page("models")
        case .report: return .page("tonight")
        case .next: return .page("chats")
        case .journal: return .page("journalwrite")
        case .companion: return .page("companions")
        default: return nil
        }
    }
}

// MARK: - what comes with the app

public enum WidgetStarters {
    private static func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "57A27E25-0000-4000-8000-%012d", n))! }

    /// Ready to put on the Home Screen from the first launch.
    public static let all: [WidgetDoc] = [
        WidgetDoc(id: id(1), name: "Ask", size: .medium, items: [WidgetItem(.resume), WidgetItem(.ask)], open: "ask", changed: .distantPast),
        WidgetDoc(id: id(6), name: "Next", size: .medium, items: [WidgetItem(.next)], open: "chats", changed: .distantPast),
        WidgetDoc(id: id(7), name: "Journal", size: .small, items: [WidgetItem(.journal)], changed: .distantPast),
        WidgetDoc(id: id(8), name: "Companion", size: .small, items: [WidgetItem(.companion)], changed: .distantPast),
        WidgetDoc(id: id(2), name: "Today", size: .medium, items: [WidgetItem(.event), WidgetItem(.weather)], changed: .distantPast),
        WidgetDoc(id: id(3), name: "Spending", items: [WidgetItem(.spending)], changed: .distantPast),
        WidgetDoc(id: id(4), name: "Download", items: [WidgetItem(.download)], changed: .distantPast),
        WidgetDoc(id: id(5), name: "Report", size: .medium, items: [WidgetItem(.report)], changed: .distantPast),
    ]

    /// Goes up when more of them come with the app.
    public static let version = 2

    /// The saved widgets, with the ones that came with the app after they were saved. One that was
    /// deleted since stays away.
    public static func adding(to docs: [WidgetDoc], savedWith v: Int?) -> [WidgetDoc] {
        guard (v ?? 1) < version else { return docs }
        let new = Set([6, 7, 8].map(id))
        return docs + all.filter { s in new.contains(s.id) && !docs.contains { $0.id == s.id } }
    }
}
