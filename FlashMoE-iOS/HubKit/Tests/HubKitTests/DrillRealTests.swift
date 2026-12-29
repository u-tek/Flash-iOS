import XCTest
@testable import HubKit

/// With the real files (LANGUAGE_DATA), which aren't in the repository: how many words each exercise can be made for, and examples to read.
final class DrillRealTests: XCTestCase {
    static func file(_ name: String) throws -> URL {
        guard let folder = ProcessInfo.processInfo.environment["LANGUAGE_DATA"] else { throw XCTSkip("no LANGUAGE_DATA") }
        return URL(fileURLWithPath: folder).appendingPathComponent(name)
    }
    /// Somebody who knows about `n` words.
    static func study(_ n: Int, _ drills: [LanguageActivity] = []) throws -> LanguageStudy {
        let words = try WordsFile(file("zh-words.bin"))
        var s = LanguageStudy(LanguagePacks.pack("zh")!, words: words, phone: [.voice, .microphone, .listener, .finger, .model, .strokes, .texts], activities: LanguageActivity.all + [.sayTones, .trace] + drills)
        let signs = words.common(from: 1, count: n).map { LanguageSign($0.item, .meaning, .right(guess: 0.05), rank: $0.rank) } + words.common(from: n + 300, count: 200).map { LanguageSign($0.item, .meaning, .wrong, rank: $0.rank) }
        s.change { $0.take(signs); $0.take(signs) }
        return s
    }
    static func write(_ name: String, _ lines: [String]) throws {
        guard let d = ProcessInfo.processInfo.environment["DRILL_OUT"] else { return }
        try lines.joined(separator: "\n").write(toFile: d + "/" + name, atomically: true, encoding: .utf8)
    }
    /// Some of them, the same ones each time.
    static func some<T>(_ all: [T], _ n: Int = 40) -> [T] { var d = DrillDice(7); return Array(d.mix(all).prefix(n)) }

    func testTones() throws {
        var s = try Self.study(600)
        let t = Date(), sounds = DrillSounds(s.pack, s.words)
        print("TIME sounds", Date().timeIntervalSince(t), sounds.all.count)
        let top = s.words.common(from: 1, count: 1000), ear = DrillEar(sounds, s)
        let made = top.compactMap { ear.question($0.item) }
        print("COUNT ear", made.count, "of", top.count, "one", made.filter { $0.word.text.count == 1 }.count, "twins", made.filter { q in q.choices.enumerated().contains { $0 != q.right && $1.word != nil } }.count)
        func line(_ q: DrillTone) -> String { "\(q.say) \(q.word.reading) | " + q.choices.enumerated().map { i, c in "\(i == q.right ? "*" : "")\(c.reading) \(c.tones)\(c.curves) \(c.word?.text ?? "-")" }.joined(separator: " | ") }
        var out = Self.some(made).map(line)
        var r = Date()
        out.append("ROUND"); out += ear.round(12).map(line)
        print("TIME round", Date().timeIntervalSince(r))
        // somebody who takes 1 for 2 and has learned the single ones
        var signs: [LanguageResult] = sounds.all.filter { $0.syllables.count == 1 }.prefix(24).map { LanguageResult("ear", $0.word.item, .tone, .right) }
        for e in sounds.all.filter({ $0.tones == [1] }).prefix(8) { signs.append(LanguageResult("ear", e.word.item, .tone, .wrong, said: "2", want: "1")) }
        s.take(signs)
        let two = DrillEar(sounds, s)
        print("MIX", two.mix.pairs, two.isAlone, two.count)
        r = Date(); out.append("ROUND 1/2"); out += two.round(16).map(line)
        try Self.write("ear.txt", out)
    }

    func testPieces() throws {
        let s = try Self.study(1000), parts = try WordsParts(Self.file("zh-parts.bin")), book = try StrokeBook(Data(contentsOf: Self.file("zh-strokes.bin")))
        let t = Date(), p = DrillPieces(parts, book, s.words)
        print("TIME pieces", Date().timeIntervalSince(t), p.order.count)
        let top = s.words.common(from: 1, count: 1000), chars = p.order.filter { x in top.contains { $0.text.contains(x) } }
        let apart = chars.compactMap { p.apart($0, s) }
        print("COUNT chars", chars.count, "apart", apart.count, "words", top.filter { w in apart.contains { w.text.contains($0.text) } }.count, "sound", apart.filter { $0.pieces.contains { $0.role == .sound } }.count, "alike", apart.filter { $0.pieces.contains { $0.sound?.isAlike == true } }.count, "rhymes", apart.filter { $0.pieces.contains { $0.sound == .rhymes } }.count, "meaning", apart.filter { $0.pieces.contains { $0.role == .meaning } }.count, "strokes", apart.filter { $0.pieces.allSatisfy { !$0.strokes.isEmpty } }.count)
        print("NOSTROKES", apart.filter { !$0.pieces.allSatisfy { !$0.strokes.isEmpty } }.map(\.text).joined())
        try Self.write("apart.txt", Self.some(apart, 80).map { a in "\(a.text) \(a.reading) \(a.meaning) | " + a.pieces.map { "\($0.text) \($0.role) '\($0.gloss)' \($0.reading) \($0.sound.map { "\($0)" } ?? "") \($0.strokes) \($0.others.joined())" }.joined(separator: " | ") })
        try Self.write("strokes.txt", p.order.compactMap { p.apart($0, s) }.map { a in a.text + "\t" + a.pieces.map { $0.strokes.map(String.init).joined(separator: ",") }.joined(separator: "\t") })
        func says(_ x: String) -> String { let w = s.words.entries(x).first; return "\(x) \(w?.reading ?? "?") (\(w?.meanings.prefix(2).joined(separator: ", ") ?? "?"))" }
        func missing(_ x: String) -> String? {
            guard let m = p.missing(x, s) else { return nil }
            let c = m.choices.enumerated().map { ($0 == m.right ? "*" : "") + $1 }.joined(separator: " ")
            return "\(m.character.text) \(m.character.reading) \(m.character.meaning), without \(m.character.pieces[m.missing].text): \(c)"
        }
        func line(_ t: LanguageTask?) -> String? { t.map { t in "\(t.ask): *\(t.answer) of " + t.choices.map(says).joined(separator: " ") } }
        let kinds: [(String, (String) -> String?)] = [("missing", missing), ("about", { line(p.aboutWhat($0, s)) }), ("both", { line(p.soundAndMeaning($0, s)) })]
        for (name, f) in kinds {
            let r = Date(), all = chars.compactMap { c in f(c).map { (c, $0) } }
            print("COUNT", name, all.count, "words", top.filter { w in all.contains { w.text.contains($0.0) } }.count, "TIME each", Date().timeIntervalSince(r) / Double(chars.count))
            try Self.write(name + ".txt", Self.some(all.map(\.1), name == "missing" ? 40 : 90))
        }
    }

    func testSentences() throws {
        let s = try Self.study(800), book = try ReadingSentences(Self.file("zh-sentences.bin")), b = DrillSentences(book)
        var parsed: [(DrillParse, DrillSentence)] = [], t = Date(), short = 0
        for i in 0..<book.count { guard let x = book[i], x.text.count <= 15 else { continue }; short += 1; if let p = DrillParse.read(x.text, s) { parsed.append((p, DrillSentence(x.text, meaning: x.meaning, source: x))) } }
        print("COUNT parsed", parsed.count, "of", short, "TIME each", Date().timeIntervalSince(t) / Double(short))
        let top = s.words.common(from: 1, count: 1000)
        var gaps: [DrillGap] = [], extras: [DrillExtra] = [], orders: [DrillOrder] = []
        var by: [String: Int] = [:], with: [String: Set<String>] = [:]
        for (p, x) in parsed {
            for w in Set(p.words).sorted() { if let g = DrillSentences.gap(p, w, x, s) { gaps.append(g); by["gap " + w, default: 0] += 1; with["gap", default: []].formUnion(p.words) } }
            for w in DrillSentences.tooMany { if let e = DrillSentences.extra(p, w, x, s) { extras.append(e); by["extra " + w, default: 0] += 1; with["extra", default: []].formUnion(p.words) } }
            if let o = DrillSentences.order(p, x, seed: LanguageTasks.number(x.text)) { orders.append(o); with["order", default: []].formUnion(p.words) }
        }
        print("COUNT gaps", gaps.count, "extras", extras.count, "orders", orders.count)
        for k in by.keys.sorted() { print("COUNT by", k, by[k]!) }
        for (k, v) in with { print("COUNT words in", k, top.filter { v.contains($0.text) }.count) }
        func even<T>(_ all: [T], _ key: (T) -> String, _ n: Int) -> [T] { var d = DrillDice(3), g = Dictionary(grouping: d.mix(all), by: key); var out: [T] = []; while out.count < n, g.contains(where: { !$0.value.isEmpty }) { for k in g.keys.sorted() where !g[k]!.isEmpty { out.append(g[k]!.removeFirst()) } }; return out }
        func show(_ g: DrillGap) -> String {
            var out: [String] = []
            for i in 0...g.words.count {
                let mark: String = !g.isRight(i) ? "_" : g.places[0] == i ? "[*]" : "[+]"
                out.append(mark + (i < g.words.count ? g.words[i] : ""))
            }
            return g.word + ": " + out.joined(separator: " ") + "  | " + g.sentence.meaning
        }
        func show(_ e: DrillExtra) -> String {
            var out: [String] = []
            for (i, w) in e.words.enumerated() { out.append(i == e.extra ? "[" + w + "]" : w) }
            return out.joined(separator: " ") + "  | " + e.sentence.meaning
        }
        func show(_ o: DrillOrder) -> String {
            let right: String = o.right.map { $0.joined(separator: " ") }.joined(separator: " = ")
            let unsure: String = o.unsure.map { $0.joined(separator: " ") }.joined(separator: " = ")
            return right + (unsure.isEmpty ? "" : "  ? " + unsure) + "  | " + o.sentence.meaning
        }
        func kind(_ g: DrillGap) -> String { DrillParse.measures.contains(g.word) ? "M" : g.word }
        let g = even(gaps, kind, 110), e = even(extras, { $0.words[$0.extra] }, 90), o = even(orders, { String($0.right.count) }, 90)
        try Self.write("gaps.txt", g.map { show($0) })
        try Self.write("extras.txt", e.map { show($0) })
        try Self.write("orders.txt", o.map { show($0) })
        t = Date()
        let some = Self.some(top, 60)
        print("COUNT found", some.filter { b.order($0.text, s) != nil }.count, "of", some.count, "TIME each", Date().timeIntervalSince(t) / 60)
        for w in DrillSentences.placed + ["本", "杯", "张", "条", "只", "件"] { let g = b.gap(w, s); print("COUNT placed", w, g?.sentence.text ?? "-") }
        for w in DrillSentences.tooMany { let e = b.extra(w, s); print("COUNT too many", w, e?.words.joined(separator: " ") ?? "-") }
    }

    func testRain() throws {
        var s = try Self.study(1000)
        let top = s.words.common(from: 1, count: 1000)
        var dice = DrillDice(5), last = Set<String>(), lines: [String] = [], n = 0
        for w in top where DrillRain.fits(w, s) { let x = DrillMeanings.wrong(w, s, 3, not: last, &dice); if x.count == 3 { n += 1; last = Set(x); lines.append("\(w.text) \(w.meanings.prefix(3).joined(separator: ", ")) | " + x.joined(separator: " | ")) } }
        print("COUNT rain", n, "of", top.count, "TIME")
        try Self.write("rain.txt", Self.some(lines, 100))
        // two weeks later
        let now = Date().addingTimeInterval(14 * 86_400)
        s.change(at: now) { _ in }
        var r = DrillRain(s, seed: 1, at: now)!, t = 0.0, log: [String] = [], k = 0
        while !r.isOver(t), t < 80 { t += 0.1; for d in r.tick(t) { log.append("\(t) landed \(d.word.text)") }
            if let d = r.low, t - d.at > 2.2 { k += 1; if k % 4 != 0 { r.tap(k % 7 == 0 ? (d.right + 1) % 4 : d.right, at: t); log.append(String(format: "%.1f", t) + " tapped \(d.word.text) \(d.falls)") } else if t - d.at < d.falls { k -= 1; t += 0.4 } } }
        print("COUNT minute", r.caught, r.missed, t); print(log.suffix(40).joined(separator: "\n"))
    }

    func testLessons() throws {
        let s = try Self.study(400), book = try ReadingSentences(Self.file("zh-sentences.bin")), top = s.words.common(from: 1, count: 1000)
        let story = "小明有一只小猫。小猫很喜欢吃鱼。昨天小明去超市买鱼。超市里没有鱼。小明买了一个面包。小猫不喜欢面包。今天小明的朋友来了。朋友带了一条大鱼。小猫高兴极了。"
        let fits = top.filter { DrillLesson([$0.item], s) != nil }
        print("COUNT lesson words", fits.count, "with a sentence", Self.some(fits, 60).filter { !(DrillLesson([$0.item], s, sentences: book)?.sources.isEmpty ?? true) }.count, "of 60")
        var out: [String] = []
        for k in 0..<6 {
            let l = try XCTUnwrap(DrillLesson(Self.some(Array(top[(k * 100 + 200)..<(k * 100 + 300)]), 3 + k).map(\.item), story: k == 1 ? nil : story, s, sentences: book))
            print("COUNT lesson", k, "seconds", Int(l.seconds), "lines", l.lines.count)
            out += ["# \(k)"] + l.lines.map { x in (x.who == 0 ? "A " : "B ") + x.pieces.map { "[\($0.language)] \($0.text)" }.joined(separator: " ") + (x.gap > 1 ? "  (\(x.gap))" : "") }
        }
        try Self.write("lesson.txt", out)
    }
}
