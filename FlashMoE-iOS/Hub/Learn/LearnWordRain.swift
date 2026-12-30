/*
 * LearnWordRain.swift — falling words on the Learn page: for a minute the words that are fading fall over the board, on the open phone over both
 * pages and never on the fold, and each is caught by tapping what it means or by saying it. It stands still while the phone is
 * being shut or something else is looked at, and goes on after. At the end the ones that got away stand there large. Which words
 * fall, how fast, and what comes of it is worked out in HubKit's DrillRain.
 */

import HubKit
import Observation
import SwiftUI
import UIKit

@MainActor @Observable
final class LearnWordRain: LearnExercise {
    /// Why it stands still.
    enum Off { case shut, down, away, left }
    /// What's no longer falling: it was caught or it got away.
    struct Splash: Identifiable {
        let id: Int, text: String, meaning: String, across: Double, height: Double, at: Double, isCaught: Bool
    }

    @ObservationIgnored private unowned let desk: LearnDesk
    private(set) var round: LearnRound
    private(set) var isRunning = false
    private(set) var isOver = false
    /// The lowest first.
    private(set) var drops: [DrillRain.Drop] = []
    private(set) var choices: [String] = []
    private(set) var splashes: [Splash] = []
    private(set) var lost: [LanguageWord] = []
    @ObservationIgnored private var rain: DrillRain
    @ObservationIgnored private var off = Set<Off>()
    @ObservationIgnored private var hasBegun = false
    @ObservationIgnored private var isWide: Bool?
    /// Its clock: what passed before it last stood still, and since when it runs.
    @ObservationIgnored private var passed = 0.0
    @ObservationIgnored private var since: Date?
    @ObservationIgnored private var began = Date()
    @ObservationIgnored private var changed = Date.distantPast
    @ObservationIgnored private var low = 0
    @ObservationIgnored private var counted = 0
    @ObservationIgnored private var work: Task<Void, Never>?
    private static let done = "over"
    static let long = 60.0

    init?(_ desk: LearnDesk, _ round: LearnRound) {
        guard let s = desk.study, let r = DrillRain(s, seconds: Self.long, seed: .random(in: 1 ... .max)) else { return nil }
        self.desk = desk; self.round = round; rain = r
    }

    /// Slower for somebody who doesn't want things to move, and for somebody who listens to what's there.
    private var speed: Double { UIAccessibility.isVoiceOverRunning ? 0.5 : UIAccessibility.isReduceMotionEnabled ? 0.75 : 1 }
    func time(_ now: Date) -> Double { passed + (since.map { max(0, now.timeIntervalSince($0)) * speed } ?? 0) }

    var screen: LanguageScreen {
        LanguageScreen(step: round.step, detail: isOver ? ["Words fell for a minute. These got away: " + (lost.isEmpty ? "none" : lost.map(\.text).joined(separator: ", "))] : ["Words fall, each is caught by tapping its meaning"])
    }
    var asks: Bool { isRunning }
    var hears: Bool { isRunning }
    var goesOn: Bool { isOver }

    func begin() {
        guard !isOver, round.kept != Self.done else { desk.finished(self); return }
        // left in the middle of it another time: it doesn't rain on them as the page opens
        if !hasBegun, !round.results.isEmpty { off.insert(.left) }
        hasBegun = true
        if passed == 0 { began = Date() }
        desk.say([LearnPart("Catch what’s fading. "), LearnPart("Stop", .act("stop"))])
        desk.goes(to: .at("ground"))
        check()
    }
    /// The button: on after it stood still, or all over again.
    func play() {
        Feel.send()
        guard isOver else { off = []; check(); return }
        guard let s = desk.study, let r = DrillRain(s, seconds: Self.long, seed: .random(in: 1 ... .max)) else { return }
        rain = r; passed = 0; since = nil; low = 0; counted = 0; round.kept = ""; off = []
        withAnimation(Theme.Motion.page) { drops = []; splashes = []; lost = []; choices = []; isOver = false }
        begin()
    }

    // MARK: the clock

    func stands(_ why: Off, _ on: Bool) { if on { off.insert(why) } else { off.remove(why) }; check() }
    /// Shut in the middle of it, it waits; opened again, it goes on. Whoever begins with a shut phone plays on that.
    func opens(_ wide: Bool) {
        if wide { stands(.shut, false) } else if isWide == true { stands(.shut, true) }
        isWide = wide
    }
    private func check() {
        let should = hasBegun && !isOver && off.isEmpty
        guard should != isRunning else { return }
        if should { since = Date() } else { passed = time(Date()); since = nil }
        withAnimation(Theme.Motion.quick) { isRunning = should }
        work?.cancel()
        guard should else { return }
        work = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.isRunning else { return }
                self.beat()
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    private func beat() {
        let t = time(Date())
        for d in rain.tick(t) { settled(d, false, at: t) }
        look(t)
        if rain.isOver(t), splashes.allSatisfy({ t - $0.at > 1 }) { over() }
    }
    /// The board only hears of it when something is different.
    private func look(_ t: Double) {
        if rain.drops.map(\.id) != drops.map(\.id) { drops = rain.drops }
        if splashes.contains(where: { !$0.isCaught && t - $0.at > 1.6 }) { splashes.removeAll { !$0.isCaught && t - $0.at > 1.6 } }
        guard let l = rain.low, l.id != low else { return }
        low = l.id; changed = Date(); choices = l.choices
        if UIAccessibility.isVoiceOverRunning { AccessibilityNotification.Announcement(l.word.text).post() }
    }

    // MARK: caught, or not

    func pick(_ i: Int) {
        guard isRunning else { if !isOver { play() }; return }
        // the four have just changed under the finger
        guard Date().timeIntervalSince(changed) > 0.25, let d = rain.low else { return }
        let t = time(Date())
        guard let ok = rain.tap(i, at: t) else { return }
        settled(d, ok, at: t); look(t)
    }
    func take(_ text: String, spoken: Bool) -> Bool {
        guard isRunning, let s = desk.study else { return false }
        let t = time(Date())
        if let d = rain.say(text, at: t) { settled(d, true, at: t); look(t); return true }
        let word = text.lowercased().filter { $0.isLetter || $0.isWhitespace }
        if ["stop", "enough"].contains(word) { over(); return true }
        // a word that isn't falling is still a try, not a question
        if s.pack.hasSpaces { return !word.contains(" ") && !s.words.entries(word).isEmpty }
        return text.count < 9 && text.first { $0.isLetter }.map { s.pack.way.has($0) } ?? false
    }

    private func settled(_ d: DrillRain.Drop, _ isCaught: Bool, at t: Double) {
        splashes.append(Splash(id: d.id, text: d.word.text, meaning: d.choices.indices.contains(d.right) ? d.choices[d.right] : d.word.meaning, across: d.across, height: d.height(t), at: t, isCaught: isCaught))
        if isCaught { Feel.done(); desk.speak(d.word.text) } else {
            Feel.stop()
            if !lost.contains(where: { $0.item == d.word.item }) { lost.append(d.word) }
        }
        let all = rain.results(from: began)
        guard all.count > counted else { return }
        for r in all.dropFirst(counted) { round.take(r) }
        counted = all.count
        desk.took(self)
    }

    private func over() {
        guard !isOver else { return }
        round.kept = Self.done
        withAnimation(Theme.Motion.page) { isOver = true; drops = []; splashes.removeAll { !$0.isCaught } }
        check()
        desk.took(self)
        let names = lost.suffix(3).map(\.text)
        desk.say([LearnPart(names.count > 1 ? names.dropLast().joined(separator: ", ") + " and \(names[names.count - 1]) come back tomorrow." : names.first.map { "\($0) comes back tomorrow." } ?? (round.results.isEmpty ? "Another time." : "Not one got away."))])
        desk.goes(to: .at("ground"))
    }

    func goOn() { if isOver { desk.finished(self) } }
    func tap(_ act: String) { if act == "stop" { over() } }
    func rest() { stands(.left, true); LearnVoice.stop() }
    func wake() { stands(.left, false); desk.goes(to: .at("ground")) }

    func board(_ place: LearnPlace) -> AnyView { AnyView(GeometryReader { g in LearnRainStage(it: self, room: .shut(g.size)) }) }
    var spans: Bool { true }
    func both(_ span: LearnSpan) -> AnyView { AnyView(LearnRainStage(it: self, room: .open(span))) }
}

/// Where it falls, where the ground is, and where the four meanings stand.
private struct LearnRainRoom: Equatable {
    var isOpen = false
    var size = CGSize.zero
    var top: CGFloat = 0, ground: CGFloat = 0
    /// The ground from side to side, without the fold.
    var line: [ClosedRange<Double>] = []
    /// Where words come down: not on her.
    var free: [ClosedRange<Double>] = []
    var hand = CGRect.zero
    var letters: CGFloat = 60
    var page = CGRect.zero

    static func shut(_ s: CGSize) -> LearnRainRoom {
        var r = LearnRainRoom()
        let w = Double(max(240, s.width))
        r.size = s; r.hand = CGRect(x: 14, y: s.height - 124, width: max(200, s.width - 28), height: 120)
        r.ground = r.hand.minY - 14
        r.line = [14...(w - 14)]; r.free = [66...(w - 20)]
        r.page = CGRect(x: 24, y: 0, width: max(200, s.width - 48), height: max(120, s.height - 84))
        return r
    }
    static func open(_ s: LearnSpan) -> LearnRainRoom {
        var r = LearnRainRoom()
        r.isOpen = true; r.size = s.size; r.top = s.edge; r.letters = 76
        let end = Double(s.size.width) - 24
        r.ground = s.size.height - max(152, min(s.talk + 6, 240))
        r.hand = CGRect(x: s.right + 28, y: s.size.height - 138, width: max(200, s.size.width - s.right - 52), height: 130)
        r.line = [28...max(60, Double(s.left) - 8), (Double(s.right) + 8)...max(Double(s.right) + 60, end)]
        r.free = [84...max(100, Double(s.left) - 14), (Double(s.right) + 14)...max(Double(s.right) + 60, end)]
        r.page = CGRect(x: s.right + 28, y: s.edge + 16, width: r.hand.width, height: max(120, r.ground - s.edge - 30))
        return r
    }
}

private struct LearnRainStage: View {
    let it: LearnWordRain
    let room: LearnRainRoom
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.scenePhase) private var phase
    private var desk: LearnDesk { .shared }

    var body: some View {
        ZStack(alignment: .topLeading) {
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !it.isRunning)) { t in
                Canvas { x, _ in draw(x, it.time(t.date)) }
            }
            .frame(width: room.size.width, height: room.size.height)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel(it.drops.first?.word.text ?? "")
            .accessibilityHidden(it.isOver)
            Color.clear.frame(width: 44, height: 40).learnSpot("ground")
                .position(x: CGFloat(room.line.first?.lowerBound ?? 14) + 24, y: room.ground - 23)
                .allowsHitTesting(false).accessibilityHidden(true)
            if it.isOver { missed } else { hand }
            if !it.isRunning { button }
        }
        .frame(width: room.size.width, height: room.size.height, alignment: .topLeading)
        .onAppear { it.opens(room.isOpen); it.stands(.down, desk.isDown); it.stands(.away, phase != .active) }
        .onChange(of: room.isOpen) { _, wide in it.opens(wide) }
        .onChange(of: desk.isDown) { _, down in it.stands(.down, down) }
        .onChange(of: phase) { _, now in it.stands(.away, now != .active) }
    }

    // MARK: what falls

    private func draw(_ x: GraphicsContext, _ t: Double) {
        let ink = Theme.Palette.text, left = max(0, 1 - t / LearnWordRain.long)
        if !still, !it.isOver { streaks(x, t, ink) }
        // the ground is what's left of the minute
        let all = room.line.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
        var rest = all * (it.isOver ? 0 : left)
        for l in room.line {
            let y = Double(room.ground), w = l.upperBound - l.lowerBound, on = min(w, rest)
            x.fill(Path(roundedRect: CGRect(x: l.lowerBound, y: y - 1, width: w, height: 2), cornerRadius: 1), with: .color(ink.opacity(0.16)))
            if on > 0 { x.fill(Path(roundedRect: CGRect(x: l.lowerBound, y: y - 1, width: on, height: 2), cornerRadius: 1), with: .color(ink)) }
            rest -= on
        }
        for s in it.splashes { splash(x, s, t, ink) }
        for (i, d) in it.drops.enumerated().reversed() {
            let p = 1 - d.height(t), come = min(1, p / 0.07)
            word(x, d.word.text, d.across, still ? LearnFalling.stands(d.id) : d.height(t), come * (still ? 1 - 0.8 * p : 1) * (i == 0 ? 1 : 0.55), 1, ink)
        }
    }

    private func y(_ height: Double, _ high: Double) -> Double {
        let low = Double(room.ground) - high * 0.42, top = Double(room.top) - high * 0.3
        return top + (low - top) * (1 - height)
    }
    @discardableResult
    private func word(_ x: GraphicsContext, _ text: String, _ across: Double, _ height: Double, _ seen: Double, _ size: Double, _ ink: Color) -> CGPoint {
        let t = x.resolve(Text(text).font(LearnLook.letters(room.letters, desk.pack)).foregroundStyle(ink)), s = t.measure(in: CGSize(width: 3000, height: 400))
        let most = (room.free.map { $0.upperBound - $0.lowerBound }.min() ?? 200) * 0.8, fit = min(1, most / max(1, Double(s.width)))
        let at = CGPoint(x: LearnFalling.x(across, wide: Double(s.width) * fit, on: room.free), y: y(height, Double(s.height) * fit))
        guard seen > 0.01, size > 0.01 else { return at }
        var c = x
        c.opacity = min(1, seen)
        c.translateBy(x: at.x, y: at.y)
        c.scaleBy(x: CGFloat(fit * size), y: CGFloat(fit * size))
        c.draw(t, at: .zero, anchor: .center)
        return at
    }

    private func splash(_ x: GraphicsContext, _ s: LearnWordRain.Splash, _ t: Double, _ ink: Color) {
        let age = max(0, t - s.at), height = still ? LearnFalling.stands(s.id) : s.height
        if s.isCaught {
            let c = min(1, age / 0.2), at = word(x, s.text, s.across, height, 1 - c, 1 - 0.8 * c, ink)
            guard age > 0.1 else { return }
            // a white drop falls out of it and stays on the ground
            let end = Double(room.ground) - 4, way = max(1, end - Double(at.y)), q = still ? 1 : min(1, (age - 0.1) / (0.18 + way * 0.00075)), wide = 7 + 6 * q * q, high = 12 - 6 * q * q
            x.fill(Path(ellipseIn: CGRect(x: Double(at.x) - wide / 2, y: Double(at.y) + way * q * q - high / 2, width: wide, height: high)), with: .color(ink))
        } else {
            let q = min(1, age / 0.55), at = word(x, s.text, s.across, height, 1 - q, 1, ink)
            // what it meant stands there for a moment
            var c = x
            c.opacity = min(1, age / 0.3) * min(1, max(0, 1.6 - age) / 0.5)
            let m = x.resolve(Text(s.meaning).font(LearnLook.words(room.isOpen ? 21 : 19)).foregroundStyle(Theme.Palette.textSecondary)), w = Double(m.measure(in: CGSize(width: 400, height: 60)).width)
            c.draw(m, at: CGPoint(x: LearnFalling.x(s.across, wide: w, on: room.free), y: Double(at.y)), anchor: .center)
            guard s.height < 0.03, !still else { return }
            let r = 16 + 54 * q
            x.stroke(Path(ellipseIn: CGRect(x: Double(at.x) - r, y: Double(room.ground) - r * 0.16, width: 2 * r, height: r * 0.32)), with: .color(ink.opacity(0.5 * (1 - q))), lineWidth: 1.5)
        }
    }

    private func streaks(_ x: GraphicsContext, _ t: Double, _ ink: Color) {
        let from = Double(room.top), way = Double(room.ground) - from
        for i in 0..<16 {
            let l = room.line[i % room.line.count], long = 34 + Double(i * 37 % 40), takes = 1.5 + Double(i % 5) * 0.23
            let p = (t / takes + Double(i * 53 % 100) / 100).truncatingRemainder(dividingBy: 1), at = l.lowerBound + (l.upperBound - l.lowerBound) * Double(i * 61 % 97) / 97
            let y0 = max(from, from - long + (way + long) * p), y1 = min(from + way, from + (way + long) * p)
            if y1 > y0 { x.fill(Path(CGRect(x: at, y: y0, width: 1.5, height: y1 - y0)), with: .color(ink.opacity(0.06 + Double(i % 4) * 0.03))) }
        }
    }

    // MARK: what's tapped

    private var hand: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(0..<4, id: \.self) { i in
                let text = it.choices.indices.contains(i) ? it.choices[i] : ""
                Button { it.pick(i) } label: {
                    Text(text).font(.system(size: room.isOpen ? 20 : 18, weight: .medium)).foregroundStyle(Theme.Palette.text)
                        .lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.center)
                        .padding(.horizontal, Theme.Space.s)
                        .frame(maxWidth: .infinity).frame(height: (room.hand.height - 8) / 2)
                        .background(LearnLook.button, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .disabled(text.isEmpty)
            }
        }
        .opacity(!it.isRunning ? 0.4 : it.drops.isEmpty ? 0.55 : 1)
        .frame(width: room.hand.width, height: room.hand.height)
        .position(x: room.hand.midX, y: room.hand.midY)
    }

    private var button: some View {
        Button { it.play() } label: {
            Image(systemName: "play.fill").font(.system(size: 26)).foregroundStyle(Theme.Palette.onProminent)
                .frame(width: 72, height: 72)
                .background(Theme.Palette.prominent, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.press)
        .accessibilityLabel(it.isOver ? "Once more" : "Go on")
        .position(middle)
        .transition(.opacity)
    }
    private var middle: CGPoint {
        let x = room.isOpen ? room.hand.midX : room.size.width / 2
        if it.isOver { return CGPoint(x: x, y: room.size.height - (room.isOpen ? 46 : 40)) }
        return CGPoint(x: x, y: room.isOpen ? room.hand.midY : (room.top + room.ground) / 2)
    }

    /// The last ones that got away.
    private var missed: some View {
        let all = Array(it.lost.suffix(3)), z = min(room.isOpen ? 104 : 92, room.page.height / 3 / 1.2)
        return VStack(alignment: .leading, spacing: z * 0.16) {
            ForEach(all, id: \.item) { w in
                Button { Feel.tick(); desk.speak(w.text) } label: {
                    HStack(alignment: .center, spacing: Theme.Space.l) {
                        Text(w.text).font(LearnLook.letters(z, desk.pack)).foregroundStyle(Theme.Palette.text).lineLimit(1).minimumScaleFactor(0.4).layoutPriority(1)
                        Text(w.meaning).font(LearnLook.words(21)).foregroundStyle(Theme.Palette.textSecondary).lineLimit(2).minimumScaleFactor(0.7)
                    }
                    .frame(height: z)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
            }
        }
        .frame(width: room.page.width, height: room.page.height, alignment: .topLeading)
        .position(x: room.page.midX, y: room.page.midY)
        .transition(.opacity)
    }
}
