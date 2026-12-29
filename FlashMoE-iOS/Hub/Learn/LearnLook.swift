/*
 * LearnLook.swift — how the Learn page looks: its few colours, the letters of the language, and the teacher, a drawn drop
 * that falls in from Home, sits beside her words, goes under a word, through a mistake and around what's right.
 *
 * The page says where things are (`learnSpot`), the desk says where she belongs (LearnAim), and SwiftUI moves her there: her
 * outline is 18 points that turn into any other 18 (HubKit's LearnShape).
 */

import HubKit
import SwiftUI

enum LearnLook {
    /// Behind today's sheet, and the sheet.
    static let ground = Color(light: 0xDCE6F4, dark: 0x050507)
    static let sheet = Color(light: 0xF6FAFF, dark: 0x0B0B10)
    /// The small round buttons on it.
    static let button = Color(light: 0xE4ECF8, dark: 0x1E1E27)
    static let reading = Color(light: 0x4A5163, dark: 0xC6C3D0)
    /// A story's paper, the same in the dark.
    static let paper = Color(hex: 0xE9E4D8)
    static let ink = Color(hex: 0x17161B)
    private static let red = Color(hex: 0xFF5C3E), yellow = Color(hex: 0xF4B63F)

    /// Her colour: red for the languages written with a brush, yellow for the others.
    static func hers(_ p: LanguagePack?) -> Color { isTilde(p) ? yellow : red }
    static func glow(_ p: LanguagePack?) -> Theme.Glow { isTilde(p) ? Theme.Glow(0xF4B63F, 0xE58A2E) : Theme.Glow(0xFF5C3E, 0xE23A2A) }
    static func isTilde(_ p: LanguagePack?) -> Bool { p.map { !$0.has.contains(.characters) } ?? false }
    /// What she's called.
    static func name(_ p: LanguagePack?) -> String { isTilde(p) ? "Tilde" : p?.short == "ja" ? "Ten" : "Diǎn" }

    /// The language's words, large: written with a brush where the phone has such letters.
    static func letters(_ size: CGFloat, _ p: LanguagePack?) -> Font {
        if p?.short == "zh", let f = UIFont(name: "STKaitiSC-Regular", size: size) { return Font(f) }
        return .system(size: size, weight: size > 60 ? .light : .regular)
    }
    /// Everything else that's written on the page. It grows with the phone's text size, as far as the boards have room.
    @MainActor static func words(_ size: CGFloat) -> Font { .system(size: min(size * 1.5, UIFontMetrics.default.scaledValue(for: size))) }
}

// MARK: - her, on her own

/// The drop, for a tile and the rail. In the colour of whoever teaches.
struct LearnMark: View {
    var side: CGFloat = 28
    var pack: LanguagePack? = LearnStore.shared.pack

    var body: some View {
        let isTilde = LearnLook.isTilde(pack)
        Canvas { c, size in
            let x = Double(size.width) / 2, y = Double(size.height) / 2, s = Double(min(size.width, size.height))
            c.fill(LearnInk.path(isTilde ? .tilde(x, y, s * 0.8) : .drop(x, y, s * 0.8)), with: .color(LearnLook.hers(pack)))
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

/// The outline as a path, its corners rounded.
struct LearnInk: Shape {
    var at: LearnMotion
    init(_ s: LearnShape) { at = LearnMotion(s) }
    var animatableData: LearnMotion { get { at } set { at = newValue } }
    func path(in rect: CGRect) -> Path { Self.path(at.shape) }

    static func path(_ s: LearnShape) -> Path {
        let all = s.outline.map { CGPoint(x: $0.x, y: $0.y) }
        guard all.count > 2, let last = all.last else { return Path() }
        func half(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        var p = Path()
        p.move(to: half(last, all[0]))
        for i in all.indices { p.addQuadCurve(to: half(all[i], all[(i + 1) % all.count]), control: all[i]) }
        p.closeSubpath()
        return p
    }
}

/// The 54 numbers of a shape, for SwiftUI to move.
struct LearnMotion: VectorArithmetic, Sendable {
    var all: [Double]
    init(_ s: LearnShape) { all = s.points.flatMap { [$0.x, $0.y, $0.w] } }
    private init(_ all: [Double]) { self.all = all }
    static var zero: LearnMotion { LearnMotion([]) }

    var shape: LearnShape {
        var s = LearnShape { _ in .init(0, 0, 0) }
        for i in s.points.indices where i * 3 + 2 < all.count { s.points[i] = .init(all[i * 3], all[i * 3 + 1], max(0, all[i * 3 + 2])) }
        return s
    }
    private static func join(_ a: LearnMotion, _ b: LearnMotion, _ f: (Double, Double) -> Double) -> LearnMotion {
        LearnMotion((0..<max(a.all.count, b.all.count)).map { i in f(i < a.all.count ? a.all[i] : 0, i < b.all.count ? b.all[i] : 0) })
    }
    static func + (a: LearnMotion, b: LearnMotion) -> LearnMotion { join(a, b, +) }
    static func - (a: LearnMotion, b: LearnMotion) -> LearnMotion { join(a, b, -) }
    mutating func scale(by f: Double) { for i in all.indices { all[i] *= f } }
    var magnitudeSquared: Double { all.reduce(0) { $0 + $1 * $1 } }
}

// MARK: - where things are

/// Where she belongs.
enum LearnAim: Equatable {
    /// Beside what she says.
    case line
    /// In the middle of an empty board.
    case rest
    /// On the edge of the sheet, while it's pulled down.
    case edge
    case under(String), strike(String), ring(String)
    /// She sits in it herself.
    case at(String)
    /// She's this line: a stroke, a curve. Its points count from 0 to 1 in what has the name, and so does its width.
    case along(String, [StrokePoint], Double)
}

/// Where the things on the page are that she can go to, in the page's own space.
@MainActor @Observable
final class LearnSpots {
    private(set) var frames: [String: CGRect] = [:]
    @ObservationIgnored private var by: [String: UUID] = [:]
    nonisolated static let space = "learn"
    func put(_ id: String, _ f: CGRect, by who: UUID) { by[id] = who; if frames[id] != f { frames[id] = f } }
    /// What took the same place meanwhile stays.
    func drop(_ id: String, by who: UUID) { if by[id] == who { by[id] = nil; frames[id] = nil } }
}

extension EnvironmentValues {
    @Entry var learnSpots: LearnSpots? = nil
}

private struct LearnSpot: ViewModifier {
    let id: String
    @Environment(\.learnSpots) private var spots
    @State private var me = UUID()
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .named(LearnSpots.space)) } action: { spots?.put(id, $0, by: me) }
            .onDisappear { spots?.drop(id, by: me) }
    }
}

/// Where she was on Home when the page opened: she falls from there.
@MainActor
enum LearnFall {
    static var from: CGRect?
}

extension View {
    /// She can go here.
    func learnSpot(_ id: String) -> some View { modifier(LearnSpot(id: id)) }
    /// She's here while the page is shut.
    func learnSpot() -> some View { onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { LearnFall.from = $0 } }
}

// MARK: - her, on the page

struct TeacherView: View {
    let desk: LearnDesk
    let spots: LearnSpots
    let size: CGSize
    /// How large she is beside her words, and where.
    let seat: CGRect
    /// The upper edge of the sheet while it's down.
    let edge: CGFloat
    /// The board, to rest on.
    let board: CGRect
    @Environment(\.accessibilityReduceMotion) private var still
    /// Set once she has landed.
    @State private var isHere = false
    @State private var splash = 0.0
    @State private var from = LearnFall.from
    @State private var origin = CGPoint.zero

    private var isTilde: Bool { LearnLook.isTilde(desk.pack) }

    var body: some View {
        let color = LearnLook.hers(desk.pack), shape = isHere ? shape(desk.isDown ? .edge : desk.aim) : start, at = shape.middle
        ZStack(alignment: .topLeading) {
            // her light on whatever she's near
            RadialGradient(colors: [color.opacity(0.2), color.opacity(0)], center: .center, startRadius: 0, endRadius: 210)
                .frame(width: 420, height: 420)
                .position(x: at.x, y: at.y)
                .animation(still ? nil : .easeOut(duration: 0.6), value: desk.aim)
            Circle().strokeBorder(color, lineWidth: 2)
                .frame(width: 20 + 160 * splash, height: 20 + 160 * splash)
                .position(x: at.x, y: at.y)
                .opacity(splash > 0 ? 0.5 * (1 - splash) : 0)
            TimelineView(.animation(minimumInterval: 1 / 60, paused: !desk.isThinking || still)) { t in
                // she breathes while she thinks
                let w: Double = desk.isThinking && !still ? t.date.timeIntervalSinceReferenceDate * 5 : 0
                LearnInk(shape).fill(color)
                    .animation(still ? nil : .spring(response: 0.5, dampingFraction: 0.76), value: desk.aim)
                    .animation(still ? nil : .spring(response: 0.5, dampingFraction: 0.86), value: desk.isDown)
                    .animation(still ? nil : .spring(response: 0.4, dampingFraction: 0.9), value: seat)
                    .offset(y: CGFloat(3 * sin(w)))
                    .opacity(0.78 + 0.22 * cos(w))
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onGeometryChange(for: CGPoint.self) { $0.frame(in: .global).origin } action: { if !isHere { origin = $0 } }
        .onAppear(perform: fall)
    }

    private func fall() {
        guard !isHere else { return }
        guard !still else { isHere = true; return }
        Task {
            try? await Task.sleep(for: .milliseconds(160))   // the page is coming in
            withAnimation(.timingCurve(0.5, 0, 0.9, 0.6, duration: 0.34)) { isHere = true }
            try? await Task.sleep(for: .milliseconds(330))
            Feel.done()
            splash = 0.001
            withAnimation(.easeOut(duration: 0.6)) { splash = 1 }
        }
    }

    /// Where she falls from: her place on Home, or above the page.
    private var start: LearnShape {
        if let from, from.width > 0 { return mark(Double(from.midX - origin.x), Double(from.midY - origin.y), Double(from.width)) }
        return mark(Double(seat.midX), -60, Double(seat.width))
    }

    private func mark(_ x: Double, _ y: Double, _ s: Double) -> LearnShape { isTilde ? .tilde(x, y, s) : .drop(x, y, s) }

    private func shape(_ aim: LearnAim) -> LearnShape {
        func at(_ id: String, _ make: (Double, Double, Double, Double) -> LearnShape) -> LearnShape? {
            spots.frames[id].map { f in make(Double(f.minX), Double(f.minY), Double(f.width), Double(f.height)) }
        }
        let beside = mark(Double(seat.midX), Double(seat.midY), Double(seat.width))
        switch aim {
        case .line: return beside
        case .rest: return mark(Double(board.midX), Double(board.midY), Double(min(board.width, board.height)) * 0.5)
        case .edge: return mark(Double(seat.maxX) + 60, Double(edge) - 14, 34)
        case .under(let id): return at(id) { .under($0, $1, $2, $3) } ?? beside
        case .strike(let id): return at(id) { .strike($0, $1, $2, $3) } ?? beside
        case .ring(let id): return at(id) { .ring($0, $1, $2, $3) } ?? beside
        case .at(let id): return at(id) { x, y, w, h in mark(x + w / 2, y + h / 2, min(w, h)) } ?? beside
        case .along(let id, let line, let wide): return at(id) { x, y, w, h in .along(line.map { (x: x + $0.x * w, y: y + $0.y * h) }, width: wide * min(w, h)) } ?? beside
        }
    }
}
