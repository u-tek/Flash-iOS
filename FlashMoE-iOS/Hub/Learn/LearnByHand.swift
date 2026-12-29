/*
 * LearnByHand.swift — sentences by hand on the Learn page: a word that's put in where it belongs, one that's too many, a sentence
 * built from its words, and a sentence of one's own, a week later, right or wrong. Which places and orders are right is worked out in
 * HubKit (DrillSentences, DrillMine). Whoever wrote a sentence is named when it's held.
 */

import HubKit
import Observation
import SwiftUI
import UIKit

@MainActor @Observable
final class LearnByHand: LearnExercise {
    enum Kind { case gap(DrillGap), extra(DrillExtra), order(DrillOrder), mine(DrillMine) }
    struct Ask { let item: LanguageItem, kind: Kind }
    enum Step { case asking, judged }

    @ObservationIgnored private unowned let desk: LearnDesk
    private(set) var round: LearnRound
    let asked: [Ask]
    private(set) var at = 0
    private(set) var step = Step.asking
    /// What came of it. Nil while it's asked, and where it may be said like that.
    private(set) var how: LanguageResult.How?
    /// Put it in: where the word stands now. One too many: the word that was tapped. Build it: the tiles that are up, in order.
    private(set) var put: Int?
    private(set) var up: [Int] = []
    /// One too many: it's gone.
    private(set) var isOut = false
    private(set) var repair: LanguageRepair?
    @ObservationIgnored private var said = ""
    @ObservationIgnored private var since = Date()
    @ObservationIgnored private var work: Task<Void, Never>?

    init?(_ desk: LearnDesk, _ round: LearnRound) {
        guard let s = desk.study else { return nil }
        let b = desk.shelf.drills?.sentences
        let all = round.step.items.compactMap { i -> Ask? in
            switch round.step.activity {
            case "putin": b?.gap(i.text, s).map { Ask(item: i, kind: .gap($0)) }
            case "onetoomany": b?.extra(i.text, s).map { Ask(item: i, kind: .extra($0)) }
            case "build": b?.order(i.text, s).map { Ask(item: i, kind: .order($0)) }
            default: DrillMine(i, s).map { Ask(item: i, kind: .mine($0)) }
            }
        }
        guard !all.isEmpty else { return nil }
        self.desk = desk; self.round = round; asked = all
    }

    var ask: Ask? { asked.indices.contains(at) ? asked[at] : nil }
    var sentence: DrillSentence? {
        switch ask?.kind {
        case .gap(let g): g.sentence
        case .extra(let e): e.sentence
        case .order(let o): o.sentence
        default: nil
        }
    }
    private var rule: LanguageRule? {
        let id: String? = switch ask?.kind { case .gap(let g): g.rule; case .extra(let e): e.rule; default: nil }
        return id.flatMap { i in desk.pack?.rules.first { $0.id == i } }
    }
    var screen: LanguageScreen {
        let task: LanguageTask? = ask.map { a in
            switch a.kind {
            case .gap(let g): LanguageTask("putin", a.item, .use, ask: "\(g.words.joined(separator: " "))\(g.sentence.end) + \(g.word) (\(g.sentence.meaning))", answer: g.text(g.places.first ?? 0), also: g.places.dropFirst().map(g.text))
            case .extra(let e): LanguageTask("onetoomany", a.item, .use, ask: "\(e.words.joined(separator: " "))\(e.sentence.end) (\(e.sentence.meaning))", answer: e.words[e.extra])
            case .order(let o): LanguageTask("build", a.item, .use, ask: "\(o.sentence.meaning) (\(o.tiles.joined(separator: " / ")))", answer: o.right.first?.joined() ?? "")
            case .mine(let m): LanguageTask("mine", a.item, .use, ask: m.text, answer: m.isRight ? "right" : "wrong")
            }
        }
        return LanguageScreen(step: round.step, task: task, text: step == .asking ? "" : sentence?.text ?? "", said: said, how: how, detail: step == .judged ? rule.map { ["The note about it: " + $0.note] } ?? [] : [])
    }
    /// A sentence can be typed instead of being built.
    var asks: Bool { if step == .asking, case .order = ask?.kind { true } else { false } }
    var hears: Bool { asks }

    func begin() {
        guard let i = asked.firstIndex(where: { a in !round.results.contains { $0.item == a.item } }) else { desk.finished(self); return }
        work?.cancel()
        withAnimation(Theme.Motion.page) { at = i; step = .asking; how = nil; put = nil; up = []; isOut = false; repair = nil }
        said = ""; since = Date()
        let tell = LearnPart("Tell me", .act("tell"))
        switch asked[i].kind {
        case .gap(let g): desk.say([LearnPart("Where does \(g.word) go? "), tell])
        case .extra: desk.say([LearnPart("One word too many. "), tell])
        case .order(let o): desk.say([LearnPart(o.sentence.meaning + (o.sentence.meaning.last.map { ".!?".contains($0) } ?? true ? " " : ". ")), tell])
        case .mine: desk.say([LearnPart("You once wrote this. Right or wrong?")])
        }
    }

    // MARK: answers

    private func judged(_ r: LanguageResult, _ how: LanguageResult.How?) {
        said = r.said ?? ""
        self.how = how
        round.take(r)
        desk.took(self)
        if how == .wrong { Feel.stop() } else { Feel.done() }
        withAnimation(Theme.Motion.page) { step = .judged }
        if let t = sentence?.text { desk.speak(t) }
    }
    private func tells(_ text: String) { desk.say([LearnPart(text)] + (rule == nil ? [] : [LearnPart(" "), LearnPart("Why?", .act("why"))])) }
    private var seconds: Double { Date().timeIntervalSince(since) }

    /// Put it in. Nil: they'd like to be told.
    func place(_ i: Int?) {
        guard step == .asking, case .gap(let g)? = ask?.kind else { return }
        let isRight = i.map(g.isRight) ?? false, home = g.places.first ?? 0
        withAnimation(Theme.Motion.page) { put = i ?? home }
        var r = g.result(i ?? -1, seconds: seconds)
        if i == nil { r.said = nil }
        judged(r, isRight ? .right : .wrong)
        tells(isRight ? "Right." : i == nil ? "It goes here." : "Not there.")
        guard let i, !isRight else { desk.goes(to: .ring("put")); return }
        desk.goes(to: .strike("put"))
        work = Task {
            try? await Task.sleep(for: .milliseconds(1150))
            guard !Task.isCancelled, step == .judged, put == i else { return }
            withAnimation(UIAccessibility.isReduceMotionEnabled ? Theme.Motion.quick : Theme.Motion.page) { put = home }
            tells("It goes here.")
            try? await Task.sleep(for: .milliseconds(420))
            if !Task.isCancelled, step == .judged { desk.goes(to: .ring("put")) }
        }
    }

    /// One too many.
    func strike(_ i: Int?) {
        guard step == .asking, case .extra(let e)? = ask?.kind else { return }
        let isRight = i == e.extra
        put = i
        var r = e.result(i ?? -1, seconds: seconds)
        if i == nil { r.said = nil }
        judged(r, isRight ? .right : .wrong)
        tells(isRight ? "Right." : "\(e.words[e.extra]) is too many.")
        desk.goes(to: .strike("word-\(e.extra)"))
        work = Task {
            try? await Task.sleep(for: .milliseconds(1300))
            guard !Task.isCancelled, step == .judged else { return }
            withAnimation(Theme.Motion.page) { isOut = true }
        }
    }

    /// Build it: a tile goes up, or back down.
    func lift(_ i: Int) {
        guard step == .asking, case .order(let o)? = ask?.kind else { return }
        Feel.tick()
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : Theme.Motion.quick) { if let k = up.firstIndex(of: i) { up.remove(at: k) } else { up.append(i) } }
        if up.count == o.tiles.count { build(up.map { o.tiles[$0] }) }
    }
    private func build(_ words: [String]?) {
        guard step == .asking, case .order(let o)? = ask?.kind, let item = ask?.item, let usual = o.right.first else { return }
        let how: LanguageResult.How? = if let words { o.judge(words) } else { .wrong }
        let theirs = words?.joined() ?? ""
        // the tiles stand as the sentence does
        var free = Array(o.tiles.indices), order: [Int] = []
        let shown = how == .right ? words ?? usual : usual
        if shown.count == o.tiles.count { for w in shown { if let k = free.firstIndex(where: { o.tiles[$0] == w }) { order.append(free.remove(at: k)) } } } else { for w in usual { if let k = free.firstIndex(where: { o.tiles[$0] == w }) { order.append(free.remove(at: k)) } } }
        if how == .wrong, words != nil, let s = desk.study { repair = LanguageAsking.compare(theirs + o.sentence.end, usual.joined() + o.sentence.end, s) }
        withAnimation(Theme.Motion.page) { up = order }
        var r = o.result(words ?? [], item, seconds: seconds)
        if words == nil { r.said = nil }
        judged(r, how)
        switch how {
        case .right: tells("Right."); desk.goes(to: .under("sentence"))
        case .wrong: tells("Like this."); desk.goes(to: repair == nil ? .under("sentence") : .strike(LearnFix.spot))
        default: tells("That can be said. This is the usual way."); desk.goes(to: .under("sentence"))
        }
    }

    /// A sentence of their own.
    func says(_ right: Bool) {
        guard step == .asking, case .mine(let m)? = ask?.kind, let s = desk.study else { return }
        if !m.isRight { repair = m.repair(s) }
        judged(m.result(right, seconds: seconds), right == m.isRight ? .right : .wrong)
        desk.speak(m.mended.better)
        desk.say([LearnPart(m.isRight ? (right ? "Yes, that’s right." : "It was right.") : right ? "Not quite." : "Yes, this was wrong.")])
        desk.goes(to: m.isRight ? .under("sentence") : .strike(LearnFix.spot))
    }

    func take(_ text: String, spoken: Bool) -> Bool {
        guard asks, case .order(let o)? = ask?.kind, desk.pack != nil else { return false }
        // with the same words it's an answer; anything else is for her
        let theirs = text.filter { $0.isLetter || $0.isNumber }
        guard !theirs.isEmpty, theirs.sorted() == o.tiles.joined().filter({ $0.isLetter || $0.isNumber }).sorted() else { return false }
        build([theirs])
        return true
    }

    func goOn() { if step == .judged { begin() } else { tell() } }
    private func tell() {
        switch ask?.kind {
        case .gap: place(nil)
        case .extra: strike(nil)
        case .order: build(nil)
        default: break
        }
    }
    var goesOn: Bool { if step == .asking, case .mine = ask?.kind { false } else { true } }
    func tap(_ act: String) {
        switch act {
        case "tell": tell()
        case "why": if let r = rule { desk.say([LearnPart(r.note)]) }
        default: break
        }
    }
    func rest() { LearnVoice.stop(); finish() }
    /// Whatever was still moving is where it belongs.
    private func finish() {
        work?.cancel()
        guard step == .judged else { return }
        if case .gap(let g)? = ask?.kind, how == .wrong { put = g.places.first }
        if case .extra? = ask?.kind { isOut = true }
    }

    func board(_ place: LearnPlace) -> AnyView { AnyView(LearnByHandBoard(it: self).id(at).transition(.opacity)) }
}

/// Words one after another, every line of them in the middle.
private struct LearnLines: Layout {
    let gap: CGFloat

    private func lines(_ width: CGFloat, _ views: Subviews) -> [(at: Range<Int>, size: CGSize)] {
        var out: [(at: Range<Int>, size: CGSize)] = [], from = 0, w: CGFloat = 0, h: CGFloat = 0
        for (i, v) in views.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            if i > from, w + gap + s.width > width + 0.5 { out.append((from..<i, CGSize(width: w, height: h))); from = i; w = 0; h = 0 }
            w += (i > from ? gap : 0) + s.width; h = max(h, s.height)
        }
        if from < views.count { out.append((from..<views.count, CGSize(width: w, height: h))) }
        return out
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let all = lines(proposal.width ?? 320, subviews)
        return CGSize(width: all.map(\.size.width).max() ?? 0, height: all.reduce(0) { $0 + $1.size.height } + gap * CGFloat(max(0, all.count - 1)))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for l in lines(bounds.width, subviews) {
            var x = bounds.minX + (bounds.width - l.size.width) / 2
            for i in l.at {
                let s = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (l.size.height - s.height) / 2), proposal: .unspecified)
                x += s.width + gap
            }
            y += l.size.height + gap
        }
    }
}

private struct LearnByHandBoard: View {
    let it: LearnByHand
    @State private var drag: CGSize?
    @State private var near: Int?
    @Environment(\.learnSpots) private var spots
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var tiles
    private var desk: LearnDesk { .shared }
    private var isAsking: Bool { it.step == .asking }

    var body: some View {
        VStack(spacing: Theme.Space.xl) {
            Spacer(minLength: 0)
            sentence
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .contextMenu { menu }
            if let m = it.sentence?.meaning, !m.isEmpty, !isBuilding {
                Text(m).font(LearnLook.words(18)).foregroundStyle(Theme.Palette.textSecondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            hand
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    /// While it's built, what it means is what she says.
    private var isBuilding: Bool { if isAsking, case .order = it.ask?.kind { true } else { false } }

    /// Who wrote it.
    @ViewBuilder private var menu: some View {
        if let x = it.sentence?.source {
            let who = Array(Set([x.by, x.meaningBy])).filter { !$0.isEmpty }.sorted().joined(separator: ", ")
            if let u = x.link { Link(destination: u) { Label("Tatoeba: " + who, systemImage: "person") } } else { Text("Tatoeba: " + who) }
        }
    }

    private func size(_ words: [String]) -> CGFloat {
        let n = words.reduce(0) { $0 + $1.count }
        return n > 22 ? 24 : n > 15 ? 30 : n > 10 ? 36 : 42
    }
    private func glyphs(_ t: String, _ z: CGFloat) -> some View { Text(t).font(LearnLook.letters(z, desk.pack)).foregroundStyle(Theme.Palette.text).lineLimit(1).fixedSize() }

    @ViewBuilder private var sentence: some View {
        switch it.ask?.kind {
        case .gap(let g): gap(g)
        case .extra(let e): extra(e)
        case .order(let o): order(o)
        case .mine(let m):
            if let r = it.repair { LearnFix(repair: r) } else {
                Text(m.text).font(LearnLook.letters(size([m.text]), desk.pack)).foregroundStyle(Theme.Palette.text).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .learnSpot("sentence")
            }
        case nil: EmptyView()
        }
    }

    // MARK: put it in

    private func gap(_ g: DrillGap) -> some View {
        let z = size(g.words + [g.word])
        return LearnLines(gap: 0) {
            ForEach(0..<(g.words.count + 1), id: \.self) { i in
                HStack(spacing: 0) {
                    if let p = it.put {
                        if p == i { glyphs(g.word, z).matchedGeometryEffect(id: "word", in: tiles).learnSpot("put").padding(.horizontal, 2) }
                    } else { slot(i, g, z) }
                    if g.words.indices.contains(i) { glyphs(g.words[i], z).padding(.horizontal, it.put == nil ? 0 : 1) } else { glyphs(g.sentence.end, z) }
                }
                .frame(minHeight: max(56, z * 1.5))
            }
        }
        .onTapGesture { if !isAsking, let t = it.sentence?.text { desk.speak(t) } }
    }
    private func slot(_ i: Int, _ g: DrillGap, _ z: CGFloat) -> some View {
        Button { it.place(i) } label: {
            Capsule().fill(near == i ? AnyShapeStyle(LearnLook.hers(desk.pack)) : AnyShapeStyle(Theme.Palette.text.opacity(0.16)))
                .frame(width: near == i ? 8 : 5, height: z)
                .frame(width: 44, height: max(56, z * 1.5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .learnSpot("slot-\(i)")
        .accessibilityLabel(g.words.indices.contains(i) ? "Before \(g.words[i])" : "At the end")
    }
    private func nearest(_ p: CGPoint, _ n: Int) -> Int? {
        var best: Int?, least: CGFloat = 70
        for i in 0..<n {
            guard let f = spots?.frames["slot-\(i)"] else { continue }
            let far = hypot(f.midX - p.x, (f.midY - p.y) * 1.3)
            if far < least { best = i; least = far }
        }
        return best
    }

    // MARK: one too many

    private func extra(_ e: DrillExtra) -> some View {
        let z = size(e.words)
        return LearnLines(gap: 0) {
            ForEach(Array(e.words.enumerated()), id: \.offset) { i, w in
                if !(it.isOut && i == e.extra) {
                    HStack(spacing: 0) {
                        Button { it.strike(i) } label: {
                            glyphs(w, z).learnSpot("word-\(i)")
                                .padding(.horizontal, isAsking ? 7 : 1)
                                .frame(minWidth: isAsking ? 44 : 0, minHeight: max(50, z * 1.35))
                                .background(LearnLook.button.opacity(isAsking ? 1 : 0), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .padding(isAsking ? 3 : 0)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.press)
                        .disabled(!isAsking)
                        if i == e.words.count - 1 { glyphs(e.sentence.end, z) }
                    }
                    .transition(.opacity)
                }
            }
            if it.isOut, e.extra == e.words.count - 1 { glyphs(e.sentence.end, z) }
        }
    }

    // MARK: build it

    @ViewBuilder private func order(_ o: DrillOrder) -> some View {
        if let r = it.repair { LearnFix(repair: r) } else {
            let z = size(o.tiles)
            LearnLines(gap: isAsking ? 6 : 0) {
                ForEach(it.up, id: \.self) { i in tile(i, o, z, isUp: true) }
                if !isAsking { glyphs(o.sentence.end, z) }
            }
            .frame(minHeight: max(58, z * 1.5))
            .learnSpot("sentence")
            .onTapGesture { if !isAsking, let t = it.sentence?.text { desk.speak(t) } }
        }
    }
    private func tile(_ i: Int, _ o: DrillOrder, _ z: CGFloat, isUp: Bool) -> some View {
        Button { it.lift(i) } label: {
            glyphs(o.tiles[i], z)
                .padding(.horizontal, isAsking ? 9 : 1)
                .frame(minWidth: isAsking ? 48 : 0, minHeight: max(52, z * 1.35))
                .background(LearnLook.button.opacity(isAsking ? 1 : 0), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .disabled(!isAsking)
        .matchedGeometryEffect(id: i, in: tiles)
        .accessibilityHint(isUp && isAsking ? "Takes it out" : "")
    }

    // MARK: what's in the hand

    @ViewBuilder private var hand: some View {
        switch it.ask?.kind {
        case .gap(let g) where it.put == nil:
            glyphs(g.word, 46)
                .matchedGeometryEffect(id: "word", in: tiles)
                .padding(.horizontal, Theme.Space.l)
                .frame(minWidth: 76, minHeight: 76)
                .background(LearnLook.button, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .offset(drag ?? .zero)
                .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(LearnSpots.space))
                    .onChanged { v in
                        drag = v.translation
                        // just above the finger, where the word is to be seen
                        let n = nearest(CGPoint(x: v.location.x, y: v.location.y - 22), g.words.count + 1)
                        if n != near { near = n; if n != nil { Feel.tick() } }
                    }
                    .onEnded { _ in
                        let n = near
                        near = nil
                        if let n { it.place(n); drag = nil } else { withAnimation(still ? nil : Theme.Motion.pop) { drag = nil } }
                    })
                .onTapGesture { desk.speak(g.word) }
                .accessibilityAddTraits(.isButton)
        case .order(let o) where isAsking:
            let z = size(o.tiles)
            LearnLines(gap: 6) { ForEach(o.tiles.indices.filter { !it.up.contains($0) }, id: \.self) { i in tile(i, o, z, isUp: false) } }
                .frame(minHeight: max(58, z * 1.5))
        case .mine where isAsking:
            HStack(spacing: Theme.Space.m) {
                Button("Right") { it.says(true) }.buttonStyle(.wideQuiet)
                Button("Wrong") { it.says(false) }.buttonStyle(.wideQuiet)
            }
            .frame(maxWidth: 380)
        default: EmptyView()
        }
    }
}
