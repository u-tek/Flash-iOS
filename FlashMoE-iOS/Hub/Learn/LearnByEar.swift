/*
 * LearnByEar.swift — hearing the tones on the Learn page: she says a word, and its tone is one of the curves on the board, on the
 * open phone one on each side of the fold. Whichever is tapped, both come together, she draws the right one and rings its
 * word. Each word can be heard again beside the other. What's asked, and with which curves, comes from what this learner mixes up
 * (HubKit's DrillEar).
 */

import AVFoundation
import HubKit
import Observation
import SwiftUI
import UIKit

@MainActor @Observable
final class LearnByEar: LearnExercise {
    enum Step { case asking, merging, running, shown }
    @ObservationIgnored private unowned let desk: LearnDesk
    private(set) var round: LearnRound
    let questions: [DrillTone]
    private(set) var at = 0
    private(set) var step = Step.asking
    /// The curve that's looked at beside the right one.
    private(set) var beside = 0
    @ObservationIgnored private var picked: Int?
    @ObservationIgnored private var since = Date()
    @ObservationIgnored private var work: Task<Void, Never>?
    /// Another one says the next word, where the phone has several of the same language.
    @ObservationIgnored private let voices: [AVSpeechSynthesisVoice]

    init?(_ desk: LearnDesk, _ round: LearnRound) {
        guard let s = desk.study, let sounds = desk.shelf.drills?.sounds, !sounds.isEmpty else { return nil }
        let ear = DrillEar(sounds, s), items = round.step.items
        var all: [DrillTone]
        if let d = round.kept.data(using: .utf8), let had = try? JSONDecoder().decode([LanguageItem].self, from: d) { all = had.compactMap { ear.question($0) } } else {
            all = items.compactMap { ear.question($0) }
            // what has come back or was asked for stays; else it's the tones they mix up
            if all.isEmpty || items.count > 3 && !items.contains(where: { s.learner.mark($0, .tone) != nil }) { let mixed = ear.round(max(6, min(10, items.count))); if !mixed.isEmpty { all = mixed } }
        }
        guard !all.isEmpty else { return nil }
        var round = round
        if let d = try? JSONEncoder().encode(all.map(\.word.item)) { round.kept = String(decoding: d, as: UTF8.self) }
        self.desk = desk; self.round = round; questions = all
        let first = LearnVoice.chosen(s.pack), want = s.pack.voice
        voices = (first.map { [$0] } ?? []) + LearnVoice.all(s.pack).filter { $0.language == want && $0.identifier != first?.identifier }.prefix(2)
    }

    var question: DrillTone? { questions.indices.contains(at) ? questions[at] : nil }
    var spans: Bool { true }
    var screen: LanguageScreen {
        guard let q = question else { return LanguageScreen(step: round.step) }
        let task = LanguageTask("ear", q.word.item, .tone, ask: "", say: q.say, answer: q.choices[q.right].reading, choices: q.choices.map(\.reading))
        return LanguageScreen(step: round.step, task: task, focus: step == .asking ? "" : q.word.text, said: picked.map { q.choices[$0].reading } ?? "", how: step == .asking ? nil : picked == q.right ? .right : .wrong)
    }

    func begin() {
        guard let i = questions.firstIndex(where: { q in !round.results.contains { $0.item == q.word.item } }), questions[i].choices.count > 1 else { desk.finished(self); return }
        work?.cancel()
        withAnimation(Theme.Motion.page) { at = i; step = .asking }
        picked = nil; since = Date()
        let names = questions[i].choices.compactMap { $0.word?.text }
        desk.say([LearnPart(names.count == questions[i].choices.count && names.count < 4 ? names.joined(separator: " or ") + "?" : "Which one?")])
        work = Task { try? await Task.sleep(for: .milliseconds(500)); if !Task.isCancelled { hear() } }
    }

    /// What's written over its curve.
    func name(_ c: DrillTone.Choice) -> String { c.word?.text ?? c.reading }
    private func say(_ text: String) { if let p = desk.pack { LearnVoice.say(text, p, by: voices.isEmpty ? nil : voices[DrillEar.voice(at, of: voices.count)]) } }

    /// The button: her voice, and she's where it comes from.
    func hear() {
        guard let q = question else { return }
        guard step == .asking else { if step != .merging { run(q.right) }; return }
        say(q.say)
        desk.goes(to: .at("play"), then: .line)
    }

    /// Nil: they'd like to be told.
    func pick(_ j: Int?) {
        guard step == .asking, let q = question else { return }
        let right = q.choices[q.right], isRight = j == q.right
        picked = j
        beside = isRight ? q.choices.indices.first { $0 != q.right } ?? q.right : j ?? q.choices.indices.first { $0 != q.right } ?? q.right
        round.take(q.result(j ?? -1, seconds: Date().timeIntervalSince(since)))
        desk.took(self)
        if isRight { Feel.done() } else { Feel.stop() }
        let other = q.choices[beside], line = "\(name(right)) \(LearnCurve.how(right.curves)). "
        desk.say([LearnPart(isRight ? "Right: " + line : line + "\(name(other)) \(LearnCurve.how(other.curves)).")])
        work?.cancel()
        guard !UIAccessibility.isReduceMotionEnabled else { step = .shown; run(q.right); return }
        withAnimation(.easeInOut(duration: 0.6)) { step = .merging }
        work = Task { try? await Task.sleep(for: .milliseconds(620)); if !Task.isCancelled { run(q.right) } }
    }

    /// Heard again: she goes the way the voice goes, then back around the right one.
    func run(_ j: Int) {
        guard step != .asking, let q = question, q.choices.indices.contains(j) else { return }
        work?.cancel()
        if let w = q.choices[j].word { say(w.text) }
        let lines = LearnCurve.lines(q.choices[j].curves)
        // of two syllables she's the one that makes the difference
        let k = zip(q.choices[q.right].tones, q.choices[beside].tones).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? 0
        guard !UIAccessibility.isReduceMotionEnabled, lines.indices.contains(k) else { step = .shown; desk.goes(to: .ring("ear-right")); return }
        step = .running
        desk.follows(.along("ear-all", lines[k], LearnCurveShape.wide))
        work = Task {
            try? await Task.sleep(for: .milliseconds(1250))
            guard !Task.isCancelled else { return }
            step = .shown
            desk.goes(to: .ring("ear-right"))
        }
    }

    func goOn() { if step == .asking { pick(nil) } else { begin() } }
    func tap(_ act: String) { if act == "again" { hear() } }
    func rest() { work?.cancel(); LearnVoice.stop(); if step == .merging || step == .running { step = .shown } }
    func wake() { if step != .asking { desk.goes(to: .ring("ear-right")) } }

    func board(_ place: LearnPlace) -> AnyView {
        AnyView(GeometryReader { g in LearnEarStage(it: self, room: .folded(g.size, self.question?.choices.count ?? 2)) })
    }
    func both(_ span: LearnSpan) -> AnyView { AnyView(LearnEarStage(it: self, room: .open(span, question?.choices.count ?? 2))) }
}

/// Where the curves stand, one box each, the box they share afterwards, and the button.
private struct LearnEarRoom {
    var each: [CGRect] = []
    var all = CGRect.zero
    var play = CGPoint.zero
    var button: CGFloat = 64
    var letters: CGFloat = 86

    static func folded(_ size: CGSize, _ n: Int) -> LearnEarRoom {
        let wide = max(120, size.width - 14 - 88), high = max(120, size.height - 8), gap: CGFloat = 14
        let across = n > 2 ? 2 : 1, down = 2, w = (wide - gap * CGFloat(across - 1)) / CGFloat(across), h = (high - gap) / CGFloat(down)
        let each = (0..<n).map { i in CGRect(x: 14 + CGFloat(i % across) * (w + gap), y: 4 + CGFloat(i / across) * (h + gap), width: w, height: h) }
        return LearnEarRoom(each: each, all: CGRect(x: 14, y: 4, width: wide, height: high), play: CGPoint(x: size.width - 44, y: size.height - 36))
    }
    static func open(_ s: LearnSpan, _ n: Int) -> LearnEarRoom {
        // her own place at the lower left stays free, whatever she says
        let top = s.edge + 60, bottom = s.size.height - max(s.talk, 158) - 8, gap: CGFloat = 14
        let left = CGRect(x: 32, y: top, width: s.left - 32 - 36, height: max(120, bottom - top)), right = CGRect(x: s.right + 28, y: top, width: max(120, s.size.width - s.right - 28 - 24), height: left.height)
        let half = (left.height - gap) / 2
        let each: [CGRect] = n < 3 ? [left, right] : (0..<n).map { i in
            let side = i < 2 ? left : right
            return CGRect(x: side.minX, y: side.minY + CGFloat(i % 2) * (half + gap), width: side.width, height: half)
        }
        return LearnEarRoom(each: each, all: CGRect(x: right.minX, y: s.edge + 20, width: right.width, height: max(160, s.size.height - 92 - s.edge - 20)),
                            play: CGPoint(x: right.midX, y: s.size.height - Theme.Space.m - 32), letters: 104)
    }
}

private struct LearnEarStage: View {
    let it: LearnByEar
    let room: LearnEarRoom
    private var desk: LearnDesk { .shared }
    /// What a curve keeps from the edge of its box.
    private static let inset: CGFloat = 26
    private static let names = ["First curve", "Second curve", "Third curve", "Fourth curve"]

    var body: some View {
        if let q = it.question, room.each.count >= q.choices.count {
            let isOut = it.step != .asking, red = LearnLook.hers(desk.pack), text = Theme.Palette.text
            // the right one lies on top
            let order = q.choices.indices.filter { $0 != q.right } + [q.right]
            ZStack(alignment: .topLeading) {
                ForEach(order, id: \.self) { j in
                    let box = isOut ? room.all : room.each[j], isRight = j == q.right, isSeen = !isOut || isRight || j == it.beside, inner = box.insetBy(dx: Self.inset, dy: Self.inset), isRed = isRight && it.step == .shown
                    LearnStave().stroke(text.opacity(isOut ? 0.07 : 0.12), lineWidth: 1)
                        .frame(width: box.width, height: inner.height).position(x: box.midX, y: box.midY)
                        .opacity(isSeen ? 1 : 0)
                    LearnCurveShape(lines: LearnCurve.lines(q.choices[j].curves)).fill(isRed ? red : text)
                        .frame(width: inner.width, height: inner.height).position(x: inner.midX, y: inner.midY)
                        .opacity(!isSeen ? 0 : !isOut || isRed ? 1 : isRight ? 0.42 : 0.3)
                }
                .allowsHitTesting(false).accessibilityHidden(true)
                Color.clear.allowsHitTesting(false)
                    .frame(width: room.all.width - 2 * Self.inset, height: room.all.height - 2 * Self.inset).learnSpot("ear-all")
                    .position(x: room.all.midX, y: room.all.midY)
                if isOut { words(q) } else { taps(q) }
                Button { it.hear() } label: {
                    Image(systemName: "play.fill").font(.system(size: 24)).foregroundStyle(isOut ? text : Theme.Palette.onProminent)
                        .opacity(desk.aim == .at("play") ? 0 : 1)
                        .frame(width: room.button, height: room.button)
                        .background(isOut || desk.aim == .at("play") ? AnyShapeStyle(LearnLook.button) : AnyShapeStyle(Theme.Palette.prominent), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.press).accessibilityLabel("Hear it")
                .overlay { Color.clear.frame(width: 34, height: 34).learnSpot("play").allowsHitTesting(false) }
                .position(room.play)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .id(it.at)
            .transition(.opacity)
        }
    }

    private func taps(_ q: DrillTone) -> some View {
        ForEach(q.choices.indices, id: \.self) { j in
            let box = room.each[j]
            Button { it.pick(j) } label: { Color.clear.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .frame(width: box.width, height: box.height).position(x: box.midX, y: box.midY)
                .accessibilityLabel(Self.names.indices.contains(j) ? Self.names[j] : "Curve")
                .accessibilityValue(LearnCurve.how(q.choices[j].curves))
        }
    }

    /// The two words where there's room beside the curves.
    private func words(_ q: DrillTone) -> some View {
        let two = [q.right] + (it.beside == q.right ? [] : [it.beside]), inner = room.all.insetBy(dx: Self.inset / 2, dy: 4), z = q.word.text.count > 1 ? room.letters * 0.66 : room.letters
        let sizes = two.map { j -> CGSize in q.choices[j].word == nil ? CGSize(width: 110, height: 44) : CGSize(width: max(108, z * CGFloat(q.word.text.count) + 14), height: z + 58) }
        let dx = Self.inset / 2, dy = Self.inset - 4, wide = inner.width - 2 * dx, high = inner.height - 2 * dy
        func dot(_ p: StrokePoint) -> CGPoint { CGPoint(x: dx + CGFloat(p.x) * wide, y: dy + CGFloat(p.y) * high) }
        let lines: [[CGPoint]] = two.map { j in LearnCurve.lines(q.choices[j].curves).flatMap { l in l.map { dot($0) } } }
        let found = LearnCurve.places(sizes, in: inner.size, lines: lines, near: Array(two.indices)), at = found.at, scale = CGFloat(found.scale)
        return ForEach(Array(two.enumerated()), id: \.element) { k, j in
            if at.indices.contains(k) {
                let c = q.choices[j], isRight = j == q.right, w = sizes[k].width * scale, h = sizes[k].height * scale
                Button { it.run(j) } label: {
                    VStack(spacing: 5 * scale) {
                        if let word = c.word { Text(word.text).font(LearnLook.letters(z * scale, desk.pack)).foregroundStyle(Theme.Palette.text).lineLimit(1).fixedSize().frame(height: z * scale).modifier(MaybeSpot(id: isRight ? "ear-right" : nil)) }
                        Text(c.reading).font(LearnLook.words(max(15, 23 * scale))).foregroundStyle(isRight ? Theme.Palette.text : LearnLook.reading).lineLimit(1).modifier(MaybeSpot(id: isRight && c.word == nil ? "ear-right" : nil))
                        if let m = c.word?.meaning { Text(m).font(LearnLook.words(max(12, 16 * scale))).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1).minimumScaleFactor(0.7) }
                    }
                    .frame(width: w, height: h)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .opacity(isRight ? 1 : 0.72)
                .position(x: inner.minX + at[k].x + w / 2, y: inner.minY + at[k].y + h / 2)
                .accessibilityElement(children: .combine)
                .transition(.opacity)
            }
        }
    }
}

/// Five lines, from high to low.
private struct LearnStave: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        for i in 0..<5 {
            let y = r.minY + r.height * CGFloat(i) / 4
            p.move(to: CGPoint(x: r.minX, y: y)); p.addLine(to: CGPoint(x: r.maxX, y: y))
        }
        return p
    }
}

/// A tone as she'd write it, one stroke for each syllable.
private struct LearnCurveShape: Shape {
    let lines: [[StrokePoint]]
    /// Half as wide as it is, measured by the shorter side.
    static let wide = 0.043

    func path(in r: CGRect) -> Path {
        var p = Path()
        let half = 0.043 * Double(min(r.width, r.height))
        for l in lines { p.addPath(LearnInk.path(.along(l.map { (x: Double(r.minX) + $0.x * Double(r.width), y: Double(r.minY) + $0.y * Double(r.height)) }, width: half))) }
        return p
    }
}
