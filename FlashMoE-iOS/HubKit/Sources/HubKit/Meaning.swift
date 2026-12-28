/*
 * Meaning.swift — what a sentence says, without a model: its words without the ones every
 * sentence has, its names, its figures (Quantities.swift) and whether it says "not". Two
 * sentences can then be held against each other however they are worded. SourceTrial and
 * SecondOpinion are built on it.
 */

import Foundation

/// The languages told apart by their most common words.
enum MeaningWords: String, CaseIterable {
    case en, de, fr, es, it, nl, pt, ru

    /// The language most of these (folded) words belong to; English when nothing says otherwise.
    static func tongue(of words: [String]) -> MeaningWords {
        var best = MeaningWords.en, most = 0
        for t in allCases {
            guard let set = common[t] else { continue }
            let n = words.reduce(0) { $0 + (set.contains($1) ? 1 : 0) }
            if n > most { most = n; best = t }
        }
        return best
    }

    func isCommon(_ word: String) -> Bool { Self.common[self]?.contains(word) == true }
    static func isCommon(_ word: String) -> Bool { allCases.contains { $0.isCommon(word) } }
    func denies(_ word: String) -> Bool { Self.denials[self]?.contains(word) == true }

    /// The language a whole text is in.
    static func tongue(ofText text: String) -> MeaningWords {
        tongue(of: Quantity.fold(text.prefix(4_000)).split(whereSeparator: { !$0.isLetter }).map(String.init))
    }

    private static func set(_ s: String) -> Set<String> { Set(s.split(whereSeparator: \.isWhitespace).map { Quantity.fold($0) }) }

    private static let common: [MeaningWords: Set<String>] = [
        .en: set("""
        the a an and or of to in on at for with by from as is are was were be been being has have had having it its this that these those than then but not no can could will would
        may might must should which who whom whose what when where how why about into over their they them he she his her him i you your we our us my me also more most some such there
        yes only both each other others do does did done so if any all very just through during while after before until since because within without between among under per about around
        approximately roughly nearly almost called known however although though still even many much few own same too yet here now first used use using made include includes including
        """),
        .de: set("""
        der die das den dem des ein eine einer eines einem einen und oder von zu zum zur in im ins an am auf aus bei beim mit nach vor für ist sind war waren wird werden wurde wurden
        worden sein seine seiner seinen seinem hat haben hatte hatten es er sie ihr ihre ihrer ihren ihrem wir uns ich du man sich dass daß als wie wenn weil nicht kein keine auch nur
        noch schon sehr mehr über unter durch um bis seit während etwa rund circa ungefähr fast dieser diese dieses diesen diesem welche welcher welches was wer wo wann aber sowie zwischen
        kann können konnte muss soll wurde damit dabei dort hier heute genannt allem alle vom gegen ohne je so denn doch da ja erste ersten erster erstes erstmals zuerst
        """),
        .fr: set("""
        le la les l un une des du de d et ou en au aux à dans par pour sur sous avec est sont était étaient été être a ont avait avaient il elle ils elles on nous vous je se s son sa ses leur
        leurs ce cet cette ces qui que qu quoi dont où ne pas plus moins très comme mais si aussi entre depuis jusqu vers chez environ près plusieurs tout tous toute toutes y n c même après
        avant lors ainsi fait peut selon afin alors oui premier première fois
        """),
        .es: set("""
        el la los las lo un una unos unas y o u e de del al a en por para con sin sobre es son era eran fue fueron ser sido ha han había hay se su sus le les que quien cual cuyo donde cuando
        como más menos muy pero no si también entre desde hasta hacia unos cerca aproximadamente este esta estos estas ese esa eso esto yo tú nos mi todo todos toda todas ya solo está están
        según durante tras sí primer primero primera vez
        """),
        .it: set("""
        il lo la i gli le l un uno una di del dello della dei degli delle d a al allo alla ai agli alle da dal dalla dai in nel nello nella nei nelle su sul sulla con per tra fra e ed o è sono
        era erano fu furono essere stato stata stati state ha hanno aveva si suo sua suoi sue loro che chi cui dove quando come più meno molto ma se non anche circa questo questa questi queste
        quello quella ci ne già dopo prima durante solo tutto tutti sì primo volta
        """),
        .nl: set("""
        de het een en of van in op te ten ter tot aan bij met voor door uit over naar om is zijn was waren wordt worden werd werden heeft hebben had hadden hij zij ze wij we ik jij je u dat
        die dit deze er niet geen ook nog al maar als dan wat wie waar wanneer hoe zich haar hun meer meest zeer ongeveer circa ruim tussen onder sinds na kan kunnen kon door zo ja eerst eerste keer
        """),
        .pt: set("""
        o a os as um uma uns umas e ou de do da dos das em no na nos nas ao à aos às por pelo pela para com sem sobre é são era eram foi foram ser sido tem têm tinha há se seu sua seus suas
        que quem qual cujo onde quando como mais menos muito mas não também entre desde até cerca aproximadamente este esta isto esse essa isso ele ela eles elas nós já todo todos sim primeiro primeira vez
        """),
        .ru: set("""
        и в во не что он на я с со как а то все она так его но да ты к у же вы за бы по только ее её мне было вот от меня еще ещё нет о из ему теперь когда даже ну ли если уже или ни быть был
        была были него до вас нибудь они мы их для это этот эта эти который которая которые также более около при после под между является
        """),
    ]

    private static let denials: [MeaningWords: Set<String>] = [
        .en: set("not no never none neither nor cannot without nobody nothing isn aren wasn weren doesn don didn won wouldn hasn haven hadn couldn shouldn can't cant"),
        .de: set("nicht kein keine keiner keinen keinem keines nie niemals nichts ohne weder"),
        .fr: set("pas jamais aucun aucune sans rien ni"),
        .es: set("no nunca jamás ningún ninguna ninguno sin nada ni tampoco"),
        .it: set("non mai nessun nessuna nessuno senza niente nulla né"),
        .nl: set("niet geen nooit niets zonder noch"),
        .pt: set("não nunca nenhum nenhuma sem nada nem"),
        .ru: set("не нет никогда без ни"),
    ]
    /// Everyday words of facts that are said in several ways, in several languages: "330 m tall",
    /// "a height of 330 m" and "330 m hoch" should meet.
    static let plain: [String: String] = {
        let all: [(String, String)] = [
            ("height", "tall high höhe hoch hohe hoher hauteur haut haute altura alto altezza alta hoogte hoog высота высотой"),
            ("length", "long länge lang lange longueur longue longitud largo lunghezza lungo lunga lengte длина длиной"),
            ("width", "wide breite breit largeur larghezza anchura breedte"),
            ("depth", "deep tiefe tief profondeur profundidad profondità diepte diep"),
            ("weight", "weigh weighs weighed weighing gewicht wiegt wog schwer poids pèse peso pesa weegt mass masse massa masa вес весит"),
            ("population", "inhabitants residents einwohner bevölkerung habitants habitantes población popolazione abitanti inwoners bevolking população население жителей"),
            ("birth", "born geboren geburt né née nació nacido nacida nato nata nasceu родился родилась"),
            ("death", "died dies dead gestorben starb tod mort morte morta décédé murió muerte morì overleden stierf morreu умер умерла"),
            ("built", "build building constructed construction gebaut erbaut errichtet bau construit construite construido construida construyó costruito costruita gebouwd construído построен построена"),
            ("opened", "opening open inaugurated eröffnet eröffnung inauguré inaugurée inaugurado inaugurada inaugurato geopend открыт открыта"),
            ("founded", "founding established gegründet gründung fondé fondée fundada fundado fondata fondato opgericht основан основана"),
            ("capital", "hauptstadt capitale hoofdstad столица"),
            ("largest", "biggest größte größter größtes groesste grande grösste mayor maggiore grootste maior крупнейший"),
            ("area", "fläche superficie oppervlakte área площадь"),
            ("invented", "invention inventor erfunden erfand inventé inventado inventato uitgevonden"),
            ("written", "wrote writer author geschrieben schrieb autor écrit écrite escrito escribió scritto scrisse geschreven"),
            ("began", "begin begun started start begann beginn commencé comenzó iniziò begon"),
            ("war", "krieg guerre guerra oorlog война войны"),
            ("river", "fluss fleuve rivière río fiume rivier река"),
            ("mountain", "berg montagne montaña montagna гора"),
            ("city", "stadt ville ciudad città cidade город"),
            ("country", "land staat pays país paese страна"),
            ("moons", "moon mond monde lune lunes luna lunas lune maan manen"),
            ("won", "win winner wins gewann gewonnen gagné remporté ganó vinse won gewonnen received erhielt reçu recibió ricevette ontving"),
            ("ascent", "climb climbs climbed climbing ascended bestiegen bestieg besteigung erstbesteigung gravi ascension ascensión escalado escalada scalato scalata beklommen beklimming"),
            ("discovered", "discovery discover entdeckt entdeckte entdeckung découvert découverte descubierto descubierta descubrió scoperto scoperta ontdekt ontdekking"),
            ("published", "publish publication released release veröffentlicht erschien erschienen publié publiée sorti sortie publicado publicada lanzado pubblicato pubblicata uscito gepubliceerd verschenen"),
            ("married", "marriage marry wife husband verheiratet heiratete heirat épousé marié mariée casado casada sposato sposata sposò getrouwd trouwde"),
            ("cost", "costs price prices priced kostet kosten preis prix coûte coûtent precio cuesta cuestan prezzo costa costano kost prijs"),
            ("speed", "fast faster fastest geschwindigkeit schnell schnellste vitesse rapide velocidad rápido velocità veloce snelheid snel"),
            ("visitors", "visit visits visited besucher besuchen besuchten visiteurs visitent visitantes visitatori bezoekers"),
        ]
        var out: [String: String] = [:]
        for (to, from) in all { for w in from.split(separator: " ") { let f = Quantity.fold(w); if out[f] == nil, f != to { out[f] = to } } }
        return out
    }()

    /// Written without spaces, so found as they stand.
    static let easternDenials = ["没有", "沒有", "不是", "不会", "不能", "ではない", "ではありません", "ません", "なかった", "없", "않"]
}

/// What a sentence says.
public struct Meaning: Sendable {
    /// Its words that carry something: folded, once each, in order. Pairs of characters where
    /// a language is written without spaces.
    public private(set) var words: [String]
    /// Names as they stand: "Marie Curie", "A20", "University of Oxford".
    public let names: [String]
    public let quantities: [Quantity]
    /// It says that something isn't so.
    public let denies: Bool
    let tongue: MeaningWords
    /// Whether a capital at the start of the sentence may be a name's: "Paris is …".
    let opening: String?
    private var set: Set<String>
    private var bytes: [[UInt8]]

    public init(_ text: String) { self.init(text, tongue: nil) }

    /// The same with a word that isn't in it but is meant.
    func meaning(_ word: String) -> Meaning {
        guard !set.contains(word) else { return self }
        var m = self
        m.words.append(word); m.set.insert(word); m.bytes.append(Array(word.utf8))
        return m
    }

    init(_ text: String, tongue known: MeaningWords?) {
        quantities = Quantity.all(in: text)
        let c = Array(text)
        var figures = [Bool](repeating: false, count: c.count)
        for q in quantities { for i in q.range { figures[i] = true } }

        // words with the space they take, not counting what belongs to a figure
        var tokens: [(text: String, folded: String, from: Int, to: Int, figure: Bool)] = []
        var i = 0
        while i < c.count {
            guard c[i].isLetter || c[i].isNumber else { i += 1; continue }
            var j = i
            while j < c.count, c[j].isLetter || c[j].isNumber || ((c[j] == "-" || c[j] == "‑") && j + 1 < c.count && (c[j + 1].isNumber || c[j + 1].isLetter) && !figures[j]) { j += 1 }
            let word = String(c[i..<j])
            tokens.append((word, Quantity.fold(word), i, j, figures[i..<j].contains(true) && figures[i]))
            i = j
        }
        let language = known ?? MeaningWords.tongue(of: tokens.map(\.folded))
        tongue = language

        var seen = Set<String>(), kept: [String] = [], no = false
        for t in tokens {
            if language.denies(t.folded) { no = true }
            if t.figure { continue }
            for piece in Self.pieces(t.folded) where !language.isCommon(piece) && (piece.count > 1 || !piece.utf8.allSatisfy({ $0 < 128 })) {
                let part = MeaningWords.plain[piece] ?? piece
                if seen.insert(part).inserted { kept.append(part) }
            }
        }
        words = kept
        set = seen
        bytes = kept.map { Array($0.utf8) }
        denies = no || MeaningWords.easternDenials.contains { text.contains($0) }
        (names, opening) = Self.names(tokens.map { ($0.text, $0.folded, $0.from, $0.to, $0.figure) }, c, language)
    }

    /// Words joined by a hyphen count one by one too; Chinese and Japanese in pairs.
    private static func pieces(_ word: String) -> [String] {
        let parts = word.split(whereSeparator: { $0 == "-" || $0 == "‑" }).map(String.init)
        return parts.flatMap { w -> [String] in
            guard w.unicodeScalars.contains(where: { (0x3040..<0xA4D0).contains($0.value) || (0xAC00..<0xD7B0).contains($0.value) }) else { return [w] }
            let k = Array(w)
            return k.count < 3 ? [w] : (0..<(k.count - 1)).map { String(k[$0...($0 + 1)]) }
        }
    }

    /// Whether this word, or another form of it, is among the sentence's.
    func has(_ word: String) -> Bool {
        let word = MeaningWords.plain[word] ?? word
        if set.contains(word) { return true }
        let w = Array(word.utf8)
        guard w.count >= 4 else { return false }
        return bytes.contains { Self.sameStem($0, w) }
    }

    /// Whether all of a name is in it.
    func hasName(_ name: String) -> Bool {
        let parts = Self.nameWords(name)
        return !parts.isEmpty && parts.allSatisfy(has)
    }

    static func nameWords(_ name: String) -> [String] {
        Quantity.fold(name).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count > 1 && !MeaningWords.isCommon($0) }
    }

    /// "improves" and "improved", "Japan" and "Japanese".
    private static func sameStem(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        let least = min(a.count, b.count), most = max(a.count, b.count)
        guard least >= 4 else { return false }
        var n = 0
        while n < least, a[n] == b[n] { n += 1 }
        return n >= max(4, (most * 3 + 4) / 5)
    }

    /// The share of this sentence's words that are in the other.
    func share(in other: Meaning) -> Double {
        guard !words.isEmpty else { return 0 }
        return Double(words.reduce(0) { $0 + (other.has($1) ? 1 : 0) }) / Double(words.count)
    }

    // MARK: Names

    private static let joins: Set<String> = ["of", "de", "da", "do", "del", "della", "di", "du", "des", "la", "le", "van", "von", "der", "den", "ten", "zu", "el", "al", "y"]
    /// What a capitalised word after one of these is in German: a thing, not a name.
    private static let articles: Set<String> = ["der", "die", "das", "den", "dem", "des", "ein", "eine", "einer", "eines", "einem", "einen", "kein", "keine", "zum", "zur", "beim", "ins", "am", "im", "vom",
                                                "sein", "seine", "ihr", "ihre", "diese", "dieser", "dieses", "jede", "jeder", "viele", "alle", "mehrere", "einige", "pro"]
    private static let thingEnds = ["ung", "ungen", "heit", "keit", "schaft", "tion", "tionen", "ismus", "nis", "chen", "lein", "tum"]

    private static func names(_ tokens: [(text: String, folded: String, from: Int, to: Int, figure: Bool)], _ c: [Character], _ language: MeaningWords) -> (names: [String], opening: String?) {
        var out: [String] = [], opening: String?
        var run: (from: Int, to: Int, words: Int, sure: Bool)?
        var starts = true, before = ""

        func close() {
            guard let r = run else { return }
            run = nil
            let name = String(c[r.from..<r.to])
            if r.sure { if !out.contains(name) { out.append(name) } } else if opening == nil { opening = name }
        }
        // "Alexander von Humboldt" is one name, "Paris von Gustave Eiffel" isn't
        func isBig(_ i: Int) -> Bool { i < tokens.count && tokens[i].text.first?.isUppercase == true }
        for (k, t) in tokens.enumerated() {
            // anything but a space (or a full stop after an initial) between two words parts them
            if k > 0 {
                let gap = c[tokens[k - 1].to..<t.from]
                let initial = tokens[k - 1].text.count == 1 && gap.allSatisfy { $0 == "." || $0 == " " }
                if !(gap.count == 1 && gap.first?.isWhitespace == true) && !initial {
                    close()
                    if gap.contains(where: { ".!?:;•\n“\"(".contains($0) }) { starts = true; before = "" }
                }
            }
            defer { if t.text.count > 1 || !starts { starts = false }; before = t.folded }
            let first = t.text.first
            let letters = t.text.contains(where: \.isLetter)
            // "A20", "NASA", "COVID-19": a name anywhere
            let mark = letters && t.text.count > 1 && (t.text.allSatisfy { $0.isUppercase || $0.isNumber || $0 == "-" } || (t.text.contains(where: \.isNumber) && first?.isUppercase == true))
            let capital = first?.isUppercase == true && letters
            if t.figure { close(); continue }
            if capital || mark {
                if var r = run { r.to = t.to; r.words += 1; r.sure = true; run = r; continue }
                let common = language.isCommon(t.folded) || t.text.count == 1 && !starts && language == .en && t.folded == "i"
                var sure = mark || !starts
                if language == .de, !mark, sure {
                    // every noun has a capital: one by itself is a name only where a thing would have an article
                    sure = !articles.contains(before) && !before.hasSuffix("e") && !before.hasSuffix("en") && !before.hasSuffix("er") && !before.hasSuffix("es") && !before.isEmpty
                        && !thingEnds.contains { t.folded.hasSuffix($0) }
                }
                if starts, common { continue }
                run = (t.from, t.to, 1, sure)
            } else if run != nil, joins.contains(t.folded), !(language == .de && ["von", "van"].contains(t.folded) && isBig(k + 1) && isBig(k + 2)), k + 1 < tokens.count, tokens[k + 1].text.first?.isUppercase == true || joins.contains(tokens[k + 1].folded) {
                continue   // "Leonardo da Vinci"; closed or carried on by the next word
            } else {
                close()
            }
        }
        close()
        return (out, opening)
    }
}

/// A text as sentences exactly as they stand in it.
public struct ReadText: Sendable {
    public let text: String
    public let ranges: [Range<String.Index>]

    public init(_ text: String, longest: Int = 600) {
        self.text = text
        var out: [Range<String.Index>] = [], from = text.startIndex
        for s in Sentences.split(text, maxLength: longest) {
            guard let r = text.range(of: s, range: from..<text.endIndex) else { continue }
            from = r.upperBound
            // "20." and "Juli 1969", "3 Mio." and "Menschen": one sentence
            if let last = out.last, Self.goesOn(text[last], text[r]), !text[last.upperBound..<r.lowerBound].contains(where: \.isNewline) { out[out.count - 1] = last.lowerBound..<r.upperBound }
            else { out.append(r) }
        }
        ranges = out
    }

    public func sentence(_ i: Int) -> String { String(text[ranges[i]]) }
    /// Whether two neighbours are in the same paragraph.
    func together(_ a: Int, _ b: Int) -> Bool {
        ranges.indices.contains(a) && ranges.indices.contains(b) && !text[ranges[a].upperBound..<ranges[b].lowerBound].contains(where: \.isNewline)
    }

    private static let shortened: Set<String> = ["mio", "mrd", "tsd", "nr", "chr", "bzw", "ca", "z.b", "d.h", "u.a", "geb", "gest", "str", "env", "av", "aprox", "aprox", "núm", "sig", "c", "cf", "ing", "mt", "ft", "sq"]
    private static func goesOn(_ a: Substring, _ b: Substring) -> Bool {
        guard a.last == "." else { return false }
        let word = a.dropLast().reversed().prefix { !$0.isWhitespace && $0 != "(" }
        let last = String(word.reversed()).lowercased()
        if shortened.contains(last) { return true }
        guard last.count <= 2, !last.isEmpty, last.allSatisfy(\.isNumber) else { return false }
        let next = Quantity.fold(b.prefix { $0.isLetter })
        return Quantity.month(next) != nil || ["jahrhundert", "jahrhunderts", "century", "platz", "jahrtausend", "arrondissement"].contains(next)
    }
}
