/*
 * WordsCheck.swift — what a learner wrote or said beside the sentence it should have been: right, another word, another
 * order, another tone. What code can't tell is another way of saying it, and a model has to look.
 */

import Foundation

public struct WordsCheck: Hashable, Sendable {
    public enum How: String, Sendable {
        case right
        /// Not the sentence, but it may be as good: a model has to say.
        case otherWay
        case wrongWord, wrongOrder, wrongTone
        /// The right word in another form: hablo for habla.
        case wrongForm
    }
    public struct Place: Hashable, Sendable {
        /// Empty: it's left out, or it's one too many.
        public let said: String, want: String
        /// For another form, what it is and what it should be: "I, present".
        public var saidForm = "", wantForm = ""
    }
    public let how: How
    public let places: [Place]
    /// The sentence it was held against.
    public let want: String
    public var needsModel: Bool { how == .otherWay }

    /// `want`: the sentence and others that are just as right. `isSpoken`: what was heard, where a word that sounds the same
    /// may have been written with other characters.
    public static func check(_ said: String, _ want: [String], _ s: LanguageStudy, isSpoken: Bool = false) -> WordsCheck {
        let all = want.map { one(said, $0, s, isSpoken) }
        let order: [How] = [.right, .wrongTone, .wrongForm, .wrongOrder, .wrongWord, .otherWay]
        return all.min { (order.firstIndex(of: $0.how)!, $0.places.count) < (order.firstIndex(of: $1.how)!, $1.places.count) } ?? WordsCheck(how: .otherWay, places: [], want: "")
    }

    private struct W { let text: String, key: String, sounds: [WordsSyllable], word: LanguageWord? }

    private static func words(_ t: String, _ s: LanguageStudy) -> [W] {
        s.seen(t).filter(\.piece.isWord).map { W(text: $0.text, key: s.pack.hasSpaces ? LanguageText.bare($0.text) : LanguageText.fold($0.word?.text ?? $0.text), sounds: s.pack.tones.isEmpty ? [] : WordsPinyin.read($0.reading) ?? [], word: $0.word) }
    }

    private static func one(_ said: String, _ want: String, _ s: LanguageStudy, _ isSpoken: Bool) -> WordsCheck {
        func out(_ how: How, _ p: [Place] = []) -> WordsCheck { WordsCheck(how: how, places: p, want: want) }
        if !LanguageText.bare(said).isEmpty, LanguageText.bare(said) == LanguageText.bare(want) { return out(.right) }
        let b = words(want, s)
        // pinyin was typed
        if s.pack.short == "zh", !said.contains(where: s.pack.way.has), said.contains(where: \.isLetter) {
            let c = WordsPinyin.check(said, want.filter { s.pack.way.has($0) }, b.map { WordsPinyin.joined($0.sounds) }.joined(separator: " "))
            let sound = b.flatMap(\.sounds)
            switch c.how {
            case .right, .withoutTones: return out(.right)
            case .otherTone: return out(.wrongTone, c.places.filter(sound.indices.contains).map { Place(said: "", want: sound[$0].marked) })
            case .otherSound: return out(.otherWay)
            }
        }
        let a = words(said, s)
        guard !a.isEmpty, !b.isEmpty else { return out(.otherWay) }
        let x = a.map(\.key), y = b.map(\.key)
        if x == y || !s.pack.hasSpaces && x.joined() == y.joined() { return out(.right) }
        if isSpoken, !s.pack.tones.isEmpty {
            // another word with the same sounds is the listener's spelling, not the speaker's mistake
            let u = a.flatMap(\.sounds), v = b.flatMap(\.sounds)
            if u.count == v.count, !u.isEmpty, zip(u, v).allSatisfy({ $0.letters == $1.letters }) {
                let off = zip(u, v).filter { $0.tone != $1.tone && $0.tone % 5 != 0 && $1.tone % 5 != 0 }
                return off.isEmpty ? out(.right) : out(.wrongTone, off.map { Place(said: $0.0.marked, want: $0.1.marked) })
            }
        }
        if x.sorted() == y.sorted() {
            // time and place may stand in more than one place where words are only moved as a whole; code can't tell those
            let moved = zip(a, b).filter { $0.key != $1.key }
            return out(s.pack.hasSpaces ? .otherWay : .wrongOrder, moved.map { Place(said: $0.0.text, want: $0.1.text) })
        }
        // what's different, with the words that are the same taken away
        var long = Array(repeating: Array(repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in x.indices.reversed() { for j in y.indices.reversed() { long[i][j] = x[i] == y[j] ? long[i + 1][j + 1] + 1 : max(long[i + 1][j], long[i][j + 1]) } }
        var i = 0, j = 0, gaps: [(mine: [W], want: [W])] = [([], [])]
        while i < x.count || j < y.count {
            if i < x.count, j < y.count, x[i] == y[j] { gaps.append(([], [])); i += 1; j += 1 }
            else if j == y.count || i < x.count && long[i + 1][j] >= long[i][j + 1] { gaps[gaps.count - 1].mine.append(a[i]); i += 1 }
            else { gaps[gaps.count - 1].want.append(b[j]); j += 1 }
        }
        gaps.removeAll { $0.mine.isEmpty && $0.want.isEmpty }
        // half the sentence is another one: it isn't this sentence with a mistake
        guard long[0][0] * 2 >= max(x.count, y.count), gaps.count <= 2, gaps.allSatisfy({ $0.mine.count == 1 && $0.want.count == 1 }) else { return out(.otherWay, gaps.map { Place(said: $0.mine.map(\.text).joined(separator: s.pack.hasSpaces ? " " : ""), want: $0.want.map(\.text).joined(separator: s.pack.hasSpaces ? " " : "")) }) }
        var how = How.wrongWord, places: [Place] = []
        for g in gaps {
            let m = g.mine[0], w = g.want[0]
            var p = Place(said: m.text, want: w.text)
            if s.pack.hasSpaces, let u = m.word?.text, u == w.word?.text {
                p.saidForm = s.words.form(m.text); p.wantForm = s.words.form(w.text)
                if how != .otherWay { how = .wrongForm }
            } else if means(m.word, w.word) || Set(s.pack.small.map(LanguageText.bare)).isSuperset(of: [LanguageText.bare(m.text), LanguageText.bare(w.text)]) || m.word == nil {
                // 高兴 for 开心, or one small word for another: it may well be right
                how = .otherWay
            }
            places.append(p)
        }
        if how == .wrongForm, places.contains(where: { $0.saidForm.isEmpty && $0.wantForm.isEmpty }) { how = .otherWay }
        return out(how, places)
    }

    /// Whether two words have a meaning in common.
    private static func means(_ a: LanguageWord?, _ b: LanguageWord?) -> Bool {
        guard let a, let b else { return false }
        return !Set(a.meanings.prefix(4).map { Set(LanguageTasks.tokens($0)) }).isDisjoint(with: b.meanings.prefix(4).map { Set(LanguageTasks.tokens($0)) })
    }
}
