/*
 * LearnReading.swift — a text on the Learn page: a story a model wrote with the words they know (LanguageAsking checks it),
 * or one that was pasted. Every word can be tapped, heard, looked up and kept. A page at a time on the folded phone, all of
 * it on the open one, and one question at the end whose answer stands in the text.
 */

import HubKit
import Observation
import SwiftUI

// MARK: - words that can be tapped

/// A text in the language, word by word.
struct LearnText: View {
    let tokens: [LearnToken]
    let size: CGFloat
    /// The one she's under.
    var picked: Int?
    var spot = "picked"
    /// Which of them stand there with how they're read.
    var reading: (LearnToken) -> Bool = { _ in false }
    var side: HorizontalAlignment = .leading
    let tap: (LearnToken) -> Void
    private var desk: LearnDesk { .shared }

    var body: some View {
        let isTall = tokens.contains(where: reading), all = lines
        // a long one that was pasted is only drawn as far as it's seen
        if all.count > 12 { LazyVStack(alignment: side, spacing: size * 0.3) { rows(all, isTall) } } else { VStack(alignment: side, spacing: size * 0.3) { rows(all, isTall) } }
    }
    private func rows(_ all: [[LearnToken]], _ isTall: Bool) -> some View {
        ForEach(Array(all.enumerated()), id: \.offset) { _, l in
            Wrap(gap: desk.pack?.hasSpaces == false ? 0 : size * 0.27) { ForEach(l) { word($0, isTall) } }
        }
    }

    private var lines: [[LearnToken]] {
        var out: [[LearnToken]] = [[]]
        for t in tokens { out[out.count - 1].append(t); if t.isLast { out.append([]) } }
        return out.filter { !$0.isEmpty }
    }

    private func word(_ t: LearnToken, _ isTall: Bool) -> some View {
        VStack(spacing: 0) {
            if isTall {
                Text(reading(t) ? (t.seen.spoken.isEmpty ? t.seen.reading : t.seen.spoken) : " ")
                    .font(LearnLook.words(max(11, size * 0.4))).foregroundStyle(LearnLook.reading).lineLimit(1).fixedSize()
            }
            HStack(spacing: 0) {
                if !t.before.isEmpty { Text(t.before) }
                Text(t.text).modifier(MaybeSpot(id: t.id == picked ? spot : nil))
                if !t.after.isEmpty { Text(t.after) }
            }
            .font(LearnLook.letters(size, desk.pack)).foregroundStyle(Theme.Palette.text)
        }
        .padding(.vertical, size * 0.12)
        .contentShape(Rectangle())
        .onTapGesture { if t.isWord { tap(t) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t.text)
        .accessibilityAddTraits(t.isWord ? .isButton : [])
        .accessibilityAddTraits(t.isWord ? .isButton : .isStaticText)
    }
}

extension LearnDesk {
    /// A word of a text was tapped: how it's said, what it means, and whether it should come back.
    func points(at w: LanguageWord) {
        Feel.tick()
        speak(w.text)
        say([LearnPart(w.line + ". ")] + (isLearning(w) ? [] : [LearnPart("Keep it", .act("keep"))]))
        goes(to: .under("picked"))
    }
    func keeps(_ w: LanguageWord, _ met: WordsMet) {
        guard !isLearning(w) else { return }
        keep(w, met)
        say([LearnPart("\(w.text) comes back tomorrow.")])
        goes(to: .under("picked"))
    }
}

// MARK: - the text

@MainActor @Observable
final class LearnReading: LearnExercise {
    enum Step { case making, stopped, reading, asking, yours, done }
    struct Spot: Equatable { var page: Int, token: Int }

    @ObservationIgnored private unowned let desk: LearnDesk
    private(set) var round: LearnRound
    private(set) var step = Step.making
    private(set) var story: LearnStory?
    /// All of it, and cut into pages for the folded phone.
    private(set) var whole: [LearnToken] = []
    private(set) var pages: [[LearnToken]] = []
    var page: Int { story?.page ?? 0 }
    /// Page -1: in the whole text.
    private(set) var picked: Spot?
    /// Words they don't know yet, and those they tapped: these stand there with how they're read.
    private(set) var fresh: Set<LanguageItem> = []
    @ObservationIgnored private var isWide = false
    /// It was read on an earlier day.
    @ObservationIgnored private let isOld: Bool
    @ObservationIgnored private var at = Date()
    @ObservationIgnored private var work: Task<Void, Never>?
    /// The question is still being written; it's waited for once they've read to the end.
    @ObservationIgnored private var isWaiting = false
    @ObservationIgnored private var isAsking = false
    /// It was asked about once: it isn't again by itself.
    @ObservationIgnored private var isTried = false
    /// They came to its end.
    @ObservationIgnored private var isThrough = false

    init?(_ desk: LearnDesk, _ round: LearnRound) {
        guard desk.study != nil else { return nil }
        self.desk = desk; self.round = round; isOld = false
        if let d = round.kept.data(using: .utf8), let s = try? JSONDecoder().decode(LearnStory.self, from: d) { story = s; at = round.at }
    }
    /// One of an earlier day.
    init?(_ desk: LearnDesk, _ e: LearnEvent) {
        guard desk.study != nil, !e.text.isEmpty else { return nil }
        self.desk = desk; round = LearnRound(LanguageStep("read"))
        var s = LearnStory(e.text, title: e.title, own: e.own)
        s.isAsked = true; s.id = e.id
        isOld = true
        story = s; at = e.at
    }
    private init(_ desk: LearnDesk, _ text: String) {
        self.desk = desk; round = LearnRound(LanguageStep("read"))
        isOld = false
        story = LearnStory(text, from: .pasted)
    }
    /// What's in the ask box is a text to read, not something to ask: a few sentences in the language.
    static func pasted(_ desk: LearnDesk, _ text: String) -> LearnReading? {
        guard let s = desk.study, text.count >= (s.pack.hasSpaces ? 140 : 40), text.count < (s.pack.hasSpaces ? 20_000 : 8_000), Sentences.split(text).count > 1, s.isInLanguage(text) else { return nil }
        return LearnReading(desk, text)
    }

    /// What's on the board of it.
    private var shown: String {
        guard !isWide, pages.indices.contains(page) else { return story?.text ?? "" }
        return pages[page].map { $0.before + $0.text + $0.after }.joined(separator: desk.pack?.hasSpaces == false ? "" : " ")
    }
    var screen: LanguageScreen {
        LanguageScreen(step: round.step, text: String(shown.prefix(1500)), focus: token?.text ?? "", isOutside: isOld || story?.from == .pasted)
    }
    var asks: Bool { step == .asking }
    var goesOn: Bool { step != .yours && step != .making }
    var isStuck: Bool { step == .stopped }

    // MARK: making it

    func begin() {
        if story == nil { make() } else { hang() }
    }

    private func make() {
        guard let s = desk.study else { return }
        step = .making
        desk.thinks(true)
        let r = LanguageAsking.story(s, new: round.step.items, about: round.step.about, ease: round.step.ease)
        work = Task {
            let a = await LearnMind.run(r, s)
            guard !Task.isCancelled else { return }
            desk.thinks(false)
            guard let a, !a.text.isEmpty else {
                step = .stopped
                desk.say([LearnPart("That didn’t work just now. "), LearnPart("Try again", .act("retry"))])
                return
            }
            story = LearnStory(a.text)
            hang()
        }
    }

    private func hang() {
        guard let s = desk.study, let st = story else { return }
        whole = LearnToken.all(s.seen(st.text))
        pages = LearnStory.pages(st.text, letters: s.pack.hasSpaces ? 120 : 42).map { LearnToken.all(s.seen($0)) }.filter { !$0.isEmpty }
        fresh = Set(whole.compactMap { t in t.seen.item.flatMap { s.known($0).isKnown ? nil : $0 } })
        withAnimation(Theme.Motion.page) { step = .reading }
        write()
        if desk.isAside(self), !isOld { desk.note(self) }
        let n = fresh.count
        desk.say([LearnPart(n == 0 ? "" : "\(LearnCount.words(n).capitalized) new word\(n == 1 ? "" : "s"). "), LearnPart("Read it to me", .act("aloud"))].filter { !$0.text.isEmpty })
        if !st.isAsked, st.question.isEmpty { ask(s) }
    }

    /// Its title and one question, while they read. With no model there is none.
    private func ask(_ s: LanguageStudy) {
        guard LearnMind.hasModel, !isTried, let st = story, st.text.count < 4_000 else { return }
        isAsking = true
        work = Task {
            let a = await LearnMind.run(LanguageAsking.question(st.text, s), s)
            guard !Task.isCancelled else { return }
            isAsking = false; isTried = true
            if let a { story?.take(a.text, s); write(); if desk.isAside(self) { desk.note(self) } }
            if isWaiting { isWaiting = false; desk.thinks(false); goOn() }
        }
    }

    /// It goes on here when the app was shut in between. What's beside the board isn't written down.
    private func write() {
        guard !desk.isAside(self), !isOld, let story, let d = try? JSONEncoder().encode(story) else { return }
        round.kept = String(decoding: d, as: UTF8.self); round.at = Date()
        desk.took(self)
    }

    // MARK: reading

    var token: LearnToken? {
        guard let p = picked else { return nil }
        let all = p.page < 0 ? whole : pages.indices.contains(p.page) ? pages[p.page] : []
        return all.indices.contains(p.token) ? all[p.token] : nil
    }
    func hasReading(_ t: LearnToken) -> Bool {
        guard !LearnLook.isTilde(desk.pack), !t.seen.reading.isEmpty else { return false }
        return t.seen.item.map { fresh.contains($0) } ?? false || story?.looked.contains(t.text) == true
    }

    func tap(_ t: LearnToken, on page: Int) {
        guard let w = t.seen.word else { return }
        picked = Spot(page: page, token: t.id)
        if story?.looked.contains(t.text) == false { story?.looked.append(t.text); write() }
        desk.points(at: w)
    }

    func turn(to p: Int) {
        guard p != page, pages.indices.contains(p) else { return }
        withAnimation(Theme.Motion.page) { story?.page = p; picked = nil }
        desk.goes(to: .line)
        write()
    }

    func goOn() {
        switch step {
        case .reading:
            if !isWide, page + 1 < pages.count { LearnVoice.stop(); Feel.tick(); turn(to: page + 1); return }
            guard let s = story else { return }
            if s.hasQuestion, !s.isAsked { question(s) }
            else if isAsking { isWaiting = true; desk.thinks(true) }
            else { end() }
        case .asking: tell()
        case .done: end()
        case .stopped: make()
        case .making, .yours: break
        }
    }

    private func question(_ s: LearnStory) {
        step = .asking
        desk.say([LearnPart(s.question + " "), LearnPart("Tell me", .act("tell"))])
    }

    func take(_ text: String, spoken: Bool) -> Bool {
        guard step == .asking, let st = story, let s = desk.study else { return false }
        let how = st.judge(text, s)
        if how == nil, LearnLine.isForTeacher(text) { return false }
        story?.isAsked = true; write()
        if how == .right {
            step = .done
            Feel.done()
            desk.say([LearnPart("Yes: \(st.quote).")]); desk.speak(st.quote)
        } else {
            // it may be right in other words: they see for themselves
            step = .yours
            desk.say([LearnPart("\(st.answer): \(st.quote). "), LearnPart("Right", .act("right")), LearnPart(" or "), LearnPart("Not quite", .act("wrong"))])
        }
        return true
    }
    private func tell() {
        guard let s = story else { return }
        story?.isAsked = true; write()
        step = .done
        desk.say([LearnPart("\(s.answer): \(s.quote).")]); desk.speak(s.quote)
    }

    func tap(_ act: String) {
        switch act {
        case "aloud": desk.speak(shown)
        case "keep":
            guard let w = token?.seen.word, let s = story else { return }
            desk.keeps(w, WordsMet(.story, of: s.id.uuidString, sentence: WordsMet.sentence(w.text, in: s.text), isPrivate: false))
        case "tell": if step == .asking { tell() }
        case "right", "wrong": if step == .yours { end() }
        case "retry": if step == .stopped { make() }
        default: break
        }
    }

    private func end() { isThrough = true; if desk.isAside(self) { desk.ended(self) } else { desk.finished(self) } }

    // MARK: what's left of it

    func taken(_ s: inout LanguageStudy) {
        if !isOld { story?.read(&s, isWhole: isThrough) }
    }
    var event: LearnEvent? { story.map { LearnEvent(id: $0.id, .story, $0.named, own: $0.own, text: $0.text, at: at) } }

    func hush() { LearnVoice.stop() }
    func rest() {
        hush()
        work?.cancel()
        if step == .making || isWaiting { desk.thinks(false) }
        if step == .making { step = .stopped }
        isAsking = false; isWaiting = false
    }
    func wake() {
        if step == .stopped { make() } else if step == .reading, let st = story, !st.isAsked, st.question.isEmpty, let s = desk.study { ask(s) }
    }

    /// The word they tapped, large, across the fold.
    func left() -> AnyView? {
        guard let w = token?.seen.word else { return nil }
        return AnyView(VStack(spacing: Theme.Space.m) {
            LearnGlyphs(text: w.text, most: 190)
            LearnMeaning(reading: w.reading, meaning: w.meanings.prefix(3).joined(separator: ", "))
        }.id(w.text).transition(.opacity))
    }
    func board(_ place: LearnPlace) -> AnyView {
        isWide = place.isWide
        return AnyView(LearnStoryBoard(it: self, place: place))
    }
}

private struct LearnStoryBoard: View {
    let it: LearnReading
    let place: LearnPlace
    private var desk: LearnDesk { .shared }

    var body: some View {
        if it.story == nil {
            Color.clear
        } else if place.isWide {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    title
                    LearnText(tokens: it.whole, size: desk.pack?.hasSpaces == false ? 26 : 20, picked: it.picked?.page == -1 ? it.picked?.token : nil, reading: it.hasReading) { it.tap($0, on: -1) }
                }
                .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.xl)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        } else {
            folded
        }
    }

    private var folded: some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    if it.page == 0 { title }
                    if it.pages.indices.contains(it.page) {
                        LearnText(tokens: it.pages[it.page], size: desk.pack?.hasSpaces == false ? 34 : 29, picked: it.picked?.page == it.page ? it.picked?.token : nil, reading: it.hasReading) { it.tap($0, on: it.page) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, Theme.Space.m)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .id(it.page)
            .transition(.opacity)
            if it.pages.count > 1 {
                VStack(spacing: 0) {
                    ForEach(near, id: \.self) { i in
                        Button { it.turn(to: i) } label: {
                            Circle().fill(i == it.page ? Theme.Palette.text : Theme.Palette.textTertiary).frame(width: 7, height: 7)
                                .frame(width: 30, height: 30).frame(width: Theme.Size.iconButton, alignment: .trailing).contentShape(Rectangle())
                                .padding(.leading, 30 - Theme.Size.iconButton)   // to be hit, not to be seen
                        }
                        .buttonStyle(.press).accessibilityLabel("Page \(i + 1)").accessibilityAddTraits(i == it.page ? .isSelected : [])
                    }
                }
                .frame(maxHeight: .infinity)
                .padding(.top, 30)
            }
        }
        .padding(.leading, Theme.Space.page).padding(.trailing, Theme.Space.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The pages there are dots for: those around this one, where there are more than fit.
    private var near: Range<Int> {
        let n = it.pages.count, most = 9, first = max(0, min(it.page - most / 2, n - most))
        return first..<min(n, first + most)
    }

    @ViewBuilder private var title: some View {
        if let s = it.story, !s.title.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(s.title).font(LearnLook.letters(24, desk.pack).bold()).foregroundStyle(Theme.Palette.text)
                if !s.own.isEmpty { Text(s.own).font(LearnLook.words(15)).foregroundStyle(Theme.Palette.textSecondary) }
            }
            // the close button is beside it when it's an old one
            .padding(.trailing, desk.canGoBack ? 48 : 0)
        }
    }
}
