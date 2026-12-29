/*
 * LearnWriting.swift — characters under a finger on the Learn page. They're drawn from their strokes (StrokeBook), so any of
 * them can be missing: the dots of 雨, of which the teacher is one, or all of them, to be written in their order. A stroke
 * that's wrong is named, and she shows the right one.
 */

import HubKit
import Observation
import SwiftUI

@MainActor @Observable
final class LearnWriting: LearnExercise {
    enum Step { case drawing, done }
    @ObservationIgnored private unowned let desk: LearnDesk
    private(set) var round: LearnRound
    let tasks: [LanguageTask]
    private(set) var at = 0
    private(set) var step = Step.drawing
    private(set) var character: StrokeCharacter?
    /// A few strokes are missing, or it's written from the beginning.
    private(set) var gap: StrokeGap?
    private(set) var pen: StrokeWriting?
    /// The stroke she is just now.
    private(set) var hers: Int?
    /// The word it's written for: 雨伞 for 伞.
    private(set) var word: LanguageWord?
    /// 雨 is there: it rains.
    private(set) var rains = false
    @ObservationIgnored private var since = Date()
    @ObservationIgnored private let book: StrokeBook
    /// The very first thing anybody sees of her.
    @ObservationIgnored private let isHello: Bool

    convenience init?(_ desk: LearnDesk, _ round: LearnRound) { self.init(desk, round, isHello: false) }
    private init?(_ desk: LearnDesk, _ round: LearnRound, isHello: Bool) {
        guard let s = desk.study, let book = desk.shelf.strokes else { return nil }
        let all = s.tasks(round.step).filter { $0.item.text.first.map { book.has($0) } ?? false }
        guard !all.isEmpty else { return nil }
        self.desk = desk; self.round = round; self.book = book; self.isHello = isHello; tasks = all
    }

    /// She falls into the character she's a stroke of.
    static func hello(_ desk: LearnDesk) -> LearnWriting? {
        guard !LearnLook.isTilde(desk.pack), desk.pack?.short == "zh" else { return nil }
        return LearnWriting(desk, LearnRound(LanguageStep("trace", [LanguageItem(.character, "雨")])), isHello: true)
    }

    var task: LanguageTask? { tasks.indices.contains(at) ? tasks[at] : nil }
    var isTrace: Bool { round.step.activity == "trace" }
    var screen: LanguageScreen { LanguageScreen(step: round.step, task: task, focus: isTrace || step == .done ? task?.item.text ?? "" : "", how: step == .done ? round.results.last?.how : nil) }

    func begin() {
        guard let i = round.next(tasks), let c = tasks[i].item.text.first.flatMap({ book[$0] }), let s = desk.study else { desk.finished(self); return }
        at = i; step = .drawing; character = c; hers = nil; rains = false; gap = nil; pen = nil; since = Date()
        let own = String(c.character)
        // a word of two that ends with it, for it to be written beside the first; else the character itself
        let pair = isTrace ? nil : desk.kept.first { $0.item.text.count == 2 && $0.item.text.hasSuffix(own) }.flatMap { s.word($0.item) }
        word = pair ?? s.word(.word(own))
        let strict = StrokeWriting.strict(s.known(tasks[i].item, .writing))
        if isTrace {
            let g = StrokeGap(c, strict: strict)
            gap = g; hers = g.hers
            let left = g.missing.count, put = g.hers == nil ? "Put in the \(left == 1 && c.strokes.count > 1 ? c.dots.isEmpty ? "last stroke" : "dot" : "stroke")." : "Put in the other \(LearnCount.words(left))."
            let line = isHello ? "I’m \(desk.name), the red drop. This is \(own)\(word.map { ", " + $0.meaning } ?? ""). " : (word.map { $0.line + ". " } ?? "")
            desk.say([LearnPart(line + put)])
            if !isHello { desk.speak(own) }
            be(g.hers)
        } else {
            pen = StrokeWriting(c, strict: strict)
            count()
            desk.speak(word?.text)
        }
    }

    private func count() {
        guard let p = pen else { return }
        let n = p.missing.count
        desk.say([LearnPart("\(n) stroke\(n == 1 ? "" : "s"). "), LearnPart("Show me", .act("show"))])
    }

    /// She lies where a stroke belongs.
    private func be(_ i: Int?) {
        guard let i, let c = character, c.strokes.indices.contains(i) else { return }
        let s = c.strokes[i]
        desk.goes(to: .along("square", s.middle, s.width * (s.isDot ? 0.62 : 0.5)))
    }

    /// A line that was drawn, in parts of the square.
    func draw(_ line: [StrokePoint]) {
        guard step == .drawing, line.count > 1 else { return }
        if var g = gap {
            let r = g.draw(line)
            gap = g
            if r.put != nil {
                Feel.tick()
                if g.isDone { complete() }
            } else {
                Feel.stop()
                desk.say([LearnPart(r.found.words(0) + " "), LearnPart("Show me", .act("show"))])
                be(hers)
            }
        } else if var p = pen {
            let n = p.next, f = p.draw(line)
            pen = p
            if f == .right {
                Feel.tick()
                if p.isDone { complete() } else if hers != nil { hers = nil; count() }
            } else {
                Feel.stop()
                hers = n
                desk.say([LearnPart(f.words(n) + " Like this.")])
                be(n)
            }
        }
    }

    /// The next one is shown, and counts as shown.
    private func show() {
        guard step == .drawing else { return }
        Feel.tick()
        if var g = gap {
            let i = g.show()
            gap = g
            if g.isDone { complete() } else { be(i) }
        } else if var p = pen, !p.isDone {
            let i = p.next
            p.show()
            pen = p; hers = i
            if p.isDone { complete() } else { count(); be(i) }
        }
    }

    private func complete() {
        guard let t = task, let c = character else { return }
        let took = Date().timeIntervalSince(since), r = gap?.result(seconds: took) ?? pen?.result(seconds: took)
        withAnimation(Theme.Motion.quick) { step = .done; rains = c.character == "雨" }
        hers = nil
        if !isHello, let r { round.take(r); desk.took(self) }
        Feel.done()
        let clean = pen != nil && r?.how == .right
        desk.say([LearnPart((clean ? "All \(LearnCount.words(c.strokes.count)), in order. " : "") + (word.map { $0.line + "." } ?? t.item.text))])
        desk.speak(word?.text ?? t.item.text)
        desk.goes(to: .ring("square"))
    }

    func goOn() {
        if step == .drawing { show() } else if isHello { desk.greeted() } else { begin() }
    }
    func tap(_ act: String) { if act == "show" { show() } }

    /// The other half of its word, across the fold.
    func left() -> AnyView? {
        guard let w = word, w.text.count == 2, w.text.hasSuffix(character.map { String($0.character) } ?? " ") else { return nil }
        return AnyView(LearnGlyphs(text: String(w.text.prefix(1)), most: LearnGlyphs.half).accessibilityHidden(true))
    }
    func board(_ place: LearnPlace) -> AnyView { AnyView(LearnWritingBoard(it: self, place: place)) }
}

private struct LearnWritingBoard: View {
    let it: LearnWriting
    let place: LearnPlace
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        if let c = it.character {
            VStack(spacing: Theme.Space.m) {
                if !it.isTrace || it.step == .done, let w = it.word { LearnMeaning(reading: w.reading, meaning: w.meanings.prefix(3).joined(separator: ", ")) }
                GeometryReader { g in
                    let side = max(120, min(g.size.width - 48, g.size.height, place.isWide ? 400 : 320))
                    LearnSquare(it: it, character: c)
                        .frame(width: side, height: side)
                        .learnSpot("square")
                        .frame(width: g.size.width, height: g.size.height)
                }
            }
            .padding(.vertical, Theme.Space.s)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { if it.rains, !still { LearnRain().transition(.opacity) } }
            .contentShape(Rectangle())
            .onTapGesture { if it.step == .done { it.goOn() } }
            .id(it.at)
            .transition(.opacity)
        }
    }
}

/// The character's strokes, and the finger.
private struct LearnSquare: View {
    let it: LearnWriting
    let character: StrokeCharacter
    @State private var line: [CGPoint] = []
    private var desk: LearnDesk { .shared }

    private enum Look { case there, faint, gone }
    private func look(_ i: Int) -> Look {
        if it.step == .done { return .there }
        if let g = it.gap { return g.missing.contains(i) || i == it.hers ? .faint : .there }
        guard let p = it.pen else { return .gone }
        return i < p.next ? .there : i == it.hers ? .faint : .gone
    }

    var body: some View {
        // read here: what's drawn follows it
        let ink = Theme.Palette.text, red = LearnLook.hers(desk.pack), drawn = line, looks = character.strokes.indices.map(look), hasGrid = it.pen != nil && it.step != .done
        GeometryReader { g in
            let side = g.size.width
            Canvas { c, size in
                if hasGrid {
                    var lines = Path(roundedRect: CGRect(x: 1, y: 1, width: size.width - 2, height: size.height - 2), cornerRadius: 18)
                    lines.move(to: CGPoint(x: size.width / 2, y: 8)); lines.addLine(to: CGPoint(x: size.width / 2, y: size.height - 8))
                    lines.move(to: CGPoint(x: 8, y: size.height / 2)); lines.addLine(to: CGPoint(x: size.width - 8, y: size.height / 2))
                    c.stroke(lines, with: .color(red.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [5, 6]))
                }
                for (i, s) in character.strokes.enumerated() {
                    switch looks[i] {
                    case .there: c.fill(Self.path(s, size.width), with: .color(ink))
                    case .faint: c.fill(Self.path(s, size.width), with: .color(ink.opacity(0.13)))
                    case .gone: break
                    }
                }
                if let first = drawn.first {
                    var p = Path()
                    p.move(to: first)
                    for at in drawn.dropFirst() { p.addLine(to: at) }
                    c.stroke(p, with: .color(ink.opacity(0.9)), style: StrokeStyle(lineWidth: size.width * 0.055, lineCap: .round, lineJoin: .round))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in if it.step == .drawing { line.append(v.location) } }
                .onEnded { _ in
                    let all = line.map { StrokePoint(Double($0.x / side), Double($0.y / side)) }
                    line = []
                    if it.step == .done { it.goOn() } else { it.draw(all) }
                })
        }
        .accessibilityElement()
        .accessibilityLabel(it.isTrace || it.step == .done ? String(character.character) : "Write here")
        .accessibilityAction(named: "Show me") { it.tap("show") }
    }

    private static func path(_ s: Stroke, _ side: CGFloat) -> Path {
        func at(_ p: StrokePoint) -> CGPoint { CGPoint(x: CGFloat(p.x) * side, y: CGFloat(p.y) * side) }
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

/// Thin lines falling behind 雨.
private struct LearnRain: View {
    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { t in
            Canvas { c, size in
                let now = t.date.timeIntervalSinceReferenceDate
                for i in 0..<46 {
                    // each its own place, speed and length, the same every time
                    let a = Double((i * 73) % 101) / 101, b = Double((i * 37) % 53) / 53, long = 14 + 20 * b
                    let x = size.width * CGFloat(a), way = Double(size.height) + long * 2
                    let gone: Double = now * (260 + 180 * b) + a * 900
                    let y = gone.truncatingRemainder(dividingBy: way) - long
                    c.fill(Path(CGRect(x: x, y: CGFloat(y), width: 1.2, height: CGFloat(long))), with: .color(Theme.Palette.text.opacity(0.1 + 0.14 * b)))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
