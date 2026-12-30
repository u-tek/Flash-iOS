/*
 * DrillRain.swift — falling words: for a minute the words that are fading fall, and each is caught by tapping what it means or
 * by saying it before it reaches the ground. It falls slower after a miss and a little faster after a quick catch. What
 * comes of it are ordinary answers, with how long they took. The page only tells the time; the same seed and the
 * same answers give the same rain.
 *
 *     var rain = DrillRain(study, seed: 7)!
 *     let gone = rain.tick(3.2)              // every frame: seconds since it began; gives back what has just landed
 *     rain.drops                             // in the air, the lowest first; drop.height(3.2) from 1 at the top to 0
 *     rain.low?.choices                      // to tap
 *     rain.tap(1, at: 3.4)
 *     study.finish(step, rain.results(from: began), seconds: 60)
 */

import Foundation

public struct DrillRain: Sendable {
    public struct Drop: Hashable, Sendable, Identifiable {
        public let id: Int
        public let word: LanguageWord
        public let choices: [String]
        public let right: Int
        /// When it began to fall and how long it takes, in seconds.
        public let at: Double, falls: Double
        /// Where, from the left: 0 to 1.
        public let across: Double
        public func height(_ t: Double) -> Double { max(0, min(1, 1 - (t - at) / falls)) }
    }
    struct Outcome: Hashable, Sendable { var item: LanguageItem, side: LanguageSide, how: LanguageResult.How, said: String?, want: String, seconds: Double, at: Double }

    public let seconds: Double
    /// The lowest first.
    public private(set) var drops: [Drop] = []
    public private(set) var caught = 0, missed = 0
    private(set) var outcomes: [Outcome] = []
    private let s: LanguageStudy
    private var waiting: [LanguageWord], back: [(word: LanguageWord, after: Int)] = []
    private var dice: DrillDice, given = 0, nextAt = 0.4, lowSince = 0.0, falls: Double, last: Set<String> = [], across = 0.5

    public static let least = 6
    static let slowest = 11.0, fastest = 4.0

    /// Nil: there aren't enough words they've learned. `seconds`: how long it rains.
    public init?(_ s: LanguageStudy, seconds: Double = 60, seed: UInt64, at now: Date = Date()) {
        var dice = DrillDice(seed)
        let words = Self.fading(s, at: now, &dice)
        guard words.count >= Self.least else { return nil }
        self.s = s; self.seconds = seconds; waiting = words; self.dice = dice
        // as fast as they usually are
        falls = max(5.5, min(9, (s.learner.pace["rain"] ?? 3.2) * 2.4))
    }

    /// What's falling: what has come back first, then what's nearly gone, then what wasn't seen for longest.
    static func fading(_ s: LanguageStudy, most: Int = 30, at now: Date, _ dice: inout DrillDice) -> [LanguageWord] {
        // of those that are about as far gone, others each time
        let all = gone(s, at: now), mixed = dice.mix(all.map(\.1)), place = Dictionary(uniqueKeysWithValues: mixed.enumerated().map { ($1.item, $0) })
        return all.sorted { (($0.0 * 20).rounded(), place[$0.1.item]!) < (($1.0 * 20).rounded(), place[$1.1.item]!) }.prefix(most).map(\.1)
    }
    /// The ones that are really fading: back, or no longer sure. She only offers a rain when there are enough of these.
    static func waiting(_ s: LanguageStudy, at now: Date) -> [LanguageItem] { gone(s, at: now).filter { $0.0 < 0.8 }.map(\.1.item) }
    /// Every word it could be, the furthest gone first, with how sure it still is: below 0 when it has come back.
    private static func gone(_ s: LanguageStudy, at now: Date) -> [(Double, LanguageWord)] {
        var all: [(Double, LanguageWord)] = []
        for (i, sides) in s.learner.marks where i.kind == .word {
            guard let m = sides[.meaning], m.asked > 0 || m.isClaimed || m.recall.step != nil, now.timeIntervalSince(m.at) > 1_800 || m.isBack(now), let w = s.word(i), fits(w, s) else { continue }
            let c = s.known(i, at: now).chance
            guard m.isBack(now) || c > 0.15 else { continue }
            all.append((m.isBack(now) ? -1 - min(0.9, now.timeIntervalSince(m.at) / 86_400 / 1_000) : c, w))
        }
        // two marks can lead to one word, when it was met before anybody knew which of two it is
        var had = Set<LanguageItem>()
        return all.sorted { ($0.0, $0.1.item.id) < ($1.0, $1.1.item.id) }.filter { had.insert($0.1.item).inserted }
    }
    /// Words that mean something one can tap.
    static func fits(_ w: LanguageWord, _ s: LanguageStudy) -> Bool { !["particle", ""].contains(w.kind) && !s.pack.small.contains(w.text) && DrillMeanings.isShort(w.meaning) }

    public var low: Drop? { drops.first }
    public func isOver(_ t: Double) -> Bool { drops.isEmpty && (t + falls > seconds || waiting.isEmpty && back.isEmpty) }

    /// The time goes on. Gives back what reached the ground.
    public mutating func tick(_ t: Double) -> [Drop] {
        let gone = drops.filter { $0.at + $0.falls <= t }
        for d in gone { settle(d, .wrong, said: nil, .meaning, at: d.at + d.falls) }
        while nextAt <= t, let w = next() {
            // nothing begins that couldn't land in time
            guard nextAt + falls <= seconds, let d = drop(w, at: max(nextAt, drops.isEmpty ? min(t, seconds - falls) : nextAt)) else { nextAt = nextAt + falls <= seconds ? nextAt : .infinity; continue }
            if drops.isEmpty { lowSince = d.at }
            drops.append(d); drops.sort { ($0.at + $0.falls, $0.id) < ($1.at + $1.falls, $1.id) }
            nextAt = d.at + falls * 0.6
        }
        return gone
    }

    private mutating func next() -> LanguageWord? {
        if let k = back.firstIndex(where: { $0.after <= given }), !drops.contains(where: { $0.word.item == back[k].word.item }) { return back.remove(at: k).word }
        if !waiting.isEmpty { return waiting.removeFirst() }
        return drops.isEmpty && !back.isEmpty ? back.removeFirst().word : nil
    }

    private mutating func drop(_ w: LanguageWord, at t: Double) -> Drop? {
        let right = DrillPieces.short(w.meaning), wrong = DrillMeanings.wrong(w, s, 3, not: last, &dice)
        guard wrong.count == 3 else { return nil }
        let (all, i) = dice.place(right, among: wrong)
        last = Set(wrong); given += 1
        // never straight behind the one before
        across = (across + 0.3 + Double(dice.roll(40)) / 100).truncatingRemainder(dividingBy: 1)
        return Drop(id: given, word: w, choices: all, right: i, at: t, falls: falls, across: across)
    }

    private mutating func settle(_ d: Drop, _ how: LanguageResult.How, said: String?, _ side: LanguageSide, at t: Double) {
        let from = max(d.at, drops.first?.id == d.id ? lowSince : d.at), took = max(0, t - from)
        drops.removeAll { $0.id == d.id }
        lowSince = t
        if how == .right { caught += 1; falls = max(Self.fastest, falls * (took < d.falls * 0.4 ? 0.93 : 0.98)) }
        else { missed += 1; falls = min(Self.slowest, falls * 1.2); back.append((d.word, given + 3)) }
        // a second try in the same minute says little: only the first one counts
        if !outcomes.contains(where: { $0.item == d.word.item }) { outcomes.append(Outcome(item: d.word.item, side: side, how: how, said: said, want: side == .sound ? d.word.text : d.choices[d.right], seconds: took, at: t)) }
        // the next one doesn't let them wait
        if drops.isEmpty, nextAt.isFinite { nextAt = min(nextAt, t + 0.35) }
    }

    /// One of the lowest one's meanings was tapped. Whether it was right; nil: nothing falls.
    @discardableResult
    public mutating func tap(_ choice: Int, at t: Double) -> Bool? {
        guard let d = low, d.choices.indices.contains(choice) else { return nil }
        let ok = choice == d.right
        settle(d, ok ? .right : .wrong, said: d.choices[choice], .meaning, at: t)
        return ok
    }

    /// Something was said: catches the lowest one it is, by its word or by what it means. Nil: none.
    @discardableResult
    public mutating func say(_ heard: String, at t: Double) -> Drop? {
        let mine = LanguageText.bare(heard)
        guard !mine.isEmpty else { return nil }
        for d in drops {
            if mine == LanguageText.bare(d.word.text) || mine.count <= d.word.text.count + 3 && mine.contains(LanguageText.bare(d.word.text)) || !d.word.reading.isEmpty && s.pack.aid != nil && LanguageReading.compare(heard, to: d.word.reading, of: d.word.text, s.pack) == .same {
                settle(d, .right, said: heard, .sound, at: t); return d
            }
            if !s.pack.way.has(heard.first { $0.isLetter } ?? "a") || s.pack.hasSpaces, d.word.meanings.contains(where: { Set(LanguageTasks.tokens($0)) == Set(LanguageTasks.tokens(heard)) }) { settle(d, .right, said: heard, .meaning, at: t); return d }
        }
        return nil
    }

    /// `from`: when it began.
    public func results(from: Date) -> [LanguageResult] { outcomes.map { LanguageResult("rain", $0.item, $0.side, $0.how, said: $0.said, want: $0.want, seconds: $0.seconds, at: from.addingTimeInterval($0.at)) } }
}

/// Meanings that are surely wrong for a word.
enum DrillMeanings {
    /// Short enough to be tapped, and a meaning rather than a remark.
    static func isShort(_ m: String) -> Bool { !m.isEmpty && m.count <= 28 && m.first != "(" && !["makes ", "shows ", "measure word", "used in", "surname", "variant", "puts ", "joins ", "softens "].contains(where: m.contains) }

    /// English words that say nearly the same: one never stands beside the other.
    private static let alike: [Set<String>] = """
    big large huge great tall high|small little tiny few|good fine well nice okay ok right correct|bad poor terrible wrong|happy glad pleased joyful content|sad unhappy upset sorrow|begin start open first|end finish stop complete last over|say speak talk tell chat discuss mention
    see look watch view read visit|hear listen sound|fast quick rapid soon speed|now currently present moment today already just|often frequently always usually common|think believe feel consider suppose guess|know understand recognize clear realize|like love enjoy fond want|want need wish hope would should must
    can may able could possible maybe perhaps might will|go leave walk depart travel come arrive return|home house family room apartment|child kid baby son daughter boy girl|woman lady girl female wife|man male boy husband guy|father dad|mother mom mum|friend companion classmate colleague|teacher professor|job work business task do
    buy purchase shop|store shop market supermarket|money cash price cost|food meal eat dish rice dinner lunch breakfast|drink water tea|hotel restaurant inn|street road way path|city town place area location|country nation state|thing matter stuff object item affair|also too as and with together both all every everyone|but however yet still|because since reason why|if whether
    very extremely really quite rather so too most|not no without never|this here these|that there those|who whom|what which how|time hour moment when day|year age|beautiful pretty good-looking lovely handsome|difficult hard|easy simple|tired exhausted sleepy sleep|ill sick illness disease hurt pain|doctor hospital|give send deliver pass hand|take get bring carry hold receive|make do produce cook create
    help assist aid|find discover look search|question problem ask issue|answer reply|word language speech|book read write|study learn school class lesson student|car vehicle bus taxi|cold cool ice|hot warm heat|new fresh|old aged elder|some several few many much more|one single alone only|near close beside next|far distant|after later then behind back|before ago front former|other another different else
    put place set|sit seat|stand|run|wait|meet encounter|die death dead kill|live life alive reside stay|use|worry afraid fear scared|angry anger|thank thanks grateful|sorry apologize excuse|please|hello hi goodbye bye|morning evening night noon|number|important main|change become turn|move|agree promise allow let permit|same alike|left right|top up above on|bottom down under below|inside in middle center|outside out|true real|wear clothes dress|body health
    """.split(whereSeparator: { "|\n".contains($0) }).map { Set($0.split(separator: " ").map(String.init)) }

    static func says(_ m: [String]) -> Set<String> {
        var out = Set(m.flatMap(LanguageTasks.tokens))
        for g in alike where !g.isDisjoint(with: out) { out.formUnion(g) }
        return out
    }

    /// `not`: what was there the last time.
    static func wrong(_ w: LanguageWord, _ s: LanguageStudy, _ n: Int, not: Set<String>, _ dice: inout DrillDice) -> [String] {
        let mine = s.words.entries(w.text), right = Set((mine + [w]).flatMap(\.meanings).flatMap(LanguageTasks.tokens)), wide = says(Array(w.meanings.prefix(3))).union(right), chars = Set(w.text)
        let rank = w.rank ?? 400, pool = s.words.common(from: max(1, rank - 250), count: 700)
        guard !pool.isEmpty else { return [] }
        var out: [String] = [], had = Set<String>()
        // the same kind of word first, so the form doesn't give it away
        for isStrict in [true, false] {
            for _ in 0..<150 where out.count < n {
                let o = pool[dice.roll(pool.count)], m = DrillPieces.short(o.meaning)
                guard isShort(m), !LanguageTasks.tokens(m).isEmpty, !isStrict || o.kind == w.kind, o.text != w.text, chars.isDisjoint(with: o.text), !not.contains(m), had.insert(o.text).inserted else { continue }
                let theirs = Set(o.meanings.flatMap(LanguageTasks.tokens))
                guard theirs.isDisjoint(with: right), says([m]).isDisjoint(with: Set(w.meanings.prefix(3).flatMap(LanguageTasks.tokens))), Set(LanguageTasks.tokens(m)).isDisjoint(with: wide), !out.contains(where: { !says([$0]).isDisjoint(with: Set(LanguageTasks.tokens(m))) }) else { continue }
                out.append(m)
            }
        }
        return out
    }
}

public extension LanguageActivity {
    /// `DrillRain` makes it; by itself each word is a card.
    static let rain = LanguageActivity(id: "rain", name: "Falling words", called: ["rain", "word rain", "word game"], family: "words", takes: [.word], side: .meaning, depth: 0, needs: [[.words]], seconds: 5, least: 60, guess: 0.25, isExtra: true,
        line: { _ in "A minute of falling words" }, task: { item, s in
        guard let w = s.word(item), DrillRain.fits(w, s) else { return nil }
        var dice = DrillDice("rain" + item.id + "\(s.learner.mark(item)?.asked ?? 0)")
        let wrong = DrillMeanings.wrong(w, s, 3, not: [], &dice), right = DrillPieces.short(w.meaning)
        return wrong.count < 3 ? nil : LanguageTask("rain", item, ask: item.text, answer: right, choices: dice.place(right, among: wrong).all)
    })
}
