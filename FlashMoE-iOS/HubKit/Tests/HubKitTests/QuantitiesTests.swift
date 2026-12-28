import XCTest
@testable import HubKit

final class QuantitiesTests: XCTestCase {
    private func one(_ s: String, file: StaticString = #filePath, line: UInt = #line) -> Quantity {
        let all = Quantity.all(in: s)
        XCTAssertEqual(all.count, 1, "\(s): \(all.map(\.text))", file: file, line: line)
        return all.first ?? Quantity(text: "", kind: .number)
    }
    private func same(_ a: String, _ b: String, file: StaticString = #filePath, line: UInt = #line) {
        let x = one(a, file: file, line: line), y = one(b, file: file, line: line)
        XCTAssertTrue(x.says(y), "\(a) = \(b): \(x) \(y)", file: file, line: line)
        XCTAssertTrue(y.says(x), "\(b) = \(a)", file: file, line: line)
    }
    private func differ(_ a: String, _ b: String, file: StaticString = #filePath, line: UInt = #line) {
        let x = one(a, file: file, line: line), y = one(b, file: file, line: line)
        XCTAssertFalse(x.says(y), "\(a) ≠ \(b): \(x) \(y)", file: file, line: line)
    }

    func testThousands() {
        for s in ["1,234,567", "1.234.567", "1 234 567", "1\u{a0}234\u{a0}567", "1\u{202f}234\u{202f}567", "1'234'567", "1’234’567", "1234567"] {
            XCTAssertEqual(one(s).readings.map(\.value), [1_234_567], s)
        }
        XCTAssertEqual(one("1,234.56").readings.map(\.value), [1234.56])
        XCTAssertEqual(one("1.234,56").readings.map(\.value), [1234.56])
        XCTAssertEqual(one("3,14").readings.map(\.value), [3.14])
        XCTAssertEqual(one("0.125").readings.map(\.value), [0.125])
        XCTAssertEqual(one("0,125").readings.map(\.value), [0.125])
        XCTAssertEqual(Set(one("1.200").readings.map(\.value)), [1200, 1.2], "either, until something says which")
        same("8,849 m", "8.849 Meter")
        same("8 849 mètres", "8849 metres")
        // a gap between two numbers isn't always a thousands mark
        XCTAssertEqual(Quantity.all(in: "in 2020 300 people came").map(\.text), ["2020", "300"])
        XCTAssertEqual(Quantity.all(in: "version 1.2.3").count, 0)
    }

    func testUnits() {
        same("29,032 ft", "8,849 m")
        same("8.8 km", "8,849 metres")
        same("100 °C", "212 °F")
        same("100 degrees Celsius", "100 °C")
        same("0 °C", "273.15 kelvin")
        same("300 km/h", "186 mph")
        same("83.8 Mio. Einwohner", "83.8 million people")
        same("9.98 million km²", "9,984,670 square kilometres")
        same("5 kg", "11 pounds")
        same("20 %", "20 percent")
        same("20 Prozent", "20%")
        differ("20 percent", "20 km")
        differ("8,849 m", "8,611 m")
        differ("5 kg", "5 km")
        XCTAssertEqual(one("a 5-km run").kind, .measure("length"))
        XCTAssertEqual(one("180 degrees").kind, .measure("angle"))
    }

    func testScalesAndMoney() {
        same("$2bn", "2 billion dollars")
        same("€3.5 million", "3,5 Millionen Euro")
        same("3,5 milliards d'euros", "€3.5 billion")
        same("2 mil millones de dólares", "$2 billion")
        same("USD 5 million", "$5m")
        same("1億2000万円", "120 million yen")
        same("14亿", "1.4 billion")
        differ("$5 million", "€5 million")
        XCTAssertEqual(Quantity.all(in: "The 5m rope").first?.kind, .measure("length"))
    }

    func testDates() {
        for s in ["July 20, 1969", "20 July 1969", "20. Juli 1969", "20 juillet 1969", "20 de julio de 1969", "20 luglio 1969", "20 juli 1969", "20 de julho de 1969",
                  "1969-07-20", "20.07.1969", "20. 7. 1969", "20/7/1969", "7/20/1969", "1969年7月20日", "20 июля 1969", "Jul 20, 1969", "20th of July 1969"] {
            XCTAssertEqual(one(s).days, [.init(year: 1969, month: 7, day: 20)], s)
        }
        XCTAssertEqual(one("March 1889").days, [.init(year: 1889, month: 3)])
        XCTAssertEqual(one("mai 1889").days, [.init(year: 1889, month: 5)])
        XCTAssertEqual(one("on 5 May").days, [.init(month: 5, day: 5)])
        XCTAssertEqual(one("3/4/1999").days.count, 2, "March or April")
        XCTAssertEqual(one("in 1889").days, [.init(year: 1889)])
        XCTAssertEqual(one("the 1960s").days, [.init(year: 1960)])
        XCTAssertEqual(one("die 1960er Jahre").days, [.init(year: 1960)])
        XCTAssertEqual(one("in 44 BC").kind, .number, "two digits could be anything")
        XCTAssertEqual(one("in 776 BC").days, [.init(year: -776)])
        XCTAssertEqual(one("776 v. Chr.").days, [.init(year: -776)])
        same("1969", "July 20, 1969")
        differ("1969", "1968")
        differ("July 1969", "June 1969")
        differ("776 BC", "776")
        XCTAssertEqual(Quantity.all(in: "He may march 5 miles").map(\.kind), [.measure("length")])
        XCTAssertEqual(one("In 1990 an earthquake struck").days, [.init(year: 1990)])
    }

    func testYearOrCount() {
        same("1500 members", "1,500 members")
        XCTAssertTrue(one("1500 members").isLike(one("1,520 members")))
        XCTAssertFalse(one("It opened in 1889.").isLike(one("1,889,000 visitors")))
        XCTAssertFalse(one("in 1889").mayBeCount)
    }

    func testWords() {
        same("seven moons", "7 moons")
        same("two million", "2,000,000")
        same("twenty-five days", "25 days")
        same("zwölf Monde", "12 Monde")
        XCTAssertTrue(Quantity.all(in: "One of the first, once called Otto, très bien").isEmpty)
    }

    func testRoundingAndRanges() {
        same("about 8,800 m", "8,848.86 m")
        same("roughly 11%", "11.3%")
        differ("10%", "14%")
        differ("7 moons", "8 moons")
        differ("100 people", "149 people")
        let r = Quantity.all(in: "10–20 km")
        XCTAssertEqual(r.map(\.kind), [.measure("length"), .measure("length")])
        XCTAssertEqual(r.first?.readings.first?.value, 10_000)
        XCTAssertEqual(Quantity.all(in: "between 10 and 20 million dollars").map(\.kind), [.money("usd"), .money("usd")])
        XCTAssertEqual(Quantity.all(in: "−40 °C").first?.readings.first?.value, -40)
    }

    func testOneUnitForTwo() {
        XCTAssertEqual(Quantity.all(in: "€20–30").map(\.kind), [.money("eur"), .money("eur")])
        XCTAssertEqual(Quantity.all(in: "$5–10 million").map { $0.readings[0].value }, [5e6, 10e6])
        XCTAssertEqual(Quantity.all(in: "5 to 10 million people").map { $0.readings[0].value }, [5e6, 10e6])
        XCTAssertEqual(Quantity.all(in: "$5 and 10 people").map(\.kind), [.money("usd"), .number])
        XCTAssertEqual(Quantity.all(in: "9–17 Uhr").map { $0.readings[0].value }, [540, 1020])
    }

    func testTimesOfDay() {
        same("10:30", "10.30 am")
        same("um 21 Uhr", "at 9 p.m.")
        same("à 10h30", "10.30 Uhr")
        same("9:15", "9 Uhr 15")
        same("12 am", "0:00")
        differ("9 am", "9 pm")
        differ("10:30", "10:45")
        XCTAssertEqual(one("10.30 m").kind, .measure("length"))
        XCTAssertEqual(one("Die 5 am Rhein").kind, .number)
        XCTAssertEqual(one("5 members").kind, .number)
    }

    func testNamesWithDigits() {
        XCTAssertTrue(Quantity.all(in: "The A20 chip, COVID-19, B12, 3D and Qwen4").isEmpty)
        XCTAssertEqual(Quantity.all(in: "約330メートル").first?.readings.first?.value, 330)
        XCTAssertEqual(Quantity.all(in: "建于1889年，高330米。").map(\.kind), [.date, .measure("length")])
    }

    func testOddText() {
        for s in ["", "   ", "1", ".", "1.", ",5", "5,", "1,,2", "$", "$ 5", "−", "- 5", "5 -", "1:2:3", "24:61", "年", "1年", "99999999999999999999", "٣٣٠", "½", "²", "1e9", "5'", "5 '", "Jan", "Jan.", "31.", "1/2/3", "May 2", "\n5\n"] {
            _ = Quantity.all(in: s)
            _ = Meaning(s)
            _ = ReadText(s).ranges
        }
    }

    /// Figures, dates and units thrown together in any order are read without a crash.
    func testAnyText() {
        let bits = ["1", "20", "330", "1889", "007", "99999999999999999999", "1.200,5", "1,200.50", "8 849", "3/4/1999", "1969-07-20", "10:30", "25:99", ".", ",", "-", "–", "/", ":", "(", ")", "%", "°", "€", "$", " ", " ", " ", "\n",
                    "km", "m", "ft", "°C", "million", "Mio.", "Millionen", "BC", "v. Chr.", "AD", "July", "20. Juli", "May", "March", "März", "du 3 au", "between", "and", "to", "the", "th", "st", "1st", "s", "'s", "1990s", "年", "7月", "20日", "1400万", "人", "¥", "half", "a", "one", "twenty", "Apollo", "Dr.", "not", "| ", "é", "👩‍🚀", "½", "٣", "**", "[1]", "#", "- "]
        var seed: UInt64 = 7
        func next(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
        for _ in 0..<600 {
            let text = (0..<(1 + next(9))).map { _ in bits[next(bits.count)] + (next(3) == 0 ? "" : " ") }.joined()
            let other = (0..<(1 + next(9))).map { _ in bits[next(bits.count)] + (next(3) == 0 ? "" : " ") }.joined()
            _ = SourceTrial.compare(AnswerLine.all(in: text), with: other)
            let page = BookPage(title: "Apollo", text: other)
            for s in SecondOpinion.statements(in: text) { _ = page.passage(for: s) }
        }
    }
}
