/*
 * LearnAccents.swift — a word without its accent on the Learn page. The teacher of such a language is the accent herself:
 * she's dragged onto the letter she belongs to.
 */

import HubKit
import Observation
import SwiftUI

@MainActor @Observable
final class LearnAccents: LearnExercise {
    @ObservationIgnored private unowned let desk: LearnDesk
    private(set) var round: LearnRound
    let tasks: [LanguageTask]
    private(set) var at = 0
    private(set) var isDone = false
    private(set) var accent: LearnAccent?
    private(set) var word: LanguageWord?
    /// A sentence it was met in.
    private(set) var sentence = ""
    private var slips = 0
    @ObservationIgnored private var since = Date()
    @ObservationIgnored private let isHello: Bool

    convenience init?(_ desk: LearnDesk, _ round: LearnRound) { self.init(desk, round, isHello: false) }
    private init?(_ desk: LearnDesk, _ round: LearnRound, isHello: Bool) {
        guard let all = desk.study?.tasks(round.step), !all.isEmpty else { return nil }
        self.desk = desk; self.round = round; self.isHello = isHello; tasks = all
    }

    /// The first thing anybody sees of her: a common word she's missing from.
    static func hello(_ desk: LearnDesk, _ s: LanguageStudy) -> LearnAccents? {
        guard LearnAccent.fits(s.pack), let w = s.words.common(from: 1, count: 300).first(where: { (4...7).contains($0.text.count) && LearnAccent($0.text)?.mark == .acute }) else { return nil }
        return LearnAccents(desk, LearnRound(LanguageStep("accent", [w.item])), isHello: true)
    }

    var task: LanguageTask? { tasks.indices.contains(at) ? tasks[at] : nil }
    var screen: LanguageScreen { LanguageScreen(step: round.step, task: task, focus: isDone ? accent?.word ?? "" : "") }

    func begin() {
        guard let i = round.next(tasks), let s = desk.study else { desk.finished(self); return }
        at = i; isDone = false; slips = 0; since = Date()
        accent = LearnAccent(tasks[i].item.text); word = s.word(tasks[i].item)
        sentence = s.learner.met[tasks[i].item]?.last { !$0.sentence.isEmpty }?.sentence ?? ""
        desk.say([LearnPart((isHello ? "I’m \(desk.name). " : "") + "An accent is missing here. Drag me to it.")])
        if !isHello { desk.speak(accent?.word) }
        wait()
    }

    /// Where she waits, in parts of the board.
    static let seat = CGPoint(x: 0.5, y: 0.74)
    private func wait() { desk.goes(to: her(Self.seat)) }
    /// She's under the finger.
    func drag(_ p: CGPoint, _ size: CGSize) { if !isDone { desk.follows(her(CGPoint(x: p.x / max(1, size.width), y: p.y / max(1, size.height)))) } }

    /// The accent as a line round a place: slanted, or a small wave.
    private func her(_ p: CGPoint) -> LearnAim {
        let long = 0.05, tall = 0.05, x = Double(p.x), y = Double(p.y)
        let line = accent?.mark == .tilde
            ? [(-1.0, 0.25), (-0.5, -0.35), (0, 0), (0.5, 0.35), (1, -0.25)].map { StrokePoint(x + $0.0 * long, y + $0.1 * tall) }
            : [StrokePoint(x - long * 0.55, y + tall * 0.6), StrokePoint(x + long * 0.55, y - tall * 0.6)]
        return .along("accents", line, 0.022)
    }

    /// She was let go of over a letter; nil: over nothing.
    func put(_ i: Int?) {
        guard !isDone, let a = accent, let t = task else { return }
        guard let i else { wait(); return }
        switch a.put(i) {
        case .right: end(slips == 0 ? .right : slips == 1 ? .almost : .helped, t)
        case .otherVowel:
            slips += 1; Feel.stop()
            desk.say([LearnPart(desk.cantTalk ? "Where is it loudest? " : "Say it aloud. Where are you loudest? "), LearnPart("Again", .act("again"))]); desk.speak(a.word); wait()
        case .no:
            slips += 1; Feel.stop()
            desk.say([LearnPart(a.mark == .tilde ? "It goes on an n." : "It goes on a vowel.")]); wait()
        }
    }

    private func end(_ how: LanguageResult.How, _ t: LanguageTask) {
        if !isHello {
            round.take(LanguageResult("accent", t.item, .writing, how, want: t.answer, seconds: Date().timeIntervalSince(since)))
            desk.took(self)
        }
        withAnimation(Theme.Motion.quick) { isDone = true }
        how == .wrong ? Feel.stop() : Feel.done()
        desk.say([LearnPart((how == .wrong ? "" : "Right. ") + (word.map { $0.line + "." } ?? t.answer))])
        desk.speak(accent?.word)
        desk.goes(to: .under("word"))
    }

    func goOn() {
        if !isDone, let t = task { end(.wrong, t) } else if isHello { desk.greeted() } else { begin() }
    }
    func tap(_ act: String) { if act == "again" { desk.speak(accent?.word) } }
    func board(_ place: LearnPlace) -> AnyView { AnyView(LearnAccentBoard(it: self, place: place)) }
}

private struct LearnAccentBoard: View {
    let it: LearnAccents
    let place: LearnPlace
    @State private var letters: [Int: CGRect] = [:]
    @State private var size = CGSize.zero
    private var desk: LearnDesk { .shared }
    private static let space = "accents"

    var body: some View {
        if let a = it.accent {
            let shown = Array(it.isDone ? a.word : a.plain), big = min(100, (max(200, size.width) - 48) / CGFloat(max(4, shown.count)) / 0.6)
            VStack(spacing: Theme.Space.l) {
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { i, c in
                        Text(String(c)).font(.system(size: big, weight: .bold)).foregroundStyle(Theme.Palette.text)
                            .contentShape(Rectangle())
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { letters[i] = $0 }
                            .onTapGesture { it.isDone ? it.goOn() : it.put(i) }
                            .accessibilityLabel(String(c)).accessibilityAddTraits(.isButton)
                    }
                }
                .learnSpot("word")
                if !it.sentence.isEmpty { LearnBold(sentence: it.sentence, word: a.word, plain: it.isDone ? a.word : a.plain) }
                else if it.isDone, let w = it.word { LearnMeaning(reading: w.reading, meaning: w.meanings.prefix(3).joined(separator: ", ")) }
                Spacer(minLength: 0)
                Color.clear.frame(height: 40)
            }
            .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .contentShape(Rectangle())
            .learnSpot("accents")
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
                .onChanged { it.drag($0.location, size) }
                .onEnded { it.put(letter(at: $0.location, of: shown.count)) })
            .onTapGesture { if it.isDone { it.goOn() } }
            .coordinateSpace(.named(Self.space))   // outside of the finger: it only knows the spaces it's in
            .id(it.at)
            .transition(.opacity)
        }
    }

    /// The letter she was let go of over, or close enough to.
    private func letter(at p: CGPoint, of count: Int) -> Int? {
        var best: Int?, least = CGFloat.infinity
        for (i, f) in letters where i < count {
            let far = abs(f.midX - p.x)
            guard abs(f.midY - p.y) < f.height * 0.9, far < max(34, f.width), far < least else { continue }
            best = i; least = far
        }
        return best
    }
}

/// A sentence with the word in it strong.
private struct LearnBold: View {
    let sentence: String
    let word: String
    let plain: String
    var body: some View {
        var t = AttributedString(sentence)
        if let r = t.range(of: word, options: .caseInsensitive) {
            var w = AttributedString(plain)
            w.font = .system(size: 21, weight: .bold)
            t.replaceSubrange(r, with: w)
        }
        return Text(t).font(LearnLook.words(21)).foregroundStyle(Theme.Palette.text).multilineTextAlignment(.center).padding(.horizontal, Theme.Space.xl)
    }
}
