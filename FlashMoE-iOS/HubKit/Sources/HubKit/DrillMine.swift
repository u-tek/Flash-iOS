/*
 * DrillMine.swift — the learner's own sentences that were put right, kept small so one can be shown again after a week:
 * is it right like this, or was that the mistake? Only from talks with the teacher and in scenes, never from a sealed chat
 * or the journal, and each can be deleted. A model said what was wrong with them, so only those are asked for where code
 * sees the mistake too: what may just be another way to say it isn't called wrong.
 */

import Foundation

/// A sentence of theirs and what it should have been.
public struct DrillMended: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var said: String
    public var better: String
    public var at: Date
    public init(id: UUID = UUID(), said: String, better: String, at: Date) { self.id = id; self.said = said; self.better = better; self.at = at }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(id: c.or(.id, UUID()), said: try c.decode(String.self, forKey: .said), better: try c.decode(String.self, forKey: .better), at: c.or(.at, .distantPast))
    }
    public var item: LanguageItem { .init(.sentence, better) }
}

/// Right or wrong?
public struct DrillMine: Hashable, Sendable {
    public let mended: DrillMended
    /// It's shown put right.
    public let isRight: Bool
    public var text: String { isRight ? mended.better : mended.said }

    static let after = 6.5 * 86_400

    /// `item`: the sentence put right.
    init?(_ item: LanguageItem, _ s: LanguageStudy) {
        guard item.kind == .sentence, let m = s.learner.mended.last(where: { $0.better == item.text }) else { return nil }
        var dice = DrillDice(m.said + m.better + "\(s.learner.mark(item, .use)?.asked ?? 0)")
        mended = m; isRight = dice.roll(2) == 0
    }

    /// Those that are a week old and have a mistake code can see, the oldest first; what was got wrong comes back in its time.
    public static func all(_ s: LanguageStudy, at now: Date = Date()) -> [DrillMine] {
        s.learner.mended.filter { m in
            guard now.timeIntervalSince(m.at) >= after else { return false }
            return (s.learner.mark(m.item, .use).map { $0.isBack(now) } ?? true) && isSure(m.said, m.better, s)
        }.compactMap { DrillMine($0.item, s) }
    }

    public func result(_ saysRight: Bool, seconds: Double? = nil, at: Date = Date()) -> LanguageResult {
        LanguageResult("mine", mended.item, .use, saysRight == isRight ? .right : .wrong, said: saysRight ? "right" : "wrong", want: isRight ? "right" : "wrong", seconds: seconds, at: at)
    }

    /// Whether code sees that it was wrong, and not only said another way.
    static func isSure(_ said: String, _ better: String, _ s: LanguageStudy) -> Bool {
        let c = WordsCheck.check(said, [better], s)
        if [.wrongWord, .wrongOrder, .wrongForm].contains(c.how) { return true }
        // 二杯 for 两杯, 三张书 for 三本书, 不去过 for 没去过
        guard c.places.count == 1, s.pack.short == "zh" else { return false }
        let a = c.places[0].said, b = c.places[0].want
        return a == "二" && b == "两" || a == "不" && b == "没" && better.contains("过") || a != b && DrillParse.measures.isSuperset(of: [a, b]) && b != "个"
    }
}

public extension LanguageStudy {
    /// For `ahead`: their own sentences whose week is over.
    func sentencesToAsk(at now: Date = Date()) -> [LanguageItem] { DrillMine.all(self, at: now).map(\.mended.item) }
}

public extension LanguageActivity {
    static let mine = LanguageActivity(id: "mine", name: "Right or wrong?", called: ["right or wrong", "my sentences", "own sentences", "my mistakes"], family: "sentences", takes: [.sentence], side: .use, depth: 0, seconds: 8, guess: 0.5,
        line: { $0.items.count == 1 ? "Look at a sentence of yours again" : "Look at \($0.items.count) sentences of yours again" }, task: { item, s in
        DrillMine(item, s).map { m in LanguageTask("mine", item, .use, ask: m.text, answer: m.isRight ? "right" : "wrong", choices: ["right", "wrong"]) }
    })
}
