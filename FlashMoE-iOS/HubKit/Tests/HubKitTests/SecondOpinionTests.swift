import XCTest
@testable import HubKit

final class SecondOpinionTests: XCTestCase {
    private let tower = BookPage(title: "Eiffel Tower", text: """
    The Eiffel Tower is a wrought-iron lattice tower on the Champ de Mars in Paris, France. It is named after the engineer Gustave Eiffel, whose company designed and built the tower from 1887 to 1889.

    Locally nicknamed "La dame de fer", it was constructed as the centerpiece of the 1889 World's Fair. The tower received 5,889,000 visitors in 2022. It was designated a monument historique in 1964.

    ## Height
    The tower is 330 metres (1,083 ft) tall, about the same height as an 81-storey building. Its base is square, measuring 125 metres (410 ft) on each side.

    Height | 330 m
    Opened | 31 March 1889
    """)
    private let physicist = BookPage(title: "Marie Curie", text: """
    Maria Salomea Skłodowska-Curie, known simply as Marie Curie, was a Polish and naturalised-French physicist and chemist who conducted pioneering research on radioactivity. She was born in Warsaw on 7 November 1867. She was the first woman to win a Nobel Prize, in 1903.

    She died on 4 July 1934, aged 66, at the Sancellemoz sanatorium in Passy, France, of aplastic anaemia.
    """)

    private func find(_ sentence: String, _ page: BookPage, question: String = "", file: StaticString = #filePath, line: UInt = #line) -> BookPassage? {
        let s = SecondOpinion.statements(in: sentence, question: question)
        XCTAssertEqual(s.count, 1, sentence, file: file, line: line)
        return s.first.flatMap(page.passage)
    }

    // MARK: Which sentences

    func testStatements() {
        let s = SecondOpinion.statements(in: """
        Great question! I looked it up for you.

        The Eiffel Tower is 330 metres tall.[1] It was designed by Gustave Eiffel's company and opened in 1889. Do you want to know more?

        ## Visiting
        - You should book early.
        - Around 5.9 million people went in 2022.
        - It's lovely at night.
        """)
        XCTAssertEqual(s.map(\.text), ["The Eiffel Tower is 330 metres tall.", "It was designed by Gustave Eiffel's company and opened in 1889.", "Around 5.9 million people went in 2022."])
        XCTAssertEqual(s[0].titles.first, "Eiffel Tower")
        XCTAssertTrue(s[1].about.contains("Eiffel Tower"), "what 'it' is")
        XCTAssertEqual(s.map(\.id), [0, 1, 2])
    }

    func testNoStatements() {
        for t in ["", "Sure, happy to help!", "It depends on what you like.", "```\nlet x = 1889\n```", "What do you mean?", "I think it was 1889."] {
            XCTAssertTrue(SecondOpinion.statements(in: t).isEmpty, t)
        }
    }

    func testFiguresFirstWhenThereAreMany() {
        let names = (0..<10).map { "Old writers praised the city of Verona\(["", " greatly", " often"][$0 % 3]) in long letters." }.joined(separator: " ")
        let s = SecondOpinion.statements(in: names + " The arena was built in 30 AD and seats 15,000 people. Verona has 255,000 inhabitants.", most: 4)
        XCTAssertEqual(s.count, 4)
        XCTAssertTrue(s.contains { $0.text.contains("15,000") } && s.contains { $0.text.contains("255,000") })
        XCTAssertEqual(s.map(\.id), s.map(\.id).sorted())
    }

    func testTitles() {
        XCTAssertEqual(SecondOpinion.statements(in: "The crew of Apollo 11 landed on 20 July 1969.").first?.titles.first, "Apollo 11")
        XCTAssertTrue(SecondOpinion.statements(in: "Der Physiker Albert Einstein wurde 1879 in Ulm geboren.").first!.titles.contains("Albert Einstein"))
        XCTAssertEqual(SecondOpinion.statements(in: "Water boils at 100 °C at sea level.").first?.titles, ["Water"])
    }

    // MARK: Found

    func testFoundWordForWord() {
        let p = find("The Eiffel Tower is 330 m tall.", tower)
        XCTAssertEqual(p?.words, "The tower is 330 metres (1,083 ft) tall, about the same height as an 81-storey building.")
        XCTAssertEqual(p?.after, " Its base is square, measuring 125 metres (410 ft) on each side.")
        XCTAssertTrue(p!.hasAll)
        XCTAssertTrue(tower.read.text.contains(p!.before + p!.words + p!.after))
        XCTAssertEqual(find("The tower got 5.9 million visitors in 2022.", tower, question: "Eiffel Tower")?.words, "The tower received 5,889,000 visitors in 2022.")
    }

    func testOtherFiguresAreFoundToo() {
        // never "wrong": the passage is shown, the reader judges
        let p = find("The Eiffel Tower is 300 metres tall.", tower)
        XCTAssertEqual(p?.words, "The tower is 330 metres (1,083 ft) tall, about the same height as an 81-storey building.")
        XCTAssertEqual(p?.hasAll, false)
        XCTAssertEqual(find("Marie Curie was born in Warsaw on 7 November 1868.", physicist)?.words, "She was born in Warsaw on 7 November 1867.")
        XCTAssertEqual(find("Marie Curie died in 1935.", physicist)?.words.hasPrefix("She died on 4 July 1934"), true)
    }

    func testUnitsAndDates() {
        XCTAssertEqual(find("The Eiffel Tower rises 1,083 feet high.", tower)?.words.contains("1,083 ft"), true)
        XCTAssertEqual(find("The Eiffel Tower opened on March 31, 1889.", tower)?.words, "Opened | 31 March 1889")
    }

    func testOtherLanguages() {
        XCTAssertEqual(find("Der Eiffel Tower ist 330 Meter hoch.", tower)?.words.contains("330 metres"), true)
        XCTAssertEqual(find("Marie Curie wurde am 7. November 1867 in Warschau geboren.", physicist)?.words, "She was born in Warsaw on 7 November 1867.")
        XCTAssertEqual(find("Marie Curie est née le 7 novembre 1867 à Varsovie.", physicist)?.words, "She was born in Warsaw on 7 November 1867.")
        let berlin = BookPage(title: "Berlin", text: "Berlin ist die Hauptstadt und ein Land der Bundesrepublik Deutschland. Die Großstadt ist mit rund 3,7 Millionen Einwohnern die bevölkerungsreichste Stadt der Europäischen Union. Die Fläche beträgt 891,1 km².")
        XCTAssertEqual(find("Berlin has about 3.7 million inhabitants.", berlin)?.words.contains("3,7 Millionen"), true)
        XCTAssertEqual(find("Berlin hat 3.700.000 Einwohner.", berlin)?.words.contains("3,7 Millionen"), true)
        XCTAssertEqual(find("Berlin covers 891 square kilometres.", berlin)?.words, "Die Fläche beträgt 891,1 km².")
    }

    /// The opening of an article says when someone was born and died without the words for it.
    func testLifespan() {
        let en = BookPage(title: "Albert Einstein", text: "Albert Einstein (14 March 1879 – 18 April 1955) was a theoretical physicist best known for the theory of relativity.")
        XCTAssertEqual(find("Einstein died in 1955.", en)?.hasAll, true)
        XCTAssertEqual(find("Albert Einstein was born on 14 March 1880.", en)?.hasAll, false)
        XCTAssertNotNil(find("He died in Princeton in 1955.", en, question: "Albert Einstein"))
        XCTAssertNil(find("Einstein moved to Bern in 1902.", en))
        let de = BookPage(title: "Albert Einstein", text: "Albert Einstein (* 14. März 1879 in Ulm; † 18. April 1955 in Princeton, New Jersey) war ein theoretischer Physiker.")
        XCTAssertEqual(find("Albert Einstein died on April 18, 1955.", de)?.hasAll, true)
        XCTAssertTrue(BookPage.isLifespan("Bach (1685–1750) was a composer."))
        XCTAssertFalse(BookPage.isLifespan("The tower (330 m) is tall."))
    }

    func testChinese() {
        let zh = BookPage(title: "珠穆朗玛峰", text: "珠穆朗玛峰是喜马拉雅山脉的主峰，位于中国与尼泊尔边境线上。海拔8848.86米，是世界最高峰。1953年5月29日，人类首次登顶。")
        XCTAssertEqual(find("珠穆朗玛峰高8848.86米。", zh)?.words, "海拔8848.86米，是世界最高峰。")
        XCTAssertNil(find("北京有2100万人口。", zh))
    }

    func testOtherWords() {
        let everest = BookPage(title: "Mount Everest", text: "Mount Everest is Earth's highest mountain. The first documented ascent was on 29 May 1953 by Tenzing Norgay and Edmund Hillary.")
        XCTAssertEqual(find("Mount Everest was first climbed in 1953.", everest)?.hasAll, true)
        XCTAssertEqual(find("Der Mount Everest wurde 1954 erstmals bestiegen.", everest)?.hasAll, false, "found, and the reader judges")
    }

    func testNamesOnly() {
        XCTAssertEqual(find("The Eiffel Tower is named after the engineer Gustave Eiffel.", tower)?.words.hasPrefix("It is named after the engineer Gustave Eiffel"), true)
    }

    // MARK: Not found

    func testNotFound() {
        XCTAssertNil(find("The Eiffel Tower weighs 10,100 tonnes.", tower), "nothing about its weight there")
        XCTAssertNil(find("The Louvre opened in 1793.", tower), "another building")
        XCTAssertNil(find("The Eiffel Tower is repainted every 7 years with 60 tonnes of paint.", tower))
        XCTAssertNil(find("Marie Curie discovered polonium in 1898.", physicist))
        XCTAssertNil(find("The Statue of Liberty is 93 metres tall.", tower), "a height, but not its")
        XCTAssertNil(find("Marie Curie wurde 1883 in Krakau getauft.", physicist))
    }

    /// "It" is what was spoken of before, not whatever else the sentence names.
    func testWhatItIs() {
        let s = SecondOpinion.statements(in: "The Grand Hotel is a landmark by Lake Como. It was built in Paris in 1889.")
        XCTAssertEqual(s.count, 2)
        XCTAssertEqual(s[1].lookUp.prefix(2), ["Grand Hotel", "Lake Como"])
        XCTAssertNil(tower.passage(for: s[1]))
        XCTAssertNotNil(tower.passage(for: SecondOpinion.statements(in: "The Eiffel Tower is well known all over France. It was built in Paris in 1889.")[1]))
    }

    func testEmptyPage() {
        XCTAssertNil(find("The Eiffel Tower is 330 m tall.", BookPage(title: "", text: "")))
        XCTAssertNil(find("The Eiffel Tower is 330 m tall.", BookPage(title: "Eiffel Tower", text: "## Height\n…")))
    }

    /// An article as long as the app reads takes a moment, not seconds.
    func testLongPage() {
        let text = String(repeating: "The council of Lyon met in 1245 and moved 3,200 people over 14 km of road to the new town near Geneva. ", count: 780)
        let t = Date()
        let page = BookPage(title: "Lyon", text: text)
        XCTAssertNotNil(find("In Lyon the council met in 1245.", page))
        XCTAssertLessThan(Date().timeIntervalSince(t), 20)
        print("a long page took \(Date().timeIntervalSince(t)) s")
    }
}
