/*
 * WordsCut.swift — Chinese text cut into words: of all ways through a line the one whose words are the most
 * common together. That alone gets the well-known traps wrong (三个人 isn't 三 and "individual"), so pairs of
 * words that don't stand side by side cost more. Numbers stay whole, and people's names, by the surnames and
 * by the characters names are made of; a name that's missed is two characters to tap, a word taken for a
 * name would be hidden, so it's only a name when nothing else fits.
 */

import Foundation

enum WordsCut {
    private struct Step { let from: Int, end: Int; let cost: Double; let isName: Bool, isNumber: Bool; var best = Double.infinity, before = -1 }

    /// `begins`: the words of the dictionary at each place, with what they cost.
    static func cut(_ c: [Character], _ begins: [[(size: Int, cost: Double)]], _ more: Set<String>, _ words: any LanguageLexicon) -> [LanguageCut] {
        guard !c.isEmpty else { return [] }
        var steps: [Step] = [], ending = Array(repeating: [Int](), count: c.count + 1), starting = Array(repeating: [Int](), count: c.count)
        func add(_ from: Int, _ size: Int, _ cost: Double, name: Bool = false, number: Bool = false) {
            guard size > 0, from + size <= c.count else { return }
            starting[from].append(steps.count); ending[from + size].append(steps.count)
            steps.append(Step(from: from, end: from + size, cost: cost, isName: name, isNumber: number))
        }
        let longest = more.map(\.count).max() ?? 0
        for i in c.indices {
            let here = begins[i]
            for w in here { add(i, w.size, w.cost) }
            if !here.contains(where: { $0.size == 1 }) { add(i, 1, 15) }
            // the pack's people, a scene's phrases, words the learner found
            if longest > 1 { for n in 2...max(2, longest) where i + n <= c.count && !here.contains(where: { $0.size == n }) && more.contains(LanguageText.fold(String(c[i..<(i + n)]))) { add(i, n, 6) } }
            let n = number(c, i)
            if n > 1 { for k in stride(from: n, to: 1, by: -1) where isNumber(c[i..<(i + k)]) { add(i, k, 7, number: !here.contains { $0.size == k }); break } }
            for (size, cost) in names(c, i, begins, more) where size == 1 || !here.contains(where: { $0.size == size && $0.cost < 12 }) { add(i, size, cost, name: true) }
        }
        // the cheapest way to each step
        func text(_ s: Step) -> String { String(c[s.from..<s.end]) }
        for i in c.indices {
            for k in starting[i] {
                let mine = steps[k], t = text(mine)
                if i == 0 { steps[k].best = mine.cost; continue }
                for p in ending[i] where steps[p].best < .infinity {
                    let all = steps[p].best + mine.cost + pair(steps[p].isNumber ? "三" : text(steps[p]), t, next: mine.end < c.count ? c[mine.end] : nil, name: mine.isName)
                    if all < steps[k].best { steps[k].best = all; steps[k].before = p }
                }
            }
        }
        guard var at = ending[c.count].min(by: { steps[$0].best < steps[$1].best }) else { return [] }
        var out: [LanguageCut] = []
        while at >= 0 {
            let s = steps[at], t = text(s)
            // a name nobody is asked to learn: 杰克 is Jack
            let isName = s.isName || s.isNumber || s.end - s.from > 1 && (words.entries(t).first.map { $0.kind == "name" && $0.rank == nil } ?? false)
            out.append(LanguageCut(s.from..<s.end, isName: isName)); at = s.before
        }
        return joined(c, out.reversed(), begins)
    }

    // MARK: what doesn't stand side by side

    private static let counts: Set<String> = ["一", "两", "二", "三", "四", "五", "六", "七", "八", "九", "十", "几", "这", "那", "每", "哪", "多少", "好几", "半"]
    private static let people: Set<String> = ["我", "你", "他", "她", "您", "我们", "你们", "他们", "她们", "谁", "妈妈", "爸爸", "老师", "人", "说", "讲", "问", "听", "信", "写"]
    private static let handled: Set<Character> = ["抬", "举", "放", "伸", "洗", "松", "拿", "插", "弄", "搭", "给", "擦", "张", "握"]
    private static let mounted: Set<String> = ["从", "在", "到", "骑", "坐"]

    private static func pair(_ a: String, _ b: String, next: Character?, name: Bool) -> Double {
        // 两张票: a measure word, nobody called Zhang
        if name, counts.contains(a) || a == "个" { return 30 }
        // 十一个 is eleven, not ten and one
        if a.count == 1, let d = a.first, digits.contains(d) || units[d] != nil, b.count > 1, let e = b.first, digits.contains(e) || units[e] != nil { return 8 }
        switch b {
        case "了": return a == "不" || a == "得" ? 5 : 0
        case "学到": return a == "从小" ? 5 : 0
        case "个人": return counts.contains(a) ? 9 : 0
        // 她说的话 is what she says, 你去的话 is if you go
        case "的话", "的話": return ["说", "讲", "问", "听", "写", "說", "講", "問", "聽", "寫"].contains(a) || people.contains(a) && next != nil
            // 孩子们的话都: with more after it, it's only "if" where somebody or 就 goes on
            || next.map { !"我你他她它您咱就那也还再请會会".contains($0) } ?? false ? 6 : 0
        case "得到": return ["说", "做", "看", "听", "找", "买", "吃", "想", "办", "见", "說", "聽", "買", "辦", "見"].contains(a) ? 6 : 0
        // 穿着 as a noun is what someone wears; mostly it's wearing something
        case "穿着", "穿著": return next.map { !"来是的很打不也來".contains($0) } ?? false ? 9 : 0
        case "把手": return next.map(handled.contains) ?? false ? 9 : 0
        // 湖面上游来游去, 推开门
        case "上游": return next.map { "来來泳着著了过過".contains($0) } ?? false ? 9 : 0
        case "开门", "開門": return ["推", "打", "拉", "踢", "撞", "敲"].contains(a) ? 9 : 0
        case "马上": return mounted.contains(a) && next == "下" || a == "骑" ? 9 : 0
        case "为了": return ["成", "认", "变", "以", "作"].contains(a) ? 9 : 0
        case "在家": return a == "正" ? 0 : 0.5
        case "家": return a == "正在" ? 9 : 0
        case "学": return a == "从小" && next.map { "到毕开起".contains($0) } ?? false ? 6 : 0
        case "地方": return a.count >= 2 && a.first == a.last ? 6 : 0
        case "天天": return counts.contains(a) ? 9 : 0
        case "会上": return ["不", "都", "才", "就", "也"].contains(a) ? 6 : 0
        case "了解": return ["为", "成"].contains(a) ? 6 : 0
        case "上来", "上去": return ["早", "晚"].contains(a) ? 6 : 0
        default: return 0
        }
    }

    // MARK: numbers

    private static let digits: Set<Character> = ["零", "〇", "一", "二", "三", "四", "五", "六", "七", "八", "九", "两", "几"]
    private static let units: [Character: Int] = ["十": 1, "百": 2, "千": 3, "万": 4, "亿": 8]

    /// How far a run of numerals goes from there, the 第 before it with it.
    private static func number(_ c: [Character], _ i: Int) -> Int {
        var j = i
        if c[i] == "第" { j += 1 }
        // longer than any number that's written out: nobody waits for a page of 一
        while j < c.count, j - i < 24, digits.contains(c[j]) || units[c[j]] != nil { j += 1 }
        return j - i > (c[i] == "第" ? 1 : 0) ? j - i : 0
    }

    /// 二十三, 一百零五, 三千两百万, 十几, 二〇二六; not 三四 (three or four) or 万一.
    static func isNumber(_ s: ArraySlice<Character>) -> Bool {
        var s = s
        if s.first == "第" { s = s.dropFirst(); if s.count == 1 { return true } }
        guard s.count > 1 else { return false }
        if s.allSatisfy(digits.contains) { return s.count >= 4 && !s.contains("两") && !s.contains("几") || s.count >= 3 && s.contains(where: { "零〇".contains($0) }) }
        var last = 9, big = 99, needsUnit = false, isDigit = false
        for (k, ch) in s.enumerated() {
            if let u = units[ch] {
                if u >= 4 { guard k > 0, u < big else { return false }; big = u; last = 9 }
                else { guard u < last, isDigit || u == 1 && !needsUnit else { return false }; last = u }
                isDigit = false; needsUnit = false
            } else if "零〇".contains(ch) { guard k > 0, !isDigit else { return false } }
            else { guard !isDigit else { return false }; isDigit = true; needsUnit = ch == "两" }
        }
        return !needsUnit
    }

    /// What a number is, in digits or in characters: 20 for 二十, 1998 for 一九九八. Nil: it's no number, or one without an end.
    static func value(_ s: String) -> Int? {
        if let n = Int(s) { return n }
        let c = Array(s), one: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        guard !c.isEmpty, c.count < 16, c.allSatisfy({ one[$0] != nil || units[$0] != nil }) else { return nil }
        if c.allSatisfy({ one[$0] != nil }) { return c.count == 1 || c.count >= 3 ? c.reduce(0) { $0 * 10 + one[$1]! } : nil }
        var all = 0, part = 0, digit = 0
        for ch in c {
            if let d = one[ch] { digit = d; continue }
            let u = units[ch]!
            if u < 4 { part += (digit == 0 ? 1 : digit) * [1: 10, 2: 100, 3: 1_000][u]! }
            else if u == 4 { all += (part + digit) * 10_000; part = 0 }
            else { all = (all + part + digit) * 100_000_000; part = 0 }
            digit = 0
        }
        return all + part + digit
    }

    // MARK: names

    private static let surnames: Set<Character> = Set("王李张刘陈杨赵吴周徐孙朱胡郭何林罗郑梁宋唐许邓冯韩曹曾彭萧蔡潘田董袁于余叶蒋杜苏魏程吕丁沈任姚卢傅钟姜崔谭廖范汪陆金石戴贾韦夏邱侯邹熊孟秦白江阎薛尹段雷黎史龙陶贺顾毛郝龚邵万钱严武莫孔向汤马高方黄温常施牛洪康贝裴")
    /// Those that are everyday words themselves: a name only with two more characters after them.
    private static let common: Set<Character> = Set("马金石白江龙毛钱万田熊雷夏武汤向方高黄于任何段许常温牛程周石史林康")
    private static let double: Set<String> = ["欧阳", "司马", "上官", "诸葛", "司徒", "东方", "慕容", "夏侯"]
    private static let given: Set<Character> = Set("明红伟芳娜敏静丽强磊军洋勇艳杰娟涛超秀霞平刚桂英华玉兰梅建国文志海林峰雪琳晨阳浩宇轩子涵欣怡佳俊鹏飞慧婷雨春冬小晓天安乐云龙凤珍莉莹倩颖洁琴琪瑶璐璇薇菲蕾蓉萍萌思梦梓一诺博睿泽昊然嘉豪凯辉鑫森淼焱毅彬斌波涛清源振东南西北东成功德福禄寿喜庆胜利和正义仁智信诚康健永昌荣贵富金银宝贝瑞祥吉如意才学良友亮光爱民卫革新生长大山川江河湖松柏竹菊莲荷燕鸿雁鹤麟虎豹宁馨雅淑贤惠美媛妍娇婉婧姗妮娅岚岩岳峻崇钧铭锋锐钰铮镇章彦哲恒恩悦忠怀念慎懿承启展翔翰墨书画诗词歌韵立维继绍世传家邦泰元亨贞乾坤")
    /// With these before it a surname is a way to speak to someone: 小王, 老李.
    private static let calls: Set<Character> = ["小", "老", "阿"]

    /// Where a person's own name begins: 周|丽华, 欧阳|娜娜, 小|王. Nil: it isn't somebody's from here.
    static func ownName(_ s: String) -> Int? {
        let c = Array(s)
        guard (2...4).contains(c.count), !(c.count > 2 && c.allSatisfy(spelled.contains)) else { return nil }
        if c.count == 2, calls.contains(c[0]), surnames.contains(c[1]) { return 1 }
        if c.count > 2, double.contains(String(c[0...1])) { return 2 }
        return c.count < 4 && surnames.contains(c[0]) ? 1 : nil
    }

    private static let titles: Set<String> = ["先生", "女士", "小姐", "太太", "老师", "医生", "大夫", "经理", "教授", "同学", "师傅", "阿姨", "叔叔", "警官", "主任", "校长", "博士", "律师", "老板", "奶奶", "爷爷", "主席", "部长"]

    private static func names(_ c: [Character], _ i: Int, _ begins: [[(size: Int, cost: Double)]], _ more: Set<String>) -> [(Int, Double)] {
        var out: [(Int, Double)] = []
        if surnames.contains(c[i]), i + 2 < c.count {
            let two = String(c[(i + 1)...(i + 2)])
            // 张老师: a name, not the measure word
            if titles.contains(two) { return [(1, 4)] }
            // the pack's 小明 with a surname before him
            if more.contains(two) { return [(3, 12)] }
        }
        func cost(_ from: Int, _ size: Int) -> Double? { from < c.count ? begins[from].first { $0.size == size }?.cost : nil }
        if calls.contains(c[i]), i + 1 < c.count, surnames.contains(c[i + 1]), !common.contains(c[i + 1]), !(begins[i + 1].contains { $0.size > 1 && $0.cost < 12 }) { out.append((2, 11.5)) }
        var end = i + 1
        if i + 1 < c.count, double.contains(String(c[i...(i + 1)])) { end = i + 2 } else if !surnames.contains(c[i]) { return out }
        // rare characters are nothing but names
        func isGiven(_ k: Int) -> Bool { k < c.count && (given.contains(c[k]) || cost(k, 1) ?? 15 > 13) }
        guard isGiven(end) else { return out }
        let isWeak = end == i + 1 && common.contains(c[i])
        if isGiven(end + 1), cost(end, 2) ?? 20 > 11 { out.append((end + 2 - i, isWeak ? 18 : 15.5)) }
        if !isWeak { out.append((end + 1 - i, 14)) }
        return out
    }

    /// Characters foreign names are spelled with. Three or more in a row that make no words are one: 斯塔克.
    private static let spelled: Set<Character> = Set("斯塔克尔特德兰格布拉罗瑞莱姆森纳伊迪比科卡巴托维里奥马丁安艾埃贝达蒂多法菲弗冈哈霍基加坎肯库利卢鲁洛曼米莫娜尼诺帕佩普琼萨莎圣苏汤温沃西谢亚耶伯雷麦摩恩顿登赫福史密思")
    private static func joined(_ c: [Character], _ cuts: [LanguageCut], _ begins: [[(size: Int, cost: Double)]]) -> [LanguageCut] {
        var out: [LanguageCut] = [], i = 0
        while i < cuts.count {
            var j = i, rare = 0
            while j < cuts.count, cuts[j].range.count == 1, spelled.contains(c[cuts[j].range.lowerBound]) {
                if begins[cuts[j].range.lowerBound].first(where: { $0.size == 1 })?.cost ?? 15 > 9.5 { rare += 1 }
                j += 1
            }
            if j - i >= 3, rare >= 1 { out.append(LanguageCut(cuts[i].range.lowerBound..<cuts[j - 1].range.upperBound, isName: true)); i = j }
            else { out.append(cuts[i]); i += 1 }
        }
        return out
    }
}
