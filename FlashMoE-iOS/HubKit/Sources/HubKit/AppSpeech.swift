/*
 * AppSpeech.swift — what's said to the app itself: "turn on dark mode and make the text
 * bigger", "open my journal", "think less until tomorrow". Read without a model, so it's done
 * at once. It says nil to anything it isn't sure of: that's for the model, or it's a question
 * and not a command. Every part of a sentence has to be understood, or none of it is done.
 *
 * Words only, nothing that acts: the app gives it the settings, choices, models and commands of
 * the user's own there are, and does what comes back (AppDesk).
 */

import Foundation

/// A place in the app that's asked for by name.
public enum AppPlace: String, Codable, CaseIterable, Sendable {
    case home, chats, journal, companions, create, learn, songs, tonight, browser, files, recordings, quizzes, offline, exam, settings
    case loose
    case chatPictures = "chat pictures"
    /// the paired PC's screen
    case screen
    /// the side of Create that makes videos, and changes to the app itself on their way to a build
    case videos, changes

    public var name: String {
        switch self {
        case .tonight: "Routines"
        case .offline: "Offline books"
        case .exam: "Test a new model"
        case .loose: "To do"
        case .chatPictures: "Chat pictures"
        case .screen: "PC screen"
        default: rawValue.capitalized
        }
    }

    /// What it was called before: Siri and the models may still hear that.
    public var was: String? {
        switch self {
        case .tonight: "Tonight"
        case .offline: "Offline library"
        case .exam: "Exam"
        case .loose: "Loose ends"
        default: nil
        }
    }

    /// What people call it, without "my" and "the".
    public var names: [String] {
        switch self {
        case .home: ["home", "home page", "start", "start page", "main page"]
        case .chats: ["chats", "chat list", "conversations", "chat history", "history"]
        case .journal: ["journal", "diary"]
        case .companions: ["companions", "characters"]
        case .create: ["create", "create page", "pictures", "picture maker", "image maker", "studio"]
        case .learn: ["learn", "learn page", "teacher", "language teacher", "languages", "language page"]
        case .songs: ["songs", "songs page", "song maker", "music page", "music maker"]
        case .tonight: ["routines", "routines page", "tonight", "tonight page", "night shift", "night jobs"]
        case .browser: ["browser", "web browser"]
        case .files: ["files", "library", "file library"]
        case .recordings: ["recordings", "voice memos"]
        case .quizzes: ["quizzes", "quiz", "quiz page", "quiz questions"]
        case .offline: ["offline books", "offline library", "kiwix library", "offline wikipedia"]
        case .exam: ["test a new model", "exam", "model exam", "exam for models", "exam questions"]
        case .settings: ["settings", "preferences", "options"]
        case .screen: ["pc screen", "pc", "pcs", "pcs s", "pc s", "screen of my pc", "remote desktop"]   // "screen" at the end is left out, like "page"
        case .videos: ["videos", "videos page", "video maker", "video studio"]
        case .changes: ["changes", "changes to app", "changes to the app", "app changes", "wishes", "next build"]
        case .loose: ["to do", "todo", "to dos", "todos", "to do list", "todo list", "loose ends", "loose end", "promises", "list of loose ends", "loose ends list", "things i said id do"]
        case .chatPictures: ["chat pictures", "chat picture", "picture of this chat", "picture of the chat", "chat's picture"]
        }
    }
}

/// What can be done with the chat that's open.
public enum ChatDeed: Codable, Equatable, Hashable, Sendable {
    case rename(String), pin, unpin, archive, delete
    /// private: nothing leaves it any more, or it may again
    case seal, unseal
    /// where its tone sliders stand
    case tone(MoodLevels)
}

/// One thing the app does by itself.
public enum AppStep: Codable, Equatable, Hashable, Sendable {
    case open(AppPlace)
    /// a setting's page, with its row lit
    case show(String)
    case flip(String, Bool)
    /// one of a setting's choices, by its id
    case pick(String, String)
    /// the choice after or before the one that's set
    case nudge(String, Int)
    case model(String)
    case newChat
    /// a chat, by what it's about
    case find(String)
    case chat(ChatDeed)
    case voice(Bool)
    case back
    case undo
    /// one of the pages that were made for the app
    case page(String)
    /// a profile, by its id; empty: the app as it came
    case wear(String)
    /// one of the user's own commands, by its id
    case own(String)
    /// "watch this", and when it's been shown
    case watch(Bool)
    /// "I wish the app could …": what Claude Code on the PC is asked for, once the user sends it
    case wish(String)
    /// "quiz me on this": the chat's last answer; without a chat, what's come back
    case quiz
}

/// "Until tomorrow": what was changed goes back by itself.
public enum Lasting: Codable, Equatable, Hashable, Sendable {
    case minutes(Int)
    /// till the end of today
    case today
    /// till the morning
    case morning

    public func end(from now: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .minutes(let m): return now.addingTimeInterval(Double(m) * 60)
        case .today: return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        case .morning:
            var d = calendar.date(bySettingHour: 7, minute: 0, second: 0, of: now) ?? now
            if d <= now { d = calendar.date(byAdding: .day, value: 1, to: d) ?? d }
            return d
        }
    }

    /// "for 20 minutes", "today", "tomorrow morning"; nil when it can't be read.
    public init?(asked s: String?) {
        guard let s, let l = AppSpeech.lasting(SettingsIndex.split(s))?.0 else { return nil }
        self = l
    }
}

public struct AppOrder: Equatable, Sendable {
    public var steps: [AppStep]
    public var until: Lasting?
    public init(_ steps: [AppStep], until: Lasting? = nil) { self.steps = steps; self.until = until }
}

public struct AppSpeech: Sendable {
    /// One of a setting's choices: its id, and what it's called.
    public struct Choice: Equatable, Sendable {
        public var id: String, names: [String]
        public init(_ id: String, _ names: [String]) { self.id = id; self.names = names }
    }

    public var settings: [SettingEntry]
    /// a setting's choices, smallest first where they have an order
    public var choices: [String: [Choice]]
    /// models that can be switched to
    public var models: [Choice]
    /// commands the user made
    public var own: [Choice]
    /// profiles, and the pages of the one that's on
    public var profiles: [Choice]
    public var pages: [Choice]

    public init(settings: [SettingEntry] = SettingsIndex.all, choices: [String: [Choice]] = [:], models: [Choice] = [], own: [Choice] = [],
                profiles: [Choice] = [], pages: [Choice] = []) {
        self.settings = settings; self.choices = choices; self.models = models; self.own = own; self.profiles = profiles; self.pages = pages
    }

    // MARK: reading

    static let most = 26

    /// What's asked of the app, or nil when it isn't, or isn't clear.
    public func read(_ text: String) -> AppOrder? {
        let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let w = AppWish.read(said) { return AppOrder([.wish(w)]) }
        guard !said.isEmpty, !said.contains("?"), !said.contains("\n") else { return nil }
        // own commands are whole sentences, whatever they say
        let whole = Self.words(said)
        guard !whole.isEmpty, whole.count <= Self.most else { return nil }
        let low = whole.map(\.low)
        if let o = own.first(where: { $0.names.contains { SettingsIndex.split($0) == low } }) { return AppOrder([.own(o.id)]) }
        var w = Self.bare(whole)
        guard !w.isEmpty else { return nil }
        // a name is taken as it's said: "rename this chat to Bread and butter"
        if let d = Self.naming(w) { return AppOrder([d]) }
        var until: Lasting?
        if let l = Self.lasting(w.map(\.low)) { until = l.0; w.removeLast(l.1) }
        guard !w.isEmpty, let steps = split(w), !steps.isEmpty, steps.count <= 6 else { return nil }
        // only what changes a setting can go back by itself
        if until != nil, !steps.allSatisfy(\.lasts) { return nil }
        return AppOrder(steps, until: until)
    }

    struct Word: Equatable {
        var own: String, low: String
        var ends = false
    }

    /// The words as they were written and as they're compared; `ends`: a comma or a full stop follows.
    static func words(_ s: String) -> [Word] {
        var out: [Word] = []
        for part in s.split(whereSeparator: \.isWhitespace) {
            let low = SettingsIndex.split(String(part))
            guard !low.isEmpty else { continue }
            let ends = part.last.map { ",.;!".contains($0) } ?? false
            let bare = String(part).trimmingCharacters(in: CharacterSet(charactersIn: ",.;!\"“”"))
            if low.count == 1 { out.append(Word(own: bare, low: low[0], ends: ends)) }
            else { for (i, l) in low.enumerated() { out.append(Word(own: i == 0 ? bare : "", low: l, ends: ends && i == low.count - 1)) } }
        }
        return out
    }

    private static let before: [[String]] = Errand.polite.map { $0.map { $0.replacingOccurrences(of: "'", with: "") } }
    private static let after: [[String]] = [["please"], ["thanks"], ["thank", "you"], ["for", "me"], ["now"], ["right", "now"], ["again"], ["then"]]

    /// Without "hey, can you" and "please".
    private static func bare(_ words: [Word]) -> [Word] {
        var w = words[...]
        while let p = before.first(where: { w.map(\.low).starts(with: $0) }), w.count > p.count { w = w.dropFirst(p.count) }
        while let p = after.first(where: { w.suffix($0.count).map(\.low) == $0 }), w.count > p.count { w = w.dropLast(p.count) }
        return Array(w)
    }

    /// "for 20 minutes", "until tomorrow", "for today", and how many words that took.
    static func lasting(_ w: [String]) -> (Lasting, Int)? {
        func ends(_ tail: [String]) -> Bool { w.count >= tail.count && Array(w.suffix(tail.count)) == tail }
        let fixed: [([String], Lasting)] = [
            (["just", "for", "today"], .today), (["only", "for", "today"], .today), (["for", "today"], .today), (["until", "tonight"], .today), (["until", "midnight"], .today),
            (["for", "the", "rest", "of", "the", "day"], .today), (["until", "tomorrow", "morning"], .morning), (["until", "tomorrow"], .morning), (["till", "tomorrow"], .morning),
            (["until", "the", "morning"], .morning), (["until", "morning"], .morning), (["for", "tonight"], .morning), (["for", "the", "night"], .morning),
            (["for", "an", "hour"], .minutes(60)), (["for", "half", "an", "hour"], .minutes(30)), (["for", "a", "while"], .minutes(60)), (["for", "a", "bit"], .minutes(30)),
        ]
        if let f = fixed.first(where: { ends($0.0) }) { return (f.1, f.0.count) }
        if w == ["today"] { return (.today, 1) }
        if w == ["tomorrow"] || w == ["tomorrow", "morning"] { return (.morning, w.count) }
        let units = ["minute": 1, "minutes": 1, "min": 1, "mins": 1, "hour": 60, "hours": 60]
        if let u = w.last.flatMap({ units[$0] }), let n = w.dropLast().last.flatMap(Self.number), n > 0, n * u <= 60 * 48 {
            let has = w.dropLast(2).last == "for"
            guard has || w.count == 2 else { return nil }
            return (.minutes(n * u), has ? 3 : 2)
        }
        return nil
    }

    private static let numbers = ["one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "ten": 10, "fifteen": 15, "twenty": 20, "thirty": 30, "forty": 40, "a": 1]
    private static func number(_ s: String) -> Int? { Int(s) ?? numbers[s] }

    private static func naming(_ w: [Word]) -> AppStep? {
        let low = w.map(\.low)
        for start in [["rename", "this", "chat", "to"], ["rename", "the", "chat", "to"], ["rename", "this", "chat"], ["rename", "chat", "to"], ["rename", "this", "to"], ["call", "this", "chat"], ["name", "this", "chat"]]
        where low.starts(with: start) && w.count > start.count {
            let name = w.dropFirst(start.count).map(\.own).filter { !$0.isEmpty }.joined(separator: " ")
            return name.isEmpty ? nil : .chat(.rename(name))
        }
        for start in [["find", "the", "chat", "about"], ["find", "my", "chat", "about"], ["open", "the", "chat", "about"], ["open", "my", "chat", "about"], ["show", "me", "the", "chat", "about"],
                      ["show", "the", "chat", "about"], ["find", "the", "chat", "where"], ["find", "the", "chat", "with"], ["go", "to", "the", "chat", "about"], ["search", "my", "chats", "for"], ["search", "chats", "for"],
                      ["find", "chats", "about"], ["find", "my", "chats", "about"], ["open", "the", "chat", "called"], ["open", "the", "chat", "named"]]
        where low.starts(with: start) && w.count > start.count {
            return .find(w.dropFirst(start.count).map(\.own).filter { !$0.isEmpty }.joined(separator: " "))
        }
        return nil
    }

    // MARK: more than one

    /// Cut at "and", "then" and commas. A part without a verb goes on with the one before:
    /// "turn off the glow and compact spacing".
    private func split(_ w: [Word]) -> [AppStep]? {
        if let one = step(w.map(\.low)) { return [one] }
        var parts: [[String]] = [[]]
        for x in w {
            if ["and", "then", "also", "but"].contains(x.low) { parts.append([]); continue }
            parts[parts.count - 1].append(x.low)
            if x.ends { parts.append([]) }
        }
        parts = parts.filter { !$0.isEmpty }
        guard parts.count > 1 else { return nil }
        var out: [AppStep] = [], verb: [String] = []
        for p in parts {
            let own = Self.verb(of: p)
            guard let s = step(p) ?? (own.isEmpty && !verb.isEmpty ? step(verb + p) : nil) else { return nil }
            if !own.isEmpty { verb = own }
            out.append(s)
        }
        return out
    }

    private static let verbs: [[String]] = [["turn", "on"], ["turn", "off"], ["switch", "on"], ["switch", "off"], ["switch", "to"], ["go", "to"], ["take", "me", "to"], ["show", "me"], ["bring", "up"],
                                            ["enable"], ["disable"], ["open"], ["show"], ["set"], ["make"], ["change"], ["use"], ["put"]]
    private static func verb(of p: [String]) -> [String] { verbs.first { p.starts(with: $0) } ?? [] }

    // MARK: one of them

    private static let small: Set<String> = ["the", "my", "a", "an", "this", "that", "its", "of", "app", "apps", "in"]

    private func step(_ w: [String]) -> AppStep? {
        guard !w.isEmpty, w.count <= 14 else { return nil }
        let s = w.joined(separator: " "), core = w.filter { !Self.small.contains($0) }, c = core.joined(separator: " ")
        switch s {
        case "back", "go back": return .back
        case "undo", "undo that", "undo it", "undo this", "change it back", "change that back", "put it back", "put that back", "take that back", "never mind undo that": return .undo
        case "home", "go home", "go to home", "take me home": return .open(.home)
        case "settings": return .open(.settings)
        case "new chat", "start a new chat", "open a new chat", "make a new chat", "start new chat", "open new chat", "start a fresh chat": return .newChat
        case "voice mode", "start voice mode", "open voice mode", "start voice chat", "start a voice chat", "turn on voice mode": return .voice(true)
        case "end voice mode", "stop voice mode", "close voice mode", "turn off voice mode", "exit voice mode", "leave voice mode", "stop listening": return .voice(false)
        case "watch this", "watch me", "watch what i do", "learn this": return .watch(true)
        case "thats it", "that was it", "stop watching", "done watching": return .watch(false)
        case "quiz me", "quiz me on this", "quiz me on that", "quiz me on it", "quiz me about this", "quiz me on this chat", "test me on this", "test me on that",
             "make a quiz of this", "make a quiz from this", "make a quiz about this", "make a quiz out of this": return .quiz
        case "pin this chat", "pin the chat", "pin chat": return .chat(.pin)
        case "unpin this chat", "unpin the chat", "unpin chat": return .chat(.unpin)
        case "archive this chat", "archive the chat", "archive chat", "put this chat away": return .chat(.archive)
        case "delete this chat", "delete the chat", "delete chat": return .chat(.delete)
        case "make this chat private", "make the chat private", "make this private", "turn on private", "turn private on", "switch on private", "switch private on",
             "seal this chat", "seal the chat", "seal chat": return .chat(.seal)
        case "turn off private", "turn private off", "switch off private", "switch private off", "unseal this chat", "unseal the chat", "unseal chat": return .chat(.unseal)
        case "what was sent": return .show("privacy.outbox")
        case "offline books", "offline library": return .open(.offline)
        case "test a new model": return .open(.exam)
        default: break
        }
        if AfterDark.isWanted(w), settings.contains(where: { $0.id == AfterDark.setting }) { return wear(w) ?? .flip(AfterDark.setting, true) }
        return wear(w) ?? look(c, core) ?? tone(w) ?? flip(w) ?? pick(w) ?? useModel(w) ?? go(w)
    }

    /// "use my Night profile", "switch to Night", "back to the standard look"
    private func wear(_ w: [String]) -> AppStep? {
        let core = w.filter { !Self.small.contains($0) }, c = core.joined(separator: " ")
        if ["turn off profile", "take off profile", "no profile", "stop using profile", "turn profile off", "back to normal", "back to normal look", "go back to normal", "back to standard look",
            "go back to standard look", "use standard look", "switch to standard look", "use standard profile", "switch to standard profile", "back to standard profile"].contains(c) { return .wear("") }
        guard !profiles.isEmpty else { return nil }
        for v in [["use"], ["switch", "to"], ["change", "to"], ["turn", "on"], ["put", "on"], ["go", "to"], ["wear"], ["load"], ["start"], ["activate"]] where core.starts(with: v) && core.count > v.count {
            var what = Array(core.dropFirst(v.count))
            while what.count > 1, ["profile", "look", "mode", "theme"].contains(what.last ?? "") { what.removeLast() }
            if what.count > 1, what.first == "profile" { what.removeFirst() }
            if let p = profiles.first(where: { $0.names.contains { SettingsIndex.split($0).filter { !Self.small.contains($0) } == what } }) { return .wear(p.id) }
        }
        return nil
    }

    /// Light or dark, and the size of the text: what's said for them isn't their name.
    private func look(_ c: String, _ core: [String]) -> AppStep? {
        for (on, scheme, other) in [("dark mode", "dark", "light"), ("night mode", "dark", "light"), ("light mode", "light", "dark"), ("day mode", "light", "dark")] {
            for v in ["turn on", "switch on", "enable", "use", "switch to", "change to", "go to", "set", "put on", "go"] where c == "\(v) \(on)" { return .pick("look.scheme", scheme) }
            for v in ["turn off", "switch off", "disable", "leave", "exit"] where c == "\(v) \(on)" { return .pick("look.scheme", other) }
            if c == "turn \(on) on" || c == "switch \(on) on" { return .pick("look.scheme", scheme) }
            if c == "turn \(on) off" || c == "switch \(on) off" { return .pick("look.scheme", other) }
        }
        let text: Set<String> = ["text", "letters", "font", "writing", "words", "type", "size"]
        let big: Set<String> = ["bigger", "larger", "increase", "up"], less: Set<String> = ["smaller", "decrease", "reduce", "down"]
        let fill: Set<String> = ["make", "turn", "to", "want", "need", "with", "text", "letters", "font", "writing", "words", "type", "size"]
        if !text.isDisjoint(with: core), core.allSatisfy({ fill.contains($0) || big.contains($0) || less.contains($0) || ["even", "much", "bit"].contains($0) }) {
            let up = !big.isDisjoint(with: core), down = !less.isDisjoint(with: core)
            if up != down { return .nudge("look.size", up ? 1 : -1) }
        }
        return nil
    }

    /// "Set the tone to playful", "make the tone kind and lively", "set the tone back to normal". Not "my mood": that's the journal's.
    private func tone(_ w: [String]) -> AppStep? {
        guard ["set", "make", "change", "switch", "turn"].contains(w[0]), !w.contains("my"), let at = w.firstIndex(where: { ["tone", "mood"].contains($0) }), w[1..<at].allSatisfy(Self.small.contains) else { return nil }
        let said = w[(at + 1)...].filter { !Self.small.contains($0) && !["to", "back", "chat", "and", "more"].contains($0) }
        if said == ["normal"] || said == ["usual"] { return .chat(.tone(MoodLevels())) }
        return MoodLevels(said: said).map { .chat(.tone($0)) }
    }

    private func flip(_ w: [String]) -> AppStep? {
        var on: Bool?, what: [String] = []
        if let f = w.first, w.count > 1 {
            if ["turn", "switch"].contains(f) {
                if ["on", "off"].contains(w[1]), w.count > 2 { on = w[1] == "on"; what = Array(w.dropFirst(2)) }
                else if let l = w.last, ["on", "off"].contains(l), w.count > 2 { on = l == "on"; what = Array(w.dropFirst().dropLast()) }
            } else if f == "enable" || f == "disable" { on = f == "enable"; what = Array(w.dropFirst()) }
            else if f == "stop", w.count > 2 { on = false; what = Array(w.dropFirst()) }
            else if let l = w.last, ["on", "off"].contains(l), !["set", "put", "is"].contains(f), w.count > 1 { on = l == "on"; what = Array(w.dropLast()) }
        }
        if let on {
            // a pick that has an "off" is turned off that way ("turn off thinking")
            if let e = named(what, { $0.control.flips }) { return .flip(e.id, on) }
            if !on, let e = named(what, { choices[$0.id]?.contains { $0.id == "off" } == true }) { return .pick(e.id, "off") }
            return nil
        }
        // "use my PC", "lock the journal": the name is the command
        let name = w.joined(separator: " ")
        if let e = settings.first(where: { e in e.control.flips && !e.id.hasPrefix("tool.") && Self.names(e).contains { SettingsIndex.split($0).joined(separator: " ") == name } && w.count > 1 }),
           ["use", "lock", "allow", "let", "ask", "show", "mark", "download", "name", "work", "start", "hide", "control"].contains(w[0]) { return .flip(e.id, true) }
        return nil
    }

    /// "set thinking to high", "make the glow gold", "change the font to rounded"
    private func pick(_ w: [String]) -> AppStep? {
        guard w.count > 2, ["set", "change", "switch", "make", "turn", "put"].contains(w[0]) else { return nil }
        let rest = Array(w.dropFirst())
        for take in (1...min(3, rest.count - 1)) {
            let value = rest.suffix(take).joined(separator: " ")
            var what = Array(rest.dropLast(take))
            if ["to", "on", "at"].contains(what.last ?? "") { what.removeLast() }
            guard !what.isEmpty else { continue }
            let having = settings.filter { e in choices[e.id]?.contains { $0.names.contains { SettingsIndex.split($0).joined(separator: " ") == value } || $0.id == value } == true }
            guard let e = named(what, { e in having.contains { $0.id == e.id } }),
                  let v = choices[e.id]?.first(where: { $0.id == value || $0.names.contains { SettingsIndex.split($0).joined(separator: " ") == value } }) else { continue }
            return .pick(e.id, v.id)
        }
        return nil
    }

    private func useModel(_ w: [String]) -> AppStep? {
        var what: [String] = []
        for v in [["use"], ["switch", "to"], ["change", "to"], ["change", "the", "model", "to"], ["change", "model", "to"], ["set", "the", "model", "to"], ["set", "model", "to"], ["switch", "the", "model", "to"], ["switch", "model", "to"]] where w.starts(with: v) { what = Array(w.dropFirst(v.count)) }
        for t in [["for", "this", "chat"], ["for", "this"], ["model"], ["here"], ["instead"]] where what.count > t.count && Array(what.suffix(t.count)) == t { what.removeLast(t.count) }
        what.removeAll { Self.small.contains($0) }
        guard !what.isEmpty, what.contains(where: { $0.count > 2 }) else { return nil }
        // every word has to be one of the model's, and only one model may have them all
        let fits = models.filter { m in m.names.contains { n in let all = SettingsIndex.split(n); return what.allSatisfy { x in all.contains { $0 == x || x.count > 3 && $0.hasPrefix(x) } } } }
        if fits.count == 1 { return .model(fits[0].id) }
        let exact = fits.filter { m in m.names.contains { SettingsIndex.split($0) == what } }
        return exact.count == 1 ? .model(exact[0].id) : nil
    }

    private func go(_ w: [String]) -> AppStep? {
        var what: [String]?
        for v in [["open"], ["show", "me"], ["show"], ["go", "to"], ["take", "me", "to"], ["bring", "up"], ["switch", "to"], ["get", "me", "to"], ["where", "is"], ["wheres"], ["find"]] where what == nil && w.starts(with: v) && w.count > v.count { what = Array(w.dropFirst(v.count)) }
        guard var x = what else { return nil }
        while let f = x.first, Self.small.contains(f) { x.removeFirst() }
        while x.count > 1, ["page", "tab", "screen"].contains(x.last ?? "") { x.removeLast() }
        guard !x.isEmpty else { return nil }
        let name = x.joined(separator: " ")
        if !["find", "where", "wheres"].contains(w[0]), let p = pages.first(where: { $0.names.contains { SettingsIndex.split($0).filter { !Self.small.contains($0) } == x } }) { return .page(p.id) }
        if !["find", "where", "wheres"].contains(w[0]), let p = AppPlace.allCases.first(where: { $0.names.contains(name) }) { return .open(p) }
        let says = x.contains("settings") || x.contains("setting")
        if let e = named(x.filter { !["settings", "setting"].contains($0) }, { !$0.id.hasPrefix("tool.") }, whole: !says) { return .show(e.id) }
        return nil
    }

    /// What a setting was called before: the old words still do.
    private static let was = ["privacy": "Privacy shield", "privacy.kinds": "What the shield hides", "privacy.outbox": "Outbox", "loose": "Loose ends", "loose.find": "Find loose ends", "loose.tell": "One loose end a day",
                              "app.itself": "Do what I say", "answers.ahead": "Work ahead", "answers.touch": "Answers you can touch", "model.exam": "Your exam", "files.library": "Offline library"]
    private static func names(_ e: SettingEntry) -> [String] { [e.name] + (was[e.id].map { [$0] } ?? []) }

    /// The one setting these words name: every word is in its name (or its page's), at least half
    /// of the name is said, and no other fits as well. A tool only when it's called one: "turn off
    /// the timer" isn't about the timer tool.
    private func named(_ said: [String], _ which: (SettingEntry) -> Bool, whole: Bool = false) -> SettingEntry? {
        let tool = said.contains("tool") || said.contains("tools")
        let joins: Set<String> = ["with", "than", "it", "or", "before", "to"]
        let q = said.filter { !Self.small.contains($0) && !joins.contains($0) && !["tool", "tools", "setting", "option"].contains($0) }
        guard !q.isEmpty else { return nil }
        var found: [(e: SettingEntry, share: Double)] = []
        func fits(_ a: String, _ b: String) -> Bool { a == b || a.count > 3 && b.hasPrefix(a) || b.count > 3 && a.hasPrefix(b) && a.count - b.count < 3 }
        for e in settings where which(e) && e.id.hasPrefix("tool.") == tool {
            let page = SettingsIndex.split(e.page.name)
            let shares = Self.names(e).compactMap { n -> Double? in
                let name = SettingsIndex.split(n).filter { !Self.small.contains($0) && !joins.contains($0) }
                guard q.allSatisfy({ x in name.contains { fits(x, $0) } || page.contains { fits(x, $0) } }) else { return nil }
                let hit = name.filter { n in q.contains { fits($0, n) } }.count
                return hit > 0 && hit * 2 >= name.count && (!whole || hit == name.count) ? Double(hit) / Double(name.count) : nil
            }
            if let share = shares.max() { found.append((e, share)) }
        }
        let best = found.map(\.share).max() ?? 0
        let top = found.filter { $0.share == best }
        return top.count == 1 ? top[0].e : nil
    }
}

extension MoodLevels {
    /// "playful", "kind and lively": well on the way to each word. Nil: one of them isn't on a slider.
    init?(said: [String]) {
        guard !said.isEmpty else { return nil }
        self.init()
        let far = 0.5 / Double(said.count).squareRoot()
        for w in said {
            guard let m = MoodAxis.allCases.first(where: { [$0.low.lowercased(), $0.high.lowercased()].contains(w) }) else { return nil }
            move(m, to: w == m.low.lowercased() ? -far : far)
        }
    }
}

extension AppStep {
    /// It changes a setting, so it can be for a while only.
    public var lasts: Bool {
        switch self {
        case .flip, .pick, .nudge: true
        default: false
        }
    }
    /// It changes how the app looks. In a chat about a page that's being made, "turn on dark mode"
    /// is about that page.
    public var isLook: Bool {
        switch self {
        case .flip(let id, _), .pick(let id, _), .nudge(let id, _): id.hasPrefix("look.")
        default: false
        }
    }
    /// A page that was made for a profile can have this done: going somewhere and small settings.
    /// Not what tells it something (which chats there are), asks or answers for the user, or picks a
    /// model that can cost money.
    public var isForPages: Bool {
        switch self {
        case .open, .page, .show, .back, .newChat, .wear: true
        case .flip, .pick, .nudge: isLook
        case .model, .find, .chat, .voice, .undo, .own, .watch, .quiz, .wish: false
        }
    }
    /// Worth keeping in a command of one's own.
    public var repeats: Bool {
        switch self {
        case .undo, .watch, .own, .back, .chat, .quiz, .wish: false
        default: true
        }
    }
}

/// What the app may not do by itself, whoever asks: these are opened for the user to tap.
public enum AppGuard {
    private static let keepOn: Set<String> = ["tools.ask.browser", "tools.ask.shortcuts", "tools.ask.computer", "privacy", "journal.lock"]
    private static let keepOff: Set<String> = ["tools.shortcuts.any", "journal.companions", "journal.health", "model.autoCloud"]
    /// Only ever turned by hand, either way: what's switched off by the app could be switched on again as "undo".
    private static let byHand: Set<String> = [AfterDark.setting]

    public static func needsTap(_ step: AppStep) -> Bool {
        switch step {
        case .flip(let id, let on): byHand.contains(id) || (on ? keepOff.contains(id) : keepOn.contains(id))
        case .chat(.unseal): true
        default: false
        }
    }
}

/// Something shown once and done again when it's asked for.
public struct OwnCommand: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var steps: [AppStep]
    public init(id: String = UUID().uuidString, name: String, steps: [AppStep]) { self.id = id; self.name = name; self.steps = steps }

    /// What was done, without the detours: a page that was only passed through, a setting that
    /// was changed twice.
    public static func tidy(_ all: [AppStep]) -> [AppStep] {
        var out: [AppStep] = []
        for s in all where s.repeats {
            switch s {
            case .flip(let id, _): out.removeAll { if case .flip(id, _) = $0 { return true }; return false }
            case .pick(let id, _): out.removeAll { if case .pick(id, _) = $0 { return true }; return false }
            default: break
            }
            out.append(s)
        }
        // pages on the way to somewhere else, or to a setting that was changed
        var kept: [AppStep] = []
        for (i, s) in out.enumerated() {
            let goes: Bool = switch s { case .open, .show: true; default: false }
            if goes, i + 1 < out.count { continue }
            if goes, case .open(.settings) = s, !kept.isEmpty { continue }
            kept.append(s)
        }
        return Array(kept.prefix(12))
    }
}
