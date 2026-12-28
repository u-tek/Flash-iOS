/*
 * JournalEarlier.swift — asking an earlier you: the journal up to one day, answered only with
 * sentences that stand in it.
 *
 * A model may choose the sentences and put them in order. It's given them with numbers and answers
 * with numbers; if it writes a sentence out instead, that's looked for word for word in the entries
 * up to that day, and thrown out when it isn't there. What's shown is always the entry's own text,
 * never the model's. Without a model the sentences are found by the words that matter.
 */

import Foundation

public enum JournalEarlier {
    /// A sentence of an entry, as it stands there.
    public struct Line: Hashable, Sendable, Identifiable {
        public var entry: UUID, at: Date, text: String
        public var id: String { entry.uuidString + " " + text }
        public init(entry: UUID, at: Date, text: String) { self.entry = entry; self.at = at; self.text = text }
    }

    public struct Answer: Equatable, Sendable {
        /// None: nothing was written about it by then.
        public var lines: [Line] = []
        /// How many things a model wrote that stand nowhere.
        public var thrown = 0
        /// Found by their words: there was no model, or nothing it said could be used.
        public var byWords = false
    }

    /// Asks a model one thing. Nil: there's none, or it didn't answer.
    public typealias Ask = @Sendable (_ prompt: String, _ most: Int) async -> String?

    /// `day`: a day in the calendar; what was written on it counts.
    public static func answer(_ question: String, upTo day: Date, in all: [JournalEntry], most: Int = 5, calendar c: Calendar = .current,
                              date: @Sendable (Date) -> String, ask: Ask) async -> Answer {
        let entries = upTo(day, all, calendar: c)
        guard let last = entries.first(where: { !$0.text.isEmpty }) ?? entries.first else { return Answer() }
        guard let said = await ask(wordsPrompt(question, sample: last.text), 40), !Task.isCancelled else {
            return Answer(lines: found(question, in: entries, most: most), byWords: true)
        }
        let more = readWords(said), offer = offered(question, more: more, in: entries)
        guard let reply = await ask(prompt(question, offer, most: most, date: date), 160), !Task.isCancelled else {
            return Answer(lines: found(question, more: more, in: entries, most: most), byWords: true)
        }
        let pick = read(reply, offered: offer, in: entries, most: most)
        if !pick.lines.isEmpty || pick.isNothing { return Answer(lines: pick.lines, thrown: pick.thrown) }
        return Answer(lines: found(question, more: more, in: entries, most: most), thrown: pick.thrown, byWords: true)
    }

    // MARK: up to a day

    /// The entries up to the end of a day, newest first. A journal's day ends at four in the morning.
    public static func upTo(_ day: Date, _ all: [JournalEntry], calendar c: Calendar = .current) -> [JournalEntry] {
        let last = c.startOfDay(for: day)
        return all.filter { JournalCounts.day($0.at, c) <= last }.sorted { $0.at > $1.at }
    }

    /// The day it starts with: a year ago, or as far back as the journal goes.
    public static func start(_ all: [JournalEntry], now: Date = Date(), calendar c: Calendar = .current) -> Date {
        let today = JournalCounts.day(now, c), first = all.map(\.at).min().map { JournalCounts.day($0, c) } ?? today
        let back: [(Calendar.Component, Int)] = [(.year, 1), (.month, 6), (.month, 1), (.day, 7)]
        return back.lazy.compactMap { c.date(byAdding: $0.0, value: -$0.1, to: today) }.first { $0 >= first } ?? today
    }

    /// Questions about what came up most by then.
    public static func ideas(_ entries: [JournalEntry], not asked: [String] = [], most: Int = 3) -> [String] {
        var n: [String: Int] = [:]
        for t in entries.flatMap({ Set($0.topics) }) { n[t, default: 0] += 1 }
        let topics = n.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
        return Array(topics.lazy.map { "What did I say about \($0)?" }.filter { !asked.contains($0) }.prefix(most))
    }

    // MARK: the sentences

    /// Everything in an entry that its owner wrote: the text, and the answers to the questions after it.
    static func texts(_ e: JournalEntry) -> [String] { ([e.text] + e.debrief.map(\.answer)).filter { !$0.isEmpty } }

    /// Its sentences, each cut out of the entry just as it is.
    public static func lines(of e: JournalEntry) -> [Line] {
        texts(e).flatMap { Sentences.split($0) }.map { Line(entry: e.id, at: e.at, text: $0) }
    }

    /// Whether it's still there: entries are changed and deleted.
    public static func stands(_ l: Line, in e: JournalEntry?) -> Bool {
        e.map { e in e.id == l.entry && texts(e).contains { $0.contains(l.text) } } ?? false
    }

    // MARK: asking a model

    static func wordsPrompt(_ question: String, sample: String) -> String {
        """
        Someone looks something up in their old journal: \(question)
        Which words would stand in the sentences that answer it? Reply with one line of up to 8 single words, separated by commas, in the language of the journal. No names that weren't asked for.
        The journal sounds like this: \(sample.prefix(160))
        """
    }

    static func readWords(_ reply: String) -> [String] {
        Array(words(reply.split(whereSeparator: \.isNewline).first.map(String.init) ?? "").prefix(12))
    }

    /// The sentences under their days, numbered from 1.
    static func prompt(_ question: String, _ offer: [Line], most: Int, date: (Date) -> String) -> String {
        var text = "", day = ""
        for (i, l) in offer.enumerated() {
            let d = date(l.at)
            if d != day { text += "\n\(d)\n"; day = d }
            text += "[\(i + 1)] \(l.text)\n"
        }
        return """
        Someone asks what they thought in the past: \(question)
        Below are numbered sentences from their journal of that time. Choose the ones that answer the question, at most \(most), in the order that reads best.
        Reply with their numbers only, like this: 4, 12, 7
        If none of them is about it, reply 0. Write nothing of your own.
        \(text)
        Question: \(question)
        """
    }

    struct Pick: Equatable {
        var lines: [Line] = []
        var thrown = 0
        /// It said that none of them fits.
        var isNothing = false
    }

    /// The sentences a reply points at or quotes. Only what stands in `entries`, word for word, gets through.
    static func read(_ reply: String, offered: [Line], in entries: [JournalEntry], most: Int = 5) -> Pick {
        var pick = Pick()
        let said = Array(reply.split(whereSeparator: \.isNewline).map(String.init).filter { !words($0).isEmpty }.prefix(24))
        let shown = offered.map { words($0.text) }
        lazy var pages = entries.flatMap(Self.pages)

        func add(_ new: [Line]) { for l in new where pick.lines.count < most && !pick.lines.contains(l) { pick.lines.append(l) } }

        /// The whole sentences a quote is from.
        func find(_ q: [String], label: Int? = nil) -> [Line]? {
            if let n = label, shown.indices.contains(n - 1), shown[n - 1] == q || q.count > 1 && run(q, in: shown[n - 1]) != nil { return [offered[n - 1]] }
            if let i = shown.firstIndex(of: q) { return [offered[i]] }
            guard q.count >= 4 else { return nil }   // too short to be sure where it's from
            if let i = shown.firstIndex(where: { run(q, in: $0) != nil }) { return [offered[i]] }
            for p in pages { if let r = run(q, in: p.words) { return Array(p.lines[p.at[r.lowerBound]...p.at[r.upperBound - 1]]) } }
            return nil
        }

        func quoted(_ t: String) -> [Line]? {
            if let l = find(words(t)) { return l }
            if let m = t.firstMatch(of: #/^[\s\-*•>\[(]*(\d{1,3})[\]).:|\-–\s]+(.+)$/#), let l = find(words(String(m.output.2)), label: Int(m.output.1)) { return l }
            if let m = t.firstMatch(of: #/["“”„«](.+)["“”»«]/#) { return find(words(String(m.output.1))) }
            return nil
        }

        var i = 0
        while i < said.count {
            if let n = numbers(said[i], of: offered.count) {
                if n.allSatisfy({ $0 == 0 }) { pick.isNothing = true }
                add(n.compactMap { offered.indices.contains($0 - 1) ? offered[$0 - 1] : nil })
                i += 1
                continue
            }
            // a quote may run over a few lines
            var took = 0
            for n in 1...4 where took == 0 && i + n <= said.count {
                if let l = quoted(said[i..<(i + n)].joined(separator: " ")) { add(l); took = n }
            }
            if took == 0 { pick.thrown += 1 }
            i += max(1, took)
        }
        let none: Set = ["none", "nothing", "no", "keine", "nichts", "ninguna", "nada", "aucune", "rien", "nessuna", "niente", "geen", "niets"]
        if let first = words(reply).first, none.contains(first), words(reply).count <= 4 { pick.isNothing = true; pick.thrown = 0 }
        if !pick.lines.isEmpty { pick.isNothing = false }
        return pick
    }

    /// "3, 7 and 12", "[4]", "Sentences 4, 9". Nil when it's anything else, like a sentence with a number in it.
    static func numbers(_ line: String, of count: Int) -> [Int]? {
        // a list that counts its own lines: "1. 14"
        if let m = line.firstMatch(of: #/^\s*\d{1,2}[.)]\s+\[?(\d{1,3})\]?\W*$/#), let n = Int(m.output.1), n <= count { return [n] }
        let w = words(line), n = w.compactMap { Int($0) }, rest = w.count - n.count
        guard !n.isEmpty, n.allSatisfy({ $0 <= count }) else { return nil }
        let isList = rest == 0 || n.count > 1 && rest < n.count || rest == 1 && Int(w[0]) == nil
        return isList ? n : nil
    }

    // MARK: word for word

    /// A text's words with the sentence each of them is in.
    private struct Page { var lines: [Line] = [], words: [String] = [], at: [Int] = [] }

    private static func pages(_ e: JournalEntry) -> [Page] {
        texts(e).map { t in
            var p = Page()
            for (i, s) in Sentences.split(t).enumerated() {
                let w = words(s)
                p.lines.append(Line(entry: e.id, at: e.at, text: s))
                p.words += w
                p.at += Array(repeating: i, count: w.count)
            }
            return p
        }
    }

    private static func run(_ q: [String], in all: [String]) -> Range<Int>? {
        guard let first = q.first, all.count >= q.count else { return nil }
        return (0...(all.count - q.count)).first { all[$0] == first && all[$0..<($0 + q.count)].elementsEqual(q) }.map { $0..<($0 + q.count) }
    }

    /// The words of a text in order, without capitals, punctuation and kinds of quote marks. Where
    /// a script has no spaces, every character counts as one.
    static func words(_ t: String) -> [String] {
        var out: [String] = [], word = ""
        func end() { if !word.isEmpty { out.append(word); word = "" } }
        for ch in t {
            if "'’‘ʼ＇".contains(ch) || ch.unicodeScalars.allSatisfy({ $0.properties.generalCategory == .format }) { continue }   // don't, don’t
            if !ch.isLetter && !ch.isNumber { end() } else if hasNoSpaces(ch) { end(); out.append(String(ch)) } else { word += ch.lowercased() }
        }
        end()
        return out
    }

    /// Thai, Lao, Burmese, Khmer, Japanese, Chinese.
    static func hasNoSpaces(_ c: Character) -> Bool {
        switch c.unicodeScalars.first?.value ?? 0 {
        case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF: true
        default: false
        }
    }

    // MARK: by the words that matter

    /// The sentences that share the most with the question, in the order they were written.
    static func found(_ question: String, more: [String] = [], in entries: [JournalEntry], most: Int = 5) -> [Line] {
        let all = scored(question, more, entries, topics: false)
        guard let best = all.first?.score else { return [] }
        var out: [(place: Int, line: Line)] = [], said = Set<[String]>()
        for s in all where s.score >= best / 2 && out.count < most && said.insert(words(s.line.text)).inserted { out.append((s.place, s.line)) }
        return out.sorted { ($0.line.at, $0.place) < ($1.line.at, $1.place) }.map(\.line)
    }

    /// What a model chooses from, oldest first: what fits the words, and the last things before that
    /// day for a question like "What was I afraid of?".
    static func offered(_ question: String, more: [String] = [], in entries: [JournalEntry], most: Int = 40, letters: Int = 5000) -> [Line] {
        var out: [Line] = [], said = Set<[String]>(), room = letters
        func add(_ l: Line, _ most: Int) {
            guard out.count < most, l.text.count <= room, said.insert(words(l.text)).inserted else { return }
            out.append(l)
            room -= l.text.count
        }
        for s in scored(question, more, entries, topics: true) { add(s.line, most * 2 / 3); if out.count >= most * 2 / 3 { break } }
        for e in entries { for l in lines(of: e) { add(l, most) }; if out.count >= most || room < 40 { break } }
        let place = Dictionary(entries.enumerated().map { ($0.element.id, $0.offset) }) { a, _ in a }
        // in an entry they stay in their own order
        let order = Dictionary(Set(out.map(\.entry)).compactMap { id in place[id].map { entries[$0] } }.flatMap { lines(of: $0).enumerated().map { ($0.element.id, $0.offset) } }) { a, _ in a }
        return out.sorted { a, b in a.entry == b.entry ? (order[a.id] ?? 0) < (order[b.id] ?? 0) : (place[a.entry] ?? 0) > (place[b.entry] ?? 0) }
    }

    /// Every sentence that has a word of the question, the best first. A word that's rare in the
    /// journal says more than one that's everywhere. `place`: where it stands in the entries as they're given.
    private static func scored(_ question: String, _ more: [String], _ entries: [JournalEntry], topics: Bool) -> [(score: Double, place: Int, line: Line)] {
        let brief = brief(question), want = Array(keys(words(question), and: brief)), extra = Array(keys(more).subtracting(want))
        guard !want.isEmpty || !extra.isEmpty else { return [] }
        let all = entries.flatMap { e in lines(of: e).map { (line: $0, keys: keys(words($0.text), and: brief), topics: topics ? keys(words(e.topics.joined(separator: " "))) : []) } }
        let hits = all.map { s in (want + extra).map { q in s.keys.contains { alike($0, q) } } }
        let times = (want + extra).indices.map { i in hits.reduce(0) { $0 + ($1[i] ? 1 : 0) } }
        // a question about work, by someone who writes about work every other day: a word that's
        // everywhere still counts when it's what the question is about, after everything that's rarer
        let names = names(question), subjects = keys(entries.flatMap { $0.topics }.flatMap(words)), isAllThere = want.indices.allSatisfy { times[$0] > 0 }
        let weight = (want + extra).indices.map { i -> Double in
            let n = times[i]
            guard n > 0 else { return 0 }
            let rare = log(1 + Double(all.count) / Double(n)) * (i < want.count ? 1 : 0.6)   // the question's own words count more
            guard all.count >= 30, n > all.count / 5 else { return rare }
            return i < want.count && (isAllThere || names.contains(want[i]) || subjects.contains { alike($0, want[i]) }) ? rare * 0.1 : 0
        }
        var out: [(score: Double, place: Int, line: Line)] = []
        for (i, (s, hit)) in zip(all, hits).enumerated() {
            var score = hit.indices.reduce(0) { $0 + (hit[$1] ? weight[$1] : 0) }
            if !s.topics.isEmpty { score += 0.5 * Double(want.filter { q in s.topics.contains { alike($0, q) } }.count) }
            if score > 0 { out.append((score, i, s.line)) }
        }
        return out.sorted { ($0.score, $1.place) > ($1.score, $0.place) }
    }

    /// The words worth looking for; two characters in a row where there are no spaces. `brief`: short
    /// ones that count too.
    static func keys(_ w: [String], and brief: Set<String> = []) -> Set<String> {
        var out: Set<String> = []
        for (i, x) in w.enumerated() {
            if let c = x.first, x.count == 1, hasNoSpaces(c) {
                if i + 1 < w.count, let d = w[i + 1].first, w[i + 1].count == 1, hasNoSpaces(d) { out.insert(x + w[i + 1]) }
            } else if x.count > (isKorean(x) ? 1 : 2) || Int(x) != nil || brief.contains(x), !small.contains(x) { out.insert(x) }
        }
        return out
    }

    /// The words of a question with a capital that isn't only the one it starts with: "Jo", "TV".
    private static func names(_ question: String) -> Set<String> {
        let all = question.split { !$0.isLetter && !$0.isNumber && !"'’".contains($0) }
        return Set(all.enumerated().filter { i, x in x.first!.isUppercase && (i > 0 || x.count > 1 && x.allSatisfy(\.isUppercase)) }.flatMap { words(String($0.element)) })
    }

    /// The names with two letters, that would be too short to look for otherwise.
    private static func brief(_ question: String) -> Set<String> { names(question).filter { $0.count == 2 } }

    private static func isKorean(_ x: String) -> Bool { (0xAC00...0xD7A3).contains(x.unicodeScalars.first?.value ?? 0) }

    /// The same word, or another form of it: "Tom's" and "Tom", "wedding" and "weddings", "работа" and "работе".
    static func alike(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard a.first == b.first else { return false }
        let (s, l) = a.count < b.count ? (a, b) : (b, a), same = zip(s, l).prefix { $0 == $1 }.count
        // "엄마가", "엄마는": two syllables, and what a noun ends with
        if isKorean(s) { return same >= 2 && s.count - same <= 2 && l.count - same <= 3 }
        if same == s.count { return l == s + "s" || l == s + "es" || same >= 4 && l.count - s.count <= 3 }
        let isLatin = (s.unicodeScalars.first?.value ?? 0) < 0x0250
        return same >= (isLatin ? 5 : 4) && l.count - same <= 2
    }

    /// Words a question is made of, that say nothing about what it asks.
    private static let small: Set<String> = Set("""
        the and but for with from into over about that this these those there here then than what when where which who whom why how was were are been being have has had did does doing can could will would should shall may might must \
        you your yours him his her hers its our ours their theirs them they she not any some all more most much many just also ever never still again ago back once myself \
        say said says tell told think thought feel felt feeling write wrote written mean meant know knew want wanted like liked thing things something anything time times day days year years month week last \
        dont didnt wasnt ive im id \
        der die das den dem des ein eine einen einem und oder aber mit von vom zum zur für auf aus bei über nach was wann wer wen wem warum wieso weshalb welche war waren bin bist ist sind habe hatte haben hat ich du wir ihr sie mich mir mein meine dich dir dein nicht noch schon auch damals gesagt gedacht gefühlt geschrieben \
        les des une est sont était étais avec pour dans sur par que qui quoi quand comment pourquoi quel quelle mon mes moi ton tes pas plus mais ont avais avait dit pensé écrit \
        los las una uno del con por para que qué cómo cuándo dónde quién como cuando donde quien sobre era estaba fue mis más pero dije pensé escribí sentí \
        gli una uno del della con per che chi come quando dove perché era ero sono mio mia non più detto pensato scritto \
        het een van met voor naar over wat wie waar wanneer waarom hoe ben was heb had mijn niet \
        dos das uma com por para que como quando onde quem porque sobre era estava foi meu minha não mais disse pensei \
        что как где когда кто почему это был была было были меня мне мой моя мои про обо для или чем себя
        """.split(whereSeparator: \.isWhitespace).map(String.init))
}
