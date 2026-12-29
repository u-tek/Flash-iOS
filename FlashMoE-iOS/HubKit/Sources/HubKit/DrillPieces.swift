/*
 * DrillPieces.swift — a character taken apart: which piece says what it's about, which one how it sounds and whether it
 * still does today, which strokes are whose, and the characters they know with the same piece. And three exercises with
 * them. A piece only gets a part to play when the file says so; its stories about how a character came to be aren't
 * used, because many of them are made up. "Sounds alike" is only said of what does.
 *
 *     let a = pieces.apart("妈", study)!
 *     a.pieces[0].role, .gloss          // meaning, "woman"
 *     a.pieces[1].sound                 // .otherTone: mǎ beside mā
 *     a.pieces[1].strokes               // of StrokeBook["妈"]!.strokes; empty: nobody knows
 *     a.left, a.right                   // which pieces go to which side of the fold
 */

import Foundation

/// How close two syllables are, as they're said today.
public enum DrillNear: String, Codable, Hashable, Sendable {
    case same, otherTone
    /// The same from the vowel on: hé and kě.
    case rhymes
    case no
    public var isAlike: Bool { self == .same || self == .otherTone }

    public static func of(_ a: WordsSyllable, _ b: WordsSyllable) -> DrillNear {
        if a.letters == b.letters { return a.tone == b.tone ? .same : .otherTone }
        return rhyme(a.letters) == rhyme(b.letters) ? .rhymes : .no
    }
    /// What's heard from the main vowel on. The spelling hides some of it: the i of shi isn't the one of xi, and yan ends like tian.
    static func rhyme(_ letters: String) -> String {
        let s = WordsSyllable(letters, 0), i = s.initial
        var f = s.final
        if i.isEmpty {
            if f.hasPrefix("yu") { f = "ü" + f.dropFirst(2) } else if f.hasPrefix("yi") { f.removeFirst() } else if f.hasPrefix("y") { f = "i" + f.dropFirst() }
            else if f.hasPrefix("wu") { f.removeFirst() } else if f.hasPrefix("w") { f = "u" + f.dropFirst() }
        }
        if f == "i" { return ["zh", "ch", "sh", "r"].contains(i) ? "ir" : ["z", "c", "s"].contains(i) ? "iz" : "i" }
        return ["o": "uo", "iu": "ou", "iou": "ou", "ui": "ei", "uei": "ei", "un": "en", "uen": "en", "ia": "a", "ua": "a", "iao": "ao", "uai": "ai", "uan": "an", "üan": "ian", "iang": "ang", "uang": "ang", "iong": "ong"][f] ?? f
    }
}

public struct DrillApart: Hashable, Sendable, Identifiable {
    public enum Role: String, Codable, Hashable, Sendable { case meaning, sound, neither }
    public struct Piece: Hashable, Sendable {
        public let text: String
        public let role: Role
        /// What it means by itself: "water". Empty: nobody says.
        public let gloss: String
        /// How it's read by itself, the reading closest to the character's. Empty: it's never read alone.
        public let reading: String
        /// Of the piece for the sound, how close it still is.
        public let sound: DrillNear?
        /// Which of the character's strokes are its, counted from 0. Empty: that isn't known.
        public let strokes: [Int]
        /// Characters they know where it does the same.
        public let others: [String]
    }
    public let text: String
    public let reading: String
    public let meaning: String
    public let pieces: [Piece]
    /// The pieces stand beside each other, so it opens along the fold as it's written.
    public let isSideways: Bool
    /// Which pieces go to the left of the fold and which to the right.
    public let left: [Int], right: [Int]
    public var id: String { text }
}

/// Which piece is missing.
public struct DrillMissing: Hashable, Sendable {
    public let character: DrillApart
    /// The piece that's taken out.
    public let missing: Int
    public let choices: [String]
    public let right: Int
}

public struct DrillPieces: Sendable {
    struct Known: Sendable {
        var c: WordsCharacter
        var readings: [WordsSyllable]
        var meanings: [String]
        /// Common words it's in: who knows one of them has seen it.
        var words: [LanguageItem]
        var place: Int
    }
    private let parts: WordsParts, strokes: StrokeBook?, words: any LanguageLexicon
    let all: [String: Known]
    let order: [String]

    public init(_ parts: WordsParts, _ strokes: StrokeBook? = nil, _ words: any LanguageLexicon, among: Int = 5_000) {
        self.parts = parts; self.strokes = strokes; self.words = words
        var all: [String: Known] = [:], order: [String] = []
        for w in words.common(from: 1, count: among) where w.text.count <= 4 {
            for x in Set(w.text.map(String.init)).sorted() {
                if all[x] != nil { if all[x]!.words.count < 8 { all[x]!.words.append(w.item) }; continue }
                guard let c = parts.character(x) else { continue }
                let e = words.entries(x).filter { $0.text == x }
                all[x] = Known(c: c, readings: e.compactMap { $0.syllables.count == 1 ? $0.syllables.first : nil }, meanings: e.flatMap(\.meanings), words: [w.item], place: order.count)
                order.append(x)
            }
        }
        self.all = all; self.order = order
    }

    /// Whether they've learned a word it's in.
    func isKnown(_ x: String, _ s: LanguageStudy, _ now: Date) -> Bool { all[x].map { k in k.words.contains { s.known($0, at: now).isKnown } || s.known(.init(.character, x), at: now).isKnown } ?? false }

    /// How a piece is read by itself, and how close that is: not a reading only old books have (句 as gōu), but some have two everybody uses.
    private func spoken(_ p: String, near mine: WordsSyllable) -> (reading: WordsSyllable, near: DrillNear)? {
        let all = Self.unsaid[p].map { [$0] } ?? (Self.twoReadings.contains(p) ? readings(p) : Array(readings(p).prefix(1)))
        return all.map { ($0, DrillNear.of($0, mine)) }.enumerated().min { (rank($0.element.1), $0.offset) < (rank($1.element.1), $1.offset) }?.element
    }
    private static let twoReadings: Set<String> = ["只", "曾", "长", "相"]
    /// Pieces nobody writes alone any more, and how they're read as one.
    private static let unsaid: [String: WordsSyllable] = ["礻": .init("shi", 4), "畐": .init("fu", 2), "㐬": .init("liu", 2), "昷": .init("wen", 1), "並": .init("bing", 4), "敖": .init("ao", 2), "呙": .init("guo", 1)]
    private func own(_ x: String) -> WordsSyllable? { Self.mostSaid[x]?.0 ?? readings(x).first }
    private func readings(_ x: String) -> [WordsSyllable] { all[x]?.readings ?? words.entries(x).filter { $0.text == x && !$0.meanings.allSatisfy { $0.hasPrefix("surname ") } }.compactMap { $0.syllables.count == 1 ? $0.syllables.first : nil } }

    /// The characters they know that can be taken apart, the most common first, for `LanguageStudy.ahead`: the three exercises are
    /// about characters, and only offered for those the app names.
    public func toTakeApart(_ s: LanguageStudy, most: Int = 60, at now: Date = Date()) -> [LanguageItem] {
        Array(order.lazy.filter { x in let c = all[x]!.c; return c.parts.count > 1 && c.how != .picture && !Self.misdrawn.contains(x) && isKnown(x, s, now) }.prefix(most)).map { .init(.character, $0) }
    }

    // MARK: apart

    /// Nil: the file doesn't have it, or it's of one piece.
    public func apart(_ x: String, _ s: LanguageStudy, at now: Date = Date()) -> DrillApart? {
        // what's a picture has no pieces, only lines
        guard let c = all[x]?.c ?? parts.character(x), c.parts.count > 1, c.how != .picture, !Self.misdrawn.contains(x) else { return nil }
        let mine = own(x), strokes = strokes(x, c)
        let pieces = c.parts.enumerated().map { i, p -> DrillApart.Piece in
            let role = role(p, c), near = mine.flatMap { spoken(p, near: $0) }
            let others = role == .neither ? [] : alike(p, role).filter { y in y != x && (role == .meaning || own(y).flatMap { spoken(p, near: $0) }.map { $0.near != .no } == true) && isKnown(y, s, now) }
            return .init(text: p, role: role, gloss: gloss(p, role), reading: near?.reading.marked ?? "", sound: role == .sound ? near?.near : nil, strokes: strokes[i], others: Array(others.prefix(8)))
        }
        let isSideways = "⿰⿲".contains(c.shape.first ?? " ")
        return DrillApart(text: x, reading: mine?.marked ?? "", meaning: meaning(x, c), pieces: pieces, isSideways: isSideways, left: [0], right: Array(1..<pieces.count))
    }

    /// Without what a dictionary only says about itself.
    static func short(_ m: String) -> String { m.range(of: " (variant").map { String(m[..<$0.lowerBound]) } ?? m }

    private func rank(_ n: DrillNear) -> Int { switch n { case .same: 0; case .otherTone: 1; case .rhymes: 2; case .no: 3 } }

    // Make Me a Hanzi names a piece for the sound wherever the other one is for the meaning, also where nobody hears it and where a
    // simplified stroke or two took the place of it (又 in 难, 不 in 环). These were gone through by hand.
    private static func set(_ s: String) -> Set<String> { Set(s.map(String.init)) }
    /// What it means is told by its piece, how it sounds isn't.
    private static let notSound = set("拿意活热继续计办赛轻经径坏保教厨树雪绝急辣制铅顾礼饮联括适刮建沙软产际肥怀规省追设显环吹投独触恋细烦没觉家悉退质锁逐疾劫配宁陆伊势绳献玫宫刘登鼓御潜赞猎湿烛蜡岂珍吼畜")
    /// The other way round.
    private static let notMeaning = set("旁冲净减胜尝毕养党华丛头商")
    /// Neither is sure.
    private static let neither = set("就可穿医准却此参静原厌属仍寻朝尤灵袭协彻耶贼扩荒毒颗否量")
    /// The file has other pieces than what's drawn: 居 is 尸 over 古.
    private static let misdrawn: Set<String> = ["居"]
    func role(_ p: String, _ c: WordsCharacter) -> DrillApart.Role {
        guard c.how == .meaningAndSound, c.meaningPart != c.soundPart, !Self.neither.contains(c.text) else { return .neither }
        if p == c.meaningPart { return Self.notMeaning.contains(c.text) ? .neither : .meaning }
        guard p == c.soundPart, !Self.notSound.contains(c.text) else { return .neither }
        // of the rare ones only what can still be heard
        return all[c.text] != nil || own(c.text).flatMap { spoken(p, near: $0) }.map { $0.near != .no } == true ? .sound : .neither
    }
    /// Characters where a piece plays that part, the most common first.
    private func alike(_ p: String, _ r: DrillApart.Role) -> [String] { order.filter { x in let c = all[x]!.c; return c.parts.contains(p) && role(p, c) == r } }

    /// What a piece means, in a word or two.
    func gloss(_ p: String, _ role: DrillApart.Role = .meaning) -> String {
        if role == .meaning, let g = Self.asPiece[p] { return g }
        if p == "王", role != .meaning { return "king" }
        if let t = DrillTopic.of(p) { return t.gloss }
        func isOdd(_ m: String) -> Bool { ["variant", "radical", "see also", "kwukyel", "component"].contains(where: m.contains) || m.count > 30 }
        if let m = words.entries(p).first(where: { $0.text == p })?.meanings.first(where: { !$0.hasPrefix("surname ") && !$0.hasPrefix("(") && !isOdd($0) }) { return m }
        return (parts.character(p)?.meaning.split(whereSeparator: { ";,".contains($0) }).first).map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { isOdd($0) ? nil : $0 } ?? ""
    }
    /// What these mean where they stand for the meaning, not what they mean as words today.
    private static let asPiece = ["厂": "a cliff", "自": "the nose", "行": "a road", "辛": "bitter", "匕": "a spoon", "欠": "to yawn", "覀": "a cover", "里": "a village", "昜": "bright"]

    // MARK: what a character means

    /// The dictionary begins with the oldest meaning of what's hardly ever said alone (望 as "full moon"), so here's the one they'll meet.
    private func meaning(_ x: String, _ c: WordsCharacter) -> String {
        if let m = Self.mostSaid[x]?.1 { return m }
        let e = words.entries(x).filter { $0.text == x }
        if let m = e.first?.meaning, m.hasPrefix("used in "), let w = m.dropFirst(8).split(separator: " ").first.map(String.init), let o = words.entries(w).first(where: { $0.text == w })?.meaning, !o.hasPrefix("(") { return "\(Self.short(o)), in \(w)" }
        let m = e.first?.meanings.first { !($0.hasPrefix("(") && $0.hasSuffix(")") || $0.hasPrefix("surname ") || ["variant of", "used in", "phonetic", "see "].contains(where: $0.contains)) }
        return Self.short(m ?? c.meaning.split(whereSeparator: { ";,".contains($0) }).first.map(String.init) ?? "")
    }
    private static let mostSaid: [String: (WordsSyllable?, String)] = Dictionary("""
        咳 ké to cough;钥 yào key;仆 pú servant;望 to hope;愿 to wish;午 noon;店 shop;语 language;胞 womb;系 system;视 to look at;钟 clock;喜 happy;欢 happy;告 to tell;诉 to tell;然 so, like that;文 writing;兴 interest;医 medicine;睛 eyeball;影 shadow
        世 world;啡 coffee;担 to carry;奶 milk;苹 apple;租 to rent;况 situation;汉 Chinese;解 to untie;划 to plan;确 certain;突 sudden;单 single;戏 play;附 to attach;议 to discuss;化 to change;烦 annoyed;麻 hemp;否 no;阳 sun;证 proof
        末 end;园 garden;厕 toilet;理 reason;泳 to swim;考 to test;志 will;裤 trousers;表 to show;士 scholar;咱 we;衫 shirt;衬 lining;消 to disappear;政 politics;务 business;员 member;步 step;济 to help;讨 to ask for;幸 luck;响 sound
        姑 aunt;森 forest;贝 shell;毕 to finish;括 to include;巧 skilful;码 number;博 wide;置 to place;排 row;绩 achievement;伟 great;严 strict;韩 Korea;合 to join;获 to get;沙 sand;迷 to confuse;治 to govern;戚 relative;导 to lead;琴 zither
        淋 to drench;豆 bean;厅 hall;莓 berry;谅 to forgive;录 to record;拒 to refuse;旦 dawn;纪 record;充 full;规 rule;订 to order;论 discussion;程 journey;乒 ping-pong;乓 ping-pong;尺 ruler;显 to show;案 case;恐 to fear;艺 art;专 special
        创 to create;构 to build;惯 used to;寓 residence;尤 especially;堂 hall;宙 all of time;态 attitude;谎 lie;谓 to say;尊 to honour;踪 track;忆 to remember;祈 to pray;战 war;痴 silly;灵 spirit;凶 fierce;楷 regular script;致 to cause;团 group
        效 effect;批 batch;挑 to choose;恋 love;丰 plentiful;启 to open;冠 crown;悉 to know;判 to judge;暴 violent;孤 alone;损 to harm;宗 clan;施 to carry out;绪 mood;架 frame;漫 to overflow;质 nature;爵 nobleman;圣 holy;档 files;升 to rise
        顶 top;略 rough;访 to visit;配 to match;胡 reckless;璃 glass;唐 Tang;傅 teacher;伊 he or she;械 tool;阵 row of troops;驶 to drive;驾 to drive;挡 to block;素 plain;操 to handle;偶 by chance;款 funds;航 to sail;姆 nanny;陈 to display
        余 surplus;币 coin;泛 to float;核 core;玫 rose;瑰 rose;氛 atmosphere;抵 to resist;岸 shore;摔 to fall;讯 news;届 session
        """.split(whereSeparator: { "\n;".contains($0) }).map { row in
            let f = row.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 2).map(String.init), r = f[1].contains { !$0.isASCII } ? WordsPinyin.read(f[1])?.first : nil
            return (f[0], (r, f.dropFirst(r == nil ? 1 : 2).joined(separator: " ")))
        }, uniquingKeysWith: { a, _ in a })

    // MARK: strokes

    /// Strokes are written piece by piece, so how many each has says which are whose. Checked against Make Me a Hanzi's own list of
    /// them: right in 2,452 of 2,459 of the most common characters, and the others are these.
    private static let mixed: Set<String> = ["我", "成", "命", "式", "戒", "叉", "戚", "第", "舞", "弄", "修", "益", "豪"]
    private func strokes(_ x: String, _ c: WordsCharacter) -> [[Int]] {
        let none = [[Int]](repeating: [], count: c.parts.count)
        guard let book = strokes, !Self.mixed.contains(x), c.parts.count == 2, c.shape.count == 3, let how = c.shape.first, x.count == 1, let n = book[Character(x)]?.strokes.count else { return none }
        let a = book[Character(c.parts[0])]?.strokes.count, b = book[Character(c.parts[1])]?.strokes.count
        guard a != nil || b != nil, let first = a ?? b.map({ n - $0 }), first > 0, first < n, a == nil || b == nil || first + b! == n else { return none }
        let rest = n - first
        switch how {
        case "⿰", "⿱", "⿸", "⿵", "⿹": return [Array(0..<first), Array(first..<n)]
        // 辶 and 廴 are written last, 走 and 是 first
        case "⿺": return "辶廴".contains(c.parts[0]) ? [Array(rest..<n), Array(0..<rest)] : [Array(0..<first), Array(first..<n)]
        // a box is closed once it's full, one that's open below isn't
        case "⿴": return [Array(0..<(first - 1)) + [n - 1], Array((first - 1)..<(n - 1))]
        case "⿶": return [Array(rest..<n), Array(0..<rest)]
        case "⿷": return [[0] + Array((rest + 1)..<n), Array(1..<(rest + 1))]
        default: return none
        }
    }

    // MARK: which piece is missing

    /// The same piece in another place: 水 is 氵 on the left.
    private static let forms = ["氵水氺", "亻人", "忄心", "扌手", "讠言", "饣食飠", "钅金釒", "纟糸糹", "犭犬", "灬火", "刂刀", "衤衣", "礻示", "⺮竹", "艹草", "⺼月肉", "王玉", "辶走", "攵攴", "丬爿", "罒目", "⻊足", "户戶", "日曰", "己已巳", "土士", "未末"]
    private static func isSame(_ a: String, _ b: String) -> Bool { a == b || forms.contains { $0.contains(a) && $0.contains(b) } }

    /// Single lines aren't pieces anybody looks for.
    private static let lines: Set<String> = ["丶", "丿", "一", "丨", "亅", "乛", "乙", "丷", "⺈", "⺀", "乂", "冂", "凵", "𠂇", "亠", "冖"]
    public func missing(_ x: String, _ s: LanguageStudy, at now: Date = Date()) -> DrillMissing? {
        guard let a = apart(x, s, at: now), a.pieces.count == 2, all[x]?.c.how != nil, a.pieces.allSatisfy({ !$0.gloss.isEmpty && !Self.lines.contains($0.text) }), !a.reading.isEmpty, !a.meaning.isEmpty, let k = all[x] else { return nil }
        var dice = DrillDice("missing" + x + "\(s.learner.mark(.init(.character, x), .writing)?.asked ?? 0)")
        let i = dice.roll(2), out = a.pieces[i].text, stays = a.pieces[1 - i].text
        guard out != stays else { return nil }
        // with one of these it would be another character
        let real = Set((parts.character(stays)?.isIn ?? []).compactMap { parts.character($0) }.filter { $0.parts.count == 2 && $0.parts.contains(stays) }.flatMap(\.parts))
        var others: [String] = []
        // pieces that stand in the same place in characters about as common
        let near = dice.mix(order.filter { abs(all[$0]!.place - k.place) < 500 || all[$0]!.place < 300 }.compactMap { y -> String? in let c = all[y]!.c; return c.parts.count == 2 && c.shape.first == k.c.shape.first ? c.parts[i] : nil })
        for p in near where others.count < 3 && p != stays && !Self.isSame(p, out) && !Self.lines.contains(p) && !real.contains(p) && !others.contains(where: { Self.isSame($0, p) }) { others.append(p) }
        guard others.count == 3 else { return nil }
        let (choices, at) = dice.place(out, among: others)
        return DrillMissing(character: a, missing: i, choices: choices, right: at)
    }

    // MARK: what it's about, and how it sounds

    /// Whether a character is about it today, by its piece and by what the dictionary says it means.
    private func isAbout(_ x: String, _ t: DrillTopic) -> Bool {
        guard let k = all[x], role(k.c.meaningPart, k.c) == .meaning, k.c.parts.contains(k.c.meaningPart), t.pieces.contains(k.c.meaningPart) else { return false }
        return words.entries(x).filter { $0.text == x }.prefix(1).contains { $0.meanings.prefix(2).contains { t.isNamed(in: $0, exactly: true) } }
    }
    /// Whether nothing about it speaks for that: neither its pieces, nor a piece's pieces, nor any of its meanings, nor something close to it.
    private func isApart(_ x: String, _ t: DrillTopic) -> Bool {
        guard let k = all[x], !k.meanings.isEmpty, k.c.how == .meaningAndSound, let own = DrillTopic.of(k.c.meaningPart), own != t, !t.near.contains(own.gloss), !own.near.contains(t.gloss) else { return false }
        var had = Set<String>(), todo = [x]
        while let y = todo.popLast() { if had.insert(y).inserted { if t.pieces.contains(y) { return false }; todo += parts.character(y)?.parts ?? [] } }
        return !(k.meanings + [k.c.meaning]).contains { t.isNamed(in: $0, exactly: false) }
    }

    /// "Which of these has to do with water?"
    func aboutWhat(_ x: String, _ s: LanguageStudy, at now: Date = Date()) -> LanguageTask? {
        guard let k = all[x], let t = DrillTopic.of(k.c.meaningPart), isAbout(x, t) else { return nil }
        var dice = DrillDice("about" + x + "\(s.learner.mark(.init(.character, x))?.asked ?? 0)")
        let others = choose(3, near: k.place, s, now, &dice) { isApart($0, t) }
        guard others.count == 3 else { return nil }
        return LanguageTask("aboutwhat", .init(.character, x), ask: t.gloss, answer: x, choices: dice.place(x, among: others).all)
    }

    /// "It sounds like 青 and has to do with the sun": 晴.
    func soundAndMeaning(_ x: String, _ s: LanguageStudy, at now: Date = Date()) -> LanguageTask? {
        guard let k = all[x], let t = DrillTopic.of(k.c.meaningPart), isAbout(x, t), k.c.parts.contains(k.c.soundPart), role(k.c.soundPart, k.c) == .sound, let mine = own(x),
              let (r, near) = spoken(k.c.soundPart, near: mine), near.isAlike else { return nil }
        var dice = DrillDice("both" + x + "\(s.learner.mark(.init(.character, x))?.asked ?? 0)")
        // the same piece for the sound, about something else; and about the same, with another sound
        var others = choose(2, near: k.place, s, now, &dice) { $0 != x && all[$0]!.c.soundPart == k.c.soundPart && isApart($0, t) }
        others += choose(3 - others.count, near: k.place, s, now, &dice) { y in
            y != x && all[y]!.c.soundPart != k.c.soundPart && isAbout(y, t) && !all[y]!.readings.isEmpty && !all[y]!.readings.contains { DrillNear.of($0, r) != .no }
        }
        guard others.count == 3, others.contains(where: { all[$0]!.c.soundPart == k.c.soundPart }) else { return nil }
        return LanguageTask("soundandmeaning", .init(.character, x), ask: "\(k.c.soundPart) \(r.marked) + \(t.gloss)", answer: x, choices: dice.place(x, among: others).all)
    }

    /// Those they know first, then the ones about as common.
    private func choose(_ n: Int, near place: Int, _ s: LanguageStudy, _ now: Date, _ dice: inout DrillDice, _ fits: (String) -> Bool) -> [String] {
        guard n > 0 else { return [] }
        var out: [String] = [], rest: [String] = []
        for x in dice.mix(Array(order.prefix(max(500, place + 300)))) where out.count < n && fits(x) { if isKnown(x, s, now) { out.append(x) } else if rest.count < 12 { rest.append(x) } }
        out += rest.prefix(n - out.count)
        if out.count < n { out += order.filter { !out.contains($0) && fits($0) }.prefix(n - out.count) }
        return out
    }
}

/// What the pieces for the meaning are about, with the words a dictionary says it in. Written by hand.
struct DrillTopic: Hashable, Sendable {
    let gloss: String, pieces: Set<String>
    /// Beginnings of English words that speak of it.
    let words: [String]
    /// Topics too close to be told apart from it.
    let near: Set<String>
    static func == (a: Self, b: Self) -> Bool { a.gloss == b.gloss }
    func hash(into h: inout Hasher) { h.combine(gloss) }

    /// `exactly`: it's one of the words or a form of one; without, anything that begins like one counts too (card for car).
    func isNamed(in meaning: String, exactly: Bool) -> Bool {
        let m = meaning.lowercased().replacingOccurrences(of: "\\([^)]*\\)", with: "", options: exactly ? .regularExpression : []).split { !$0.isLetter }.map(String.init)
        return m.contains { w in words.contains { x in
            let stem = x.hasSuffix("*") ? String(x.dropLast()) : x
            guard w.hasPrefix(stem) else { return false }
            let end = String(w.dropFirst(stem.count))
            if end.isEmpty || end == "s" || end == "es" { return true }
            guard x.hasSuffix("*") else { return false }
            return !exactly || stem.count > 5 || (end == "d" || end == "r" ? stem.hasSuffix("e") : Self.endings.contains(end) || end.first == stem.last && Self.endings.contains(String(end.dropFirst())))
        } }
    }
    private static let endings: Set<String> = ["ed", "ing", "er", "ers", "y", "ies", "en"]
    static func of(_ p: String) -> DrillTopic? { by[p] }
    private static let by: [String: DrillTopic] = Dictionary(all.flatMap { t in t.pieces.map { ($0, t) } }, uniquingKeysWith: { a, _ in a })
    private static func t(_ gloss: String, _ pieces: String, _ words: String, near: String = "") -> DrillTopic {
        DrillTopic(gloss: gloss, pieces: Set(pieces.map(String.init)), words: words.split(separator: " ").map(String.init), near: Set(near.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }))
    }
    static let all: [DrillTopic] = [
        t("water", "氵水氺", "water river sea ocean lake wash* swim* wet soup liquid sweat* tear bath* pour* flow* drip* juice oil beach island bay port harbor pond stream wave tide drink* thirst* rain* ice damp moist* foam bubble ink spring leak* spill* sink* drown* dive swamp well",
          near: "ice, rain, mouth, food, fish, wine"),
        t("wood", "木", "tree wood* forest table chair desk bridge plank board stick pole branch* root trunk timber pine willow fruit peach pear plum bed shelf beam box cabinet stump", near: "grass, bamboo, grain, plant"),
        t("the mouth", "口", "mouth lip eat* drink* say* speak* sing* call* shout* yell* ask* kiss* voice taste* bite* chew* swallow* throat blow* suck* laugh* cry cries cough* vomit* spit* smoke* tongue curse* scold* quarrel* thirst* noisy breath* whisper* tell* talk* language answer* tooth teeth bark* sound* word* chat* exclamation interjection particle ah oh", near: "speech, food, wine, water"),
        t("speech", "讠言", "say* speak* speech talk* language word* tell* told ask* question* story discuss* debate* promise* explain* read* poem poetry lesson* thank* call* joke* praise* lecture* negotiat* translat* interpret* converse* dialogue invite* request* advise* advice apolog* swear oath scold* record remember* discourse chat* voice write* essay letter lie lying reason*", near: "the mouth, heart"),
        t("the hand", "扌", "hand* hold* take* hit* beat* strike* knock* throw* push* pull* catch* grab* grasp* pick* carry* lift* rub* wipe* slap* clap* hug* embrace* dig* draw* press* touch* finger fist punch* pluck* pat* tear* fetch* seize* hang* fold* shake* drag* toss* stroke* scratch* poke* insert* wave* fan peel* put play* arrange* use* do make search* give* receive* sew* cook* wash* write*", near: "strength, knife, walking, the foot"),
        t("the heart", "忄心", "heart feel* mind think* thought* love* fear* afraid scared angry anger sad* happy happiness joy* worr* anxi* regret* hate* hatred miss* emotion* feeling* mood shame* asham* nervous panic* remember* memory forget* forgot* kind* patien* bored envy jealous* pity want* wish* hope* care* grief sorrow surprise* pleas* proud lonely enjoy* like* lazy idea intend* believe* understand* comfort* sorry respect* attitude", near: "speech, illness, the body, a person, woman, strength"),
        t("a woman", "女", "woman women girl* wife mother mom mum sister aunt daughter female lady grandmother bride marr* she her maternal prostitute pregnan* niece", near: "a person, the heart"),
        t("a person", "亻人", "person people man he him she you they who someone human companion partner guest servant monk immortal* leader uncle brother friend* body bodies stand* live* follow* accompan* crowd", near: "a woman, the body, the heart, the hand"),
        t("the foot", "足⻊", "foot feet walk* run* jump* leg kick* step* road path trample* stamp* follow* heel tread* leap* dance* stride squat* toe crawl* tripped trip* fall* kneel*", near: "walking, the body, the hand"),
        t("walking", "辶走", "walk* go* went come* run* far near road path way leave* arriv* return* send* sent pass* enter* chase* pursue* escape* flee* turn* move* travel* welcome* follow* deliver* retreat* advance* progress* approach* catch* surpass* rush* visit* stroll* meet* encounter* transport*", near: "the foot, vehicle, the hand"),
        t("food", "饣食", "eat* food* rice meal* hungry hunger full cook* cake bread dumpling* noodle* feed* starv* cookie* biscuit* restaurant* snack* cooked", near: "the mouth, grain, fire, wine, water"),
        t("metal", "钅金", "metal* gold* silver* iron* copper* steel* tin lead aluminum bell* clock* lock* key* needle* nail* coin* money knife sword* pot chain* saw hook* pan mirror* spoon* shovel* wire* cash zinc alloy weapon*", near: "knife, money"),
        t("thread", "纟糸糹", "thread* silk* rope* tie* tying knot* weave* weaving woven yarn line* string* knit* sew* sewing cloth* cotton embroid* bind* spin* cord wire net gauze web* fiber* fibre* wool", near: "clothes, bamboo"),
        t("plants", "艹", "plant* flower* grass* vegetable* tea lea* herb* fruit* banana* apple* grape* lotus* medicin* mushroom* moss bud* orchid* straw weed* garden* potato* eggplant* garlic chives celery melon wither* sprout* root*", near: "wood, bamboo, grain, food"),
        t("the sun", "日", "sun* day* light* bright* warm* morning noon evening night* dawn time* early late dark* clear hour* hot* dry* season* spring yesterday tomorrow shine* shining dim* o'clock moment", near: "fire"),
        t("fire", "火灬", "fire* burn* hot* heat* cook* fry* fried roast* bake* boil* stew* lamp* light* candle* smoke* flame* stove* ash* explod* explosion* warm* coal charcoal bright* bomb* cannon grill* braise* steam* dry* scald* oven* gun* spark*", near: "the sun, food, water"),
        t("the body", "⺼", "body bodies leg* arm* face* belly stomach* waist* shoulder* back chest* fat meat* flesh brain* liver* lung* kidney* heart* skin* muscle* foot* feet neck* gut* intestin* blood* bone* breast* elbow* wrist* knee* thigh* fleshy organ* pregnan* throat* gall* buttock* heel* toe*", near: "the heart, illness, the hand, the foot, a person, the head"),
        t("illness", "疒", "ill illness* sick* disease* pain* hurt* ache* sore* itch* wound* tired* exhaust* thin* scar* cancer* symptom* mad* crazy cure* cured epidemic* fever* heal* swell* lame* tumor* acne* insane* rash* plague*", near: "the body, the heart"),
        t("an animal", "犭犬", "dog* cat* animal* wolf* wolves fox* lion* pig* monkey* ape* beast* bear* hunt* leopard* hound* cheetah*", near: "insects, cattle, a horse, fish, a bird"),
        t("insects", "虫", "insect* worm* snake* ant* bee* butterfl* mosquito* fly flies spider* silkworm* shrimp* frog* crab* cicada* locust* moth* snail* clam* bug* scorpion* lizard* shellfish* oyster*", near: "an animal, fish"),
        t("the eye", "目", "eye* see* look* sleep* watch* gaze* stare* blind* wink* blink* glare* sight* glance* view* nap* doze* peep* aim*", near: "the head"),
        t("money", "贝", "money* buy* sell* sold pay* expensive* cheap* cost* price* goods* gift* present* trade* wealth* rich* poor* debt* lend* borrow* loan* earn* fine* tax* reward* bribe* treasure* precious* gamble* bet* fund* capital* property profit* fee* expens* award* donat* greed*", near: "metal"),
        t("clothes", "衤衣", "cloth* shirt* trouser* pants skirt* sock* coat* sleeve* wear* jacket* robe* garment* patch* quilt* blanket* underwear* dress* gown* lining* vest* pocket* collar*", near: "thread"),
        t("a roof", "宀", "house* home* room* palace* hall* roof* office* live* dwell* stay* lodg* hotel* guest* temple* building* household famil*", near: "a building, a door, a cave"),
        t("a building", "广", "house* shop* store* building* hall* temple* room* bed* warehouse* kitchen* roof* seat* court* court* courtyard* hut* corridor* garage* toilet* mansion*", near: "a roof, a door, a cave"),
        t("a door", "门", "door* gate* close* shut* open* room* threshold* bolt* gateway*", near: "a roof, a building, a cave"),
        t("stone", "石", "stone* rock* brick* hard* break* broken* smash* mineral* ore* sand* bowl* tile* grind* sulfur* reef* gravel* cliff* mine* cement* inkstone*", near: "earth, a mountain, jade"),
        t("earth", "土", "earth* ground* soil* land* wall* place* site* city* town* clay* mud* dust* grave* tomb* dam* field* region* pond* hill* slope* collapse* bury* buried pit* brick* pagoda* tower* territor* base* embankment* sit* block* cultivat* dirt*", near: "stone, a mountain, fields"),
        t("a mountain", "山", "mountain* hill* peak* cliff* ridge* island* valley* summit* slope* steep* gorge* range*", near: "stone, earth, water"),
        t("rain", "雨", "rain* snow* cloud* thunder* lightning* hail* frost* fog* mist* dew* storm* drizzle*", near: "water, ice"),
        t("ice", "冫", "ice* cold* freez* froz* cool* chill* frost* winter* congeal*", near: "water, rain"),
        t("bamboo", "⺮竹", "bamboo* pen* brush* basket* box* chopstick* flute* tube* pipe* arrow* screen* raft* sieve* skewer* fence* curtain*", near: "wood, plants, thread"),
        t("grain", "禾米", "grain* rice* wheat* crop* harvest* seed* straw* porridge* flour* sugar* millet* autumn* noodle* cereal* cake* plant* paste* starch* powder* congee* dumpling*", near: "plants, food, wood"),
        t("a knife", "刂刀", "knife* cut* carve* engrav* sharp* blade* slice* chop* peel* sword* stab* shave* scissor* divid* split* scrape* trim* sever*", near: "metal, the hand"),
        t("a vehicle", "车", "car* vehicle* wheel* cart* truck* carriage* track* train* axle* load* roll* wagon* drive*", near: "walking, a boat"),
        t("a boat", "舟", "boat* ship* sail* vessel* navigat* deck* cabin*", near: "water, a vehicle"),
        t("jade", "王玉", "jade* pearl* gem* coral* agate* jewel*", near: "stone, money"),
        t("strength", "力", "strength* strong* effort* force* power* labor* labour* work* energ* brave* courage* help* diligen* encourag* mov* victor*", near: "the hand, the heart"),
        t("wine", "酉", "wine* alcohol* drunk* liquor* sour* vinegar* beer* sauce* ferment* sober* toast* brew*", near: "water, the mouth, food"),
        t("a bird", "鸟", "bird* chicken* duck* goose* crow* hen* egg* swan* pigeon* dove* parrot* hawk* eagle* magpie* gull* sparrow* crane*", near: "an animal, insects, fish"),
        t("fish", "鱼", "fish* shark* whale* fresh* carp* squid* eel* crocodile* salmon* cod* scale*", near: "water, an animal, insects"),
        t("the head", "页", "head* face* forehead* neck* top* cheek* hair* chin* jaw* brow* nape*", near: "the body, the eye"),
    ]
}

public extension LanguageActivity {
    static func missingPiece(_ p: DrillPieces) -> LanguageActivity {
        LanguageActivity(id: "missingpiece", name: "The missing piece", called: ["missing piece", "missing part", "pieces", "parts", "character parts", "radicals"], family: "characters", takes: [.character], side: .writing, depth: 0,
            needs: [[.characters], [.words]], seconds: 8, guess: 0.25, isExtra: true, line: { "Find the missing piece of \(count($0.items))" }, task: { item, s in
            p.missing(item.text, s).map { m in
                let stays = m.character.pieces[1 - m.missing].text
                return LanguageTask("missingpiece", item, .writing, ask: "\(m.character.reading), \(m.character.meaning): \(m.missing == 0 ? "? + \(stays)" : "\(stays) + ?")", answer: m.choices[m.right], choices: m.choices)
            }
        })
    }
    static func aboutWhat(_ p: DrillPieces) -> LanguageActivity {
        LanguageActivity(id: "aboutwhat", name: "What it's about", called: ["meaning pieces", "what is it about"], family: "characters", takes: [.character], side: .meaning, depth: 0,
            needs: [[.characters], [.words]], seconds: 7, guess: 0.25, isExtra: true, line: { "Tell what \(count($0.items)) \($0.items.count == 1 ? "is" : "are") about" }, task: { p.aboutWhat($0.text, $1) })
    }
    static func soundAndMeaning(_ p: DrillPieces) -> LanguageActivity {
        LanguageActivity(id: "soundandmeaning", name: "Sound and meaning", called: ["sound and meaning", "sound pieces"], family: "characters", takes: [.character], side: .meaning, depth: 1,
            needs: [[.characters], [.words]], seconds: 9, guess: 0.25, isExtra: true, line: { "Put sound and meaning together for \(count($0.items))" }, task: { p.soundAndMeaning($0.text, $1) })
    }
}
