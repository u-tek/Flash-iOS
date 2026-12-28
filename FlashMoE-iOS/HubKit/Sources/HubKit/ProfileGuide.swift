/*
 * ProfileGuide.swift — what a model is told so it can change the app (AppProfile), and how its
 * answer is read when it can't call tools. A model on the phone gets only the parts of the guide
 * that what was asked is about: the whole of it is a lot to read.
 */

import Foundation

public enum ProfileGuide {
    public enum Part: String, CaseIterable, Sendable { case look, home, places, chat, buttons, pages, data, tools, rules, phrases }

    /// The parts a request is about, by its words. Nothing in particular: how it looks, and Home.
    public static func parts(for asked: String, having p: AppProfile? = nil) -> Set<Part> {
        let t = " " + asked.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") + " "
        func says(_ words: [String]) -> Bool { words.contains { t.contains(" \($0)") } }
        var out: Set<Part> = []
        if says(["colo", "dark", "light", "theme", "look", "style", "font", "serif", "letter", "round", "corner", "square", "spac", "tight", "background", "gradient", "glow", "glass", "motion", "anim", "bounc", "calm", "minimal", "retro",
                 "terminal", "paper", "neon", "pastel", "warm", "cold", "cosy", "cozy", "feel", "vibe", "black", "white", "red ", "green", "blue", "pink", "orange", "yellow", "purple", "brown", "gold", "bigger", "smaller", "contrast"]) { out.insert(.look) }
        if says(["home", "start", "greet", "hello", "clock", "first screen", "front page", "open with", "opens with", "widget", "dashboard"]) { out.insert(.home) }
        if says(["hide", "remove", "rename", "call the", "order", "menu", "move the", "tab", "journal", "companions", "browser", "tonight", "files"]) { out.insert(.places) }
        if says(["answer", "reply", "replies", "talk", "speak like", "tone", "short", "always", "never", "instruction", "model", "personality", "be more", "be less"]) { out.insert(.chat) }
        if says(["button", "one tap", "tap to", "shortcut"]) { out.insert(.buttons) }
        if says(["page", "tracker", "track ", "tracking", "log ", "app for", "game", "list of", "timer", "board", "calculator", "planner", "habit", "budget", "counter", "tool for", "screen for", "keep track", "dashboard", "quiz", "calendar", "chart"]) { out.insert(.pages) }
        if says(["tool", "ability", "able to", "so you can", "teach the", "api"]) { out.insert(.tools) }
        if says(["every day", "every morning", "every night", "every evening", "when i open", "when the app", "at night", "each time", "whenever", "o clock", "automatic"]) || t.range(of: #" \d{1,2} (\d\d )?(am|pm) "#, options: .regularExpression) != nil { out.insert(.rules) }
        if says(["when i say", "phrase", "command"]) { out.insert(.phrases) }
        // the user's own things, on a page or in a script
        if says(["my calendar", "calendar", "my week", "my day", "agenda", "event", "meeting", "remind", "to do", "todo", "my chats", "my files", "a file", "recording", "my pictures", "my songs", "spend", "spent", "cost", "journal", "mood", "sleep"]),
           !out.isDisjoint(with: [.pages, .buttons, .tools, .rules, .home]) || p?.pages.isEmpty == false {
            out.insert(.data)
            if out.isDisjoint(with: [.buttons, .tools, .rules]) { out.insert(.pages) }
        }
        if out.isEmpty || out == [.places] { out.formUnion([.look, .home]) }
        // what's there already may be what it's about
        if let p { if !p.pages.isEmpty, says(p.pages.map { $0.title.lowercased() }) { out.insert(.pages) }; if !p.buttons.isEmpty, says(["it ", "that "]) { out.insert(.buttons) } }
        return out
    }

    public static func text(_ parts: Set<Part> = Set(Part.allCases)) -> String {
        var s = """
        The app is changed with a JSON object that holds only what's different. A value replaces what's there, null takes it out.
        name, about (one short line), symbol (an SF Symbol).
        """
        for p in Part.allCases where parts.contains(p) { s += "\n" + words(p) }
        s += "\nwishes: a list of what was asked for and can't be done with any of this (it needs a new version of the app). Be honest: put it there rather than pretend."
        return s
    }

    private static func words(_ p: Part) -> String {
        switch p {
        case .look: return """
            look: {scheme: "light"|"dark"|"auto", colors: {background, card, panel (sheets), text, quiet (smaller text), accent (main buttons, switches), onAccent, line, fill, good, warn, danger}, \
            glow: [two colours] (the light behind the ask box), states: {thinking|writing|reading|loading|voice|error|image|research: [two colours]}, light: false (no glow), \
            font: "standard"|"rounded"|"serif"|"mono"|a font iOS has ("Avenir Next", "Georgia", "Futura", "Didot", "Courier New", "American Typewriter", "Chalkboard SE", "Copperplate"), \
            weight: "thin"|"light"|"regular"|"medium"|"bold", size: 0.85-1.4, corners: 0 (square) to 2 (very round), space: 0.7 (tight) to 1.5 (airy), motion: "still"|"calm"|"normal"|"lively"|"bouncy", glass: "clear"|"normal"|"solid", \
            backdrop: {kind: "plain"|"gradient"|"glow"|"dots"|"grid"|"lines"|"stars"|"waves"|"paper"|"picture", colors: […], angle, strength: 0-1, picture: what's on it, or \"attached\" for the photo they sent}, messages: "title"|"bubble"|"outline"|"plain"}
            A colour is "#RRGGBB", or {"light": …, "dark": …} so both modes suit it. Pick a small set that belongs together: a background, a card a little apart from it, text, one accent. Other shades are mixed from these, and faint text is made readable.
            """
        case .home: return """
            home: {greeting: text ({hello}, {day}, {date} and {time} are filled in; "" for none), show: a list in order of "greeting", "clock", "waiting" (chats that wait), "tiles" (suggestions), "places", "buttons", "text:…", "page:<id>" (a page of yours as a card), \
            align: "top"|"middle"|"bottom", start: the place or page the app opens on, mode: what the ask box does first ("search"|"chat"|"research"|"image"), hint: the words in the empty ask box}
            """
        case .places: return """
            places: {order: [ids], hide: [ids], names: {id: name}, symbols: {id: SF Symbol}}. Ids: \(AppProfile.placeNames.joined(separator: ", ")), and your pages.
            """
        case .chat: return """
            chat: {instructions: how the AI should answer in every chat, model: a model's name}. settings: {"look.compact": true, "answers.names": …, "model.thinking": "auto"|"off"|"low"|"medium"|"high"}
            """
        case .buttons: return """
            buttons: {id: {title, symbol, on: "answer" (under every answer)|"home"|"ask" (the ask box's + menu), does}}. does is one of: {"ask": a prompt, with {answer} or {text}}, {"open": a place or page}, \
            {"say": ["turn on dark mode"]} (what one would say to the app), {"run": JavaScript that returns text, "then": "show"|"copy"|"chat" (sent; from a rule it waits in the ask box)} (it has answer, text and hub)
            """
        case .pages: return """
            pages: {id: {title, symbol, place: true (among the places), height: as a card on Home}}. A page is one HTML file, sent apart from the JSON. It already looks like the app: plain h1, p, button, input, ul, table are styled, \
            with the CSS variables --bg --card --text --quiet --accent --on-accent --line --fill --radius --gap --font, which follow the profile and dark mode. Use those, not colours of your own. A <section> is a card. As a card on Home the page has html.card and hub.isCard is true: show the short of it there. \
            It's 466 px wide on the folded phone, 455 on one half of it unfolded and up to 951 on both, less as a card: let it stretch, nothing at a fixed width. It has no internet at all: no libraries, web fonts, links, pictures by address or fetch. Draw with HTML, CSS, canvas and SVG; make sounds with AudioContext. \
            Keep what the user enters with hub.storage (await get(key), set(key, value)); pages and tools of the profile share it. \
            What it shows of the user's own, like their calendar or mood, comes from hub.data (part data). \
            Also: await hub.ask(prompt) for the AI (needs "ai" in allow), await hub.tool(name, args) for a tool of the app (needs its name in allow: weather (where the phone is), alarm_list, alarm_set {time, label}, timer_start {duration, label}, translate_text {text, to}), hub.say("open my journal"), hub.chat(text) puts text in the ask box, hub.toast(text). \
            allow: ["ai" and the names of the tools its pages and tools use]; the user is asked. Make it work the first time: start with an empty list and a way to add something, no made-up entries.
            """
        case .data: return """
            The user's own data: await hub.data(kind, options), in a page or a script. The user is asked once for each kind and page; if they say no it throws: catch that and say so where the data would be, never make it up. Nothing has to be in allow. Kinds: \
            calendar {from: "today"|"week"|date, days: 7} → [{title, start, end, allDay, place, calendar}]; reminders → open ones [{title, due, allDay, list}]; journal {days: 30} → the days written on [{day, words, mood: 1-5 or null, numbers: [{name: "Sleep", value: 7, unit: "h"}], did: ["Run"]}], never what was written, and only while the journal is unlocked; \
            recordings → [{id, title, at, seconds, hasText}], with {id} that one with its text; files → [{name, folder, bytes, at}]; chats → [{title, started, at}]; pictures {most: 12} → [{about, at, src}] (src goes in an img); songs → [{title, style, seconds, at}]; spending {days: 30} → {total, days: [{day, usd}], accounts: [{name, usd}], monthlyBudget}. \
            Times are local like "2026-12-28T09:30": new Date(x.start) works. What can be missing is null. Also await hub.file() → {name, text} of a file the user picks, and await hub.remind({title, due, list}) to add a reminder, which asks every time. \
            Read it again when the page opens rather than keeping it. hub.ask with any of it in goes to a model on the phone or the user's PC, by itself.
            """
        case .tools: return """
            tools: {id: {says: what it does and when to use it, takes: {name: what goes in it}, run: JavaScript}} — something new the AI can do in chats. The script gets its values by name and hub (as on pages), may await, and returns text. One that reads calendar, reminders, journal, recordings or files only answers in chats with a model on the phone or the user's PC.
            """
        case .rules: return """
            rules: {id: {when: "opens"|"answer" (one is done)|"page:<id>"|"21:30", days: ["mon", …], does: as for a button}}. At a time it's a notification that does it when it's tapped.
            """
        case .phrases: return """
            phrases: {"focus time": ["turn on dark mode", "think less", "open tonight"]} — a phrase the user says or types, and what the app does.
            """
        }
    }

    // MARK: an answer without tools

    /// The change and the pages in a reply: a JSON object, and HTML after it. `pages` by their id.
    public static func read(_ reply: String) -> (change: JSONValue, pages: [String: String])? {
        var change: JSONValue?, pages: [String: String] = [:], loose: [String] = []
        for (info, code) in fences(reply) {
            let lang = info.lowercased()
            if lang.hasPrefix("html") || code.lowercased().contains("<!doctype html") || code.lowercased().contains("<body") {
                let id = info.dropFirst(min(info.count, 4)).trimmingCharacters(in: CharacterSet(charactersIn: " :=\"'").union(.whitespaces))
                    .replacingOccurrences(of: "id=", with: "").replacingOccurrences(of: "page=", with: "")
                let key = AppProfile.slug(id)
                if key.isEmpty { loose.append(code) } else { pages[key] = code }
            } else if change == nil, let v = PartialJSON.value(code), case .object = v { change = v }
        }
        if change == nil, let a = reply.firstIndex(of: "{") {
            let rest = String(reply[a...])
            if let v = object(rest) { change = v }
        }
        guard let change else { return nil }
        // pages without a name go to the ones that have none, in order
        let named = (change["pages"]?.objectValue ?? change["change"]?["pages"]?.objectValue ?? [:]).keys.sorted().map(AppProfile.slug)
        for id in named where pages[id] == nil && !loose.isEmpty { pages[id] = loose.removeFirst() }
        return (change, pages)
    }

    /// The first whole JSON object in it.
    private static func object(_ s: String) -> JSONValue? {
        var depth = 0, quoted = false, escaped = false
        for (i, c) in zip(s.indices, s) {
            if escaped { escaped = false; continue }
            if quoted { if c == "\\" { escaped = true } else if c == "\"" { quoted = false }; continue }
            if c == "\"" { quoted = true } else if c == "{" { depth += 1 } else if c == "}" {
                depth -= 1
                if depth == 0 { return JSONValue.parse(String(s[...i])).flatMap { if case .object = $0 { return $0 }; return nil } }
            }
        }
        return nil
    }

    private static func fences(_ s: String) -> [(info: String, code: String)] {
        var out: [(String, String)] = [], info: String?, code: [Substring] = []
        for line in s.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") {
                if let i = info { out.append((i, code.joined(separator: "\n"))); info = nil; code = [] }
                else { info = String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces) }
            } else if info != nil { code.append(line) }
        }
        if let info, !code.isEmpty { out.append((info, code.joined(separator: "\n"))) }   // cut off before its end
        return out
    }

    // MARK: in words

    /// What a profile changes, a line for each part of it.
    public static func lines(_ p: AppProfile) -> [(part: String, text: String)] {
        var out: [(String, String)] = []
        var look: [String] = []
        if !p.look.colors.isEmpty { look.append("colours") }
        if let f = p.look.font { look.append(f == "serif" ? "serif type" : f) }
        if let b = p.look.backdrop, b.kind != .plain { look.append("\(b.kind == .picture ? "a picture" : b.kind.rawValue) behind") }
        if p.look.corners != 1 { look.append(p.look.corners < 1 ? "sharper corners" : "rounder corners") }
        if p.look.space != 1 { look.append(p.look.space < 1 ? "tighter" : "roomier") }
        if p.look.motion != .normal { look.append("\(p.look.motion.rawValue) motion") }
        if !p.look.glow.isEmpty { look.append("glow") }
        if !look.isEmpty { out.append(("look", look.joined(separator: ", "))) }
        var home: [String] = []
        if let s = p.home.start { home.append("opens on \(p.title(of: s))") }
        if let n = p.home.show?.count { home.append("\(n) \(n == 1 ? "thing" : "things") on it") }
        if p.home.greeting != nil { home.append("its own greeting") }
        if !home.isEmpty { out.append(("home", home.joined(separator: ", "))) }
        var places = p.places.names.sorted { $0.key < $1.key }.map { "\($0.key.capitalized) is \($0.value)" }
        if !p.places.hide.isEmpty { places.append("without \(p.places.hide.sorted().map(\.capitalized).joined(separator: ", "))") }
        if !places.isEmpty { out.append(("places", places.joined(separator: ", "))) }
        if let i = p.chat.instructions { out.append(("chat", String(i.prefix(90)))) }
        if !p.pages.isEmpty { out.append(("pages", p.pages.map(\.title).joined(separator: ", "))) }
        if !p.buttons.isEmpty { out.append(("buttons", p.buttons.map(\.title).joined(separator: ", "))) }
        if !p.tools.isEmpty { out.append(("tools", p.tools.map { $0.id.replacingOccurrences(of: "_", with: " ") }.joined(separator: ", "))) }
        if !p.rules.isEmpty { out.append(("rules", "\(p.rules.count)")) }
        if !p.phrases.isEmpty { out.append(("phrases", p.phrases.keys.sorted().map { "“\($0)”" }.joined(separator: ", "))) }
        return out
    }
}

extension AppProfile {
    public func title(of place: String) -> String { pages.first { $0.id == place }?.title ?? places.names[place] ?? AppPlace(rawValue: place)?.name ?? place }

    /// The places in the order this profile wants them, its own pages among them.
    public var shownPlaces: [String] {
        let all = AppProfile.placeNames + pages.filter(\.isPlace).map(\.id)
        let first = places.order.filter { all.contains($0) }
        return (first + all.filter { !first.contains($0) }).filter { !places.hide.contains($0) }
    }
}
