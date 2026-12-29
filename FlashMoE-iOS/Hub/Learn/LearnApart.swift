/*
 * LearnApart.swift — a character taken apart on the Learn page. Shut it's one character; the hinge itself pulls it apart, and on
 * the open phone its pieces stand left and right of the fold, with what each one says and other characters they know with the
 * same piece. "Pull it apart" and a drag do the same without the hinge. The three exercises with pieces end in it: which
 * one is missing, what it has to do with, what sounds like this and means that. What a piece says comes from the files
 * (HubKit's DrillPieces); where nobody knows whose the strokes are, the pieces are letters.
 */

import HubKit
import Observation
import SwiftUI
import UIKit

@MainActor @Observable
final class LearnApart: LearnExercise {
    enum Step { case asking, judged, shown }
    /// Another character with the same piece, and which strokes that piece has in it.
    struct Kin: Identifiable, Sendable {
        let text: String, reading: String, meaning: String
        let character: StrokeCharacter?, bright: Set<Int>
        var id: String { text }
    }
    /// What goes to one side of the fold.
    struct Side: Sendable { let pieces: [DrillApart.Piece], strokes: [Stroke], kin: [Kin] }
    struct Made: Sendable {
        let apart: DrillApart, character: StrokeCharacter?, sides: [Side], parting: LearnParting
        /// Whose every stroke is, is known.
        let isDrawn: Bool
        /// Which side is missing in the exercise about that.
        var missing: Int?
    }

    @ObservationIgnored private unowned let desk: LearnDesk
    @ObservationIgnored private let pieces: DrillPieces
    private(set) var round: LearnRound
    let tasks: [LanguageTask]
    private(set) var at = 0
    private(set) var step = Step.asking
    private(set) var picked: String?
    private(set) var made: Made?
    /// How far it's pulled apart without the hinge, and how the phone is bent.
    var pulled = 0.0
    private(set) var bend: Double?
    @ObservationIgnored private var isWide = false
    @ObservationIgnored private var touched = false
    @ObservationIgnored private var seen = 0
    @ObservationIgnored private var since = Date()
    @ObservationIgnored private var work: Task<Void, Never>?
    static let id = "apart"

    init?(_ desk: LearnDesk, _ round: LearnRound) {
        guard let s = desk.study, let p = desk.shelf.drills?.pieces else { return nil }
        let all = round.step.activity == Self.id ? round.step.items.map { LanguageTask(Self.id, $0, ask: "", answer: $0.text) } : s.tasks(round.step)
        guard !all.isEmpty else { return nil }
        self.desk = desk; self.round = round; pieces = p; tasks = all
    }
    /// The characters of a word that come apart.
    static func step(_ w: LanguageWord, _ s: LanguageStudy, _ shelf: LearnShelf) -> LanguageStep? {
        guard let p = shelf.drills?.pieces, w.text.count < 5 else { return nil }
        let all = w.text.map(String.init).filter { p.apart($0, s) != nil }.map { LanguageItem(.character, $0) }
        return all.isEmpty ? nil : LanguageStep(id, all)
    }

    private var isOnly: Bool { round.step.activity == Self.id }
    var task: LanguageTask? { tasks.indices.contains(at) ? tasks[at] : nil }
    var spans: Bool { step == .shown && made != nil }
    var screen: LanguageScreen {
        LanguageScreen(step: isOnly ? nil : round.step, task: isOnly ? nil : task, focus: step == .asking ? "" : task?.item.text ?? "", said: picked ?? "", how: step == .asking || isOnly ? nil : picked == task?.answer ? .right : .wrong,
                       detail: step == .asking ? [] : made?.apart.pieces.map { "\($0.text) \($0.reading): \($0.gloss)" } ?? [])
    }

    func begin() {
        guard let i = isOnly ? (seen < tasks.count ? seen : nil) : round.next(tasks) else { desk.finished(self); return }
        seen = i + 1
        work?.cancel()
        withAnimation(Theme.Motion.page) { at = i; step = isOnly ? .shown : .asking; made = nil; pulled = 0 }
        picked = nil; touched = false; since = Date()
        let t = tasks[i], tell = LearnPart("Tell me", .act("tell"))
        switch t.activity {
        case "missingpiece": desk.say([LearnPart("Which piece is missing? "), tell])
        case "aboutwhat": desk.say([LearnPart("Which has to do with \(t.ask)? "), tell])
        case "soundandmeaning":
            let two = t.ask.components(separatedBy: " + ")
            desk.say([LearnPart(two.count == 2 ? "It sounds like \(two[0]) and has to do with \(two[1]). " : t.ask + " "), tell])
        default: break
        }
        guard let s = desk.study else { return }
        let p = pieces, book = desk.shelf.strokes, asksPiece = t.activity == "missingpiece"
        work = Task {
            let m = await Task.detached(priority: .userInitiated) { () -> Made? in
                var m = Self.make(t.item.text, s, p, book)
                if asksPiece { m?.missing = p.missing(t.item.text, s)?.missing }
                return m
            }.value
            guard !Task.isCancelled else { return }
            withAnimation(Theme.Motion.page) { made = m }
            if step == .shown { told("") }
        }
    }

    nonisolated private static func make(_ x: String, _ s: LanguageStudy, _ p: DrillPieces, _ book: StrokeBook?) -> Made? {
        guard let a = p.apart(x, s), !a.left.isEmpty, !a.right.isEmpty, let c = x.first else { return nil }
        let drawn = book?[c], all = a.pieces.flatMap(\.strokes)
        let isDrawn = drawn.map { d in Set(all) == Set(d.strokes.indices) && a.pieces.allSatisfy { !$0.strokes.isEmpty } } ?? false
        func kin(_ y: String, _ piece: String) -> Kin? {
            guard let o = p.apart(y, s), let c = y.first else { return nil }
            let k = book?[c], ix = o.pieces.first { $0.text == piece }?.strokes ?? []
            return Kin(text: y, reading: o.reading, meaning: o.meaning, character: ix.isEmpty ? nil : k, bright: Set(ix))
        }
        func side(_ ix: [Int]) -> Side {
            let own = ix.filter { a.pieces.indices.contains($0) }.map { a.pieces[$0] }
            var with: [Kin] = []
            for q in own { for y in q.others where with.count < 2 && !with.contains(where: { $0.text == y }) { if let k = kin(y, q.text) { with.append(k) } } }
            return Side(pieces: own, strokes: isDrawn ? own.flatMap(\.strokes).sorted().compactMap { i in drawn.map { $0.strokes[i] } } : [], kin: with)
        }
        let l = side(a.left), r = side(a.right)
        let parting = isDrawn ? LearnParting(.init(l.strokes), .init(r.strokes)) : LearnParting(.init(0, 0.19, 0.62, 0.81), .init(0.38, 0.19, 1, 0.81))
        return Made(apart: a, character: drawn, sides: [l, r], parting: parting, isDrawn: isDrawn)
    }

    // MARK: an answer

    /// Nil: they'd like to be told.
    func pick(_ c: String?) {
        guard step == .asking, let t = task else { return }
        let isRight = c == t.answer
        picked = c
        round.take(LanguageResult(t.activity, t.item, t.side, isRight ? .right : .wrong, said: c, want: t.answer, seconds: Date().timeIntervalSince(since)))
        desk.took(self)
        if isRight { Feel.done() } else { Feel.stop() }
        withAnimation(Theme.Motion.quick) { step = .judged }
        if !isRight, let c { desk.goes(to: .strike("choice-\(c)"), then: .ring("choice-\(t.answer)")) } else { desk.goes(to: .ring("choice-\(t.answer)")) }
        let before = work, wait = isRight ? 1100 : 2000
        work = Task {
            await before?.value
            try? await Task.sleep(for: .milliseconds(wait))
            if !Task.isCancelled, step == .judged { show() }
        }
    }
    private func show() {
        withAnimation(Theme.Motion.page) { step = .shown }
        told(picked == task?.answer ? "Right. " : "")
    }

    // MARK: apart

    private var isApart: Bool { isWide || pulled > 0.5 || bend.map { LearnParting.shut($0) > 0.5 } ?? false }
    private func told(_ first: String, aloud: Bool = true) {
        guard let t = task else { return }
        let a = made?.apart, w = desk.study?.words.entries(t.item.text).first
        let reading = a?.reading ?? w?.reading ?? "", meaning = a?.meaning ?? w?.meaning ?? ""
        let line = first + t.item.text + (reading.isEmpty ? "" : " " + reading) + (meaning.isEmpty ? "" : ", " + meaning) + ". "
        desk.say([LearnPart(line)] + (made == nil || isApart ? [] : [LearnPart("Pull it apart", .act("pull"))]))
        if aloud { desk.speak(t.item.text) }
        if isWide, made != nil { desk.goes(to: .under("side-0")) }
    }
    /// What she says fits what's to be seen: there's nothing to pull once it's apart.
    private func again() { if step == .shown, !touched, made != nil, desk.line.contains(where: { $0.link == LearnPart.Link.act("pull") }) == isApart { told("", aloud: false) } }

    func pull(_ to: Double) {
        guard step == .shown else { return }
        Feel.tick()
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : Theme.Motion.page) { pulled = to }
        if to == 0 { touched = false }
        again()
    }
    func bends(_ h: Hinge) { bend = h.isPartly ? h.degrees : nil; if !isWide { again() } }
    func stands(wide: Bool) {
        guard isWide != wide else { return }
        isWide = wide; touched = false
        if !wide { pulled = 0 }
        again()
    }

    func touch(_ side: Int, _ i: Int) {
        guard let m = made, m.sides.indices.contains(side), m.sides[side].pieces.indices.contains(i) else { return }
        let p = m.sides[side].pieces[i]
        var line = p.text + (p.reading.isEmpty ? "" : " " + p.reading) + (p.gloss.isEmpty ? "" : ", " + p.gloss) + "."
        if p.role == .sound, let n = p.sound { line += n.isAlike ? " It lends its sound." : n == .rhymes ? " It rhymes with it." : "" }
        touched = true
        Feel.tick()
        if !p.reading.isEmpty { desk.speak(p.text) }
        desk.say([LearnPart(line)]); desk.goes(to: .under("side-\(side)"))
    }
    func touch(_ k: Kin) {
        touched = true
        Feel.tick()
        desk.speak(k.text)
        desk.say([LearnPart(k.text + (k.reading.isEmpty ? "" : " " + k.reading) + (k.meaning.isEmpty ? "" : ", " + k.meaning) + ".")]); desk.goes(to: .under("kin-\(k.text)"))
    }

    func goOn() { switch step { case .asking: pick(nil); case .judged: work?.cancel(); show(); case .shown: begin() } }
    func tap(_ act: String) { if act == "tell" { pick(nil) } else if act == "pull" { pull(1) } }
    func rest() { LearnVoice.stop(); if step == .judged { work?.cancel(); step = .shown } }
    func wake() { if step == .shown, isWide { desk.goes(to: .under("side-0")) } }

    func board(_ place: LearnPlace) -> AnyView { AnyView(LearnApartBoard(it: self, place: place)) }
    func both(_ span: LearnSpan) -> AnyView { AnyView(LearnApartStage(it: self, room: .open(span)).id(at)) }
}

// MARK: - where it stands

/// The folded phone's board or the open phone's two pages.
private struct LearnApartRoom: Equatable {
    var isOpen = false
    /// Folded: how large the character stands there.
    var side = 0.0, top = 6.0
    var size = CGSize.zero
    /// Open: the fold, the middles of the pages, and what a piece may take.
    var left = 0.0, right = 0.0, pages = (left: 0.0, right: 0.0)
    var y = 0.0, most = CGSize.zero
    var labels = 0.0, kin = 0.0, letters: CGFloat = 78

    static func == (a: LearnApartRoom, b: LearnApartRoom) -> Bool { a.isOpen == b.isOpen && a.side == b.side && a.size == b.size && a.left == b.left && a.right == b.right && a.y == b.y && a.kin == b.kin }

    static func shut(_ size: CGSize) -> LearnApartRoom {
        var r = LearnApartRoom()
        r.size = size
        r.side = max(120, min(356, Double(size.width) - 36, Double(size.height) - 78 - 34))
        r.kin = min(Double(size.height) - 46, r.top + r.side + 24 + 39)
        return r
    }
    static func open(_ s: LearnSpan) -> LearnApartRoom {
        var r = LearnApartRoom()
        r.isOpen = true; r.size = s.size; r.letters = 72
        r.left = Double(s.left); r.right = Double(s.right)
        r.pages = (Double(s.left) / 2, Double(s.right + s.size.width) / 2)
        let bottom = Double(s.size.height - max(s.talk, 60)) - 6, top = Double(s.edge) + 34
        r.kin = bottom - 38; r.labels = r.kin - 38 - 32
        let high = max(60, min(286, r.labels - 26 - top))
        r.y = top + high / 2; r.most = CGSize(width: min(330, 2 * r.pages.left - 48), height: high)
        return r
    }

    func place(_ p: LearnParting, _ isRight: Bool, _ q: Double) -> LearnParting.Place {
        isOpen ? p.open(isRight, q, fold: left...max(left, right), pages: pages, y: y, small: 277, room: most) : p.shut(isRight, q, width: Double(size.width), side: side, top: top)
    }
}

// MARK: - the character, or its pieces

private struct LearnApartStage: View {
    let it: LearnApart
    let room: LearnApartRoom
    /// How far it was apart when a finger took hold of it.
    @State private var from: Double?
    @Environment(\.accessibilityReduceMotion) private var still
    private var desk: LearnDesk { .shared }

    private var q: Double {
        if room.isOpen { return it.bend.map { LearnParting.open($0) } ?? 1 }
        return max(it.pulled, it.bend.map { LearnParting.shut($0) } ?? 0)
    }

    var body: some View {
        if let m = it.made {
            let q = q, isApart = q > 0.4
            ZStack(alignment: .topLeading) {
                if m.isDrawn {
                    ForEach(0..<2, id: \.self) { i in
                        LearnHalf(strokes: m.sides[i].strokes, parting: m.parting, isRight: i == 1, room: room, q: q).fill(Theme.Palette.text)
                    }
                    .allowsHitTesting(false).accessibilityHidden(true)
                } else { letters(m, q) }
                if !room.isOpen {
                    Color.clear.contentShape(Rectangle())
                        .frame(width: room.size.width, height: CGFloat(room.top + room.side))
                        .onTapGesture { desk.speak(m.apart.text) }
                        .gesture(drag)
                        .accessibilityElement()
                        .accessibilityLabel("\(m.apart.text), \(m.apart.meaning)")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction(named: isApart ? "Put it together" : "Pull it apart") { it.pull(isApart ? 0 : 1) }
                }
                ForEach(0..<2, id: \.self) { i in side(m, i, q, isApart) }
                kin(m)
            }
            .frame(width: room.size.width, height: room.size.height, alignment: .topLeading)
            .onHinge { it.bends($0) }
            .onAppear { it.stands(wide: room.isOpen) }
            .onChange(of: room.isOpen) { _, wide in it.stands(wide: wide) }
            .transition(.opacity)
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { v in
                let start = from ?? it.pulled, way = v.startLocation.x < room.size.width / 2 ? -v.translation.width : v.translation.width
                if from == nil { from = start; Feel.ready() }
                it.pulled = max(0, min(1, start + Double(way) / 130))
            }
            .onEnded { v in
                let way = v.startLocation.x < room.size.width / 2 ? -v.predictedEndTranslation.width : v.predictedEndTranslation.width
                let end = (from ?? 0) + Double(way) / 130
                from = nil
                it.pull(end > 0.5 ? 1 : 0)
            }
    }

    /// Nobody knows which strokes are whose: the character, then its pieces as they're printed.
    @ViewBuilder private func letters(_ m: LearnApart.Made, _ q: Double) -> some View {
        Group {
            if !room.isOpen {
                Text(m.apart.text).font(LearnLook.letters(CGFloat(room.side) * 0.94, desk.pack)).foregroundStyle(Theme.Palette.text).fixedSize()
                    .position(x: room.size.width / 2, y: CGFloat(room.top + room.side / 2))
                    .opacity(max(0, 1 - q * 3))
            }
            ForEach(0..<2, id: \.self) { i in
                let p = room.place(m.parting, i == 1, q), t = m.sides[i].pieces.map(\.text).joined(), large: CGFloat = 200
                Text(t).font(LearnLook.letters(large, desk.pack)).foregroundStyle(Theme.Palette.text).fixedSize()
                    .scaleEffect(CGFloat(p.side) * 0.62 / large / CGFloat(max(1, t.count)))
                    .position(x: CGFloat(p.x), y: CGFloat(p.y))
                    .opacity(room.isOpen ? 1 : min(1, q * 3))
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// A piece to tap, and on the open phone what it says under it.
    @ViewBuilder private func side(_ m: LearnApart.Made, _ i: Int, _ q: Double, _ isApart: Bool) -> some View {
        let p = room.place(m.parting, i == 1, room.isOpen ? q : isApart ? 1 : 0), h = i == 1 ? m.parting.right : m.parting.left, s = m.sides[i]
        let w = max(room.isOpen ? 120 : 60, CGFloat((h.x1 - h.x0) * p.side)), high = max(60, CGFloat((h.y1 - h.y0) * p.side))
        if isApart {
            Button { it.touch(i, 0) } label: { Color.clear.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .frame(width: w, height: high)
                .position(x: CGFloat(p.x), y: CGFloat(p.y))
                .accessibilityLabel(s.pieces.first.map(Self.told) ?? "")
        }
        if room.isOpen {
            HStack(spacing: Theme.Space.xxl) {
                ForEach(Array(s.pieces.enumerated()), id: \.offset) { k, piece in
                    Button { it.touch(i, k) } label: {
                        Text(Self.says(piece)).font(.system(size: s.pieces.count > 1 ? 26 : 34, weight: .light)).foregroundStyle(Theme.Palette.text).lineLimit(1).minimumScaleFactor(0.5)
                            .modifier(MaybeSpot(id: k == 0 ? "side-\(i)" : nil))
                            .frame(minWidth: 44, minHeight: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel(Self.told(piece))
                }
            }
            .frame(width: room.most.width + 30)
            .position(x: CGFloat(i == 1 ? room.pages.right : room.pages.left), y: CGFloat(room.labels))
            .opacity(LearnParting.shut((q - 0.5) * 2 * 88))
        } else {
            Color.clear.frame(width: w, height: 4).learnSpot("side-\(i)").allowsHitTesting(false)
                .position(x: CGFloat(p.x), y: CGFloat(p.y) + high / 2 + 4)
        }
    }
    /// What it's there for: what it means, or how it sounds.
    private static func says(_ p: DrillApart.Piece) -> String { p.role == .sound && !p.reading.isEmpty ? p.reading : !p.gloss.isEmpty ? p.gloss : p.reading.isEmpty ? p.text : p.reading }
    private static func told(_ p: DrillApart.Piece) -> String { p.gloss.isEmpty ? p.text : "\(p.text), \(p.gloss)" }

    @ViewBuilder private func kin(_ m: LearnApart.Made) -> some View {
        if room.isOpen {
            ForEach(0..<2, id: \.self) { i in
                HStack(spacing: 44) { ForEach(m.sides[i].kin) { one($0) } }
                    .position(x: CGFloat(i == 1 ? room.pages.right : room.pages.left), y: CGFloat(room.kin))
                    .opacity(LearnParting.shut((q - 0.5) * 2 * 88))
            }
        } else {
            let l = m.sides[0].kin, r = m.sides[1].kin
            HStack(spacing: 0) {
                ForEach(l.prefix(r.isEmpty ? 3 : 2)) { one($0).frame(maxWidth: .infinity) }
                ForEach(r.prefix(l.count > 1 ? 1 : 2).filter { k in !l.contains { $0.text == k.text } }) { one($0).frame(maxWidth: .infinity) }
            }
            .frame(width: min(room.size.width - 36, CGFloat(room.side) + 40))
            .position(x: room.size.width / 2, y: CGFloat(room.kin))
        }
    }

    private func one(_ k: LearnApart.Kin) -> some View {
        let ink = Theme.Palette.text, z = room.letters, bright = k.bright
        return Button { it.touch(k) } label: {
            Group {
                if let c = k.character {
                    Canvas { x, size in
                        for (i, s) in c.strokes.enumerated() {
                            x.fill(LearnHalf.path(s) { CGPoint(x: $0.x * Double(size.width), y: $0.y * Double(size.height)) }, with: .color(ink.opacity(bright.contains(i) ? 1 : 0.36)))
                        }
                    }
                } else { Text(k.text).font(LearnLook.letters(z * 0.92, desk.pack)).foregroundStyle(ink).fixedSize() }
            }
            .frame(width: z, height: z)
            .learnSpot("kin-\(k.text)")
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityLabel("\(k.text), \(k.meaning)")
    }
}

/// The strokes of one side, wherever they are between together and apart.
private struct LearnHalf: Shape {
    let strokes: [Stroke]
    let parting: LearnParting
    let isRight: Bool
    let room: LearnApartRoom
    var q: Double
    var animatableData: Double { get { q } set { q = newValue } }

    func path(in rect: CGRect) -> Path {
        let place = room.place(parting, isRight, q), half = isRight ? parting.right : parting.left
        var p = Path()
        for s in strokes { p.addPath(Self.path(s) { LearnParting.at($0, of: half, place) }) }
        return p
    }

    static func path(_ s: Stroke, _ at: (StrokePoint) -> CGPoint) -> Path {
        var out = Path()
        for o in s.outline {
            switch o {
            case .move(let p): out.move(to: at(p))
            case .line(let p): out.addLine(to: at(p))
            case .quad(let p, let c): out.addQuadCurve(to: at(p), control: at(c))
            case .curve(let p, let a, let b): out.addCurve(to: at(p), control1: at(a), control2: at(b))
            case .close: out.closeSubpath()
            }
        }
        return out
    }
}

// MARK: - the questions

private struct LearnApartBoard: View {
    let it: LearnApart
    let place: LearnPlace
    private var desk: LearnDesk { .shared }

    var body: some View {
        ZStack {
            if it.step == .shown {
                if it.made != nil { GeometryReader { g in LearnApartStage(it: it, room: .shut(g.size)) } } else { LearnGlyphs(text: it.task?.item.text ?? "", place: LearnPlace(), most: 290) }
            } else if let t = it.task {
                if t.activity == "missingpiece" { missing(t) } else {
                    VStack {
                        Spacer(minLength: 0)
                        LearnGlyphChoices(all: t.choices, columns: 2, size: 84, right: it.step == .asking ? nil : t.answer, picked: it.picked) { it.pick($0) }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id("\(it.at) \(it.step == .shown)")
        .transition(.opacity)
        .onAppear { it.stands(wide: place.isWide) }
        .onChange(of: place.isWide) { _, wide in it.stands(wide: wide) }
    }

    private func missing(_ t: LanguageTask) -> some View {
        VStack(spacing: Theme.Space.l) {
            GeometryReader { g in
                if let m = it.made, let i = m.missing {
                    gap(m, i, max(100, min(300, g.size.width - 60, g.size.height)))
                        .frame(width: g.size.width, height: g.size.height)
                }
            }
            if let a = it.made?.apart { LearnMeaning(reading: a.reading, meaning: a.meaning) }
            LearnGlyphChoices(all: t.choices, columns: 4, size: 38, right: it.step == .asking ? nil : t.answer, picked: it.picked) { it.pick($0) }
        }
        .padding(.vertical, Theme.Space.s)
    }

    /// The character without one of its pieces, and where that one belongs.
    @ViewBuilder private func gap(_ m: LearnApart.Made, _ i: Int, _ side: CGFloat) -> some View {
        let ink = Theme.Palette.text, red = LearnLook.hers(desk.pack), isThere = it.step != .asking, h = i == 1 ? m.parting.right : m.parting.left
        let box = CGRect(x: CGFloat(h.x0) * side, y: CGFloat(h.y0) * side, width: CGFloat(h.x1 - h.x0) * side, height: CGFloat(h.y1 - h.y0) * side)
        Group {
            if m.isDrawn {
                ZStack(alignment: .topLeading) {
                    if !isThere { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(LearnLook.button).frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY) }
                    Canvas { c, size in
                        for (k, s) in m.sides.enumerated() where k != i || isThere {
                            for x in s.strokes { c.fill(LearnHalf.path(x) { CGPoint(x: $0.x * Double(size.width), y: $0.y * Double(size.height)) }, with: .color(k == i ? red : ink)) }
                        }
                    }
                }
            } else {
                HStack(spacing: Theme.Space.l) {
                    ForEach(0..<2, id: \.self) { k in
                        ZStack {
                            if k == i, !isThere { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(LearnLook.button) } else {
                                Text(m.sides[k].pieces.map(\.text).joined()).font(LearnLook.letters(side * 0.44, desk.pack)).foregroundStyle(k == i ? red : ink).lineLimit(1).minimumScaleFactor(0.5)
                            }
                        }
                        .frame(width: side * 0.46, height: side * 0.52)
                    }
                }
            }
        }
        .frame(width: side, height: side)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isThere ? m.apart.text : "\(m.sides[1 - i].pieces.map(\.text).joined()) and a missing piece")
    }
}

/// Characters or pieces to choose from.
private struct LearnGlyphChoices: View {
    let all: [String]
    let columns: Int
    let size: CGFloat
    var right: String?
    var picked: String?
    let pick: (String) -> Void
    private var desk: LearnDesk { .shared }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.Space.m), count: columns), spacing: Theme.Space.m) {
            ForEach(all, id: \.self) { c in
                Button { pick(c) } label: {
                    Text(c).font(LearnLook.letters(size, desk.pack)).foregroundStyle(Theme.Palette.text).lineLimit(1).minimumScaleFactor(0.6)
                        .learnSpot("choice-\(c)")
                        .frame(maxWidth: .infinity, minHeight: max(62, size * 1.5))
                        .background(LearnLook.button, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                        .opacity(right == nil || c == right || c == picked ? 1 : 0.35)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .disabled(right != nil)
                .accessibilityValue(right == nil ? "" : c == right ? "Right" : c == picked ? "Wrong" : "")
            }
        }
        .padding(.horizontal, Theme.Space.l)
    }
}
