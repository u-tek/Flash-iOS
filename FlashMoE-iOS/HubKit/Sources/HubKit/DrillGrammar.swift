/*
 * DrillGrammar.swift — tells what each word of a short Chinese sentence does, for sentences built so plainly that code can
 * be sure of it: (time) who (time) (also, all, very, not, can) (at a place) does (了, 过) what (了, 吗, 吧). Anything else is nil
 * and isn't used. It's strict on purpose: of thirty thousand sentences the few thousand it takes are enough.
 */

import Foundation

struct DrillParse: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case plain
        /// who 是 what
        case isA
        /// who (很) what they're like
        case like
        /// who 比 whom, what they're like
        case than
        /// who does it 得 how
        case how
        /// who 在 where
        case at
    }
    var words: [String]
    var kind = Kind.plain
    /// Where the time stands: before who it's about, or after.
    var time: Range<Int>?, isTimeAfter = false
    var who: Range<Int>
    var isMany = false
    /// What's done is done to a number of things: 买两个馒头.
    var isCounted = false
    var isPronoun = false
    /// Two of them side by side, 我汉字 or 这件事人人: which one comes first is up to who says it.
    var isTwo = false
    /// 也, 都, 很, 不, 没 …
    var adverbs: [Int] = []
    var can: Int?
    /// 在 and a place, before what's done.
    var place: Range<Int>?
    /// What's done, or what somebody is like.
    var verb: Int
    /// 了 or 过 right behind it.
    var after: Int?
    var what: Range<Int>?
    /// What's done is about doing something else: 喜欢看书.
    var isDeeper = false
    /// 了, 吗, 吧 at the end.
    var ends: [Int] = []
    var isAsked = false
    var hasAskingWord = false
    /// Words that say what something is like, wherever they stand.
    var likes: Int { liked.count }
    var liked: [Int] = []
    /// The measure word after a number or 这, where there's only one place for one.
    var measure: Int?
    /// What goes with the last word of `what`: 本 for 书.
    var with = ""

    // MARK: words

    static let pronouns: Set<String> = ["我", "你", "您", "他", "她", "它", "我们", "你们", "他们", "她们", "它们", "咱们", "大家"]
    static let many: Set<String> = ["我们", "你们", "他们", "她们", "它们", "咱们", "大家", "这些", "那些"]
    static let these: Set<String> = ["这", "那", "哪", "每"]
    static let theseOnes: Set<String> = ["这个", "那个", "这些", "那些", "哪个", "一个", "一些", "每个", "哪些"]
    static let measures: Set<String> = ["个", "本", "张", "条", "只", "件", "辆", "杯", "瓶", "碗", "把", "双", "位", "座", "台", "棵", "朵", "封", "部", "句", "间", "群", "片", "块", "支", "匹", "头", "套", "首", "顿", "份", "节", "场", "种", "家"]
    static let numbers: Set<String> = ["一", "二", "两", "三", "四", "五", "六", "七", "八", "九", "十", "几"]
    static let places: Set<String> = ["这里", "那里", "这儿", "那儿", "哪里", "哪儿", "家", "学校", "公园", "医院", "图书馆", "北京", "上海", "中国", "日本", "美国", "银行", "商店", "超市", "车站", "火车站", "机场", "饭店", "酒店", "办公室", "公司", "教室", "厨房", "房间", "花园", "城市", "波士顿", "东京", "巴黎", "英国", "法国", "德国", "澳大利亚", "加拿大", "香港", "台湾", "客厅", "浴室", "车里", "家里", "屋里", "床上", "桌上", "桌子上", "外面", "里面", "楼上", "楼下", "旁边", "左边", "右边"]
    static let sides: Set<String> = ["上", "里", "下", "上面", "里面", "下面", "旁边", "前面", "后面", "外面"]
    static let asking: Set<String> = ["什么", "谁", "哪里", "哪儿", "哪", "哪个", "几", "多少", "为什么", "怎么", "哪些"]
    static let cans: Set<String> = ["会", "能", "可以", "要", "想", "应该", "必须", "不会", "不能", "不想", "不要", "不可以", "不应该"]
    static let notable: Set<String> = ["也", "都", "很", "不", "没", "没有", "已经", "常常", "经常", "总是", "还", "只", "真", "太", "非常", "一直", "正在", "又", "再", "就", "才", "先", "最", "更", "刚", "从来", "一起", "马上", "有点", "有点儿", "特别", "比较", "挺", "为什么", "怎么"]
    /// Things people do, that nothing else can be meant by. With these a sentence can be sure to be wrong when 很 or 的 stands before them.
    static let deeds: Set<String> = ["去", "吃", "喝", "买", "看", "来", "找", "听", "住", "写", "卖", "拿", "洗", "穿", "坐", "做", "帮", "等", "见", "看见", "认识", "知道", "告诉", "打开", "回", "骑", "开车", "吃饭", "睡觉", "起床", "上班", "跳舞", "唱歌", "游泳", "回家", "跑步", "读"]
    /// Not something that gets done: 了 behind them would mean something else.
    static let states: Set<String> = ["是", "有", "在", "叫", "姓", "像", "喜欢", "爱", "怕", "知道", "认识", "觉得", "想", "要", "需要", "相信", "希望", "住", "认为", "以为", "属于", "讨厌", "恨", "不是", "没有", "等", "懂", "明白", "记得", "害怕", "担心", "值", "姓", "好像", "看起来", "成为", "当", "使", "让"]
    /// What somebody can very much do.
    static let feelings: Set<String> = ["喜欢", "爱", "怕", "想", "讨厌", "担心", "害怕", "希望", "想念", "恨", "感谢"]
    /// What nobody did or didn't do: 不喜欢, never 没喜欢, but 没喜欢过.
    static let lasting: Set<String> = ["喜欢", "爱", "怕", "讨厌", "恨", "认为", "相信", "属于", "像", "好像", "希望", "姓", "值", "认识", "知道", "需要", "害怕", "记得", "是", "在"]
    /// The dictionary calls these times, but they don't say when something is.
    private static let noTimes: Set<String> = ["年纪", "年龄", "时间", "时候", "日子", "生日", "假期", "季节", "世纪", "年代", "小时", "分钟", "钟头", "时刻", "时光", "期间", "岁月", "节日", "日期", "时代", "青春", "童年"]
    /// Doing one of these at a place is said both ways: 在北京住, 住在北京.
    static let staying: Set<String> = ["住", "坐", "站", "放", "写", "生活", "工作", "出生", "躺", "睡", "停", "死", "留", "睡觉", "长大", "发生"]

    /// What a dictionary calls a noun or an adjective and a sentence uses for something else.
    private static let odd: Set<String> = ["起码", "总会", "有关", "以上", "以下", "左右", "上下", "的话", "地", "着", "被", "再见"]

    // MARK: reading one

    private enum K {
        case time, pronoun, this, thisOne, number, noun, name, like, verb, small(String), other
        var isVerbLike: Bool { if case .verb = self { return true }; return false }
    }

    private static func kind(_ w: WordsSeen) -> K {
        let t = w.text
        if pronouns.contains(t) { return .pronoun }
        if these.contains(t) { return .this }
        if theseOnes.contains(t) { return .thisOne }
        if ["也", "都", "很", "不", "没", "没有", "的", "了", "过", "吗", "吧", "呢", "得", "比", "在", "是", "不是", "什么", "谁", "怎么", "为什么", "多少", "哪里", "哪儿", "和"].contains(t) || cans.contains(t) || notable.contains(t) { return .small(t) }
        if numbers.contains(t) || w.word?.kind == "number" && t.count <= 3 { return .number }
        if w.piece.isName { return Int(t) == nil && w.word?.kind != "number" && !WordsCut.isNumber(Array(t)[...]) ? .name : .other }
        guard let d = w.word, !noTimes.contains(t) || d.kind != "time word" else { return .other }
        // what can be a thing and something done is left alone
        func isDone(_ m: String) -> Bool { m.hasPrefix("to ") }
        switch d.kind {
        case "time word": return t.hasSuffix("后") || t.hasSuffix("前") || t.hasSuffix("时") ? .other : .time
        case "name": return .name
        case "noun": return d.meanings.prefix(4).contains(where: isDone) ? .other : .noun
        case "adjective": return .like
        case "verb": return .verb
        default: return .other
        }
    }

    /// `s`: only its dictionary is asked.
    static func read(_ text: String, _ s: LanguageStudy) -> DrillParse? {
        guard let last = text.last, "。！？.!?".contains(last), text.count <= 24 else { return nil }
        let body = text.dropLast()
        guard body.allSatisfy({ s.pack.way.has($0) }) else { return nil }
        let seen = s.seen(String(body)).filter { !$0.text.isEmpty }
        guard (2...10).contains(seen.count), seen.allSatisfy(\.piece.isWord) else { return nil }
        // cut in the wrong place: 没有关灯 as 没, 有关, 灯
        guard !body.contains("没有") || seen.contains(where: { $0.text.contains("没有") }), !seen.contains(where: { odd.contains($0.text) }),
              // 睡著 among simplified characters
              seen.allSatisfy({ $0.word == nil || $0.word!.text == $0.text }) else { return nil }
        let k = seen.map(kind), t = seen.map(\.text), n = t.count
        func small(_ i: Int) -> String { if i < n, case .small(let x) = k[i] { return x }; return "" }

        /// A thing or somebody: 我, 这三本书, 我的朋友, 漂亮的女孩. Where it ends, and whether it's more than one.
        func thing(_ from: Int, asks: Bool = false) -> (end: Int, many: Bool, isPronoun: Bool)? {
            guard from < n else { return nil }
            var i = from, isMany = false, hasCount = false
            func noun(_ i: Int) -> Int? {
                guard i < n else { return nil }
                if case .noun = k[i] { if i + 1 < n, case .noun = k[i + 1] { return i + 2 }; return i + 1 }
                return nil
            }
            if case .name = k[i] { i += 1; if small(i) == "的" { return noun(i + 1).map { ($0, false, false) } }; return (i, false, false) }
            if case .pronoun = k[i] {
                isMany = many.contains(t[i])
                if small(i + 1) == "的" { return noun(i + 2).map { ($0, false, false) } }
                // 我妈妈
                if i + 1 < n, case .noun = k[i + 1], let e = noun(i + 1), e == i + 2, seen[i + 1].word?.with == "个" || seen[i + 1].word?.with == "位" { return (e, false, false) }
                return (i + 1, isMany, true)
            }
            if asks, ["什么", "谁", "哪里", "哪儿", "多少"].contains(small(i)) { return t[i] == "什么" || t[i] == "多少" ? (noun(i + 1) ?? i + 1, false, false) : (i + 1, false, false) }
            if case .thisOne = k[i] { isMany = many.contains(t[i]) || t[i].hasSuffix("些"); i += 1; hasCount = true }
            else if case .this = k[i] { i += 1; hasCount = true; if i < n, case .number = k[i] { i += 1; isMany = true }; if i < n, measures.contains(t[i]) { i += 1 } else if i >= n || k[i].isVerbLike || ["是", "不是"].contains(small(i)) { return i == from + 1 && ["这", "那"].contains(t[from]) ? (i, false, false) : nil } }
            else if case .number = k[i] { isMany = t[i] != "一"; i += 1; guard i < n, measures.contains(t[i]) else { return nil }; i += 1; hasCount = true }
            if i < n, case .like = k[i] { i += 1; if small(i) == "的" { i += 1 } else if t[i - 1].count > 1 { return nil } }
            else if i + 1 < n, case .noun = k[i], small(i + 1) == "的" { i += 2 }
            if let e = noun(i) { return (e, isMany, false) }
            return hasCount && i == from + 1 && t[from].count == 2 ? (i, isMany, false) : nil
        }
        func spot(_ from: Int) -> Int? {
            guard from < n else { return nil }
            if ["哪里", "哪儿"].contains(small(from)) || places.contains(t[from]) { return from + 1 < n && sides.contains(t[from + 1]) ? from + 2 : from + 1 }
            if case .name = k[from] { return from + 1 }
            guard let e = thing(from), e.end < n, sides.contains(t[e.end]), !e.isPronoun else { return nil }
            return e.end + 1
        }

        var p = DrillParse(words: t, who: 0..<0, verb: 0), i = 0
        p.isAsked = last == "？" || last == "?"
        p.hasAskingWord = t.contains(where: asking.contains)
        p.liked = k.indices.filter { if case .like = k[$0] { return true }; return false }
        let counts = t.indices.filter { i in if case .number = k[i] { return true }; if case .this = k[i] { return true }; return false }
        if let a = counts.last, counts.count == 1 || counts.count == 2 && counts[1] == counts[0] + 1, a + 2 < n, measures.contains(t[a + 1]), !t.contains(where: theseOnes.contains) { p.measure = a + 1 }
        if case .time = k[0] { p.time = 0..<1; i = 1 }
        guard let w = thing(i, asks: small(i) == "谁") else { return nil }
        p.who = i..<w.end; p.isMany = w.many; p.isPronoun = w.isPronoun; i = w.end
        if p.who.count > 1, case .noun = k[i - 1] { switch k[i - 2] { case .noun, .pronoun: p.isTwo = true; default: break } }
        guard i < n else { return nil }
        if case .time = k[i] { guard p.time == nil else { return nil }; p.time = i..<(i + 1); p.isTimeAfter = true; i += 1 }
        while i < n - 1, notable.contains(t[i]), !(t[i] == "没有" && (thing(i + 1, asks: true)?.end ?? 0) >= n - 1) { p.adverbs.append(i); i += 1 }
        if i < n - 1, cans.contains(t[i]), !(i + 1 < n && (thing(i + 1, asks: true)?.end ?? 0) >= n - 1 && !k[i + 1].isVerbLike) { p.can = i; i += 1 }
        guard i < n else { return nil }
        func ending() -> DrillParse? {
            while i < n, ["了", "吗", "吧"].contains(small(i)), p.ends.count < 2 { p.ends.append(i); i += 1 }
            guard i == n, !p.hasAskingWord || !t.contains("吗") else { return nil }
            if p.after.map({ t[$0] }) != "过" {
                if p.adverbs.contains(where: { t[$0] == "没" }), lasting.contains(t[p.verb]) { return nil }
                // 从来没去过, 从来不去, 从来没有钱
                if let a = p.adverbs.first(where: { t[$0] == "从来" }), !["不", "都", "没有", "不会", "不想", "不能"].contains(t[a + 1]) || t[a + 1] == "没有" && p.verb != a + 1 { return nil }
            }
            return p
        }
        if small(i) == "比" {
            guard let o = thing(i + 1), o.end < n, case .like = k[o.end], p.adverbs.allSatisfy({ ["也", "都"].contains(t[$0]) }) else { return nil }
            p.kind = .than; p.place = i..<o.end; p.verb = o.end; i = o.end + 1
            return ending()
        }
        if small(i) == "在" {
            guard let e = spot(i + 1) else { return nil }
            if e >= n || ["了", "吗", "吧"].contains(small(e)) { p.kind = .at; p.verb = i; p.what = (i + 1)..<e; i = e; return ending() }
            p.place = i..<e; i = e
        }
        if small(i) == "是" || small(i) == "不是" {
            guard let o = thing(i + 1, asks: true), p.place == nil else { return nil }
            p.kind = .isA; p.verb = i; p.what = (i + 1)..<o.end; i = o.end; p.with = seen[i - 1].word?.with ?? ""
            return ending()
        }
        guard i < n else { return nil }
        if case .like = k[i] { p.kind = .like; p.verb = i; i += 1; return ending() }
        guard k[i].isVerbLike || small(i) == "想" || small(i) == "没有" || small(i) == "要" || small(i) == "会" else { return nil }
        p.verb = i; i += 1
        if small(i) == "得" {
            i += 1
            while i < n - 1, ["很", "真", "太", "不", "非常", "比较", "更", "最"].contains(t[i]) { i += 1 }
            guard i < n, case .like = k[i], p.can == nil, p.place == nil, p.adverbs.isEmpty || p.adverbs.allSatisfy({ ["也", "都"].contains(t[$0]) }) else { return nil }
            p.kind = .how; p.what = (p.verb + 2)..<(i + 1); i += 1
            return ending()
        }
        if ["了", "过"].contains(small(i)), i < n - 1, !["吗", "吧"].contains(small(i + 1)) { p.after = i; i += 1 }
        if i < n, !["了", "吗", "吧"].contains(small(i)) {
            // where somebody goes
            if ["去", "来", "到", "回"].contains(t[p.verb]), let e = spot(i) { p.what = i..<e; i = e }
            else if let o = thing(i, asks: true) {
                // 吃好饭了: 好 belongs to what's done
                guard !["好", "完", "光", "满", "开", "错", "对", "干净", "清楚"].contains(t[i]) else { return nil }
                p.what = i..<o.end; i = o.end
                let first = t[p.what!.lowerBound]
                p.isCounted = numbers.contains(first) || ["一个", "一些", "几"].contains(first) || seen[p.what!.lowerBound].word?.kind == "number"
            }
            else if ["喜欢", "爱", "开始", "讨厌"].contains(t[p.verb]), k[i].isVerbLike {
                p.isDeeper = true
                let from = i; i += 1
                if i < n, let o = thing(i, asks: true) { i = o.end }
                p.what = from..<i
            } else { return nil }
        }
        return ending()
    }

    /// The word at a place, and whether something stands there.
    func has(_ w: String) -> Bool { words.contains(w) }
    func count(_ w: String) -> Int { words.filter { $0 == w }.count }
}
