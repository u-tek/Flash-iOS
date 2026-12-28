import XCTest
@testable import HubKit

final class JournalEarlierTests: XCTestCase {
    private var c: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Australia/Sydney")!; return c }()
    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 21) -> Date { c.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    private func entry(_ at: Date, _ text: String, topics: [String] = []) -> JournalEntry { var e = JournalEntry(at: at, text: text); e.topics = topics; return e }

    private lazy var tom = entry(at(2025, 3, 3), "Tom asked me to be his best man. I said yes before he finished the sentence. Slept badly.", topics: ["Tom"])
    private lazy var speech = entry(at(2025, 5, 9), "I don’t know how to begin the speech. “Keep it short,” Ana says, and she’s right.\nWalked home in the rain\nwithout a coat.", topics: ["Wedding"])
    private lazy var after = entry(at(2025, 6, 13), "Tom cried during my speech. I’d do it again tomorrow.", topics: ["Tom"])
    private lazy var all = [after, speech, tom]

    private func read(_ reply: String, upTo d: Date? = nil) -> JournalEarlier.Pick {
        let e = JournalEarlier.upTo(d ?? at(2025, 6, 1), all, calendar: c)
        return JournalEarlier.read(reply, offered: e.reversed().flatMap(JournalEarlier.lines), in: e)
    }

    // MARK: the day

    func testNothingFromAfterTheDay() {
        XCTAssertEqual(JournalEarlier.upTo(at(2025, 5, 9, 0), all, calendar: c).map(\.id), [speech.id, tom.id], "the day itself counts, to its end")
        XCTAssertEqual(JournalEarlier.upTo(at(2025, 5, 8, 23), all, calendar: c).map(\.id), [tom.id])
        // written after midnight, it's still that evening's
        let late = entry(at(2025, 5, 10, 2), "Can’t sleep.")
        XCTAssertEqual(JournalEarlier.upTo(at(2025, 5, 9), [late], calendar: c).count, 1)
        XCTAssertEqual(JournalEarlier.upTo(at(2025, 5, 9), [entry(at(2025, 5, 10, 5), "Up early.")], calendar: c).count, 0)
        // a quote that's true, but from later
        let p = read("Tom cried during my speech.")
        XCTAssertEqual(p.lines, [])
        XCTAssertEqual(p.thrown, 1)
        XCTAssertEqual(read("Tom cried during my speech.", upTo: at(2025, 6, 13)).lines.map(\.text), ["Tom cried during my speech."])
        XCTAssertEqual(JournalEarlier.found("Did Tom cry during the speech? He cried", in: JournalEarlier.upTo(at(2025, 6, 1), all, calendar: c)).filter { $0.entry == after.id }, [])
    }

    func testTheDayItStartsWith() {
        XCTAssertEqual(JournalEarlier.start(all, now: at(2026, 12, 28), calendar: c), at(2025, 12, 28, 0))
        XCTAssertEqual(JournalEarlier.start(all, now: at(2025, 9, 20), calendar: c), at(2025, 3, 20, 0))
        XCTAssertEqual(JournalEarlier.start([after], now: at(2025, 6, 15), calendar: c), at(2025, 6, 15, 0))
        XCTAssertEqual(JournalEarlier.start([], now: at(2025, 6, 15), calendar: c), at(2025, 6, 15, 0))
    }

    // MARK: what a model says

    func testNumbers() {
        let offer = JournalEarlier.upTo(at(2025, 6, 1), all, calendar: c).reversed().flatMap(JournalEarlier.lines).map(\.text)
        XCTAssertEqual(offer, ["Tom asked me to be his best man.", "I said yes before he finished the sentence.", "Slept badly.", "I don’t know how to begin the speech.",
                               "“Keep it short,” Ana says, and she’s right.", "Walked home in the rain", "without a coat."])
        XCTAssertEqual(read("4, 1").lines.map(\.text), [offer[3], offer[0]], "in its order")
        XCTAssertEqual(read("Sentences 1, 2 and 4.").lines.count, 3)
        XCTAssertEqual(read("1. 4\n2. 2").lines.map(\.text), [offer[3], offer[1]])
        XCTAssertEqual(read("[2]").lines.map(\.text), [offer[1]])
        XCTAssertEqual(read("2, 2, 99").lines.count, 0, "a number that wasn't there: it made them up")
        XCTAssertEqual(read("3 March 2025").lines, [], "a day isn't a number of a sentence")
        for none in ["0", "None", "None of them.", "0.", "Nothing"] { XCTAssertTrue(read(none).isNothing, none); XCTAssertEqual(read(none).lines, []) }
        XCTAssertFalse(read("0\n2").isNothing)
    }

    func testOnlyWordForWord() {
        XCTAssertEqual(read("I said yes before he finished the sentence.").lines.map(\.entry), [tom.id])
        // one word changed, one left out, one added, two swapped
        for made in ["I said yes before he finished his sentence.", "I said yes before he finished sentence.", "I said yes right before he finished the sentence.", "I yes said before he finished the sentence.",
                     "2. I agreed before he finished the sentence.", "I was so happy for Tom.", "I felt honoured that Tom asked me."] {
            let p = read(made)
            XCTAssertEqual(p.lines, [], made)
            XCTAssertEqual(p.thrown, 1, made)
            XCTAssertFalse(p.isNothing)
        }
        // the good ones stay, the rest goes
        let p = read("- “Slept badly.”\n- I felt proud.\n- Tom asked me to be his best man.")
        XCTAssertEqual(p.lines.map(\.text), ["Slept badly.", "Tom asked me to be his best man."])
        XCTAssertEqual(p.thrown, 1)
    }

    func testPartOfASentenceShowsAllOfIt() {
        XCTAssertEqual(read("know how to begin the speech").lines.map(\.text), ["I don’t know how to begin the speech."], "“not” can't be left off")
        XCTAssertEqual(read("best man").lines, [], "two words prove nothing")
        XCTAssertEqual(read("1: best man").lines.map(\.text), ["Tom asked me to be his best man."])
    }

    func testCurlyQuotes() {
        for q in ["I don't know how to begin the speech.", "\"I don’t know how to begin the speech.\"", "4. “I don't know how to begin the speech”", "‘I don`t know how to begin the speech’".replacingOccurrences(of: "`", with: "ʼ")] {
            XCTAssertEqual(read(q).lines.map(\.text), ["I don’t know how to begin the speech."], q)
        }
        XCTAssertEqual(read("\"Keep it short,\" Ana says, and she's right.").lines.map(\.text), ["“Keep it short,” Ana says, and she’s right."])
        XCTAssertEqual(read("This one fits: \"Tom asked me to be his best man\", because it answers.").lines.map(\.entry), [tom.id])
    }

    func testQuotesOverLines() {
        // the reply is broken where the entry isn't
        XCTAssertEqual(read("I said yes\nbefore he finished\nthe sentence.\n4").lines.map(\.text), ["I said yes before he finished the sentence.", "I don’t know how to begin the speech."])
        // and the entry is where the reply isn't
        XCTAssertEqual(read("Walked home in the rain without a coat.").lines.map(\.text), ["Walked home in the rain", "without a coat."])
        // two sentences at once
        XCTAssertEqual(read("I said yes before he finished the sentence. Slept badly.").lines.count, 2)
        // never out of two entries
        XCTAssertEqual(read("Slept badly. I don’t know how to begin the speech.").lines, [])
    }

    func testOtherLanguages() {
        let e = [entry(at(2025, 1, 5), "今天我很开心。妈妈来了，我们一起做饭。"), entry(at(2025, 1, 4), "Heute war es schön am See. Über Größe reden wir später."),
                 entry(at(2025, 1, 3), "Работа не радует. Я хочу уйти."), entry(at(2025, 1, 2), "Le café était froid, l’accueil aussi."), entry(at(2025, 1, 1), "วันนี้ฝนตกหนักมาก")]
        let offer = e.reversed().flatMap(JournalEarlier.lines)
        func read(_ r: String) -> [String] { JournalEarlier.read(r, offered: offer, in: e).lines.map(\.text) }
        XCTAssertEqual(read("我们一起做饭"), ["妈妈来了，我们一起做饭。"])
        XCTAssertEqual(read("我们一起吃饭"), [], "cooked, not ate")
        XCTAssertEqual(read("„Über Größe reden wir später.“"), ["Über Größe reden wir später."])
        XCTAssertEqual(read("Uber Grosse reden wir spater."), [])
        XCTAssertEqual(read("я хочу уйти"), ["Я хочу уйти."])
        XCTAssertEqual(read("Le cafe\u{301} e\u{301}tait froid, l'accueil aussi"), ["Le café était froid, l’accueil aussi."], "the same letters, put together another way")
        XCTAssertEqual(read("ฝนตกหนักมาก"), ["วันนี้ฝนตกหนักมาก"])

        XCTAssertEqual(JournalEarlier.found("妈妈做饭好吃吗？", in: e).map(\.text), ["妈妈来了，我们一起做饭。"])
        XCTAssertEqual(JournalEarlier.found("Что я думал о работе?", in: e).map(\.text), ["Работа не радует."])
        XCTAssertEqual(JournalEarlier.found("Wie war es am See?", in: e).map(\.text), ["Heute war es schön am See."])
    }

    // MARK: by the words

    func testFindsByTheWordsThatMatter() {
        let e = JournalEarlier.upTo(at(2025, 6, 20), all, calendar: c)
        XCTAssertEqual(JournalEarlier.found("What did I think about Tom?", in: e).map(\.text), ["Tom asked me to be his best man.", "Tom cried during my speech."])
        XCTAssertEqual(JournalEarlier.found("What was I like then?", in: e), [], "only small words")
        XCTAssertEqual(JournalEarlier.found("What about the mortgage?", in: e), [])
        // Tom isn't tomorrow
        XCTAssertFalse(JournalEarlier.alike("tom", "tomorrow"))
        XCTAssertTrue(JournalEarlier.alike("toms", "tom"))
        XCTAssertTrue(JournalEarlier.alike("wedding", "weddings"))
        XCTAssertFalse(JournalEarlier.alike("happy", "happen"))
        // what's said every day doesn't count, and the same words aren't shown twice
        let days = (1...40).map { entry(at(2025, 7, $0 % 28 + 1), $0 == 9 ? "Coffee with Ana in Lisbon." : "Coffee and work.") }
        XCTAssertEqual(JournalEarlier.found("Coffee in Lisbon?", in: days).map(\.text), ["Coffee with Ana in Lisbon."])
    }

    func testWhatsWrittenAboutAllTheTimeIsStillFound() {
        let e = (1...40).map { entry(at(2025, 7, $0 % 28 + 1), $0 % 3 == 0 ? "Work ran late again, number \($0)." : "Read for an hour in the park, \($0).", topics: $0 == 3 ? ["Work"] : []) }
        // the first question the page itself comes up with
        XCTAssertEqual(JournalEarlier.ideas(e), ["What did I say about Work?"])
        let work = JournalEarlier.found("What did I say about work?", in: e)
        XCTAssertEqual(work.count, 5)
        XCTAssertTrue(work.allSatisfy { $0.text.hasPrefix("Work ran late") })
        // beside something that isn't there it says nothing by itself, unless it's a name or a subject
        let plain = e.map { x in var x = x; x.topics = []; return x }
        XCTAssertEqual(JournalEarlier.found("Was the park near the volcano?", in: plain), [])
        XCTAssertEqual(JournalEarlier.found("Did I enjoy Work?", in: plain).count, 5)
        XCTAssertEqual(JournalEarlier.found("Did I enjoy work?", in: e).count, 5)
        // and something rarer goes before it
        XCTAssertEqual(JournalEarlier.found("Did work go on in the storm?", in: e + [entry(at(2025, 7, 9), "Work stopped for the storm, nobody could drive."), entry(at(2025, 7, 10), "A storm all night.")]).map(\.text),
                       ["Work stopped for the storm, nobody could drive.", "A storm all night."])
    }

    func testShortNames() {
        let e = [entry(at(2025, 1, 5), "Jo came over. We watched TV. I’m so tired."), entry(at(2025, 1, 4), "엄마가 전화했다. 오늘은 비가 왔다.")]
        func found(_ q: String) -> [String] { JournalEarlier.found(q, in: e).map(\.text) }
        XCTAssertEqual(found("What did I think of Jo?"), ["Jo came over."])
        XCTAssertEqual(found("Did I watch TV with Jo?"), ["Jo came over.", "We watched TV."])
        XCTAssertEqual(found("What if I'm wrong, or I'd rather go so soon?"), [], "small words stay small")
        XCTAssertEqual(found("엄마는 뭐라고 했지?"), ["엄마가 전화했다."])
        XCTAssertFalse(JournalEarlier.alike("엄마", "엄격한"))
    }

    func testOffersWhatFitsAndWhatCameLast() {
        var e = (1...200).map { entry(at(2024, 1, 1).addingTimeInterval(Double($0) * 86_400), "Nothing much on day \($0), only rain.") }
        e[20].text = "Signed the contract for the flat. Hands shaking."
        let newest = JournalEarlier.upTo(at(2024, 6, 1), e, calendar: c), o = JournalEarlier.offered("Was I nervous about the flat?", in: newest)
        XCTAssertEqual(o.first?.text, "Signed the contract for the flat.")
        XCTAssertLessThanOrEqual(o.count, 40)
        XCTAssertEqual(o.map(\.at), o.map(\.at).sorted())
        XCTAssertEqual(o.last?.at, newest.first?.at)
        XCTAssertTrue(o.allSatisfy { JournalCounts.day($0.at, c) <= at(2024, 6, 1, 0) })
        XCTAssertLessThanOrEqual(o.reduce(0) { $0 + $1.text.count }, 5000)
    }

    // MARK: all of it

    private actor Model {
        var replies: [String?], prompts: [String] = []
        init(_ r: [String?]) { replies = r }
        func ask(_ p: String) -> String? { prompts.append(p); return replies.isEmpty ? nil : replies.removeFirst() }
    }

    private func answer(_ q: String, _ day: Date, _ replies: [String?]) async -> (JournalEarlier.Answer, [String]) {
        let m = Model(replies)
        let a = await JournalEarlier.answer(q, upTo: day, in: all, calendar: c, date: { "\(Int($0.timeIntervalSince1970))" }) { p, _ in await m.ask(p) }
        return (a, await m.prompts)
    }

    func testAnswers() async {
        // it chooses
        var (a, asked) = await answer("Was I ready for Tom’s wedding?", at(2025, 6, 1), ["wedding, speech, nervous", "4, 1"])
        XCTAssertEqual(a.lines.map(\.text), ["I don’t know how to begin the speech.", "Tom asked me to be his best man."])
        XCTAssertFalse(a.byWords)
        XCTAssertEqual(asked.count, 2)
        XCTAssertFalse(asked.contains { $0.contains("cried") }, "it isn't even told what came later")
        // it makes something up: the words find it
        (a, asked) = await answer("What did I say about Tom?", at(2025, 6, 1), ["Tom", "I was honoured and a little scared."])
        XCTAssertEqual(a, .init(lines: [.init(entry: tom.id, at: tom.at, text: "Tom asked me to be his best man.")], thrown: 1, byWords: true))
        // nothing fits
        (a, asked) = await answer("What about Tom’s dog?", at(2025, 6, 1), ["dog", "0"])
        XCTAssertEqual(a, .init())
        // no model: asked once, not twice
        (a, asked) = await answer("What did I say about Tom?", at(2025, 6, 1), [nil])
        XCTAssertEqual(a.lines.map(\.text), ["Tom asked me to be his best man."])
        XCTAssertTrue(a.byWords)
        XCTAssertEqual(asked.count, 1)
        // before anything was written
        (a, asked) = await answer("What did I say about Tom?", at(2025, 1, 1), ["Tom", "1"])
        XCTAssertEqual(a, .init())
        XCTAssertEqual(asked, [])
    }

    func testTheAnswersAfterAnEntryAreTheirWordsTheQuestionsArent() {
        var e = entry(at(2025, 2, 2), "Long day.")
        e.debrief = [.init(question: "What would have made it better?", answer: "Leaving at five, like I promised.")]
        XCTAssertEqual(JournalEarlier.lines(of: e).map(\.text), ["Long day.", "Leaving at five, like I promised."])
        XCTAssertEqual(JournalEarlier.read("What would have made it better?", offered: JournalEarlier.lines(of: e), in: [e]).lines, [])
    }

    func testItHasToBeStillThere() {
        let l = JournalEarlier.lines(of: tom)[1]
        XCTAssertTrue(JournalEarlier.stands(l, in: tom))
        XCTAssertFalse(JournalEarlier.stands(l, in: nil))
        var changed = tom
        changed.text = "Tom asked me to be his best man."
        XCTAssertFalse(JournalEarlier.stands(l, in: changed))
        XCTAssertFalse(JournalEarlier.stands(l, in: speech))
    }

    func testIdeas() {
        XCTAssertEqual(JournalEarlier.ideas(all, not: ["What did I say about Tom?"]), ["What did I say about Wedding?"])
        XCTAssertEqual(JournalEarlier.ideas(all, most: 1), ["What did I say about Tom?"])
    }
}
