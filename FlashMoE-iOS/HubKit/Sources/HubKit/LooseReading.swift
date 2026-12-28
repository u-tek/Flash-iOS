/*
 * LooseReading.swift — finds what someone said they would do in their own sentences. A private
 * model picks them by number, so the sentence stays exactly theirs; without one plain rules read
 * English and German. Either way questions, maybes and ifs, what others will do, and what's done
 * or taken back don't count.
 */

import Foundation

public enum LooseReading {
    /// Who a sentence was said to. "I'll send you the file" is no promise when it's to the assistant.
    public enum Listener: Sendable { case assistant, people }

    /// A sentence of theirs.
    public struct Line: Equatable, Sendable {
        public var text: String
        public var said: Date
        public var place: LooseEnd.Place
        public var to: Listener
        public init(_ text: String, said: Date, place: LooseEnd.Place, to: Listener) { self.text = text; self.said = said; self.place = place; self.to = to }
    }

    /// What came of reading: new ones, and open ones that are done or off.
    public struct Found: Equatable, Sendable {
        public var new: [LooseEnd] = []
        public var closed: [UUID] = []
        public init(new: [LooseEnd] = [], closed: [UUID] = []) { self.new = new; self.closed = closed }
    }

    // MARK: their own sentences

    /// The user's sentences in a chat since then, oldest first. Replies aren't in it, nor are texts they only want worked on,
    /// nor what the app asks for a routine: that can hold what someone else wrote.
    public static func lines(in messages: [Message], after: Date? = nil, place: LooseEnd.Place) -> [Line] {
        messages.filter { m in m.role == .user && (after.map { m.createdAt > $0 } ?? true) && !RoutineLog.isRun(m.text) }
            .flatMap { m in own(m.text).map { Line($0, said: m.createdAt, place: place, to: .assistant) } }
    }

    /// The sentences of a recording, each with where it starts, or of a page of the journal.
    public static func lines(in parts: [(start: Double?, text: String)], said: Date, place: LooseEnd.Place) -> [Line] {
        parts.flatMap { p -> [Line] in
            var here = place
            here.start = p.start
            return sentences(p.text).map { Line($0, said: said.addingTimeInterval(p.start ?? 0), place: here, to: .people) }
        }
    }

    /// Pieces of a transcript put together until a sentence ends: one often runs on into the next piece.
    public static func joined(_ parts: [(start: Double?, text: String)], most: Int = 400) -> [(start: Double?, text: String)] {
        var out: [(start: Double?, text: String)] = []
        for p in parts {
            let t = p.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let last = out.last, let c = last.text.last, !".!?…".contains(c), last.text.count + t.count < most { out[out.count - 1].text += " " + t } else if !t.isEmpty { out.append((p.start, t)) }
        }
        return out
    }

    /// What someone calls themselves when they name the voices in a recording.
    static let me: Set<String> = ["me", "myself", "i", "ich", "ich selbst"]
    private static func isMe(_ who: String?) -> Bool { who.map { me.contains($0.lowercased()) } ?? false }

    /// What the owner says in a recording: all of it when there's one voice, or else what's said by
    /// the one who's called "Me". nil: nobody is, so whose words they are isn't known.
    public static func mine(_ lines: [RecordingReading.Line]) -> [(start: Double?, text: String)]? {
        guard lines.contains(where: { $0.who != nil }) else { return joined(lines.map { ($0.start, $0.text) }) }
        guard lines.contains(where: { isMe($0.who) }) else { return nil }
        // a sentence doesn't run on over what someone else says in between
        return lines.split { !isMe($0.who) }.flatMap { l in joined(l.map { ($0.start, $0.text) }) }
    }

    /// Whether what starts there is said by the owner, with the names the voices have now.
    public static func isMine(_ lines: [RecordingReading.Line], at start: Double?) -> Bool {
        guard lines.contains(where: { $0.who != nil }) else { return true }
        return start.map { s in isMe(lines.last { $0.start <= s }?.who) } ?? false
    }

    static func sentences(_ t: String) -> [String] {
        JournalText.sentences(t).map { t[$0].trimmingCharacters(in: .whitespacesAndNewlines) }.filter { (6...400).contains($0.count) }
    }

    private static let working: Set<String> = ["translate", "rewrite", "rephrase", "reword", "proofread", "correct", "summarize", "summarise", "shorten", "paraphrase", "write", "draft", "compose", "edit", "polish", "improve", "fix", "pretend",
                                               "übersetze", "übersetz", "korrigiere", "korrigier", "formuliere", "formulier", "schreib", "schreibe", "verbessere", "kürze", "fasse", "antworte", "erfinde"]
    private static let given: Set<String> = ["this", "that", "these", "it", "following", "below", "above", "text", "das", "dies", "diesen", "dieses", "diese", "folgenden", "folgendes", "folgende", "es"]

    /// Without what was pasted in or asked for: a letter, code, a text to translate, a story to write.
    static func own(_ message: String) -> [String] {
        guard message.count <= 1500, !message.contains("```"), !JournalReading.isWorrying(message) else { return [] }
        let isLetter = message.split(whereSeparator: \.isNewline).contains { l in
            let t = l.trimmingCharacters(in: .whitespaces), w = Worded(t)
            return (2...5).contains(w.count) && [",", "!"].contains(String(t.suffix(1))) && ["dear", "hi", "hello", "hey", "hallo", "liebe", "lieber", "guten", "sehr"].contains(w.low[0])
        }
        guard !isLetter else { return [] }
        var out: [String] = []
        for s in sentences(message) {
            let w = Worded(s)
            let asked = w.low.indices.contains { i in working.contains(w.low[i]) && !(i > 0 && ["i", "i'll", "ich", "to", "will", "must", "and"].contains(w.low[i - 1])) }
            guard asked else { out.append(s); continue }
            // "translate this": all of it may be the text
            return w.low.contains(where: given.contains) ? [] : out
        }
        return out
    }

    // MARK: what never counts

    private static let ifs: Set<String> = ["if", "unless", "maybe", "perhaps", "possibly", "probably", "imagine", "suppose", "supposing", "might", "wish", "whether", "guess", "wenn", "falls", "sofern", "vielleicht", "eventuell", "evtl", "wahrscheinlich", "vermutlich", "angenommen", "ob"]
    private static let hopes: Set<String> = ["would", "could", "i'd", "should", "würde", "könnte", "sollte", "müsste", "möchte", "hätte", "wäre"]
    private static let mine: Set<String> = ["i", "i'll", "i'm", "i've", "i'd", "im", "me", "my", "we", "we'll", "ich", "mir", "mich", "wir", "mein", "meine", "meinen", "meiner", "meinem"]
    private static let not: Set<String> = ["not", "never", "won't", "can't", "cannot", "don't", "didn't", "nicht", "nichts", "nie", "niemals", "kein", "keine", "keinen", "keinem", "keiner"]
    private static let theirs: Set<String> = ["the", "and", "she", "he", "they", "will", "his", "her", "der", "die", "das", "und", "er", "sie", "wird", "ist", "is"]

    /// A question, a maybe, a no, something for the assistant or a secret: no matter who found it.
    static func isRuledOut(_ l: Line) -> Bool {
        let t = l.text.trimmingCharacters(in: CharacterSet(charactersIn: "\"”“»«') "))
        // and nothing anyone should be reminded of
        guard !t.hasSuffix("?"), !Remembering.isSecret(t), !JournalReading.isWorrying(t), !CompanionVoice.isHeated([t]) else { return true }
        let w = Worded(l.text)
        guard w.count >= 2 else { return true }
        let promised = w.low.contains { ["promised", "told", "said", "agreed", "versprochen", "gesagt", "zugesagt"].contains($0) }
        let first = start(of: w) ?? w.count
        if w.low[..<first].contains(where: ifs.contains) || start(of: w) == nil && w.low.contains(where: ifs.contains) { return true }
        if !promised, start(of: w) == nil, w.low.contains(where: hopes.contains) { return true }
        if start(of: w) == nil, w.low.contains(where: not.contains) { return true }
        // "Anna will send the lease"
        if start(of: w) == nil, !w.low.contains(where: mine.contains), w.low.contains(where: theirs.contains),
           !["will", "need", "have", "must", "gotta", "muss", "werde"].contains(w.low[0]) { return true }
        if start(of: w) == nil, isPast(w) { return true }
        if hangs(w) { return true }
        return l.to == .assistant && isToYou(w, from: first == w.count ? 0 : first)
    }

    /// "I'll come unless it rains", "I will not call": whatever is promised in it hangs on something, or is a no.
    private static func hangs(_ w: Worded) -> Bool {
        let all = w.low.indices.compactMap { promise(w, $0) }.filter { $0.from < w.count }
        return !all.isEmpty && all.allSatisfy { not.contains(w.low[$0.from]) || isIf(w, from: $0.from) }
    }

    /// An "if" that leaves open whether they will. "I'll ask if she can" doesn't.
    private static func isIf(_ w: Worded, from: Int) -> Bool {
        guard let k = w.low[from...].firstIndex(where: { ["if", "unless", "wenn", "falls", "sofern"].contains($0) }) else { return false }
        return w.low[k] != "if" || !w.low[from..<k].contains(where: { ["ask", "check", "see", "find", "know", "look", "test"].contains($0) })
    }

    private static func isToYou(_ w: Worded, from: Int, to: Int? = nil) -> Bool {
        w.low[from..<(to ?? w.count)].contains { ["you", "your", "yours", "dir", "dich", "euch"].contains($0) }
    }

    private static func isPast(_ w: Worded) -> Bool { doing(w) != nil }

    /// Where a promise starts that the rules know.
    private static func start(of w: Worded) -> Int? { w.low.indices.first { promise(w, $0) != nil } }

    // MARK: the rules

    private struct Promise {
        /// The first word of what they'd do.
        var from: Int
        /// "I have to": it only counts where it's more than a wish for an answer.
        var isDuty = false
        /// "Ich schicke …": says the same of any day.
        var verb: String?
    }

    private static let fillers: Set<String> = ["just", "also", "then", "definitely", "still", "really", "quickly", "soon", "now", "first", "certainly", "finally", "personally", "actually", "surely",
                                               "noch", "dann", "auch", "mal", "eben", "gleich", "schnell", "unbedingt", "jetzt", "einfach", "bald", "später", "nachher", "sofort", "schon", "erstmal", "definitiv", "auf", "jeden", "fall", "wieder"]
    /// "Ich fahre morgen nach Köln" is a plan, "ich glaube" isn't even that.
    private static let noPromise: Set<String> = ["habe", "hätte", "wäre", "würde", "könnte", "sollte", "möchte", "werde", "wollte", "müsste", "dachte", "denke", "glaube", "hoffe", "freue", "wünsche", "liebe", "hasse", "fahre", "fliege", "reise", "gehe",
                                                 "komme", "treffe", "arbeite", "feiere", "heirate", "bleibe", "schlafe", "lebe", "wohne", "heiße", "brauche", "suche", "finde", "meine", "sage", "sehe", "höre", "warte", "kriege", "bekomme", "esse",
                                                 "trinke", "spiele", "laufe", "jogge", "starte", "beginne", "ziehe", "verstehe", "kenne", "wette", "nehme", "ende", "heute", "gerne", "keine", "eine", "alle", "bitte", "danke", "vermute", "überlege", "frage"]
    private static let short: Set<String> = ["schick", "ruf", "mach", "geb", "bring", "meld", "hol", "schreib", "kauf", "räum", "koch", "back", "sag", "leg", "stell"]

    /// A promise that starts at this word.
    private static func promise(_ w: Worded, _ i: Int) -> Promise? {
        guard var p = begins(w, i) else { return nil }
        // "I'll have to call", "I must remember to call", "I'll try to call"
        for more in [["have", "to"], ["need", "to"], ["try", "to"], ["remember", "to"], ["not", "forget", "to"], ["make", "sure", "to"], ["make", "sure", "i"]] where w.has(p.from, more) { p.from += more.count }
        return p
    }

    private static func begins(_ w: Worded, _ i: Int) -> Promise? {
        func skip(_ k: Int) -> Int { var k = k; while k < w.count, fillers.contains(w.low[k]) { k += 1 }; return k }
        let x = w.low[i]
        switch x {
        case "i'll": return Promise(from: skip(i + 1))
        case "i'm", "im":
            let k = skip(i + 1)
            if w.has(k, ["going", "to"]) { return isPlace(w, k + 2) ? nil : Promise(from: skip(k + 2)) }
            return w.has(k, ["gonna"]) ? Promise(from: skip(k + 1)) : nil
        case "i've":
            let k = skip(i + 1)
            return w.has(k, ["got", "to"]) ? Promise(from: skip(k + 2), isDuty: true) : nil
        case "i":
            let k = skip(i + 1)
            guard k < w.count else { return nil }
            switch w.low[k] {
            case "will", "shall": return Promise(from: skip(k + 1))
            case "must", "gotta": return Promise(from: skip(k + 1), isDuty: true)
            case "am":
                let g = skip(k + 1)
                if w.has(g, ["going", "to"]) { return isPlace(w, g + 2) ? nil : Promise(from: skip(g + 2)) }
                return w.has(g, ["gonna"]) ? Promise(from: skip(g + 1)) : nil
            case "need", "have":
                if w.has(k + 1, ["to"]) { return Promise(from: skip(k + 2), isDuty: true) }
                return w.has(k, ["have", "got", "to"]) ? Promise(from: skip(k + 3), isDuty: true) : nil
            case "promised", "told", "said", "agreed", "offered":
                // "I promised Anna I'd send her the lease", "I promised to call"
                for j in (k + 1)..<max(k + 1, min(k + 6, w.count)) {
                    if w.low[j] == "i'd" { return Promise(from: skip(j + 1)) }
                    if w.has(j, ["i", "would"]) { return Promise(from: skip(j + 2)) }
                    if w.low[j] == "to", w.low[k] != "said", w.low[k] != "told" { return Promise(from: skip(j + 1)) }
                }
                return nil
            default: return nil
            }
        case "ich":
            guard i + 1 < w.count else { return nil }
            let v = w.low[i + 1]
            if v == "werde" { return Promise(from: i + 2) }
            if v == "muss" || v == "will" { return Promise(from: i + 2, isDuty: true) }
            return isDoing(v) && w.at[i + 1].lowerBound != w.text.startIndex && w.text[w.at[i + 1].lowerBound].isLowercase ? Promise(from: i + 2, verb: v) : nil
        case "werde" where w.has(i + 1, ["ich"]): return Promise(from: i + 2)
        case "muss" where w.has(i + 1, ["ich"]): return Promise(from: i + 2, isDuty: true)
        default:
            // "Morgen schicke ich Anna den Vertrag"
            guard i > 0, w.has(i + 1, ["ich"]), isDoing(x), w.text[w.at[i].lowerBound].isLowercase else { return nil }
            return Promise(from: i + 2, verb: x)
        }
    }

    private static func isDoing(_ v: String) -> Bool { short.contains(v) || v.count > 3 && v.hasSuffix("e") && !noPromise.contains(v) }

    /// "going to the dentist", "going to Berlin"
    private static func isPlace(_ w: Worded, _ k: Int) -> Bool {
        guard k < w.count else { return true }
        return ["the", "a", "an", "my", "our", "his", "her", "their", "bed", "work", "school", "sleep", "university", "uni", "college", "town", "church", "class"].contains(w.low[k]) || w.text[w.at[k].lowerBound].isUppercase
    }

    /// Nothing one does, or too vague to come back to.
    private static let still: Set<String> = ["be", "not", "never", "see", "think", "admit", "assume", "guess", "probably", "maybe", "perhaps", "possibly", "likely", "want", "know", "love", "like", "die", "miss", "always", "understand", "believe", "feel",
                                             "become", "stick", "pass", "say", "wait", "remember", "hopefully", "try", "stay", "live", "need", "rather", "regret", "hate", "sleep", "no", "meet",
                                             "sein", "haben", "werden", "sagen", "wissen", "sehen", "denken", "gestehen", "zugeben", "schlafen", "arbeiten", "müssen", "können", "bleiben", "warten", "treffen", "umbringen"]
    /// Choosing, or on it right now: a day makes them something to do.
    private static let weak: Set<String> = ["take", "use", "have", "keep", "go", "start", "look", "check", "read", "watch", "eat", "do", "make", "let", "get", "give", "add", "put", "leave", "drink", "order", "learn", "tell", "explain", "show", "paste", "work",
                                            "restart", "reboot", "install", "reinstall", "update", "upgrade", "run", "open", "close", "click", "type", "copy", "download", "upload", "switch", "turn", "rename", "delete", "remove", "refresh", "test", "save", "scan", "play", "listen",
                                            "nehmen", "gehen", "lesen", "schauen", "essen", "machen", "lernen", "lassen", "erklären", "zeigen", "benutzen"]
    private static let empty: Set<String> = ["it", "that", "this", "them", "him", "her", "so", "too", "again", "one", "something", "back", "up", "on", "in", "out", "off", "to", "at", "of", "with", "about", "das", "es", "ihn", "sie", "ihm", "ihr", "mich", "mir", "etwas", "was", "zu", "darum", "davon", "daran", "damit"]
    private static let person: Set<String> = ["them", "him", "her", "ihn", "sie", "ihm", "ihr"]
    private static let stops: Set<String> = ["because", "but", "since", "as", "though", "although", "unless", "weil", "aber", "da", "damit", "obwohl", "sobald", "denn", "sonst", "otherwise"]
    private static let gone: Set<String> = ["an", "ab", "auf", "aus", "ein", "mit", "vor", "zurück", "nach", "um", "weg", "los", "durch", "vorbei", "weiter", "fertig", "bei", "zu", "hin", "rein", "raus", "fest", "nochmal", "her", "zusammen", "statt", "frei"]

    /// What the rules find in a sentence.
    static func promises(in l: Line, calendar c: Calendar = .current) -> [LooseEnd] {
        guard !isRuledOut(l) else { return [] }
        let w = Worded(l.text), days = NamedDay.all(in: w, said: l.said, c)
        var out: [LooseEnd] = [], i = 0
        while i < w.count {
            guard let p = promise(w, i), p.from < w.count, !isQuoted(w, i), !isReported(w, i) else { i += 1; continue }
            var end = p.from, hadComma = false
            while end < w.count {
                if end > p.from {
                    if stops.contains(w.low[end]) || promise(w, end) != nil { break }
                    // a comma ends it, unless a list goes on: "milk, bread and eggs"
                    let before = w.text[w.at[end - 1].upperBound..<w.at[end].lowerBound]
                    if before.contains(where: { ";:–—(".contains($0) }) || before.contains(",") && ends(w, after: end, hadComma: hadComma) { break }
                    if before.contains(",") { hadComma = true }
                }
                end += 1
            }
            if let e = made(l, w, p, i, end, days) { out.append(e) }
            i = max(end, i + 1)
        }
        return out
    }

    /// Whether the word after a comma starts something else, and not the rest of a list.
    private static func ends(_ w: Worded, after k: Int, hadComma: Bool) -> Bool {
        if hadComma, ["and", "or", "und", "oder"].contains(w.low[k]) { return false }
        if ["i", "he", "she", "they", "we", "you", "and", "so", "then", "which", "who", "it", "that", "ich", "er", "sie", "wir", "und", "dann", "dass"].contains(w.low[k]) { return true }
        for j in k..<min(k + 4, w.count) {
            if j > k, ["and", "or", "und", "oder"].contains(w.low[j]) { return false }
            if w.behind(j) == "," { return false }
        }
        return true
    }

    /// Inside quotation marks somebody else is talking.
    private static func isQuoted(_ w: Worded, _ i: Int) -> Bool {
        let before = w.text[..<w.at[i].lowerBound]
        let opened = before.filter { "“„«".contains($0) }.count, shut = before.filter { "”»".contains($0) }.count
        return opened > shut || before.filter { $0 == "\"" }.count % 2 == 1
    }

    /// "Tom said I'll pay" and "what if I'll"
    private static func isReported(_ w: Worded, _ i: Int) -> Bool {
        for k in max(0, i - 3)..<i where ["said", "says", "thinks", "asked", "sagt", "sagte", "meint", "meinte"].contains(w.low[k]) {
            if k == 0 || !["i", "ich"].contains(w.low[k - 1]) { return true }
        }
        return i > 0 && ["what", "why", "how", "where", "when", "than", "until", "before", "after", "that", "think", "was", "wie", "warum", "wann", "bis", "bevor", "nachdem", "dass"].contains(w.low[i - 1])
    }

    private static func made(_ l: Line, _ w: Worded, _ p: Promise, _ at: Int, _ end: Int, _ days: [NamedDay.Found]) -> LooseEnd? {
        let said = w.low[p.from..<end], c = Calendar.current
        if isIf(w, from: p.from) { return nil }
        if l.to == .assistant, isToYou(w, from: p.from, to: end) { return nil }
        let isGerman = p.verb != nil || ["ich", "werde", "muss"].contains(w.low[at])
        if isGerman ? said.contains(where: not.contains) || said.contains(where: ifs.contains) || said.contains(where: hopes.contains) : not.contains(w.low[p.from]) || said.contains("guess") { return nil }

        // the day of this part, or else one named before it
        let day = days.first { $0.words.lowerBound >= p.from && $0.words.lowerBound < end } ?? days.first { $0.words.upperBound <= at }
        let inDays = Set(days.flatMap { Array($0.words) })
        var words = (p.from..<end).filter { !inDays.contains($0) && !(fillers.contains(w.low[$0]) && !isLast($0, p, w, end)) }
        while let k = words.last, ["and", "or", "then", "und", "oder", "for", "from", "to", "at", "für"].contains(w.low[k]) { words.removeLast() }
        guard let head = words.first else { return nil }

        var text: String
        if isGerman {
            guard let tail = words.last, let t = german(w, words, tail, p, isAssistant: l.to == .assistant, day: day) else { return nil }
            text = t
        } else {
            let verb = w.low[head]
            guard w.text[w.at[head].lowerBound].isLowercase, !still.contains(verb), !["get used", "get ready", "get better", "get back to you", "go with", "go for", "go ahead", "look forward"].contains(where: { w.has(head, $0.split(separator: " ").map(String.init)) }) else { return nil }
            if (p.isDuty && l.to == .assistant || weak.contains(verb)) && day == nil { return nil }
            guard isClear(w, words.dropFirst(), day) else { return nil }
            text = words.map { String(w.text[w.at[$0]]) }.joined(separator: " ")
            text = commas(w, words) ?? text
        }
        text = text.trimmingCharacters(in: .whitespaces)
        guard text.count > 3 else { return nil }
        if text.count > 70 { text = text.prefix(69).split(separator: " ").dropLast().joined(separator: " ") + "…" }
        return LooseEnd(text: text.prefix(1).uppercased() + text.dropFirst(), sentence: l.text, place: l.place, said: l.said, due: day.map { NamedDay.written($0.day, c) })
    }

    /// "Call her" on a day is enough to come back to; "do it" never is.
    private static func isClear(_ w: Worded, _ words: ArraySlice<Int>, _ day: NamedDay.Found?) -> Bool {
        words.contains { !empty.contains(w.low[$0]) || day != nil && person.contains(w.low[$0]) }
    }

    private static func isLast(_ k: Int, _ p: Promise, _ w: Worded, _ end: Int) -> Bool { p.verb != nil && k == end - 1 && gone.contains(w.low[k]) || ["auf", "wieder"].contains(w.low[k]) && k + 1 < end && w.low[k + 1] != "jeden" }

    /// The words as they were written, with their commas, where nothing between them was taken out.
    private static func commas(_ w: Worded, _ words: [Int]) -> String? {
        var out = ""
        for (n, k) in words.enumerated() {
            if n > 0 {
                let j = words[n - 1]
                out += j + 1 == k ? String(w.text[w.at[j].upperBound..<w.at[k].lowerBound]) : " "
            }
            out += w.text[w.at[k]]
        }
        return out.isEmpty ? nil : out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// "Anna den Vertrag schicken", from "ich werde … schicken" or "ich schicke …".
    private static func german(_ w: Worded, _ words: [Int], _ tail: Int, _ p: Promise, isAssistant: Bool, day: NamedDay.Found?) -> String? {
        var rest = words, verb: String
        if let v = p.verb {
            verb = infinitive(v)
            if gone.contains(w.low[tail]), words.count > 1 || w.low[tail] != "ein" { verb = w.low[tail] + verb; rest.removeLast() }
            // any day but a coming one can be meant: "ich schicke Anna oft Fotos"
            guard day != nil || w.low[p.from...].contains(where: { ["noch", "gleich", "später", "nachher", "bald", "dann"].contains($0) }) && !isAssistant else { return nil }
        } else {
            verb = w.low[tail]
            guard verb.hasSuffix("n"), verb.count > 3, w.text[w.at[tail].lowerBound].isLowercase else { return nil }
            rest.removeLast()
            if p.isDuty, isAssistant, day == nil { return nil }
        }
        guard !still.contains(verb), !(weak.contains(verb) && day == nil) else { return nil }
        guard isClear(w, rest[...], day) else { return nil }
        return [commas(w, rest) ?? "", verb].filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func infinitive(_ v: String) -> String {
        guard v.hasSuffix("e") else { return v + "en" }
        let stem = String(v.dropLast())
        if stem.hasSuffix("er"), stem.count > 3 { return stem + "n" }
        // "sammle", "wechsle"
        if stem.hasSuffix("l"), let b = stem.dropLast().last, !"aeiouäöülrh".contains(b) { return stem.dropLast() + "eln" }
        return stem + "en"
    }

    // MARK: done and off

    private static let past: [String: String] = ["sent": "send", "paid": "pay", "bought": "buy", "went": "go", "gone": "go", "wrote": "write", "written": "write", "told": "tell", "gave": "give", "given": "give", "got": "get", "made": "make", "took": "take", "taken": "take",
                                                 "brought": "bring", "found": "find", "did": "do", "done": "do", "met": "meet", "spoke": "speak", "spoken": "speak", "read": "read", "sold": "sell", "built": "build", "left": "leave", "put": "put", "cut": "cut", "let": "let",
                                                 "rang": "ring", "saw": "see", "drove": "drive", "swam": "swim", "ran": "run", "came": "come", "chose": "choose", "taught": "teach", "handed": "hand", "learnt": "learn", "hung": "hang", "dug": "dig", "fed": "feed", "set": "set"]

    /// What a sentence says was done: the verb as it stands, and the words behind it.
    private static func doing(_ w: Worded) -> (verb: String, isGerman: Bool)? {
        for i in w.low.indices {
            let x = w.low[i]
            if x == "i" || x == "i've" {
                var k = i + 1
                while k < w.count, fillers.contains(w.low[k]) || ["already", "have", "even"].contains(w.low[k]) { k += 1 }
                // "I did not call Tom"
                guard k < w.count, w.low[k] != "need", k + 1 == w.count || !not.contains(w.low[k + 1]) else { continue }
                if past[w.low[k]] != nil || w.low[k].hasSuffix("ed") && w.low[k].count > 4 { return (w.low[k], false) }
            }
            if ["habe", "hab"].contains(x), i > 0 && w.low[i - 1] == "ich" || w.has(i + 1, ["ich"]) || i == 0, !w.low[i...].contains(where: not.contains),
               let v = w.low[(i + 1)...].last(where: { $0.contains("ge") && ($0.hasSuffix("t") || $0.hasSuffix("en")) || $0.hasSuffix("iert") || ["überwiesen", "erledigt", "bezahlt", "besorgt", "verschickt", "verkauft", "bestellt", "unterschrieben"].contains($0) }) { return (v, true) }
        }
        return nil
    }

    private static let strong: [String: String] = ["überwiesen": "überweisen", "gebracht": "bringen", "geschrieben": "schreiben", "gesprochen": "sprechen", "gegeben": "geben", "abgegeben": "abgeben", "genommen": "nehmen", "gegangen": "gehen", "unterschrieben": "unterschreiben",
                                                   "getroffen": "treffen", "gefunden": "finden", "geholfen": "helfen", "geworfen": "werfen", "weggebracht": "wegbringen", "mitgebracht": "mitbringen", "zurückgebracht": "zurückbringen", "vorbeigebracht": "vorbeibringen"]

    /// "schickte", "geschickt" and "schicken" are the same doing.
    private static func isSame(_ said: String, _ verb: String, german: Bool) -> Bool {
        if german {
            if let s = strong[said] { return s == verb }
            func core(_ t: String) -> String {
                var s = t.replacingOccurrences(of: "ge", with: "")
                for e in ["en", "et", "t", "n"] where s.hasSuffix(e) { s = String(s.dropLast(e.count)); break }
                return s
            }
            return core(said) == core(verb)
        }
        if let p = past[said] { return p == verb }
        // "called", "moved", "carried", "planned"
        let s = String(said.dropLast(2)), less = String(s.dropLast())
        if s == verb || s + "e" == verb { return true }
        if s.hasSuffix("i") { return less + "y" == verb }
        return less == verb && s.last == verb.last
    }

    private static let backs = ["never mind", "nevermind", "forget it", "forget that", "forget about it", "scrap that", "scratch that", "changed my mind", "called it off", "not anymore", "doch nicht", "vergiss es", "vergiss das", "hat sich erledigt", "lass ich", "lieber nicht"]

    /// "I didn't call Tom yet", "I mustn't forget to", "not before Friday": a no that leaves it to be done.
    private static let stays: Set<String> = ["yet", "still", "know", "sure", "remember", "forget", "forgot", "did", "didn't", "until", "till", "before", "when", "how", "can't", "cannot",
                                             "noch", "weiß", "vergessen", "vergesse", "bis", "bevor", "konnte", "kann"]

    private static let small: Set<String> = ["the", "and", "her", "his", "their", "for", "with", "about", "that", "this", "den", "der", "die", "das", "dem", "ein", "eine", "einen", "einer", "und", "mit", "für", "bei", "von", "vom", "zum", "zur", "über", "meine", "meinen", "from", "some", "them", "him", "will", "ich", "habe"]

    private static func things(_ t: String) -> Set<String> { Set(Worded(t).low.filter { $0.count > 2 && !small.contains($0) }) }

    /// The open ones these sentences say are done or off. `open` holds what was found in the same reading too.
    static func closed(by lines: [Line], among open: [LooseEnd]) -> [UUID] {
        var out: [UUID] = [], left = open.map { (end: $0, words: Worded($0.text).low, things: things($0.text)) }
        for l in lines where !left.isEmpty {
            let w = Worded(l.text)
            guard w.count > 0, !l.text.hasSuffix("?") else { continue }
            // "she asked if I paid it" says nothing
            let low = w.low.joined(separator: " "), done = w.low.contains(where: ifs.contains) ? nil : doing(w)
            let isBack = w.count <= 12 && (backs.contains(where: { low.contains($0) }) || low.hasPrefix("actually no") || low == "i won't")
            let isDone = [" is done", " are done", "ist erledigt", "sind erledigt", " is sent", " is paid"].contains(where: { low.contains($0) })
            let isNot = w.low.contains(where: mine.contains) && w.low.contains(where: not.contains) && !w.low.contains(where: { stays.contains($0) || ifs.contains($0) })
            // most sentences say none of it
            guard done != nil || isDone || isNot || isBack else { continue }
            left.removeAll { out.contains($0.end.id) }
            let before = left.filter { $0.end.said <= l.said && $0.end.sentence != l.text }, said = things(l.text)
            func about(_ e: (end: LooseEnd, words: [String], things: Set<String>), without verb: String?) -> Bool {
                let t = e.things.filter { $0 != verb }
                return !t.isEmpty && t.intersection(said).count * 5 >= t.count * 3
            }
            if let (v, isGerman) = done {
                out += before.filter { e in
                    guard let verb = isGerman ? e.words.last : e.words.first, isSame(v, verb, german: isGerman) || ["done", "did", "finished", "erledigt"].contains(v) else { return false }
                    return about(e, without: verb)
                }.map(\.end.id)
                continue
            }
            if isDone {
                out += before.filter { about($0, without: $0.words.first) }.map(\.end.id)
                continue
            }
            // "I won't send Anna the lease after all"
            if isNot {
                let off = before.filter { !$0.things.isEmpty && $0.things.isSubset(of: said) }.map(\.end.id)
                if !off.isEmpty { out += off; continue }
            }
            if isBack, let last = before.last(where: { $0.end.place.id == l.place.id && l.said.timeIntervalSince($0.end.said) < 3600 }) { out.append(last.end.id) }
        }
        return out
    }

    /// Read without a model.
    public static func byRule(_ lines: [Line], open: [LooseEnd] = [], calendar c: Calendar = .current) -> Found {
        finished(lines.flatMap { promises(in: $0, calendar: c) }, lines: lines, open: open, closed: [])
    }

    private static func finished(_ new: [LooseEnd], lines: [Line], open: [LooseEnd], closed: [UUID]) -> Found {
        let gone = Set(LooseReading.closed(by: lines, among: open + new)).union(closed)
        return Found(new: new.filter { !gone.contains($0.id) }, closed: open.map(\.id).filter(gone.contains))
    }

    // MARK: a model

    /// What's worth a model's time: most sentences can't be a promise. `done`: also those that say something was done.
    public static func worth(_ lines: [Line], done: Bool) -> [Line] {
        lines.filter { l in !isRuledOut(l) || done && !l.text.hasSuffix("?") && isPast(Worded(l.text)) }
    }

    /// As many lines as a small model reads at once.
    public static func portions(_ lines: [Line], letters: Int = 3000) -> [[Line]] {
        var out: [[Line]] = [[]], room = letters
        for l in lines {
            if l.text.count > room, !out[out.count - 1].isEmpty { out.append([]); room = letters }
            out[out.count - 1].append(l)
            room -= l.text.count + 12
        }
        return out.filter { !$0.isEmpty }
    }

    private static func letter(_ i: Int) -> String { String(UnicodeScalar(UInt8(65 + i))) }

    public static func prompt(_ lines: [Line], open: [LooseEnd], today: Date = Date(), calendar c: Calendar = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = c; f.timeZone = c.timeZone
        f.dateFormat = "EEEE yyyy-MM-dd"
        var last = ""
        let said = lines.enumerated().map { i, l in
            let day = f.string(from: l.said)
            defer { last = day }
            return (day == last ? "" : "Said on \(day):\n") + "\(i + 1) \(l.text.split(whereSeparator: \.isWhitespace).joined(separator: " "))"
        }.joined(separator: "\n")
        let known = open.prefix(26).enumerated().map { "\(letter($0)) \($1.text)" }.joined(separator: "\n")
        return """
        Today is \(f.string(from: today)). Below are numbered sentences that one person wrote or said. Pick the ones where they say that they themselves will do something later: a promise, a task, something they owe someone.
        Most sentences hold none. Leave out questions, wishes, maybes and ifs, what others will do, what they want from the assistant, choices like "I'll take the second one", habits, and what's already done or called off.
        One per line in this form: number | what they will do | day
        What they will do is 8 words at most, in their language, and starts with the doing: "Send Anna the lease". The day is YYYY-MM-DD if the sentence names one, or else -.\(known.isEmpty ? "" : "\nIf a sentence says that one of the open things is done or called off, write its letter in this form: done | letter")
        If there's nothing, reply NONE.\(known.isEmpty ? "" : "\n\nOpen things:\n\(known)")

        \(said)
        """
    }

    /// What a model picked. nil when its reply is no use: then the rules read the lines.
    /// `all`: what it was picked from, where something may be done or taken back that the model wasn't shown.
    public static func read(_ reply: String, lines: [Line], all: [Line]? = nil, open: [LooseEnd], calendar c: Calendar = .current) -> Found? {
        var new: [LooseEnd] = [], closed: [UUID] = [], used = false
        for row in reply.split(whereSeparator: \.isNewline) {
            let p = row.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " *-•`.\t")) }
            guard p.count >= 2 else { if p.first?.uppercased() == "NONE" { used = true }; continue }
            if p[0].lowercased() == "done" {
                if p[1].count == 1, let a = p[1].uppercased().unicodeScalars.first?.value, a >= 65, Int(a) - 65 < min(26, open.count) { closed.append(open[Int(a) - 65].id); used = true }
                continue
            }
            guard let n = Int(p[0]), lines.indices.contains(n - 1) else { continue }
            used = true
            let l = lines[n - 1]
            guard !isRuledOut(l) else { continue }
            let mine = promises(in: l, calendar: c)
            // the rules know this kind of sentence and what's in it doesn't count
            if mine.isEmpty, start(of: Worded(l.text)) != nil, l.to == .assistant, isToYou(Worded(l.text), from: 0) { continue }
            let text = p[1].trimmingCharacters(in: CharacterSet(charactersIn: "\"“”")), day = NamedDay.day(in: l.text, said: l.said, calendar: c)
            var due = day
            // rules read English and German; in another language the model's day has to do
            if due == nil, p.count > 2, start(of: Worded(l.text)) == nil, let d = NamedDay.date(p[2], c), d >= c.startOfDay(for: l.said), d < l.said.addingTimeInterval(400 * 86_400) { due = NamedDay.written(d, c) }
            if mine.count == 1, let d = mine[0].due { due = d }
            let words = Worded(text)
            let isTheirs = words.low.contains { t in t.count > 2 && Worded(l.text).low.contains { $0.prefix(4) == t.prefix(4) } }
            guard (3...90).contains(text.count), words.count <= 14, isTheirs else {
                if new.contains(where: { $0.sentence == l.text }) { continue }
                new += mine
                continue
            }
            new.append(LooseEnd(text: text.prefix(1).uppercased() + text.dropFirst(), sentence: l.text, place: l.place, said: l.said, due: due))
        }
        return used ? finished(new, lines: all ?? lines, open: open, closed: closed) : nil
    }
}

public extension LooseEnds {
    /// Takes in what came of reading.
    mutating func take(_ f: LooseReading.Found, at now: Date = Date()) {
        for id in f.closed { close(id, at: now) }
        add(f.new)
    }
}
