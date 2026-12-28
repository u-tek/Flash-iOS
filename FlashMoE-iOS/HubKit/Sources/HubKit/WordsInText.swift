/*
 * WordsInText.swift — a text as words to tap: each with its entry, and where a character is read in more than one way,
 * with the reading it has here. 还 is hái and in 还钱 huán: the words beside it decide, by rules written by hand
 * for the few dozen that are common. Where no rule says anything the usual reading stands first and the others
 * are given with it, so nobody is told a guess as a fact.
 */

import Foundation

public struct WordsSeen: Hashable, Sendable {
    public let piece: LanguagePiece
    /// What the dictionary says, as it's read here. Nil: it isn't in there, or it's no word.
    public let word: LanguageWord?
    /// Its other readings, or the other words it can be a form of.
    public let others: [LanguageWord]
    /// How it's read, also a name or a number no dictionary has. Empty: nobody knows.
    public let reading: String
    /// How it's said beside these words, where that's another way. Empty: the same.
    public let spoken: String
    /// The words inside it, where the whole is in no dictionary, and the characters of a longer word: 车站 is 车 and 站.
    public let parts: [LanguageWord]
    public var text: String { piece.text }
    public var item: LanguageItem? { word?.item }
}

public extension LanguageStudy {
    /// A text's words in order, what stands between them too.
    func seen(_ text: String, with: [String] = []) -> [WordsSeen] {
        let all = pieces(text, with: with), isChinese = pack.short == "zh"
        let found = all.map { p in p.isWord ? words.entries(isChinese ? p.text : p.base ?? p.text) : [] }
        var out: [(LanguagePiece, LanguageWord?, [LanguageWord], String, [LanguageWord])] = []
        for (i, p) in all.enumerated() {
            guard p.isWord else { out.append((p, nil, [], "", [])); continue }
            var mine = found[i]
            if isChinese, p.isName, p.text.count == 1, let k = mine.firstIndex(where: { $0.meanings.contains { $0.hasPrefix("surname ") } }) {
                // 张老师: the surname, whatever else it means
                var w = mine.remove(at: k)
                w.meanings.sort { $0.hasPrefix("surname ") && !$1.hasPrefix("surname ") }
                mine.insert(w, at: 0)
            } else if isChinese, mine.count > 1 {
                // the rules are written in simplified characters
                func beside(_ k: Int) -> WordsHere.Beside? { all.indices.contains(k) && all[k].isWord ? (found[k].first?.text ?? all[k].text, found[k].first) : nil }
                // as far back as the last stop, and never further than a long sentence
                let near = max(0, i - 40), from = all[near..<i].lastIndex { !$0.isWord }.map { $0 + 1 } ?? near
                let r = WordsHere.reading(mine[0].text, before: beside(i - 1), after: beside(i + 1), then: beside(i + 2)?.text ?? "", back: i - 1 > from ? beside(i - 2) : nil, earlier: (from..<i).map { beside($0)!.text })
                // 姓任: what someone is called is read as a surname
                let isCalled = i > from && beside(i - 1)?.text == "姓"
                if let k = mine.firstIndex(where: { w in isCalled ? w.meanings.contains { $0.hasPrefix("surname ") } : w.reading == r }) { mine.insert(mine.remove(at: k), at: 0) }
            } else if !isChinese, let own = Optional(words.entries(p.text)), own.count > mine.count { mine = own }
            var parts: [LanguageWord] = []
            if isChinese, p.text.count > 1, p.text.count <= 8 { parts = inside(p.text, reading: mine.first?.reading) }
            let reading = mine.first?.reading ?? (isChinese ? parts.map(\.reading).joined(separator: " ") : "")
            let isGuess = mine.isEmpty && (parts.isEmpty || parts.contains { $0.reading.isEmpty || !pack.way.has($0.text.first ?? "a") })
            // 李小红 is Lǐ Xiǎo hóng
            let isCalled = mine.isEmpty && p.isName && !WordsCut.isNumber(Array(p.text)[...])
            out.append((p, mine.first, Array(mine.dropFirst()), isGuess ? "" : isCalled ? called(reading, WordsCut.ownName(p.text)) : reading, parts))
        }
        // speech goes on from word to word until there's a stop
        var spoken = Array(repeating: "", count: out.count)
        if isChinese {
            var i = 0
            while i < out.count {
                var j = i
                while j < out.count, out[j].0.isWord { j += 1 }
                if j > i {
                    let said = WordsPinyin.spoken((i..<j).map { (out[$0].0.text, out[$0].3) })
                    for k in i..<j {
                        let was = WordsPinyin.read(out[k].3) ?? []
                        if zip(was, said[k - i]).contains(where: { ($0.tone == 0 ? 5 : $0.tone) != $1.tone }) { spoken[k] = said[k - i].map(\.marked).joined(separator: " ") }
                    }
                }
                i = max(j, i + 1)
            }
        }
        return out.indices.map { WordsSeen(piece: out[$0].0, word: out[$0].1, others: out[$0].2, reading: out[$0].3, spoken: spoken[$0], parts: out[$0].4) }
    }

    /// A name with its capitals. `own`: the syllable the given name begins with.
    private func called(_ reading: String, _ own: Int?) -> String {
        reading.split(separator: " ").enumerated().map { i, s in i == 0 || i == own ? s.prefix(1).uppercased() + s.dropFirst() : String(s) }.joined(separator: " ")
    }

    /// The characters of a word, each read as it is in the word.
    private func inside(_ text: String, reading: String?) -> [LanguageWord] {
        let c = Array(text), syl = reading.map { $0.split(separator: " ").map(String.init) } ?? []
        return c.enumerated().compactMap { i, ch in
            let all = words.entries(String(ch))
            if syl.count == c.count {
                let mine = WordsPinyin.read(syl[i])?.first
                // the same reading, or the same sound with its tone worn off
                return all.first { $0.reading.lowercased() == syl[i].lowercased() } ?? all.first { WordsPinyin.read($0.reading)?.first?.letters == mine?.letters } ?? all.first
            }
            // a name begins with a surname, and that may be read in its own way: 曾 is Zēng
            if reading == nil, i == 0, c.count <= 4, let s = all.first(where: { $0.meanings.contains { $0.hasPrefix("surname ") } }) { return s }
            return all.first ?? (pack.way.has(ch) ? LanguageWord(String(ch)) : nil)
        }
    }
}

// MARK: - which reading

enum WordsHere {
    private static let counts: Set<String> = ["一", "两", "二", "三", "四", "五", "六", "七", "八", "九", "十", "几", "这", "那", "每", "哪", "多少", "半", "好几", "百", "千", "各", "某", "多", "第一", "第二", "第三", "上", "下", "整", "同一"]
    private static let degrees: Set<String> = ["很", "太", "最", "更", "比较", "非常", "挺", "真", "这么", "那么", "不", "有点", "有点儿", "好", "多", "多么", "一样", "特别", "不太", "还", "越来越", "又"]
    private static let speakers: Set<String> = ["我", "你", "他", "她", "它", "您", "我们", "你们", "他们", "她们", "咱们", "大家", "谁", "人"]
    private static let units: Set<String> = ["米", "公里", "厘米", "公分", "年", "天", "尺", "分钟", "小时"]

    typealias Beside = (text: String, word: LanguageWord?)

    /// The reading a writing has between these words. Nil: nothing here says so, and the usual one it is.
    /// `then`: the word after the next one; `back`: the word before the one before; `earlier`: all since the last stop.
    static func reading(_ t: String, before a: Beside?, after b: Beside?, then: String, back: Beside?, earlier: [String]) -> String? {
        let p = a?.text ?? "", n = b?.text ?? "", first = n.first.map(String.init) ?? ""
        func isCount(_ s: String) -> Bool { counts.contains(s) || s.allSatisfy { counts.contains(String($0)) || $0.isNumber } && !s.isEmpty || s.first == "第" }
        func isVerb(_ x: Beside?) -> Bool { x?.word?.kind == "verb" }
        func isHow(_ x: Beside?) -> Bool { x?.word?.kind == "adjective" || x?.word?.kind == "adverb" }
        // somebody or something, or when: not what is done
        func isThing(_ x: Beside?) -> Bool { x.map { b in speakers.contains(b.text) || b.word == nil || ["noun", "pronoun", "name", "time word"].contains(b.word!.kind) } ?? false }
        let isLast = b == nil
        switch t {
        case "得":
            // 他昨天得了感冒, but 吃得了
            if n == "了", isThing(a) || a == nil { return "dé" }
            if a == nil || speakers.contains(p) || ["也", "都", "就", "还", "必须", "总", "可", "又", "只", "今天", "明天", "现在", "非", "这", "那", "恐怕", "一定", "先", "真", "首先", "最好", "至少", "可能", "大概", "看来"].contains(p) {
                // 得奖 is to win, 得走 is to have to go
                return ["奖", "病", "癌症", "感冒", "分", "满分", "第一", "冠军", "金牌", "了"].contains(n) || isLast ? "dé" : "děi"
            }
            // 结果得付钱: after a thing it's having to
            if a?.word?.kind == "noun", isVerb(b) { return "děi" }
            return "de"
        case "地":
            if isLast || ["这", "那", "此", "在", "从", "到", "块", "片", "种", "扫", "拖", "满", "各", "本", "当", "耕", "买", "卖", "着", "落", "倒"].contains(p) || ["上", "下", "里", "面", "的", "是", "很", "和", "震"].contains(n) || a == nil { return "dì" }
            return isHow(a) || p.count >= 2 ? "de" : "dì"
        case "着": return ["不", "得"].contains(p) && isLast || p == "不" && n == "觉" || p == "不" && n == "了" || ["急", "火", "凉", "迷"].contains(n) && !isVerb(a) ? "zháo" : "zhe"
        case "还":
            if ["给", "钱", "债", "清", "款", "书", "车", "贷款", "信用卡", "回来", "回去", "掉", "人情"].contains(n) || (n == "了" && earlier.contains("把")) || isLast && a != nil { return "huán" }
            if ["我", "你", "他", "她", "您"].contains(n), ["钱", "书", "了", "车"].contains(then) || then.isEmpty && earlier.contains("把") { return "huán" }
            return "hái"
        case "长":
            // 变长, 我喜欢长头发, 头发长了: it's how long it is
            if ["变", "拉", "加", "延", "伸", "留"].contains(p) || n == "头发" && then != "了" || n == "了" && ["头发", "指甲", "时间", "日子", "夜", "夜里", "白天", "裤子", "裙子", "袖子", "路", "线", "绳子", "文章", "句子"].contains(p) { return "cháng" }
            if ["大", "得", "高", "成", "出", "胖", "满", "着", "了", "在", "起来", "出来", "满了", "出了", "痘痘", "胡子", "头发", "皱纹", "什么样", "虫", "毛", "牙", "个子", "草"].contains(n) { return degrees.contains(p) || units.contains(p) ? "cháng" : "zhǎng" }
            return "cháng"
        case "只": return isCount(p) || ["另", "那几", "这几", "前"].contains(p) || ["狗", "猫", "鸟", "鸡", "鸭子", "羊", "兔子", "老鼠", "猴子", "小狗", "小猫", "手", "眼睛", "脚", "耳朵", "鞋"].contains(n) && !isVerb(b) ? "zhī" : "zhǐ"
        case "行": return isCount(p) && !["一", "上", "下"].contains(p) || (p == "一" || p == "第") && !isLast && first != "了" ? "háng" : "xíng"
        case "一行": return ["这", "那", "哪", "每", "干"].contains(p) ? "yī háng" : nil
        case "种": return isCount(p) || ["有", "何", "数", "另", "同", "是"].contains(p) || a == nil && isLast ? "zhǒng" : "zhòng"
        case "打": return isCount(p) && p != "多" && b != nil && !p.hasPrefix("第") && n != "电话" ? "dá" : "dǎ"
        case "倒": return ["下", "了", "在", "塌", "霉", "闭", "地"].contains(n) && !earlier.contains(where: { ["把", "水", "茶"].contains($0) }) && !["杯", "一", "一杯", "水", "茶", "酒"].contains(then) ? "dǎo" : "dào"
        case "数": return ["到", "一", "数", "着", "钱", "不清", "了", "一数", "清", "羊", "星星"].contains(n) ? "shǔ" : "shù"
        case "背": return ["着", "包", "书包", "孩子", "起", "起来"].contains(n) ? "bēi" : "bèi"
        case "空": return ["有", "没", "没有", "抽"].contains(p) ? "kòng" : "kōng"
        case "发": return ["理", "剪", "染", "金", "黑", "白", "红", "棕", "卷", "长", "短"].contains(p) ? "fà" : "fā"
        case "为": return ["以", "成", "选", "变", "分", "改", "译", "命名", "任命", "视", "作", "列", "化", "定", "转", "称", "合", "取名", "选举", "一分", "誉", "评", "推选", "称之", "尊", "封", "立", "更名"].contains(p) || isThing(a) && !isVerb(b) && earlier.dropLast().contains(where: { ["以", "选", "视", "称", "任命", "推选", "评", "尊", "奉", "封", "译", "改", "命名"].contains($0) }) || n == "荣" ? "wéi" : "wèi"
        case "觉": return "jiào"
        // 吃不了, but 我得了
        case "了": return ["得", "不"].contains(p) && back != nil && !isThing(back) ? "liǎo" : "le"
        // 看过, 没去过: it was done once. 走过 is past something, 想过生日 is to want to
        case "过":
            guard isVerb(a), !["生日", "年", "节", "马路", "街", "桥", "河", "江", "日子", "春节", "圣诞节", "中秋节", "夜", "周末", "关", "来", "去", "得", "头", "分", "期", "海关"].contains(n) else { return "guò" }
            let isPast = earlier.contains { ["没", "没有", "从来", "曾经", "曾", "从没", "从未"].contains($0) }
            let isMoving = ["走", "飞", "跑", "穿", "跳", "越", "渡", "翻", "游", "爬", "骑", "开", "经", "通", "超", "转", "递", "接", "绕", "跨", "掠", "闪", "扫", "划", "擦", "滑", "滚", "流", "路", "拿", "伸", "凑", "搬", "驶", "赶", "胜", "难", "躲", "熬", "挺", "度"].contains(p)
            let isWish = ["想", "要", "能", "会", "可以", "应该", "喜欢", "爱", "打算", "准备", "希望", "需要", "必须", "愿意", "想要", "不能", "不会", "不想", "不要"].contains(p)
            return isPast && !isWish || !isMoving && (!isWish || isLast || ["吗", "了", "没有", "没", "的", "吧", "呢", "我", "你", "他", "她", "这个", "这"].contains(n)) ? "guo" : "guò"
        case "干":
            if degrees.contains(p) || ["晾", "晒", "擦", "吹", "烘", "喝", "口", "嘴", "嘴巴", "衣服", "喉咙", "皮肤", "水", "嘴唇", "泥"].contains(p) || ["衣服", "毛巾", "布", "皮肤", "性", "面包", "草", "树枝"].contains(n) { return "gān" }
            if isLast || n == "了", earlier.contains(where: { ["衣服", "衬衫", "头发", "裤子", "毛巾", "油漆", "墨水", "地", "河", "裙子", "袜子", "水", "毛衣", "被子", "鞋", "墙", "头"].contains($0) }) { return "gān" }
            return "gàn"
        case "假": return ["放", "请", "休", "暑", "寒", "病", "婚", "产", "天", "周", "长"].contains(p) ? "jià" : "jiǎ"
        case "调": return ["到", "走", "动", "回"].contains(n) ? "diào" : ["低", "高", "一下", "大", "小", "成", "好"].contains(n) ? "tiáo" : nil
        case "重": return isVerb(b) && !degrees.contains(p) || ["写", "做", "看", "来", "说", "听", "读"].contains(n) ? "chóng" : "zhòng"
        case "分": return ["部", "成", "水", "养", "一"].contains(p) && isLast ? nil : "fēn"
        case "弹": return ["钢琴", "吉他", "琴", "得", "着", "了", "起"].contains(n) ? "tán" : nil
        case "教": return "jiāo"
        case "差": return ["价", "额", "距", "别"].contains(n) ? "chā" : "chà"
        case "量": return ["体温", "一下", "血压", "一量", "身高", "了", "尺寸"].contains(n) ? "liáng" : nil
        case "把": return "bǎ"
        case "好": return ["学", "客", "奇", "色", "赌"].contains(n) ? "hào" : "hǎo"
        case "没": return "méi"
        case "都": return "dōu"
        case "中": return ["奖", "毒", "计", "弹", "枪", "暑", "了"].contains(n) ? "zhòng" : "zhōng"
        case "转": return ["圈", "动", "来", "转", "着"].contains(n) ? "zhuàn" : "zhuǎn"
        default: return nil
        }
    }
}
