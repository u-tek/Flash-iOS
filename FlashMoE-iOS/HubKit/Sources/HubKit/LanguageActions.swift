/*
 * LanguageActions.swift — the few things a teacher can do besides talking: what comes next, an exercise put
 * into the talk, a word looked up, a sentence looked at, a note kept or dropped. Models with tools get them as
 * tools; for the others there's a small text form, [[next: 5 minutes, only reading]], read forgivingly: small
 * models put stars around it, leave a bracket out, or write JSON after all.
 */

import Foundation

public enum LanguageAction: Hashable, Sendable {
    /// Something else to do.
    case next(LanguageWish)
    /// An exercise by the name of its activity, with words of the learner's choice or none.
    case exercise(String, words: [String], about: String?)
    case lookUp([String])
    /// A sentence of the learner's, to be looked at.
    case check(String)
    case note(String)
    case forget(String)

    // MARK: as tools

    /// The tools for models that have them. `kinds`: the activities there are here, now.
    public static func tools(_ kinds: [LanguageActivity]) -> [ToolSpec] {
        func spec(_ name: String, _ what: String, _ fields: [(String, JSONValue)], needs: [String] = []) -> ToolSpec {
            ToolSpec(name: name, description: what, parameters: ["type": "object", "properties": .object(Dictionary(uniqueKeysWithValues: fields)), "required": .array(needs.map { .string($0) })])
        }
        func text(_ d: String) -> JSONValue { ["type": "string", "description": .string(d)] }
        let names = JSONValue.array(kinds.map { .string($0.id) }), kind: JSONValue = ["type": "string", "enum": names]
        return [
            spec("next", "Choose something else to do, when the learner wants something different or a round is over. The app chooses; this only passes on what they said.", [
                ("minutes", ["type": "integer", "description": "how much time they have"]), ("only", ["type": "array", "items": kind, "description": "only these kinds"]),
                ("without", ["type": "array", "items": kind, "description": "none of these kinds"]), ("ease", ["type": "string", "enum": ["easier", "harder"]]),
                ("new_words", ["type": "boolean", "description": "true: they want new words, false: none"]),
                ("cannot", ["type": "array", "items": ["type": "string", "enum": ["talk", "listen", "write"]], "description": "what they can't do right now, as they said"]), ("about", text("what a text or a talk should be about"))]),
            spec("exercise", "Put an exercise into the talk. The learner sees them as \(named(kinds)): call them that.", [("kind", kind), ("words", ["type": "array", "items": ["type": "string"], "description": "the words for it; none: the app picks them"]),
                                                                  ("about", text("for a text or a talk: what about"))], needs: ["kind"]),
            spec("look_up", "What the dictionary says about words: how they're read, their tones, what they mean.", [("words", ["type": "array", "items": ["type": "string"]])], needs: ["words"]),
            spec("check_sentence", "Has a sentence the learner wrote looked at for mistakes.", [("sentence", text("exactly as they wrote it"))], needs: ["sentence"]),
            spec("note", "Keep one short thing about the learner that will matter another day: a goal, what's hard, what they like. They can read and delete it.", [("text", text("a few words"))], needs: ["text"]),
            spec("forget", "Drop what was noted about something, when they ask for it.", [("about", text("what it's about"))], needs: ["about"]),
        ]
    }

    /// A tool call read. Nil: it isn't one of these, or says nothing.
    public static func read(_ call: ToolCall, _ activities: [LanguageActivity] = LanguageActivity.all) -> LanguageAction? { read(call.name, call.arguments, activities) }

    static func read(_ name: String, _ a: JSONValue, _ activities: [LanguageActivity]) -> LanguageAction? {
        func text(_ keys: String...) -> String? { keys.lazy.compactMap { a[$0]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } }
        func list(_ keys: String...) -> [String] {
            for k in keys { if let l = a[k]?.arrayValue { return l.compactMap(\.stringValue).filter { !$0.isEmpty } }; if let s = a[k]?.stringValue, !s.isEmpty { return split(s) } }
            return []
        }
        func ids(_ l: [String]) -> Set<String> { Set(l.compactMap { activity($0, activities)?.id }) }
        switch verb(name) {
        case .some("next"):
            var w = LanguageWish(minutes: a["minutes"]?.intValue ?? a["minutes"]?.stringValue.flatMap(LanguageWish.number), only: ids(list("only", "kinds", "kind")), without: ids(list("without", "no")), about: text("about", "topic"))
            if let e = text("ease", "difficulty")?.lowercased() { w.ease = e.hasPrefix("eas") ? -1 : e.hasPrefix("hard") ? 1 : 0 }
            w.cannot = list("cannot", "can't", "cant").reduce(into: []) { $0.formUnion(LanguageWish.needs(named: $1)) }
            w.new = a["new_words"]?.boolValue ?? a["new"]?.boolValue
            if let m = w.minutes { w.minutes = min(180, max(1, m)) }
            return .next(w)
        case .some("exercise"):
            guard let k = text("kind", "activity", "type", "name"), let act = activity(k, activities) else { return nil }
            return .exercise(act.id, words: list("words", "items", "word"), about: text("about", "topic"))
        case .some("look up"): let w = list("words", "word", "text"); return w.isEmpty ? nil : .lookUp(Array(w.prefix(8)))
        case .some("check"): return text("sentence", "text").map { .check($0) }
        case .some("note"): return text("text", "note", "content").map { .note($0) }
        case .some("forget"): return text("about", "text", "note").map { .forget($0) }
        default: return nil
        }
    }

    private static func verb(_ s: String) -> String? {
        let n = s.lowercased().replacingOccurrences(of: "[_\\-]", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        switch n {
        case "next", "something else", "change", "plan": return "next"
        case "exercise", "practice", "practise", "do", "start", "show": return "exercise"
        case "look up", "lookup", "dictionary", "define", "word": return "look up"
        case "check", "check sentence", "check the sentence", "correct", "repair": return "check"
        case "note", "remember", "take a note": return "note"
        case "forget", "forget note": return "forget"
        default: return nil
        }
    }

    static func activity(_ name: String, _ all: [LanguageActivity]) -> LanguageActivity? {
        let n = name.trimmingCharacters(in: CharacterSet(charactersIn: " \"'“”*`.\n")).lowercased()
        return all.first { $0.id == n } ?? all.first { $0.name.lowercased() == n || $0.called.contains(n) } ?? all.first { $0.family == n }
    }

    static func split(_ s: String) -> [String] {
        s.split { ",，、;；|".contains($0) }.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \"'“”「」*`")) }.filter { !$0.isEmpty }
    }

    /// "recall: From memory", for those the page calls something else.
    private static func named(_ kinds: [LanguageActivity]) -> String {
        kinds.filter { $0.name.lowercased() != $0.id }.map { "\($0.id): \($0.name)" }.joined(separator: ", ")
    }

    // MARK: as text

    /// How the text form is told, with the kinds there are here.
    static func told(_ kinds: [LanguageActivity], word: String) -> String {
        """
        You can also do things. Write one on a line of its own at the end, exactly like this:
        [[next: 5 minutes, only reading]] asks the app for something else to do; say what they want: minutes, easier, harder, new words, only …, no …, about …, can't talk
        [[exercise: \(kinds.first { $0.side != nil }?.id ?? kinds.first?.id ?? "read") \(word)]] puts an exercise into the talk. Kinds: \(kinds.map(\.id).joined(separator: ", ")). Words are optional. The learner sees them as \(named(kinds)): call them that.
        [[look up: \(word)]] what the dictionary says
        [[check: their sentence]] has their sentence looked at for mistakes
        [[note: a few words]] keeps one thing about them for another day. [[forget: about what]] drops it.
        """
    }

    private static let open: Set<Character> = ["[", "［", "【", "〔"], close: Set<Character> = ["]", "］", "】", "〕"]

    /// What a teacher without tools wrote, apart: what it says, and what it wants done.
    public static func read(_ text: String, _ activities: [LanguageActivity] = LanguageActivity.all) -> (said: String, actions: [LanguageAction]) {
        var actions: [LanguageAction] = [], lines: [String] = []
        func take(_ a: LanguageAction?) { if let a, !actions.contains(a) { actions.append(a) } }
        // calls written as JSON
        var rest = text
        for p in ["(?s)<tool_call>\\s*(.*?)\\s*(</tool_call>|$)", "(?s)```(?:json|tool_call)?\\s*(\\{.*?\\})\\s*```", "(?m)^\\s*(\\{\\s*\"(?:name|tool|action)\".*\\})\\s*$"] {
            while let r = rest.range(of: p, options: .regularExpression) {
                let block = String(rest[r])
                if let a = block.firstIndex(of: "{"), let b = block.lastIndex(of: "}"), a < b, let j = JSONValue.parse(String(block[a...b])) {
                    let name = j["name"]?.stringValue ?? j["tool"]?.stringValue ?? j["action"]?.stringValue ?? ""
                    let args = j["arguments"] ?? j["parameters"] ?? j["args"] ?? j
                    take(read(name, args.stringValue.flatMap(JSONValue.parse) ?? args, activities))
                }
                rest.replaceSubrange(r, with: "")
            }
        }
        for line in rest.components(separatedBy: "\n") {
            let c = Array(line)
            var kept = "", i = 0
            while i < c.count {
                guard open.contains(c[i]) else { kept.append(c[i]); i += 1; continue }
                var from = i
                while from < c.count, open.contains(c[from]) { from += 1 }
                let n = from - i, isDouble = n > 1 || c[i] == "【"
                // to its close, or to the end of the line when that's missing
                var end = from
                while end < c.count, !close.contains(c[end]) { end += 1 }
                let inside = String(c[from..<end])
                let action = isDouble || kept.allSatisfy { " \t*`>-".contains($0) } ? parse(inside, activities) : nil
                var after = end
                while after < c.count, close.contains(c[after]), after - end < max(n, 2) { after += 1 }
                if let action { take(action); i = after }
                else if isDouble, c[i] != "【", isMeant(inside) { i = after }   // one that says nothing: not to be shown either
                else { kept += String(c[i..<after]); i = after }
            }
            // stars and ticks that stood around it
            if kept != line, kept.allSatisfy({ " \t*`>-_".contains($0) }) { continue }
            lines.append(kept == line ? line : kept.replacingOccurrences(of: "(\\*\\*\\s*\\*\\*|``)", with: "", options: .regularExpression))
        }
        let said = lines.joined(separator: "\n").replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        return (said, actions)
    }

    /// While it's still being written: without what will turn out to be an action.
    public static func shown(_ soFar: String, _ activities: [LanguageActivity] = LanguageActivity.all) -> String {
        var t = soFar
        if let r = t.range(of: "<tool_call>") ?? t.range(of: "<tool") { t = String(t[..<r.lowerBound]) }
        // an open one at the end
        if let line = t.range(of: "[^\\n]*$", options: .regularExpression), let a = t[line].range(of: "[\\[［【]{1,2}[^\\]］】]*$", options: .regularExpression) {
            let inside = t[a].filter { !open.contains($0) }.lowercased(), isDouble = t[a].count - inside.count > 1
            if isDouble || inside.isEmpty || inside.count < 14 && isMeant(inside + ":") { t = String(t[..<a.lowerBound]) }
        }
        return read(t, activities).said
    }

    private static func isMeant(_ inside: String) -> Bool {
        let head = inside.split(maxSplits: 1, omittingEmptySubsequences: false) { ":：=(".contains($0) }.first.map(String.init) ?? inside
        return verb(head) != nil || verb(String(head.split(separator: " ").first ?? "")) != nil
    }

    /// "next: 5 minutes, only reading", "exercise: recall 天气, 朋友", "next"
    private static func parse(_ inside: String, _ activities: [LanguageActivity]) -> LanguageAction? {
        let t = inside.trimmingCharacters(in: CharacterSet(charactersIn: " \t*`"))
        var head = t, rest = ""
        if let c = t.firstIndex(where: { ":：=(（".contains($0) }) { head = String(t[..<c]); rest = String(t[t.index(after: c)...]) }
        else if verb(t) == nil, let s = t.firstIndex(of: " ") { head = String(t[..<s]); rest = String(t[t.index(after: s)...]) }
        if t.hasSuffix(")") || t.hasSuffix("）"), !rest.contains(where: { "(（".contains($0) }) { rest.removeLast() }
        rest = rest.trimmingCharacters(in: CharacterSet(charactersIn: " \t\"“”*`"))
        guard let v = verb(head) else { return nil }
        switch v {
        case "next": return .next(wish(rest, activities))
        case "exercise":
            // the kind is its first word or words
            let words = rest.split { $0 == " " || ",，:：|".contains($0) }.map(String.init)
            for n in [4, 3, 2, 1] where words.count >= n {   // "meaning of a part"
                guard let a = activity(words.prefix(n).joined(separator: " "), activities) else { continue }
                var more = rest
                for w in words.prefix(n) { if let r = more.range(of: w) { more = String(more[r.upperBound...]) } }
                more = more.trimmingCharacters(in: CharacterSet(charactersIn: " ,，:：|-"))
                if let r = more.range(of: "(^|\\s)about\\s+", options: [.regularExpression, .caseInsensitive]) { return .exercise(a.id, words: split(String(more[..<r.lowerBound])).filter { $0.lowercased() != "with" }, about: String(more[r.upperBound...])) }
                more = more.replacingOccurrences(of: "^(with|words)\\s+", with: "", options: [.regularExpression, .caseInsensitive])
                let list = split(more)
                // characters written with spaces between the words
                let isCut = list.count == 1 && list[0].contains(" ") && list[0].unicodeScalars.contains { $0.value >= 0x2E80 }
                return .exercise(a.id, words: isCut ? list[0].split(separator: " ").map(String.init) : list, about: nil)
            }
            return nil
        case "look up": let w = split(rest); return w.isEmpty ? nil : .lookUp(Array(w.prefix(8)))
        case "check": return rest.isEmpty ? nil : .check(rest)
        case "note": return rest.isEmpty ? nil : .note(rest)
        case "forget": return rest.isEmpty ? nil : .forget(rest)
        default: return nil
        }
    }

    /// "5 minutes, only reading, easier": each part by itself.
    static func wish(_ s: String, _ activities: [LanguageActivity]) -> LanguageWish {
        split(s).reduce(LanguageWish()) { w, part in
            if let n = LanguageWish.number(part) { return w.and(LanguageWish(minutes: min(180, max(1, n)))) }
            if part.lowercased().hasPrefix("about ") { return w.and(LanguageWish(about: String(part.dropFirst(6)))) }
            if let p = LanguageWish.read(part, activities) { return w.and(p) }
            return activity(part, activities).map { w.and(LanguageWish(only: [$0.id])) } ?? w
        }
    }
}
