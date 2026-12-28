/*
 * Quantities.swift — the numbers, amounts, measures and dates in a text, read so that two
 * texts can be compared: "8,849 m", "8.849 m", "8 849 metres" and "29,032 ft" are the same
 * height, "20. Juli 1969", "July 20, 1969" and "1969-07-20" the same day. No model needed.
 */

import Foundation

/// A number as it was written, and what it can stand for.
public struct Quantity: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case number, percent, date
        /// "usd"
        case money(String)
        /// "length", "mass", …
        case measure(String)
    }
    /// One way to read it, in the base unit of its kind.
    public struct Reading: Hashable, Sendable {
        public var value: Double
        /// Half of the last place written: "8,800" may be 8,848 rounded.
        public var play: Double
    }
    /// What's known of a day.
    public struct Day: Hashable, Sendable {
        public var year: Int?
        public var month: Int?
        public var day: Int?
        public init(year: Int? = nil, month: Int? = nil, day: Int? = nil) { self.year = year; self.month = month; self.day = day }
    }

    public var text: String
    public var kind: Kind
    /// "1.200" is 1200 or 1.2; empty for a date.
    public var readings: [Reading] = []
    /// "3/4/1999" is in March or in April; empty for anything else.
    public var days: [Day] = []
    /// A year by its looks that may be a count too: "1500 members".
    public var mayBeCount = false
    /// Where it stands, in characters.
    var range = 0..<0
    /// What the number as written was multiplied by, and what was added.
    var factor = 1.0, plus = 0.0

    /// The same figure: rounded, in another unit, written another way, or with more of the date.
    public func says(_ other: Quantity) -> Bool {
        if kind == .date, other.kind == .date {
            return days.contains { a in other.days.contains { b in Self.agree(a, b) } }
        }
        if let y = bareYear, other.kind == .number { return other.readings.contains { $0.value == Double(y) } }
        if let y = other.bareYear, kind == .number { return readings.contains { $0.value == Double(y) } }
        guard isLike(other) else { return false }
        return readings.contains { a in other.readings.contains { b in Self.near(a, b) } }
    }

    /// Of the same kind, so one can be held against the other.
    public func isLike(_ other: Quantity) -> Bool {
        if kind == other.kind { return true }
        return (mayBeCount && other.kind == .number) || (other.mayBeCount && kind == .number)
    }

    /// A date, or a figure that's more than a small count: it would hardly be there by chance.
    public var isTelling: Bool {
        switch kind {
        case .date, .percent, .money, .measure: return true
        case .number: return readings.contains { abs($0.value) >= 10 || $0.value != $0.value.rounded() }
        }
    }

    private var bareYear: Int? {
        guard kind == .date, days.count == 1, let d = days.first, d.month == nil, d.day == nil else { return nil }
        return d.year
    }

    private static func agree(_ a: Day, _ b: Day) -> Bool {
        func fits(_ x: Int?, _ y: Int?) -> Bool { x == nil || y == nil || x == y }
        guard fits(a.year, b.year), fits(a.month, b.month), fits(a.day, b.day) else { return false }
        return (a.year != nil && b.year != nil) || (a.month != nil && b.month != nil)
    }

    private static func near(_ a: Reading, _ b: Reading) -> Bool {
        let gap = abs(a.value - b.value)
        if gap <= 1e-9 * max(abs(a.value), 1) { return true }
        return gap <= min(max(a.play, b.play), 0.03 * max(abs(a.value), abs(b.value))) * 1.0001
    }
}

extension Quantity {
    /// Every figure in a text, in order.
    public static func all(in text: String) -> [Quantity] {
        guard text.contains(where: { $0.isNumber }) || text.contains(where: \.isLetter) else { return [] }
        var s = Scanner(text)
        return s.run()
    }

    static func month(_ word: String) -> Int? { months[fold(word)] }

    static func fold(_ s: some StringProtocol) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    // MARK: Words for them

    private static let months: [String: Int] = {
        let all: [[String]] = [
            ["january", "jan", "januar", "jaenner", "janner", "janvier", "enero", "gennaio", "januari", "janeiro", "января", "январь", "stycznia"],
            ["february", "feb", "februar", "fevrier", "febrero", "febbraio", "februari", "fevereiro", "февраля", "февраль", "lutego"],
            ["march", "mar", "marz", "maerz", "mrz", "mars", "marzo", "maart", "marco", "марта", "март", "marca"],
            ["april", "apr", "avril", "abril", "aprile", "апреля", "апрель", "kwietnia"],
            ["may", "mai", "mayo", "maggio", "mei", "maio", "maj", "мая", "май", "maja"],
            ["june", "jun", "juni", "juin", "junio", "giugno", "junho", "июня", "июнь", "czerwca"],
            ["july", "jul", "juli", "juillet", "julio", "luglio", "julho", "июля", "июль", "lipca"],
            ["august", "aug", "aout", "agosto", "augustus", "августа", "август", "sierpnia"],
            ["september", "sep", "sept", "septembre", "septiembre", "settembre", "setembro", "сентября", "сентябрь", "wrzesnia"],
            ["october", "oct", "oktober", "okt", "octobre", "octubre", "ottobre", "outubro", "октября", "октябрь", "pazdziernika"],
            ["november", "nov", "novembre", "noviembre", "novembro", "ноября", "ноябрь", "listopada"],
            ["december", "dec", "dezember", "dez", "decembre", "diciembre", "dicembre", "dezembro", "декабря", "декабрь", "grudnia"],
        ]
        var out: [String: Int] = [:]
        for (i, names) in all.enumerated() { for n in names { out[fold(n)] = i + 1 } }
        return out
    }()

    private static let scales: [String: Double] = {
        let all: [(Double, [String])] = [
            (100, ["hundred", "hundert"]),
            (1e3, ["thousand", "thousands", "tausend", "tsd", "mille", "mil", "mila", "duizend", "tusen", "tusind", "tys", "tysiecy", "тысяч", "тысячи", "тысяча", "тыс"]),
            (1e6, ["million", "millions", "millionen", "mn", "mio", "mln", "millon", "millones", "milione", "milioni", "miljoen", "milhao", "milhoes", "miljon", "miljoner",
                   "millioner", "milion", "miliony", "milionow", "миллион", "миллиона", "миллионов", "млн"]),
            (1e9, ["billion", "billions", "bn", "milliarde", "milliarden", "mrd", "mld", "milliard", "milliards", "millardo", "miliardo", "miliardi", "miljard", "bilhao", "bilhoes",
                   "miljarder", "milliarder", "miliard", "miliardy", "miliardow", "миллиард", "миллиарда", "миллиардов", "млрд"]),
            (1e12, ["trillion", "trillions", "tn", "billionen", "billon", "billones", "biljoen", "триллион", "триллиона", "триллионов", "трлн"]),
        ]
        var out: [String: Double] = [:]
        for (v, names) in all { for n in names { out[fold(n)] = v } }
        return out
    }()

    /// Chinese, Japanese and Korean scales, written right after the digits.
    private static let eastern: [Character: Double] = ["百": 100, "千": 1e3, "万": 1e4, "萬": 1e4, "亿": 1e8, "億": 1e8, "兆": 1e12, "만": 1e4, "억": 1e8, "조": 1e12, "천": 1e3]

    private struct Unit { var kind: Kind; var factor: Double; var plus = 0.0 }

    private static let units: [String: Unit] = {
        var out: [String: Unit] = [:]
        func add(_ dimension: String, _ factor: Double, _ names: String) {
            for n in names.split(separator: " ") { out[fold(n)] = Unit(kind: .measure(dimension), factor: factor) }
        }
        add("length", 1, "m meter meters metre metres metern metros metro metri mètre mètres метр метра метров 米 メートル 미터 公尺")
        add("length", 1e3, "km kilometer kilometers kilometre kilometres kilometern kilomètre kilomètres kilometro kilometros chilometro chilometri км километр километра километров 公里 千米 キロメートル 킬로미터")
        add("length", 0.01, "cm centimeter centimeters centimetre centimetres zentimeter zentimetern centimètres centimetri centimetros см 厘米 センチメートル")
        add("length", 1e-3, "mm millimeter millimeters millimetre millimetres millimètres millimetri milimetros мм 毫米 ミリメートル")
        add("length", 1609.344, "mile miles mi meile meilen millas miglia mijl milhas")
        add("length", 0.3048, "ft foot feet fuss fuß pieds piedi voet")
        add("length", 0.0254, "inch inches zoll pouces pollici")
        add("length", 0.9144, "yd yard yards")
        add("length", 9.4607e15, "ly light-year light-years lichtjahr lichtjahre lichtjahren années-lumière 光年")
        add("length", 1.495979e11, "astronomical-unit astronomical-units")
        add("mass", 1, "kg kilogram kilograms kilogramm kilo kilos kilogrammes chilogrammi kilogramos quilos кг 公斤 千克 キログラム")
        add("mass", 1e-3, "g gram grams gramm gramme grammes grammi gramos gramas г 克 グラム")
        add("mass", 1e-6, "mg milligram milligrams milligramm мг 毫克")
        add("mass", 1e-9, "µg μg mcg microgram micrograms")
        add("mass", 1e3, "t tonne tonnes tonnen ton tons tonnellate toneladas tonn т тонн 吨 トン 톤")
        add("mass", 0.45359237, "lb lbs pound pounds pfund libras libbre pond")
        add("mass", 0.0283495, "oz ounce ounces unzen")
        add("area", 1, "m² m2 qm square-metres square-meters quadratmeter quadratmetern mètres-carrés 平方米")
        add("area", 1e6, "km² km2 qkm square-kilometres square-kilometers quadratkilometer quadratkilometern 平方公里 平方キロメートル")
        add("area", 1e4, "ha hectare hectares hektar ettari hectáreas")
        add("area", 4046.86, "acre acres")
        add("area", 2.589988e6, "square-miles mi² sq-mi")
        add("volume", 1, "l liter liters litre litres litern litri litros литр литров 升 リットル")
        add("volume", 1e-3, "ml milliliter milliliters millilitre millilitres мл 毫升")
        add("volume", 0.01, "cl")
        add("volume", 1e3, "m³ m3 kubikmeter cubic-metres cubic-meters")
        add("volume", 3.785412, "gallon gallons gal")
        add("speed", 1 / 3.6, "km/h kmh kph stundenkilometer км/ч")
        add("speed", 0.44704, "mph")
        add("speed", 1, "m/s")
        add("speed", 1e3, "km/s")
        add("speed", 0.514444, "knots kn knoten")
        add("temperature", 1, "°c c° celsius grad-celsius degrees-celsius ℃")
        for n in ["°f", "fahrenheit", "℉", "degrees-fahrenheit"] { out[n] = Unit(kind: .measure("temperature"), factor: 5.0 / 9, plus: -160.0 / 9) }
        for n in ["kelvin"] { out[n] = Unit(kind: .measure("temperature"), factor: 1, plus: -273.15) }
        add("angle", 1, "° degree degrees grad grados degrés gradi")
        add("time", 1, "s sec secs second seconds sekunde sekunden secondes segundos secondi seconden секунд 秒")
        add("time", 1e-3, "ms millisecond milliseconds millisekunden")
        add("time", 60, "min mins minute minutes minuten minutos minuti минут минуты 分 分钟 分間")
        add("time", 3600, "h hr hrs hour hours stunde stunden std heure heures hora horas ore uur час часа часов 小时 時間 시간")
        add("time", 86_400, "day days tag tage tagen jour jours día días giorni dag dagen dias день дня дней 天 日間")
        add("time", 604_800, "week weeks woche wochen semaine semaines semana semanas settimane weken недель 周 週間")
        add("time", 2_629_800, "month months monat monate monaten mois mes meses mesi maanden meses месяцев 个月 か月 ヶ月")
        add("time", 31_557_600, "year years yr yrs jahr jahre jahren ans année années año años anni anno jaar anos лет года 年間")
        add("century", 1, "century centuries jahrhundert jahrhunderts siècle siècles eeuw secolo 世纪 世紀")
        add("energy", 1, "j joule joules")
        add("energy", 1e3, "kj kilojoule kilojoules")
        add("energy", 4184, "kcal kilocalorie kilocalories kilokalorien calories kalorien")
        add("energy", 3.6e6, "kwh kilowattstunden kilowatt-hours")
        add("energy", 3.6e9, "mwh")
        add("energy", 3.6e12, "gwh")
        add("energy", 3.6e15, "twh")
        add("power", 1, "w watt watts")
        add("power", 1e3, "kw kilowatt kilowatts")
        add("power", 1e6, "mw megawatt megawatts")
        add("power", 1e9, "gw gigawatt gigawatts")
        add("power", 735.499, "ps hp horsepower")
        add("data", 1e3, "kb kilobyte kilobytes")
        add("data", 1e6, "mb megabyte megabytes")
        add("data", 1e9, "gb gigabyte gigabytes")
        add("data", 1e12, "tb terabyte terabytes")
        add("frequency", 1, "hz hertz")
        add("frequency", 1e3, "khz")
        add("frequency", 1e6, "mhz")
        add("frequency", 1e9, "ghz")
        add("voltage", 1, "v volt volts")
        for n in ["percent", "per-cent", "prozent", "pct", "pourcent", "porcento", "procent", "процентов", "процента", "パーセント"] { out[fold(n)] = Unit(kind: .percent, factor: 1) }
        for (n, c) in ["dollar": "usd", "dollars": "usd", "dolares": "usd", "dollari": "usd", "долларов": "usd", "евро": "eur", "usd": "usd", "euro": "eur", "euros": "eur", "eur": "eur", "gbp": "gbp", "yen": "jpy", "jpy": "jpy", "yuan": "cny", "cny": "cny",
                       "rmb": "cny", "chf": "chf", "franken": "chf", "francs": "chf", "rupees": "inr", "rubel": "rub", "рублей": "rub", "円": "jpy", "元": "cny", "美元": "usd", "ドル": "usd", "欧元": "eur", "ユーロ": "eur"] {
            out[fold(n)] = Unit(kind: .money(c), factor: 1)
        }
        return out
    }()

    private static let signs: [Character: String] = ["$": "usd", "€": "eur", "£": "gbp", "¥": "jpy", "₹": "inr", "₽": "rub", "₩": "krw"]

    private static let small: [String: Double] = [
        "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12,
        "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30,
        "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
        "zwei": 2, "drei": 3, "vier": 4, "funf": 5, "sechs": 6, "sieben": 7, "neun": 9, "zehn": 10, "zwolf": 12, "zwanzig": 20,
        "deux": 2, "trois": 3, "quatre": 4, "cinq": 5, "sept": 7, "huit": 8, "dix": 10, "douze": 12, "vingt": 20,
        "cuatro": 4, "cinco": 5, "seis": 6, "siete": 7, "ocho": 8, "nueve": 9, "diez": 10, "doce": 12, "veinte": 20,
        "quattro": 4, "cinque": 5, "sette": 7, "dieci": 10, "dodici": 12, "venti": 20,
        "twee": 2, "drie": 3, "vijf": 5, "zes": 6, "zeven": 7, "negen": 9, "tien": 10, "twaalf": 12,
    ]

    /// Words in front of a year.
    private static let yearLeads: Set<String> = ["in", "im", "since", "seit", "en", "depuis", "desde", "nel", "dal", "del", "sinds", "by", "until", "till", "bis", "from", "of", "em", "von", "um", "c", "ca",
                                                 "circa", "around", "before", "after", "nach", "vor", "early", "late", "mid", "fin", "debut", "jahr", "jahre", "year", "anno", "during", "a", "до", "в", "с"]

    /// Before Christ, right after a year.
    private static let before: [[String]] = [["bc"], ["bce"], ["b", "c"], ["v", "chr"], ["v", "u", "z"], ["av", "j"], ["a", "c"], ["до", "н"]]

    private static let ranges: Set<String> = ["to", "bis", "a", "tot", "до", "and", "und", "or", "oder"]

    // MARK: Reading

    /// Goes over the text once. Digits, words and signs become tokens, then figures.
    private struct Scanner {
        let c: [Character]
        private var out: [Quantity] = []

        private struct Raw {
            var range: Range<Int>
            var readings: [Reading]
            /// written with separators, a sign or a decimal: never a year
            var plain: Bool
            var digits: Int
        }

        init(_ text: String) { c = Array(text) }

        mutating func run() -> [Quantity] {
            var i = 0
            while i < c.count {
                if let day = numericDate(at: i) { out.append(day); i = day.range.upperBound; continue }
                if isDigit(i) {
                    // digits inside a word (A20, COVID-19) name something
                    if i > 0, isLatin(c[i - 1]) || ((c[i - 1] == "-" || c[i - 1] == "–") && i > 1 && isLatin(c[i - 2]) && !endsRange(i - 1)) { i = skipWord(i); continue }
                    if let clock = clock(at: i) { out.append(clock); i = clock.range.upperBound; continue }
                    guard let raw = number(at: i) else { i = skipDigits(i); continue }
                    i = take(raw)
                    continue
                }
                if c[i].isLetter, i == 0 || !c[i - 1].isLetter {
                    let w = word(at: i)
                    if let m = Quantity.month(w.text), let day = monthFirst(m, i, w.end) { out.append(day); i = day.range.upperBound; continue }
                    if let v = Quantity.small[w.text], let end = spelled(v, i, w.end) { i = end; continue }
                    i = max(w.end, i + 1)
                    continue
                }
                i += 1
            }
            shareUnits()
            return out
        }

        // MARK: Pieces

        private func isDigit(_ i: Int) -> Bool { i >= 0 && i < c.count && c[i].unicodeScalars.first?.properties.numericType == .decimal }
        private func digit(_ i: Int) -> Int { c[i].wholeNumberValue ?? 0 }

        /// A letter of a script that writes words apart from digits.
        private func isLatin(_ ch: Character) -> Bool {
            guard ch.isLetter, let v = ch.unicodeScalars.first?.value else { return false }
            return v < 0x0E00 || (0x1E00..<0x2000).contains(v)
        }

        private func word(at i: Int) -> (text: String, end: Int) {
            var j = i
            while j < c.count, c[j].isLetter { j += 1 }
            return (Quantity.fold(String(c[i..<j])), j)
        }

        private func skipWord(_ i: Int) -> Int {
            var j = i
            while j < c.count, c[j].isLetter || c[j].isNumber { j += 1 }
            return max(j, i + 1)
        }
        private func skipDigits(_ i: Int) -> Int {
            var j = i
            while isDigit(j) || (j < c.count && (c[j] == "." || c[j] == ",") && isDigit(j + 1)) { j += 1 }
            return max(j, i + 1)
        }

        /// Whether the dash at `i` stands between a unit and a number ("10 m–20 m").
        private func endsRange(_ i: Int) -> Bool {
            guard c[i] == "–", let last = out.last else { return false }
            return last.range.upperBound == i
        }

        /// Up to four digits standing alone, as in a date.
        private func whole(at i: Int, most: Int = 4) -> (value: Int, end: Int, digits: Int)? {
            var j = i, v = 0
            while isDigit(j), j - i <= most { v = v * 10 + digit(j); j += 1 }
            return j > i && j - i <= most ? (v, j, j - i) : nil
        }

        private func spaces(_ i: Int) -> Int {
            var j = i
            while j < c.count, c[j].isWhitespace, !c[j].isNewline { j += 1 }
            return j
        }

        /// The number at `i` in every way it can be read.
        private func number(at i: Int) -> Raw? {
            var groups: [String] = [], marks: [Character] = [], j = i
            func run() -> String {
                var s = ""
                while isDigit(j) { s.append(String(digit(j))); j += 1 }
                return s
            }
            groups.append(run())
            while j < c.count {
                let m = c[j]
                let wide = m == "\u{a0}" || m == "\u{202f}" || m == "\u{2009}" || m == " "
                guard m == "." || m == "," || m == "'" || m == "’" || wide, isDigit(j + 1) else { break }
                if wide || m == "'" || m == "’" {
                    // a gap only groups thousands: exactly three digits after it, one to three before
                    var k = j + 1
                    while isDigit(k) { k += 1 }
                    guard k - j == 4, groups.count > 1 || groups[0].count <= 3, groups[0] != "0", marks.allSatisfy({ $0 == m }) else { break }
                    if m == " ", groups[0].count > 3 { break }
                }
                marks.append(m)
                j += 1
                groups.append(run())
            }
            guard !groups[0].isEmpty, groups.reduce(0, { $0 + $1.count }) <= 16 else { return nil }
            let digits = groups.reduce(0) { $0 + $1.count }

            func reading(_ whole: [String], _ part: String?) -> Reading? {
                let w = whole.joined()
                guard let v = Double(w + (part.map { "." + $0 } ?? "")) else { return nil }
                if let part { return Reading(value: v, play: 0.5 * pow(10, -Double(part.count))) }
                // zeros at the end of a large number may be rounding
                let zeros = v >= 100 ? w.reversed().prefix { $0 == "0" }.count : 0
                return Reading(value: v, play: 0.5 * pow(10, Double(zeros)))
            }
            var readings: [Reading?] = []
            if marks.isEmpty {
                readings = [reading(groups, nil)]
            } else if let last = marks.last, marks.dropLast().contains(where: { $0 != last }) {
                // two kinds of marks: the last one is the decimal mark
                guard marks.dropLast().allSatisfy({ $0 == marks[0] }), groups.dropFirst().dropLast().allSatisfy({ $0.count == 3 }) else { return nil }
                readings = [reading(Array(groups.dropLast()), groups.last)]
            } else if marks.count > 1 {
                guard groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }   // "1.2.3" is no number
                readings = [reading(groups, nil)]
            } else {
                let thousands = groups[1].count == 3 && groups[0].count <= 3 && groups[0] != "0"
                if thousands { readings.append(reading(groups, nil)) }
                if marks[0] == "." || marks[0] == "," { if !thousands || groups[0].count <= 3 { readings.append(reading([groups[0]], groups[1])) } }
            }
            let good = readings.compactMap { $0 }
            guard !good.isEmpty else { return nil }
            return Raw(range: i..<j, readings: good, plain: marks.isEmpty, digits: digits)
        }

        // MARK: Figures

        /// Adds the figure that starts with this number; where to go on from.
        private mutating func take(_ raw: Raw) -> Int {
            var start = raw.range.lowerBound, end = raw.range.upperBound
            var readings = raw.readings, plain = raw.plain, factor = 1.0
            var kind: Kind = .number

            if plain, let day = dayFirst(raw) { out.append(day); return day.range.upperBound }

            // what's in front: a currency, a minus
            var k = start - 1
            if k >= 0, c[k] == " ", k > 0, Quantity.signs[c[k - 1]] != nil || c[k - 1] == "−" { k -= 1 }
            if k >= 0, let money = Quantity.signs[c[k]] { kind = .money(money); start = k; plain = false; k -= 1 }
            else if k >= 2 {
                var b = k
                if c[b] == " " { b -= 1 }
                var a = b
                while a >= 0, c[a].isLetter { a -= 1 }
                let w = Quantity.fold(String(c[(a + 1)..<max(a + 1, b + 1)]))
                if w.count == 3, let u = Quantity.units[w], case .money = u.kind { kind = u.kind; start = a + 1; plain = false }
            }
            if k >= 0, c[k] == "−" || (c[k] == "-" && (k == 0 || c[k - 1].isWhitespace || c[k - 1] == "(")) {
                readings = readings.map { Reading(value: -$0.value, play: $0.play) }
                start = k; plain = false
            }

            // ordinals and tens of years: "19th", "20er", "1960s"
            var after = word(at: end)
            var ordinal = false, decade = false
            if after.end > end, ["st", "nd", "rd", "th", "s", "er", "ers", "ern", "eme", "e", "de", "ste"].contains(after.text) {
                // "20s" is twenty seconds unless it's a year or a decade
                if after.text != "s" || (plain && raw.digits == 4) { end = after.end; decade = plain && raw.digits == 4; ordinal = !decade; after = word(at: end) }
            } else if end < c.count, c[end] == ".", end + 1 < c.count, c[end + 1] == " " {
                let next = word(at: spaces(end + 1))
                if let u = Quantity.units[next.text], case .measure("century") = u.kind { end += 1 }
            }

            // how many thousands or millions of it
            var scaled = false
            while true {
                if end < c.count, let e = Quantity.eastern[c[end]] {
                    readings = readings.map { Reading(value: $0.value * e, play: $0.play * e) }
                    factor *= e
                    end += 1; scaled = true
                    // "1億2000万" goes on
                    if isDigit(end), let more = number(at: end), more.range.upperBound < c.count, let e2 = Quantity.eastern[c[more.range.upperBound]], e2 < e, let r = more.readings.first {
                        readings = readings.map { Reading(value: $0.value + r.value * e2, play: r.play * e2) }
                        end = more.range.upperBound + 1
                    }
                    continue
                }
                let at = spaces(end)
                guard at - end <= 1 || c[end] == "-" else { break }
                let from = end < c.count && c[end] == "-" ? end + 1 : at
                let w = word(at: from)
                guard w.end > from, let s = scale(w.text, glued: from == end, money: kind != .number) else { break }
                readings = readings.map { Reading(value: $0.value * s, play: $0.play * s) }
                factor *= s
                end = w.end; scaled = true
                if end < c.count, c[end] == ".", w.text.count <= 3 { end += 1 }   // "3 Mio."
                // "2 millions de dollars"
                let de = word(at: spaces(end))
                if ["de", "d", "di"].contains(de.text) {
                    let to = de.end < c.count && (c[de.end] == "'" || c[de.end] == "’") ? de.end + 1 : de.end
                    if unit(at: to) != nil { end = to }
                }
            }

            if kind == .number, plain, !scaled, !ordinal, raw.digits > 2, raw.digits < 5, let v = readings.first?.value, let early = beforeChrist(end) {
                out.append(Quantity(text: String(c[start..<early]), kind: .date, days: [Day(year: -Int(v))], range: start..<early))
                return early
            }

            // what it counts
            if kind == .number, !decade, let u = unit(at: end) {
                kind = u.unit.kind
                readings = readings.map { Reading(value: $0.value * u.unit.factor + u.unit.plus, play: $0.play * u.unit.factor) }
                out.append(Quantity(text: String(c[start..<u.end]), kind: kind, readings: readings, range: start..<u.end,
                                    factor: factor * u.unit.factor, plus: u.unit.plus))
                return u.end
            }
            // letters stuck to it that mean nothing here: "3D", "5G"
            if !scaled, !ordinal, end == raw.range.upperBound, end < c.count, isLatin(c[end]), kind == .number { return skipWord(end) }

            if kind == .number, plain, !scaled, !ordinal, raw.digits == 4, let v = readings.first?.value, (1000...2199).contains(v) {
                out.append(Quantity(text: String(c[start..<end]), kind: .date, days: [Day(year: Int(v))],
                                    mayBeCount: !decade && countsSomething(start, end), range: start..<end))
                return end
            }
            out.append(Quantity(text: String(c[start..<end]), kind: kind, readings: readings, range: start..<end, factor: factor))
            return end
        }

        private func scale(_ w: String, glued: Bool, money: Bool) -> Double? {
            if let s = Quantity.scales[w] { return s }
            guard glued else { return nil }
            if w == "k" { return 1e3 }
            return money ? ["m": 1e6, "b": 1e9][w] : nil
        }

        /// The unit after a number: "km/h", "square metres", "%", "公里".
        private func unit(at end: Int) -> (unit: Unit, end: Int)? {
            guard end < c.count else { return nil }
            var from = spaces(end)
            guard from < c.count, from - end <= 1 else { return nil }
            if from == end, c[end] == "-" || c[end] == "‑" { from = end + 1 }   // "a 5-km run"
            guard from < c.count else { return nil }
            if c[from] == "%" { return (Unit(kind: .percent, factor: 1), from + 1) }
            if let m = Quantity.signs[c[from]] { return (Unit(kind: .money(m), factor: 1), from + 1) }
            // scripts without spaces: the longest unit that fits
            if !c[from].isASCII, c[from].isLetter, !isLatin(c[from]) {
                for n in stride(from: min(7, c.count - from), through: 1, by: -1) {
                    if let u = Quantity.units[Quantity.fold(String(c[from..<(from + n)]))] { return (u, from + n) }
                }
                return nil
            }
            // with a slash, a degree sign, a power
            var j = from
            while j < c.count, c[j].isLetter || c[j] == "°" || c[j] == "/" || c[j] == "²" || c[j] == "³" || ((c[j] == "2" || c[j] == "3") && j > from && c[j - 1] == "m") { j += 1 }
            guard j > from else { return nil }
            while j > from, c[j - 1] == "/" { j -= 1 }
            let first = String(c[from..<j]).lowercased()
            // two words: "square metres", "degrees Celsius", "° C"
            let gap = spaces(j)
            if gap == j + 1 || (gap == j && j < c.count && c[j] == "-") {
                let second = word(at: gap == j ? j + 1 : gap)
                if let u = Quantity.units[Quantity.fold(first) + "-" + second.text] { return (u, second.end) }
                if first == "°", ["c", "f"].contains(second.text), let u = Quantity.units["°" + second.text] { return (u, second.end) }
            }
            if let u = Quantity.units[first] ?? Quantity.units[Quantity.fold(first)] {
                // one letter is a unit only by itself: "5 m", not "5 M" or "A 5 s"
                if first.count == 1, first != "°", c[from].isUppercase, !"VWJL".contains(c[from]) { return nil }
                return (u, j)
            }
            if let slash = first.firstIndex(of: "/"), let u = Quantity.units[Quantity.fold(first[..<slash])] {
                return (u, from + first.distance(from: first.startIndex, to: slash))
            }
            return nil
        }

        /// A word for a number, with its scale and unit: "seven moons", "two million", "twenty-five".
        private mutating func spelled(_ value: Double, _ start: Int, _ after: Int) -> Int? {
            var v = value, end = after
            if v >= 20, end < c.count, c[end] == "-" {
                let w = word(at: end + 1)
                if let u = Quantity.small[w.text], u < 10 { v += u; end = w.end }
            }
            var play = 0.0
            let w = word(at: spaces(end))
            if let s = Quantity.scales[w.text] { v *= s; play = 0.5 * s; end = w.end }
            var kind: Kind = .number
            if let u = unit(at: end), u.end - end > 2 { v = v * u.unit.factor + u.unit.plus; play *= u.unit.factor; kind = u.unit.kind; end = u.end }
            out.append(Quantity(text: String(c[start..<end]), kind: kind, readings: [Reading(value: v, play: play)], range: start..<end))
            return end
        }

        /// In "10–20 km" and "10 to 20 km" both have the unit, in "€20–30" both are money and in
        /// "5–10 million" both are millions.
        private mutating func shareUnits() {
            func isRange(_ i: Int, dashOnly: Bool = false) -> Bool {
                guard out[i].range.upperBound <= out[i + 1].range.lowerBound else { return false }
                let between = String(c[out[i].range.upperBound..<out[i + 1].range.lowerBound]).trimmingCharacters(in: .whitespaces)
                return ["-", "–", "—", "‑"].contains(between) || (dashOnly ? ["to", "bis"] : Quantity.ranges).contains(Quantity.fold(between))
            }
            func times(_ i: Int, _ factor: Double, _ plus: Double = 0) { out[i].readings = out[i].readings.map { Reading(value: $0.value * factor + plus, play: $0.play * factor) } }
            for i in out.indices.dropLast().reversed() {
                let b = out[i + 1]
                if case .money = out[i].kind, b.kind == .number, let sign = out[i].text.first, Quantity.signs[sign] != nil, isRange(i, dashOnly: true) {
                    out[i + 1].kind = out[i].kind
                    if out[i].factor == 1, b.factor >= 1_000 { times(i, b.factor) }
                    continue
                }
                if out[i].kind == .number, b.kind == .number, out[i].factor == 1, b.factor >= 1_000, isRange(i, dashOnly: true) { times(i, b.factor); continue }
                guard out[i].kind == .number || out[i].mayBeCount, b.kind != .number, b.kind != .date, isRange(i) else { continue }
                out[i].kind = b.kind
                out[i].mayBeCount = false
                if out[i].readings.isEmpty, let y = out[i].days.first?.year { out[i].readings = [Reading(value: Double(y), play: 0.5)]; out[i].days = [] }
                times(i, b.factor, b.plus)
            }
        }

        // MARK: Dates

        private func isDay(_ n: Int) -> Bool { (1...31).contains(n) }
        private func isMonth(_ n: Int) -> Bool { (1...12).contains(n) }

        /// 1969-07-20, 20.7.1969, 7/20/1969, 1969年7月20日.
        private func numericDate(at i: Int) -> Quantity? {
            guard isDigit(i), i == 0 || !(isDigit(i - 1) || c[i - 1] == "." || c[i - 1] == "/" || c[i - 1] == "-" || isLatin(c[i - 1])), let a = whole(at: i), a.end < c.count else { return nil }
            let mark = c[a.end]
            if "年년".contains(mark) || (mark == " " && a.end + 1 < c.count && c[a.end + 1] == "年") {
                let end = mark == " " ? a.end + 2 : a.end + 1
                guard a.digits >= 3 else { return nil }
                // "1889年間" is how long, not when
                if end < c.count, c[end] == "間" { return nil }
                var day = Day(year: a.value), stop = end
                let m = spaces(end)
                if let month = whole(at: m, most: 2), month.end < c.count, "月월".contains(c[month.end]), isMonth(month.value) {
                    day.month = month.value; stop = month.end + 1
                    let d = spaces(stop)
                    if let date = whole(at: d, most: 2), date.end < c.count, "日일号".contains(c[date.end]), isDay(date.value) { day.day = date.value; stop = date.end + 1 }
                }
                return Quantity(text: String(c[i..<stop]), kind: .date, days: [day], range: i..<stop)
            }
            if "月월".contains(mark), isMonth(a.value), let date = whole(at: spaces(a.end + 1), most: 2), date.end < c.count, "日일号".contains(c[date.end]), isDay(date.value) {
                return Quantity(text: String(c[i...date.end]), kind: .date, days: [Day(month: a.value, day: date.value)], range: i..<(date.end + 1))
            }
            guard mark == "-" || mark == "." || mark == "/" else { return nil }
            var k = a.end + 1
            if mark == "." { k = spaces(k) }   // "20. 7. 1969"
            guard let b = whole(at: k, most: 2), b.end < c.count, c[b.end] == mark else { return nil }
            k = b.end + 1
            if mark == "." { k = spaces(k) }
            guard let e = whole(at: k), !(e.end < c.count && (isDigit(e.end) || (c[e.end] == mark && isDigit(e.end + 1)))) else { return nil }
            var days: [Day] = []
            if a.digits == 4, isMonth(b.value), isDay(e.value) { days = [Day(year: a.value, month: b.value, day: e.value)] }
            else if e.digits == 4, a.digits <= 2 {
                if isDay(a.value), isMonth(b.value) { days.append(Day(year: e.value, month: b.value, day: a.value)) }
                if mark == "/", isMonth(a.value), isDay(b.value), a.value != b.value { days.append(Day(year: e.value, month: a.value, day: b.value)) }
            }
            return days.isEmpty ? nil : Quantity(text: String(c[i..<e.end]), kind: .date, days: days, range: i..<e.end)
        }

        /// "20 July 1969", "20. Juli", "1er mai 1889", "20 de julio de 1969".
        private func dayFirst(_ raw: Raw) -> Quantity? {
            guard raw.digits <= 2, let v = raw.readings.first?.value, isDay(Int(v)) else { return nil }
            var j = raw.range.upperBound
            if j < c.count, c[j] == "." || c[j] == "º" || c[j] == "°" { j += 1 }
            else {
                let w = word(at: j)
                if w.end > j, ["st", "nd", "rd", "th", "er", "e"].contains(w.text) { j = w.end }
            }
            j = spaces(j)
            var w = word(at: j)
            if ["of", "de", "di", "d"].contains(w.text) { j = spaces(w.end); if j < c.count, c[j] == "'" || c[j] == "’" { j += 1 }; w = word(at: j) }
            guard w.end > j, let m = Quantity.month(w.text) else { return nil }
            if ["may", "march", "mar"].contains(String(c[j..<w.end])) { return nil }   // "3 of the 5 may have"
            var day = Day(month: m, day: Int(v)), end = w.end
            if let y = year(after: end) { day.year = y.value; end = y.end }
            return Quantity(text: String(c[raw.range.lowerBound..<end]), kind: .date, days: [day], range: raw.range.lowerBound..<end)
        }

        /// "July 20, 1969", "July 1969".
        private func monthFirst(_ m: Int, _ start: Int, _ after: Int) -> Quantity? {
            var j = after
            if j < c.count, c[j] == ".", c[start..<after].count <= 4 { j += 1 }
            j = spaces(j)
            if let d = whole(at: j, most: 2), isDay(d.value), j > after {
                var end = d.end
                let w = word(at: end)
                if ["st", "nd", "rd", "th"].contains(w.text) { end = w.end }
                // "may 5 people"
                var day = Day(month: m, day: d.value)
                if let y = year(after: end) { day.year = y.value; end = y.end }
                else if c[start].isLowercase { return nil }
                return Quantity(text: String(c[start..<end]), kind: .date, days: [day], range: start..<end)
            }
            guard let y = year(after: after) else { return nil }
            return Quantity(text: String(c[start..<y.end]), kind: .date, days: [Day(year: y.value, month: m)], range: start..<y.end)
        }

        /// The year after a month, with what may stand between: ", ", " de ", ". ".
        private func year(after i: Int) -> (value: Int, end: Int)? {
            var j = i
            if j < c.count, c[j] == "," || c[j] == "." { j += 1 }
            j = spaces(j)
            let w = word(at: j)
            if ["of", "de", "del", "di"].contains(w.text) { j = spaces(w.end) }
            guard j > i, let y = whole(at: j), y.digits == 4 || y.digits == 3, y.value >= 100, y.value < 2200,
                  !(y.end < c.count && (c[y.end] == "," || c[y.end] == ".") && isDigit(y.end + 1)) else { return nil }
            return (y.value, y.end)
        }

        private func beforeChrist(_ end: Int) -> Int? {
            for words in Quantity.before {
                var j = end, ok = true
                for w in words {
                    j = spaces(j)
                    if j < c.count, c[j] == "." { j = spaces(j + 1) }
                    let next = word(at: j)
                    guard next.end > j, next.text == w else { ok = false; break }
                    j = next.end
                }
                if ok { return j < c.count && c[j] == "." && words.count > 1 ? j + 1 : j }
            }
            return nil
        }

        /// 10:30, 10.30 am, 9 p.m., 21 Uhr, 10h30: minutes since midnight.
        private func clock(at i: Int) -> Quantity? {
            guard let h = whole(at: i, most: 2), h.value < 25, h.end < c.count else { return nil }
            var minutes = 0, end = h.end, isClock = false
            if ":.h".contains(c[h.end]), let m = whole(at: h.end + 1, most: 2), m.digits == 2, m.value < 60, !(m.end < c.count && c[m.end] == ":") {
                minutes = m.value; end = m.end
                isClock = c[h.end] != "."   // "10.30" may be any number
            }
            func said(_ hour: Int, _ to: Int) -> Quantity {
                Quantity(text: String(c[i..<to]), kind: .measure("clock"), readings: [Reading(value: Double(hour * 60 + minutes), play: 0)], range: i..<to, factor: 60)
            }
            if (1...12).contains(h.value), let half = half(after: end) { return said(h.value % 12 + (half.isLate ? 12 : 0), half.end) }
            guard h.value < 24 else { return nil }
            let w = word(at: spaces(end))
            if w.text == "uhr" {
                if minutes == 0, let m = whole(at: spaces(w.end), most: 2), m.digits == 2, m.value < 60, spaces(w.end) > w.end { minutes = m.value; return said(h.value, m.end) }
                return said(h.value, w.end)
            }
            return isClock ? said(h.value, end) : nil
        }

        /// "am", "p.m." after an hour.
        private func half(after end: Int) -> (isLate: Bool, end: Int)? {
            let from = spaces(end)
            guard from < c.count else { return nil }
            let w = word(at: from)
            if ["am", "pm"].contains(w.text) {
                // "die 5 am Rhein"
                let next = spaces(w.end)
                if from > end, c[from] == "a", next > w.end, next < c.count, c[next].isUppercase { return nil }
                return (w.text == "pm", w.end)
            }
            guard ["a", "p"].contains(w.text), w.end + 1 < c.count, c[w.end] == ".", word(at: w.end + 1).text == "m" else { return nil }
            let stop = w.end + 2
            return (w.text == "p", stop < c.count && c[stop] == "." ? stop + 1 : stop)
        }

        /// Whether a year-like number has something to count after it, and no "in" before it.
        private func countsSomething(_ start: Int, _ end: Int) -> Bool {
            let j = spaces(end)
            guard j > end, j < c.count, c[j].isLetter, !MeaningWords.isCommon(word(at: j).text) else { return false }
            var b = start
            while b > 0, c[b - 1].isWhitespace { b -= 1 }
            var a = b
            while a > 0, c[a - 1].isLetter { a -= 1 }
            return !Quantity.yearLeads.contains(Quantity.fold(String(c[a..<b]))) || a == b
        }
    }
}
