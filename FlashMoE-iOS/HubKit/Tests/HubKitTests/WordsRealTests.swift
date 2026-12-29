import XCTest
@testable import HubKit

/// With the real files (LANGUAGE_DATA=folder with zh-words.bin and the others), which aren't in the repository.
final class WordsRealTests: XCTestCase {
    static func study(_ id: String = "zh-Hans", _ file: String = "zh-words.bin") throws -> LanguageStudy {
        guard let folder = ProcessInfo.processInfo.environment["LANGUAGE_DATA"] else { throw XCTSkip("no LANGUAGE_DATA") }
        return LanguageStudy(LanguagePacks.pack(id)!, words: try WordsFile(URL(fileURLWithPath: folder).appendingPathComponent(file)))
    }

    func testCutsALine() throws {
        let s = try Self.study()
        guard let path = ProcessInfo.processInfo.environment["WORDS_LINES"] else { return }
        let lines = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n")
        var out = ""
        let t = Date()
        for l in lines {
            let w = s.seen(String(l))
            for p in w {
                guard p.piece.isWord else { out += p.text + " "; continue }
                let more = p.spoken.isEmpty ? "" : ">" + p.spoken
                out += p.text + (p.piece.isName ? "*" : "") + "[" + p.reading + more + "] "
            }
            out += "\n"
        }
        print("TIME", Date().timeIntervalSince(t), lines.count)
        try out.write(toFile: path + ".out", atomically: true, encoding: .utf8)
    }

    /// The files as they're uploaded, with how long they take.
    func testTheRealFiles() throws {
        guard let folder = ProcessInfo.processInfo.environment["LANGUAGE_DATA"].map({ URL(fileURLWithPath: $0) }) else { throw XCTSkip("no LANGUAGE_DATA") }
        func time<T>(_ what: String, _ f: () throws -> T) rethrows -> T { let t = Date(); let x = try f(); print("TIME", what, Int(Date().timeIntervalSince(t) * 1_000_000), "us"); return x }
        for p in ["zh", "es"].map({ LanguagePacks.pack($0)! }) {
            for d in p.data where !d.file.isEmpty {
                let f = folder.appendingPathComponent(String(d.file.split(separator: "/").last!)), data = try Data(contentsOf: f)
                XCTAssertEqual(data.count, d.bytes, d.name)
                // the strokes are a file of another kind
                if d.file.contains("strokes") { XCTAssertGreaterThan(try StrokeBook(data).about.licence.count, 400); continue }
                XCTAssertFalse(try WordsBox(f).head.licences.values.contains { $0.count < 400 })
            }
        }
        let zh = try time("open zh") { try WordsFile(folder.appendingPathComponent("zh-words.bin")) }, es = try WordsFile(folder.appendingPathComponent("es-words.bin"))
        for (q, a) in [("umbrella", "雨伞"), ("to eat", "吃"), ("dog", "狗"), ("tomorrow", "明天"), ("beautiful", "漂亮"), ("train station", "火车站"), ("why", "为什么"), ("friend", "朋友"), ("expensive", "贵"), ("water", "水")] {
            let r = time("zh " + q) { zh.meaning(q, most: 4).map(\.text) }
            print("SAY", q, r); XCTAssertTrue(r.contains(a), q)
        }
        for (q, a) in [("umbrella", "paraguas"), ("to eat", "comer"), ("dog", "perro"), ("tomorrow", "mañana"), ("to be called", "llamar"), ("friend", "amigo")] {
            let r = time("es " + q) { es.meaning(q, most: 4).map(\.text) }
            print("SAY", q, r); XCTAssertTrue(r.contains(a), q)
        }
        for (f, w) in [("tengo", "tener"), ("fui", "ser"), ("casas", "casa"), ("niñas", "niña"), ("vamos", "ir"), ("sé", "saber"), ("comiendo", "comer"), ("dijeron", "decir"), ("buenas", "bueno"), ("quisiera", "querer"), ("levántate", "levantar"), ("ojos", "ojo"), ("está", "estar"), ("hecho", "hacer"), ("mejores", "mejor"), ("les", "les")] {
            print("SAY", f, es.entries(f).prefix(3).map(\.text), es.form(f)); XCTAssertEqual(es.entries(f).first?.text, w)
        }
        let parts = try WordsParts(folder.appendingPathComponent("zh-parts.bin"))
        print("SAY", time("parts") { parts.character("妈") } as Any); XCTAssertEqual(parts.character("妈")?.soundPart, "马")
        var s = LanguageStudy(LanguagePacks.pack("zh")!, words: zh)
        let known = zh.common(from: 1, count: 500).map { LanguageSign($0.item, .meaning, .right(guess: 0.05), rank: $0.rank) }, not = zh.common(from: 900, count: 300).map { LanguageSign($0.item, .meaning, .wrong, rank: $0.rank) }
        s.change { $0.take(known + not) }; s.change { $0.take(known + not) }
        print("SAY size", s.size)
        let sentences = try ReadingSentences(folder.appendingPathComponent("zh-sentences.bin"))
        for w in ["雨伞", "长", "高兴", "上海", "了", "图书馆"] {
            let r = time("sentences " + w) { sentences.find(w, s) }
            print("SAY", w, r.map { $0.text + " " + $0.meaning }); XCTAssertFalse(r.isEmpty)
        }
        let story = "小明今天很高兴。他早上去公园跑步，看见一只漂亮的小猫。小猫没有家，小明把它带回家，给它喝牛奶。妈妈回来以后吓了一跳，可是她也喜欢小猫。从那天起，小猫就住在他们家里了。"
        let l = time("level") { s.level(of: story) }
        print("SAY", l.share, l.how, l.new.map { $0.text + ($0.isHard ? "!" : "") }); print("SAY", ["愉快", "美丽", "迅速", "父亲"].map { ($0, s.easier($0).map(\.text)) })
        let line = LanguageStudy(LanguagePacks.pack("es")!, words: es)
        print("SAY", line.seen("Quiero que vengas a mi casa mañana por la tarde.").filter(\.piece.isWord).map { $0.text + "=" + ($0.word?.text ?? "?") + ":" + ($0.word?.meaning ?? "") })
        let c = WordsCheck.check("Yo quiere un café.", ["Yo quiero un café."], line); print("SAY", c.how, c.places)
    }
}
