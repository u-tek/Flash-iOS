/*
 * LanguagePack.swift — what the app knows about a language before it knows a single word of it: its name,
 * its script, what it has (a reading aid, tones, characters, words that change form), the codes the phone's
 * voice, recogniser and translator go by, short notes on its rules, and where its word data comes from.
 * It's data, read from JSON: another language is another pack, not other code. A language nobody made a pack
 * for gets a bare one from its code, which is enough for reading and talking.
 */

import Foundation

// MARK: - what something needs

/// Something a language has, a part of its data, or something the phone can do. Open: a new activity
/// can ask for a need of its own.
public struct LanguageNeed: RawRepresentable, Hashable, Codable, Sendable, ExpressibleByStringLiteral {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { rawValue = value }
    public init(from d: Decoder) throws { rawValue = try d.singleValueContainer().decode(String.self) }
    public func encode(to e: Encoder) throws { var c = e.singleValueContainer(); try c.encode(rawValue) }

    // the language has
    /// A way to write how a word sounds beside it: pinyin, kana.
    public static let readingAid: Self = "readingAid"
    public static let tones: Self = "tones"
    /// Characters one learns to write one by one.
    public static let characters: Self = "characters"
    public static let spaces: Self = "spaces"
    /// Words that change form: hablo, hablas.
    public static let forms: Self = "forms"
    public static let rightToLeft: Self = "rightToLeft"

    // its data, once it's on the phone
    public static let words: Self = "words"
    public static let sentences: Self = "sentences"
    public static let texts: Self = "texts"
    public static let parts: Self = "parts"
    public static let strokes: Self = "strokes"

    // the phone
    public static let microphone: Self = "microphone"
    /// Something that speaks the language.
    public static let voice: Self = "voice"
    /// Something that writes down what's said in it.
    public static let listener: Self = "listener"
    public static let model: Self = "model"
    public static let finger: Self = "finger"
    public static let translator: Self = "translator"

    /// "a voice", for saying what's missing.
    public var words: String {
        ["readingAid": "a reading aid", "tones": "tones", "characters": "characters to write", "spaces": "spaces between words", "forms": "words that change form",
         "words": "a word list", "sentences": "example sentences", "texts": "texts", "parts": "the parts of its characters", "strokes": "its characters' strokes",
         "microphone": "the microphone", "voice": "a voice that speaks it", "listener": "something that writes down speech", "model": "a language model",
         "finger": "a finger", "translator": "a translator"][rawValue] ?? rawValue
    }
}

// MARK: - scripts

/// A way of writing, by its ISO code: which letters it has and how it's set.
public struct LanguageScript: Hashable, Sendable {
    public let code: String
    let ranges: [ClosedRange<UInt32>]
    public var hasSpaces = true
    public var isRightToLeft = false
    public var hasCharacters = false

    private static let han: [ClosedRange<UInt32>] = [0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF, 0x3005...0x3007]
    private static let latin: [ClosedRange<UInt32>] = [0x41...0x5A, 0x61...0x7A, 0xAA...0xAA, 0xBA...0xBA, 0xC0...0xD6, 0xD8...0xF6, 0xF8...0x24F, 0x300...0x36F, 0x1E00...0x1EFF]
    static let all: [String: LanguageScript] = {
        var out: [String: LanguageScript] = [:]
        func add(_ code: String, _ ranges: [ClosedRange<UInt32>], spaces: Bool = true, rtl: Bool = false, characters: Bool = false) {
            out[code] = LanguageScript(code: code, ranges: ranges, hasSpaces: spaces, isRightToLeft: rtl, hasCharacters: characters)
        }
        add("Latn", latin)
        add("Hani", han, spaces: false, characters: true)
        add("Hans", han, spaces: false, characters: true)
        add("Hant", han, spaces: false, characters: true)
        add("Jpan", han + [0x3041...0x3096, 0x309D...0x309F, 0x30A1...0x30FA, 0x30FC...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F], spaces: false, characters: true)
        add("Kore", [0xAC00...0xD7AF, 0x1100...0x11FF, 0x3130...0x318F])
        add("Cyrl", [0x400...0x52F, 0x1C80...0x1C8F, 0x2DE0...0x2DFF, 0xA640...0xA69F])
        add("Grek", [0x370...0x3FF, 0x1F00...0x1FFF])
        add("Armn", [0x530...0x58F])
        add("Geor", [0x10A0...0x10FF, 0x1C90...0x1CBF, 0x2D00...0x2D2F])
        add("Ethi", [0x1200...0x139F])
        add("Hebr", [0x590...0x5FF, 0xFB1D...0xFB4F], rtl: true)
        add("Arab", [0x600...0x6FF, 0x750...0x77F, 0x8A0...0x8FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF], rtl: true)
        add("Deva", [0x900...0x97F, 0xA8E0...0xA8FF])
        add("Beng", [0x980...0x9FF]); add("Guru", [0xA00...0xA7F]); add("Gujr", [0xA80...0xAFF]); add("Orya", [0xB00...0xB7F])
        add("Taml", [0xB80...0xBFF]); add("Telu", [0xC00...0xC7F]); add("Knda", [0xC80...0xCFF]); add("Mlym", [0xD00...0xD7F]); add("Sinh", [0xD80...0xDFF])
        add("Thai", [0xE00...0xE7F], spaces: false)
        add("Laoo", [0xE80...0xEFF], spaces: false)
        add("Tibt", [0xF00...0xFFF], spaces: false)
        add("Mymr", [0x1000...0x109F], spaces: false)
        add("Khmr", [0x1780...0x17FF], spaces: false)
        return out
    }()

    /// A script that isn't listed above is all letters no other one has, so a language in it works as well.
    public static func named(_ code: String) -> LanguageScript { all[code] ?? LanguageScript(code: code, ranges: others) }
    private static let others: [ClosedRange<UInt32>] = {
        var out: [ClosedRange<UInt32>] = [], from: UInt32 = 0
        for r in all.values.flatMap(\.ranges).sorted(by: { $0.lowerBound < $1.lowerBound }) { if r.lowerBound > from { out.append(from...(r.lowerBound - 1)) }; from = max(from, r.upperBound + 1) }
        return out + [from...0x10FFFF]
    }()

    /// Whether this is one of its letters. Marks above and below count with their letter; its stops and digits aren't letters: ؟ । ١
    public func has(_ c: Character) -> Bool {
        guard let s = c.unicodeScalars.first, ranges.contains(where: { $0.contains(s.value) }) else { return false }
        switch s.properties.generalCategory {
        // the dot between two syllables of a Tibetan word belongs to it
        case .otherPunctuation: return s.value == 0xF0B
        case .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation, .finalPunctuation, .connectorPunctuation, .decimalNumber, .currencySymbol, .mathSymbol, .otherSymbol, .modifierSymbol,
             .spaceSeparator, .lineSeparator, .paragraphSeparator, .control, .format, .unassigned: return false
        default: return true
        }
    }

    /// Whether the two can be told apart by their letters alone.
    public func isApart(from other: LanguageScript) -> Bool { ranges != other.ranges && !ranges.contains { r in other.ranges.contains { $0.overlaps(r) } } }
}

// MARK: - what's in a pack

/// Pinyin, kana: how a word sounds, written beside it.
public struct LanguageAid: Codable, Hashable, Sendable {
    public var name: String
    /// Spellings that mean the same: "u:" and "v" for "ü".
    public var same: [String: String]
    public init(name: String, same: [String: String] = [:]) { self.name = name; self.same = same }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(name: c.or(.name, "reading"), same: c.or(.same, [:]))
    }
}

extension LanguagePack {
    /// The tone of a syllable with nothing written over it. Nil where tones are digits, as in Cantonese: there each has its own.
    var plainTone: Int? { tones.contains { !$0.mark.isEmpty } ? tones.first { $0.mark.isEmpty }?.number : nil }
    /// Those that can be told from each other: not a light syllable.
    var askedTones: [LanguageTone] { tones.filter { $0.number != plainTone || !$0.course.isEmpty } }
}

public struct LanguageTone: Codable, Hashable, Sendable {
    public var number: Int
    public var name: String
    /// The mark over the vowel, by itself; empty: none.
    public var mark: String
    /// Its course from 1 (low) to 5 (high), as it's said alone: 214. One with neither, among others with marks, is no tone of its own, only a light syllable.
    public var course: [Double]
    public init(number: Int, name: String, mark: String = "", course: [Double] = []) { self.number = number; self.name = name; self.mark = mark; self.course = course }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(number: c.or(.number, 0), name: c.or(.name, ""), mark: c.or(.mark, ""), course: c.or(.course, []))
    }
}

/// A tone that's said as another one in speech, so neither is wrong.
public struct LanguageToneChange: Codable, Hashable, Sendable {
    /// The one word it happens to; empty: any.
    public var of: String
    public var from: Int
    public var to: [Int]
    /// The tones it happens before; empty: any.
    public var before: [Int]
    public init(of: String = "", from: Int, to: [Int], before: [Int] = []) { self.of = of; self.from = from; self.to = to; self.before = before }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(of: c.or(.of, ""), from: c.or(.from, 0), to: c.or(.to, []), before: c.or(.before, []))
    }
}

/// A rule in a few plain sentences, written once and checked. A model may put it into other words; it never makes one up.
public struct LanguageRule: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// Words of the language it's about.
    public var words: [String]
    /// What a question about it says, in English: "third tone", "word order".
    public var asks: [String]
    public var note: String
    /// Sentences that are right, each with its meaning.
    public var right: [Example]
    public var wrong: [String]

    public struct Example: Codable, Hashable, Sendable {
        public var text: String, meaning: String
        public init(_ text: String, _ meaning: String) { self.text = text; self.meaning = meaning }
        public init(from d: Decoder) throws {
            var c = try d.unkeyedContainer()
            text = try c.decode(String.self); meaning = c.isAtEnd ? "" : try c.decode(String.self)
        }
        public func encode(to e: Encoder) throws { var c = e.unkeyedContainer(); try c.encode(text); try c.encode(meaning) }
    }

    public init(id: String, title: String, words: [String] = [], asks: [String] = [], note: String, right: [Example] = [], wrong: [String] = []) {
        self.id = id; self.title = title; self.words = words; self.asks = asks; self.note = note; self.right = right; self.wrong = wrong
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), title: c.or(.title, ""), words: c.or(.words, []), asks: c.or(.asks, []), note: c.or(.note, ""),
                  right: c.each(.right), wrong: c.or(.wrong, []))
    }

    /// The note with an example, as it can stand there without a model.
    public var plain: String { ([note] + right.prefix(1).map { $0.meaning.isEmpty ? $0.text : "\($0.text) (\($0.meaning))" }).joined(separator: " ") }
}

/// Somewhere a talk takes place, and who the partner is.
public struct LanguageScene: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// Who the model is, in English: "a friendly waiter in a small restaurant".
    public var partner: String
    /// Who the learner is in it: "a guest".
    public var learner: String
    /// The scene's own words and phrases, allowed whatever the learner knows.
    public var phrases: [String]

    public init(id: String, title: String, partner: String, learner: String, phrases: [String] = []) {
        self.id = id; self.title = title; self.partner = partner; self.learner = learner; self.phrases = phrases
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id), usual = Self.usual.first { $0.id == id }
        self.init(id: id, title: c.or(.title, usual?.title ?? id), partner: c.or(.partner, usual?.partner ?? "someone friendly"),
                  learner: c.or(.learner, usual?.learner ?? "a visitor"), phrases: c.or(.phrases, []))
    }

    /// Scenes any language has. A pack adds its phrases, or scenes of its own.
    public static let usual: [LanguageScene] = [
        .init(id: "cafe", title: "At the café", partner: "a friendly waiter in a small café", learner: "a guest"),
        .init(id: "meeting", title: "Meeting someone", partner: "someone friendly who has just met the learner", learner: "someone new in town"),
        .init(id: "restaurant", title: "In a restaurant", partner: "a friendly waiter in a small restaurant", learner: "a guest"),
        .init(id: "shop", title: "Buying something", partner: "a shopkeeper in a small shop", learner: "a customer"),
        .init(id: "way", title: "Asking the way", partner: "someone on the street who knows the area", learner: "a visitor looking for a place"),
        .init(id: "station", title: "At the station", partner: "a clerk at a ticket window", learner: "a traveller"),
        .init(id: "neighbour", title: "A new neighbour", partner: "a friendly neighbour, met at the front door", learner: "the new neighbour"),
        .init(id: "doctor", title: "At the doctor's", partner: "a patient doctor", learner: "someone with a cold"),
        .init(id: "free", title: "Just talking", partner: "a friend who likes to hear about the learner's day", learner: "a friend"),
    ]
}

/// Where a part of a language's data comes from, and what its licence asks for.
public struct LanguageData: Codable, Hashable, Sendable {
    /// What it's for: words, sentences, strokes …
    public var part: LanguageNeed
    public var name: String
    /// The page it's from.
    public var link: String
    public var licence: String
    public var licenceLink: String
    /// Who has to be named.
    public var credit: String
    public var version: String
    /// What the app's copy leaves out or changes; empty: nothing.
    public var changed: String
    /// The app's own copy to download, once it's published.
    public var file: String
    public var bytes: Int
    public var sha256: String

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        part = try c.decode(LanguageNeed.self, forKey: .part)
        name = c.or(.name, ""); link = c.or(.link, ""); licence = c.or(.licence, ""); licenceLink = c.or(.licenceLink, ""); credit = c.or(.credit, "")
        version = c.or(.version, ""); changed = c.or(.changed, ""); file = c.or(.file, ""); bytes = c.or(.bytes, 0); sha256 = c.or(.sha256, "")
    }
}

// MARK: - the pack

public struct LanguagePack: Codable, Hashable, Sendable, Identifiable {
    /// "zh-Hans", "es", "ja"
    public var id: String
    /// In English: "Mandarin Chinese"
    public var name: String
    /// In the language itself: "中文"
    public var own: String
    /// ISO code of its script: "Hans", "Latn"
    public var script: String
    /// What the language has: `.tones`, `.characters`, `.spaces` …
    public var has: Set<LanguageNeed>
    public var aid: LanguageAid?
    public var tones: [LanguageTone]
    public var toneChanges: [LanguageToneChange]
    /// Codes: for the phone's voice, its recogniser and its translator.
    public var voice: String
    public var hears: String
    public var translates: String
    /// People in stories. They're nobody's unknown words.
    public var names: [String]
    /// Set phrases that may be used from the first day: hello, thank you, no problem.
    public var always: [String]
    /// Words that carry grammar more than meaning: a sentence without one, or with one more, still says the same.
    public var small: [String]
    /// What's written onto the front or the end of a word without being part of it: ال in Arabic, 에 and 를 in Korean. A word that isn't
    /// in the dictionary is looked for without them.
    public var starts: [String]
    public var endings: [String]
    public var scenes: [LanguageScene]
    public var rules: [LanguageRule]
    /// Words that look real and aren't, for noticing guesses at the start.
    public var madeUp: [String]
    public var data: [LanguageData]

    /// A bare pack: what the language's code alone says about it.
    public init(code: String) {
        let full = Locale.Language(identifier: Locale.Language(identifier: code).maximalIdentifier)
        id = code
        name = LanguageNames.name(code, locale: Locale(identifier: "en"))
        own = Locale(identifier: code).localizedString(forIdentifier: code) ?? name
        script = full.script?.identifier ?? "Latn"
        let way = LanguageScript.named(script)
        has = []
        if way.hasSpaces { has.insert(.spaces) }
        if way.isRightToLeft { has.insert(.rightToLeft) }
        if way.hasCharacters { has.insert(.characters) }
        aid = nil; tones = []; toneChanges = []
        voice = code; hears = code; translates = code
        names = []; always = []; small = []; starts = []; endings = []; scenes = LanguageScene.usual; rules = []; madeUp = []; data = []
    }

    /// What a pack doesn't say is taken from the bare one, so `{"id": "ko"}` is a whole pack.
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(code: try c.decode(String.self, forKey: .id))
        name = c.or(.name, name); own = c.or(.own, own)
        if let s = try? c.decodeIfPresent(String.self, forKey: .script), s != script {
            script = s
            let way = LanguageScript.named(s)
            has = []
            if way.hasSpaces { has.insert(.spaces) }
            if way.isRightToLeft { has.insert(.rightToLeft) }
            if way.hasCharacters { has.insert(.characters) }
        }
        has = c.or(.has, has)
        aid = try? c.decodeIfPresent(LanguageAid.self, forKey: .aid)
        tones = c.each(.tones); toneChanges = c.each(.toneChanges)
        voice = c.or(.voice, voice); hears = c.or(.hears, hears); translates = c.or(.translates, translates)
        names = c.or(.names, []); always = c.or(.always, []); small = c.or(.small, []); starts = c.or(.starts, []); endings = c.or(.endings, []); rules = c.each(.rules); madeUp = c.or(.madeUp, []); data = c.each(.data)
        // its own scenes first, then the usual ones it says nothing about
        let mine: [LanguageScene] = c.each(.scenes)
        scenes = mine + LanguageScene.usual.filter { u in !mine.contains { $0.id == u.id } }
    }

    public var way: LanguageScript { .named(script) }
    public var hasSpaces: Bool { has.contains(.spaces) }

    /// The language's first subtag: "zh"
    public var short: String { String(id.prefix { $0 != "-" && $0 != "_" }).lowercased() }

    public func scene(_ id: String?) -> LanguageScene { scenes.first { $0.id == id } ?? scenes.last ?? LanguageScene.usual[LanguageScene.usual.count - 1] }

    /// The rules a question is about, the closest first. `focus`: the word it's asked at; `near`: the sentence around it.
    public func rules(for question: String, focus: String = "", near: String = "", most: Int = 2) -> [LanguageRule] {
        // "两 and not 二" isn't about not
        let q = question.lowercased().replacingOccurrences(of: "\\b(and|but) not\\b", with: "and", options: .regularExpression), isWhy = LanguageRule.asksWhy(q)
        return rules.enumerated().map { i, r -> (Int, Int, LanguageRule) in
            var s = 0
            for w in r.asks where LanguageText.holds(q, w.lowercased(), spaced: true) { s += 3 + w.split(separator: " ").count }
            for w in r.words {
                if LanguageText.holds(q, w.lowercased(), spaced: hasSpaces) { s += 4 }
                if !focus.isEmpty, focus.lowercased() == w.lowercased() { s += 4 }
                if isWhy, !near.isEmpty, LanguageText.holds(near.lowercased(), w.lowercased(), spaced: hasSpaces) { s += 1 }
            }
            return (s, i, r)
        }.filter { $0.0 > 0 }.sorted { ($1.0, $0.1) < ($0.0, $1.1) }.prefix(most).map(\.2)
    }
}

extension LanguageRule {
    /// Whether it's a question about how the language works.
    public static func asksWhy(_ question: String) -> Bool {
        let q = " " + question.lowercased() + " "
        return ["why", "difference", "when do", "how do i use", "how is", "rule", "grammar", "wrong", "mistake", "instead of", "correct", "warum", "unterschied", "regel", "falsch",
                "por qué", "diferencia", "pourquoi", "différence", "为什么", "区别"].contains { q.contains($0) }
    }
}

public enum LanguagePacks {
    /// The packs that come with the app. Any other language works with a bare one.
    public static let all: [LanguagePack] = [mandarin, spanish, japanese].compactMap(read)

    /// The pack of a language: "zh-Hans", "es", "Italian", "Deutsch". Nil: that isn't a language.
    public static func pack(_ language: String, among packs: [LanguagePack] = all) -> LanguagePack? {
        guard let code = packs.contains(where: { $0.id == language }) ? language : LanguageNames.code(language) ?? rare(language) else { return nil }
        return packs.first { $0.id == code } ?? packs.first { LanguageNames.same($0.id, code) } ?? LanguagePack(code: code)
    }

    /// A language without a short code, by its long one or its English name: "haw", "Hawaiian".
    private static func rare(_ s: String) -> String? {
        let s = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), en = Locale(identifier: "en")
        guard s.count >= 3 else { return nil }
        return Locale.LanguageCode.isoLanguageCodes.lazy.map(\.identifier).first { c in c.count == 3 && en.localizedString(forLanguageCode: c).map { $0.lowercased() != c && (c == s || $0.lowercased() == s) } ?? false }
    }

    /// Nil: it can't be read. A part of it that can't is left out.
    public static func read(_ json: String) -> LanguagePack? { try? JSONDecoder().decode(LanguagePack.self, from: Data(json.utf8)) }
}

// MARK: - reading files of any age

extension KeyedDecodingContainer {
    /// What's there, or `other` when it's missing or can't be read.
    func or<T: Decodable>(_ key: Key, _ other: T) -> T { ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? other }
    /// A list without the entries that can't be read.
    func each<T: Decodable>(_ key: Key) -> [T] { (((try? decodeIfPresent([Kept<T>].self, forKey: key)) ?? nil) ?? []).compactMap(\.value) }
}
