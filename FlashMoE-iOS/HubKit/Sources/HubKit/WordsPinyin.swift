/*
 * WordsPinyin.swift — pinyin: from numbers to marks and back, a run of letters split into syllables, how a word is
 * said when tones change in speech, and what somebody typed held against a word's reading. The dictionary's form
 * is what's kept and shown; the spoken one stands beside it and never takes its place.
 */

import Foundation

/// One syllable, in small letters, with ü where it's ü.
public struct WordsSyllable: Hashable, Sendable {
    public var letters: String
    /// 1 to 4, 5 for a light one, 0 when nobody said.
    public var tone: Int
    /// 儿 grown onto it: diǎnr.
    public var isErhua: Bool
    public init(_ letters: String, _ tone: Int, isErhua: Bool = false) { self.letters = letters; self.tone = tone; self.isErhua = isErhua }

    /// "zh", "" for ān and yī
    public var initial: String { WordsPinyin.initials.first { letters.hasPrefix($0) } ?? "" }
    /// What rhymes, as it's spelled: "ang", "ü" in jú. The spelling's y and w go with it.
    public var final: String {
        let f = String(letters.dropFirst(initial.count))
        return ["j", "q", "x"].contains(initial) && f.hasPrefix("u") ? "ü" + f.dropFirst() : f
    }
    /// "nǐ", "diǎnr"
    public var marked: String { WordsPinyin.mark(letters, tone) + (isErhua ? "r" : "") }
    /// "ni3", "dian3r"
    public var numbered: String { letters + (tone == 0 ? "" : String(tone)) + (isErhua ? "r" : "") }
}

public enum WordsPinyin {
    static let initials = ["zh", "ch", "sh", "b", "p", "m", "f", "d", "t", "n", "l", "g", "k", "h", "j", "q", "x", "r", "z", "c", "s"]

    /// Every syllable there is, without tones.
    public static let legal: Set<String> = Set("""
    a ai an ang ao ba bai ban bang bao bei ben beng bi bian biao bie bin bing bo bu ca cai can cang cao ce cen ceng cha chai chan chang chao che chen cheng chi chong chou chu chua chuai chuan chuang chui chun chuo \
    ci cong cou cu cuan cui cun cuo da dai dan dang dao de dei den deng di dia dian diao die ding diu dong dou du duan dui dun duo e ei en eng er fa fan fang fei fen feng fo fou fu ga gai gan gang gao ge gei gen geng gong gou \
    gu gua guai guan guang gui gun guo ha hai han hang hao he hei hen heng hong hou hu hua huai huan huang hui hun huo ji jia jian jiang jiao jie jin jing jiong jiu ju juan jue jun ka kai kan kang kao ke kei ken keng kong kou \
    ku kua kuai kuan kuang kui kun kuo la lai lan lang lao le lei leng li lia lian liang liao lie lin ling liu lo long lou lu luan lun luo lü lüe ma mai man mang mao me mei men meng mi mian miao mie min ming miu mo mou mu \
    na nai nan nang nao ne nei nen neng ni nian niang niao nie nin ning niu nong nou nu nuan nuo nü nüe o ou pa pai pan pang pao pei pen peng pi pian piao pie pin ping po pou pu qi qia qian qiang qiao qie qin qing qiong qiu qu \
    quan que qun ran rang rao re ren reng ri rong rou ru ruan rui run ruo sa sai san sang sao se sen seng sha shai shan shang shao she shei shen sheng shi shou shu shua shuai shuan shuang shui shun shuo si song sou su suan sui \
    sun suo ta tai tan tang tao te teng ti tian tiao tie ting tong tou tu tuan tui tun tuo wa wai wan wang wei wen weng wo wu xi xia xian xiang xiao xie xin xing xiong xiu xu xuan xue xun ya yan yang yao ye yi yin ying yo \
    yong you yu yuan yue yun za zai zan zang zao ze zei zen zeng zha zhai zhan zhang zhao zhe zhei zhen zheng zhi zhong zhou zhu zhua zhuai zhuan zhuang zhui zhun zhuo zi zong zou zu zuan zui zun zuo
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    // MARK: marks

    private static let marks: [Character: [Character]] = ["a": ["ā", "á", "ǎ", "à"], "e": ["ē", "é", "ě", "è"], "i": ["ī", "í", "ǐ", "ì"], "o": ["ō", "ó", "ǒ", "ò"], "u": ["ū", "ú", "ǔ", "ù"], "ü": ["ǖ", "ǘ", "ǚ", "ǜ"]]
    private static let toned: [Character: (Character, Int)] = Dictionary(uniqueKeysWithValues: marks.flatMap { v, all in all.enumerated().map { ($1, (v, $0 + 1)) } })

    /// The mark goes on a or e, on the o of ou, otherwise on the last vowel.
    static func mark(_ letters: String, _ tone: Int) -> String {
        guard (1...4).contains(tone) else { return letters }
        var c = Array(letters)
        let low = c.map { Character($0.lowercased()) }
        guard let at = low.firstIndex(where: { $0 == "a" || $0 == "e" }) ?? low.indices.first(where: { low[$0] == "o" && $0 + 1 < low.count && low[$0 + 1] == "u" }) ?? low.lastIndex(where: { marks[$0] != nil }) else { return letters }
        let v = marks[low[at]]![tone - 1]
        c[at] = c[at] == low[at] ? v : Character(v.uppercased())
        return String(c)
    }

    /// "ni3 hao3" as "nǐ hǎo", "lu:4" as "lǜ", "na3r5" as "nǎr". What isn't pinyin with numbers stays as it is.
    public static func marked(_ s: String) -> String {
        let t = s.replacingOccurrences(of: "u:", with: "ü").replacingOccurrences(of: "U:", with: "Ü").replacingOccurrences(of: "([nlNL])v", with: "$1ü", options: .regularExpression)
        guard let find = try? NSRegularExpression(pattern: "([A-Za-zÜü]{1,6})([0-5])( ?r5?(?![A-Za-z0-9ü]))?") else { return s }
        var out = t
        for m in find.matches(in: t, range: NSRange(t.startIndex..., in: t)).reversed() {
            guard let all = Range(m.range, in: t), let l = Range(m.range(at: 1), in: t), let n = Range(m.range(at: 2), in: t) else { continue }
            // several syllables with one number at the end: nihao3
            let letters = String(t[l]), parts = splits(letters.lowercased()).first ?? [letters]
            let last = parts.last?.count ?? letters.count
            guard legal.contains(letters.suffix(last).lowercased()) else { continue }
            out.replaceSubrange(all, with: letters.dropLast(last) + mark(String(letters.suffix(last)), Int(t[n]) ?? 0) + (m.range(at: 3).location == NSNotFound ? "" : "r"))
        }
        return out
    }

    /// "nǐ hǎo" as "ni3 hao3". Nil: that isn't pinyin.
    public static func numbered(_ s: String) -> String? { read(s).map { $0.map { WordsSyllable($0.letters, $0.tone == 0 ? 5 : $0.tone, isErhua: $0.isErhua).numbered }.joined(separator: " ") } }

    /// As it's spelled when a word is written in one: xī'ān, nǚ'ér.
    public static func joined(_ all: [WordsSyllable]) -> String {
        all.enumerated().map { i, s in (i > 0 && "aoe".contains(s.letters.first ?? "x") ? "'" : "") + s.marked }.joined()
    }

    // MARK: reading it

    /// Small letters with the tones over or behind them, as they were typed.
    struct Typed {
        var letters: [Character] = []
        /// The tone over a letter, by its place.
        var over: [Int: Int] = [:]
        /// Where one syllable surely ends: a space, a tone's number.
        var ends: Set<Int> = []

        init?(_ s: String) {
            let t = Array(s.precomposedStringWithCanonicalMapping.lowercased().replacingOccurrences(of: "u:", with: "ü"))
            for (i, ch) in t.enumerated() {
                if let (v, n) = WordsPinyin.toned[ch] { over[letters.count] = n; letters.append(v) }
                else if ch == "v" { letters.append("ü") }
                else if ch.isASCII && ch.isLetter || ch == "ü" || ch == "ê" { letters.append(ch == "ê" ? "e" : ch) }
                else if let n = ch.wholeNumberValue, ch.isASCII, n <= 5 {
                    guard !letters.isEmpty else { return nil }
                    if over[letters.count - 1] == nil { over[letters.count - 1] = n == 0 ? 5 : n }
                    // the r of dian3r comes after the number
                    if !(i + 1 < t.count && t[i + 1] == "r" && (i + 2 == t.count || !"aeiouü".contains(t[i + 2]))) { ends.insert(letters.count) }
                } else if ch.isWhitespace || "'’`-·,.!?，。！？".contains(ch) { ends.insert(letters.count) }
                else { return nil }
            }
            if letters.isEmpty { return nil }
            // after j, q, x and y it's written u
            for i in letters.indices.dropFirst() where letters[i] == "ü" && "jqxy".contains(letters[i - 1]) { letters[i] = "u" }
        }
    }

    /// Syllables in any way they're typed: "nǐ hǎo", "ni3hao3", "nihao", "xi'an", "nv3". Nil: that isn't pinyin.
    public static func read(_ s: String) -> [WordsSyllable]? {
        guard let t = Typed(s) else { return nil }
        var out: [WordsSyllable] = [], from = 0
        for end in t.ends.union([t.letters.count]).sorted() where end > from {
            let tones = t.over.filter { (from..<end).contains($0.key) }
            guard let best = splits(String(t.letters[from..<end])).first(where: { parts in
                // no syllable has two tones
                var at = from
                return parts.allSatisfy { p in defer { at += p.count }; return (at..<(at + p.count)).filter { tones[$0] != nil }.count <= 1 }
            }) else { return nil }
            var at = from
            for p in best {
                let tone = (at..<(at + p.count)).compactMap { tones[$0] }.first ?? 0
                if p == "r", !out.isEmpty { out[out.count - 1].isErhua = true; at += 1; continue }
                let isErhua = p.count > 1 && p.last == "r" && p != "er", l = isErhua ? String(p.dropLast()) : p
                out.append(WordsSyllable(["lue": "lüe", "nue": "nüe"][l] ?? l, tone, isErhua: isErhua)); at += p.count
            }
            from = end
        }
        return out
    }

    /// All ways to split a run of letters, the likeliest first: "xian" is one syllable, and only then 西安, because the
    /// spelling puts an apostrophe before a, o and e.
    public static func splits(_ run: String) -> [[String]] {
        let c = Array(run.lowercased())
        guard !c.isEmpty, c.count <= 60 else { return [] }
        if c == ["r"] { return [["r"]] }
        var ways: [(cost: Int, parts: [String])?] = []
        var all = Array(repeating: [(cost: Int, parts: [String])](), count: c.count + 1)
        all[0] = [(0, [])]
        for i in c.indices where !all[i].isEmpty {
            for n in 1...7 where i + n <= c.count {
                let p = String(c[i..<(i + n)]), isErhua = n > 1 && p.last == "r" && p != "er"
                let bare = isErhua ? String(p.dropLast()) : p
                guard legal.contains(bare) || bare == "lue" || bare == "nue" else { continue }
                let cost = 2 + (i > 0 && "aoe".contains(c[i]) ? 10 : 0) + (isErhua ? 3 : 0)
                for w in all[i] { all[i + n].append((w.cost + cost, w.parts + [p])) }
                if all[i + n].count > 12 { all[i + n] = Array(all[i + n].sorted { $0.cost < $1.cost }.prefix(12)) }
            }
        }
        ways = all[c.count].sorted { $0.cost < $1.cost }
        return ways.compactMap { $0?.parts }
    }

    // MARK: speech

    /// How words are said one after the other: 不 before a fourth tone, 一 before all of them, and the first of two third tones.
    /// Each word with its reading; the same syllables come back with the tones they're said with.
    public static func spoken(_ words: [(text: String, reading: String)]) -> [[WordsSyllable]] {
        var out = words.map { read($0.reading)?.map { s in WordsSyllable(s.letters, s.tone == 0 ? 5 : s.tone, isErhua: s.isErhua) } ?? [] }
        // each syllable with its character, where the two go together
        var all: [(w: Int, s: Int, of: Character?)] = []
        for (w, syl) in out.enumerated() { let c = Array(syl.contains(where: \.isErhua) ? words[w].text.filter { $0 != "儿" && $0 != "兒" } : words[w].text); for s in syl.indices { all.append((w, s, c.count == syl.count ? c[s] : nil)) } }
        func tone(_ i: Int) -> Int { out[all[i].w][all[i].s].tone }
        let numerals: Set<Character> = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十", "第"]
        let plain = all.indices.map(tone)
        // where each word's first syllable is
        var begins = [0]
        for w in out { begins.append(begins.last! + w.count) }
        // third tones: inside a word all but the last, then from word to word, beginning at the end
        for w in out.indices.reversed() {
            for s in out[w].indices.reversed() where out[w][s].tone == 3 {
                if s + 1 < out[w].count { if words[w].reading.isEmpty == false, plain[begins[w] + s + 1] == 3 { out[w][s].tone = 2 } }
                else if w + 1 < out.count, let next = out[w + 1].first, next.tone == 3 { out[w][s].tone = 2 }
            }
        }
        for i in all.indices {
            let next = i + 1 < all.count ? plain[i + 1] : 0
            if all[i].of == "不", plain[i] == 4 {
                if i > 0, i + 1 < all.count, let a = all[i - 1].of, a == all[i + 1].of { out[all[i].w][all[i].s].tone = 5 }   // 好不好
                else if next == 4 { out[all[i].w][all[i].s].tone = 2 }
            }
            if all[i].of == "一", plain[i] == 1, i + 1 < all.count {
                // 第一, 十一, 一二三, 一月, 一号 and at the end of a word it stays
                let before = i > 0 ? all[i - 1].of : nil, after = all[i + 1].of
                if let b = before, numerals.contains(b) || b == "从" || b == "到" { continue }
                if let a = before, a == after { out[all[i].w][all[i].s].tone = 5; continue }   // 看一看
                if let a = after, numerals.contains(a) || ["月", "号", "號", "日", "楼", "樓", "级", "級", "等"].contains(a) { continue }
                // 一年级 is the first one, 一年 is a year
                if after == "年", i + 2 < all.count, let b = all[i + 2].of, b == "级" || b == "級" { continue }
                if all[i].s > 0, all[i].s == out[all[i].w].count - 1 { continue }
                switch next {
                case 4: out[all[i].w][all[i].s].tone = 2
                case 5: out[all[i].w][all[i].s].tone = after == "个" || after == "個" ? 2 : 4
                case 1, 2, 3: out[all[i].w][all[i].s].tone = 4
                default: break
                }
            }
        }
        return out
    }
    /// The same for one word: "ní hǎo", "bú shì". Empty when nothing changes, so there's nothing to show.
    public static func spoken(_ text: String, _ reading: String) -> String {
        guard let was = read(reading), let now = spoken([(text, reading)]).first, zip(was, now).contains(where: { ($0.tone == 0 ? 5 : $0.tone) != $1.tone }) else { return "" }
        return now.map(\.marked).joined(separator: " ")
    }

    // MARK: an answer

    public struct Check: Hashable, Sendable {
        public enum How: String, Sendable { case right, withoutTones, otherTone, otherSound }
        public let how: How
        /// The syllables that aren't right, counted from 0.
        public let places: [Int]
        /// It's how the word is said, not how it's written: ní hǎo. Both are right.
        public let isSpoken: Bool
        /// u was typed for ü.
        public let withoutDots: Bool
    }

    /// What was typed, held against a word's reading. Spaces, capitals and apostrophes don't count, numbers are as good as marks,
    /// v and u: stand for ü, a light tone needs no sign.
    public static func check(_ typed: String, _ text: String, _ reading: String) -> Check {
        func not(_ places: [Int]) -> Check { Check(how: .otherSound, places: places, isSpoken: false, withoutDots: false) }
        guard let want = read(reading), !want.isEmpty else { return not([]) }
        guard let t = Typed(typed) else { return not(Array(want.indices)) }
        func dotless(_ s: [Character]) -> [Character] { s.map { $0 == "ü" ? "u" : $0 } }
        // dianr and dian er are the same
        let forms: [[[Character]]] = [want.map { Array($0.letters + ($0.isErhua ? "r" : "")) }] + (want.contains(where: \.isErhua) ? [want.map { Array($0.letters + ($0.isErhua ? "er" : "")) }] : [])
        guard let form = forms.first(where: { dotless($0.flatMap { $0 }) == dotless(t.letters) }) else {
            if let mine = read(typed), mine.count == want.count { return not(want.indices.filter { mine[$0].letters != want[$0].letters || mine[$0].isErhua != want[$0].isErhua }) }
            return not([])
        }
        // u for ü is sloppy, ü for u is another word: lǜ isn't lù
        var place = 0, dotted: [Int] = []
        for (i, s) in form.enumerated() { if zip(s, t.letters[place..<(place + s.count)]).contains(where: { $0 == "u" && $1 == "ü" }) { dotted.append(i) }; place += s.count }
        if !dotted.isEmpty { return not(dotted) }
        let withoutDots = form.flatMap { $0 } != t.letters && want.contains { $0.letters.contains("ü") }
        var at = 0, tones: [Int] = []
        for s in form { tones.append((at..<(at + s.count)).compactMap { t.over[$0] }.first ?? 0); at += s.count }
        guard tones.contains(where: { $0 != 0 }) else { return Check(how: want.allSatisfy { $0.tone == 0 || $0.tone == 5 } ? .right : .withoutTones, places: [], isSpoken: false, withoutDots: withoutDots) }
        let said = spoken([(text, reading)]).first ?? []
        var wrong: [Int] = [], other = false
        for i in want.indices {
            let a = tones[i] == 0 ? 5 : tones[i], w = want[i].tone == 0 ? 5 : want[i].tone
            if a == w { continue }
            if i < said.count, said[i].tone == a { other = true; continue }
            wrong.append(i)
        }
        return Check(how: wrong.isEmpty ? .right : .otherTone, places: wrong, isSpoken: wrong.isEmpty && other, withoutDots: withoutDots)
    }
}

public extension LanguageWord {
    /// A Chinese word's syllables.
    var syllables: [WordsSyllable] { WordsPinyin.read(reading) ?? [] }
    /// How it's said where that's another way than it's written: ní hǎo. Empty: the same.
    var spoken: String { WordsPinyin.spoken(text, reading) }
}
