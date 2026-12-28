/*
 * Skin.swift — the profile that's on, ready to draw with: its colours for light and dark, its
 * type, corners, spacing, motion and light. Theme reads these, so every screen follows as soon
 * as one changes; with no profile on, all of it is the app's own look. Who puts a profile on is
 * ProfileShelf.
 */

import SwiftUI
import UIKit
import Observation
import HubKit

@Observable
final class Skin {
    static let shared = Skin()

    /// The profile that's on.
    private(set) var profile: AppProfile?
    private(set) var colors: [ProfilePaint.Shade: Color] = [:]
    private(set) var states: [String: Theme.Glow] = [:]
    /// the light at rest
    private(set) var glow: Theme.Glow?
    /// of the app's own
    private(set) var corners: CGFloat = 1
    private(set) var space: CGFloat = 1
    private(set) var glass = AppProfile.Glass.normal
    /// the picture behind every page
    private(set) var picture: UIImage?
    private var family: String?
    private var steps = 0
    private var size: CGFloat = 1
    private var motion = AppProfile.Motion.normal

    func wear(_ p: AppProfile?, picture: UIImage? = nil) {
        let look = p?.look ?? .init()
        profile = p
        colors = Self.paint(look)
        states = look.states.compactMapValues(Self.glow)
        glow = Self.glow(look.glow)
        corners = look.corners; space = look.space; glass = look.glass
        family = look.font; steps = look.weight; size = look.size; motion = look.motion
        self.picture = picture
    }

    /// Each shade as one colour that follows light and dark.
    static func paint(_ look: AppProfile.Look) -> [ProfilePaint.Shade: Color] {
        let l = ProfilePaint.shades(look, dark: false), d = ProfilePaint.shades(look, dark: true)
        return Dictionary(uniqueKeysWithValues: l.compactMap { s, a in d[s].map { b in (s, Color(light: (a.rgb, a.alpha), dark: (b.rgb, b.alpha))) } })
    }

    static func glow(_ t: [AppProfile.Tint]) -> Theme.Glow? {
        guard let a = t.first else { return nil }
        return Theme.Glow(color(a), color(t.last ?? a))
    }
    static func color(_ t: AppProfile.Tint) -> Color { Color(light: t.light, dark: t.dark) }

    // MARK: type

    private static let weights: [Font.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
    private func shifted(_ w: Font.Weight) -> Font.Weight {
        guard steps != 0, let i = Self.weights.firstIndex(of: w) else { return w }
        return Self.weights[min(Self.weights.count - 1, max(0, i + steps))]
    }
    private static let sizes: [Font.TextStyle: CGFloat] = [.largeTitle: 34, .title: 28, .title2: 22, .title3: 20, .headline: 17, .body: 17, .callout: 16, .subheadline: 15, .footnote: 13, .caption: 12, .caption2: 11]

    func type(_ style: Font.TextStyle, _ weight: Font.Weight) -> Font {
        let w = shifted(weight)
        switch family {
        case nil: return w == .regular ? .system(style) : .system(style).weight(w)
        case "serif": return .system(style, design: .serif).weight(w)
        case .some(let f): return .custom(f, size: Self.sizes[style] ?? 17, relativeTo: style).weight(w)
        }
    }

    func type(size s: CGFloat, _ weight: Font.Weight) -> Font {
        let w = shifted(weight), s = s * size
        switch family {
        case nil: return .system(size: s, weight: w)
        case "serif": return .system(size: s, weight: w, design: .serif)
        case .some(let f): return .custom(f, fixedSize: s).weight(w)
        }
    }

    /// Steps of the system's text size, for everything that isn't a fixed size.
    var typeSteps: Int { Int(((size - 1) / 0.1).rounded()) }

    // MARK: motion

    func spring(_ response: Double, _ damping: Double) -> Animation {
        switch motion {
        case .still: return .easeOut(duration: 0.12)
        case .calm: return .spring(response: response * 1.5, dampingFraction: 1)
        case .normal: return .spring(response: response, dampingFraction: damping)
        case .lively: return .spring(response: response * 0.82, dampingFraction: max(0.6, damping - 0.1))
        case .bouncy: return .spring(response: response * 1.05, dampingFraction: max(0.48, damping - 0.26))
        }
    }
}

/// A pill, or as square as the profile has its corners.
struct Pill: InsettableShape {
    private let part: CGFloat
    private var inset: CGFloat = 0
    init() { part = min(1, Skin.shared.corners) }
    func path(in r: CGRect) -> Path {
        let b = r.insetBy(dx: inset, dy: inset)
        return Path(roundedRect: b, cornerRadius: max(0, min(b.width, b.height) / 2 * part), style: .continuous)
    }
    func inset(by a: CGFloat) -> Pill { var p = self; p.inset += a; return p }
}

/// What's behind a page: the page's colour, and what the profile has on it. Drawn once, still.
struct Backdrop: View {
    /// for a picture of a profile that isn't on
    var look: AppProfile.Look?
    var picture: UIImage?
    /// smaller patterns, for a small picture
    var scale: CGFloat = 1

    var body: some View {
        let skin = Skin.shared
        let own = look != nil
        let page = own ? Skin.paint(look!)[.background] ?? Theme.Base.background : Theme.Palette.background
        ZStack {
            page
            if let b = (look ?? skin.profile?.look)?.backdrop { layer(b, own ? picture : skin.picture, own ? Skin.paint(look!)[.text] ?? Theme.Base.text : Theme.Palette.text) }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private func layer(_ b: AppProfile.Backdrop, _ picture: UIImage?, _ ink: Color) -> some View {
        let colors = b.colors.map(Skin.color), first = colors.first ?? ink
        switch b.kind {
        case .plain: EmptyView()
        case .gradient:
            let a = Angle.degrees(b.angle - 90).radians, x = cos(a) / 2, y = sin(a) / 2
            LinearGradient(colors: colors, startPoint: UnitPoint(x: 0.5 - x, y: 0.5 - y), endPoint: UnitPoint(x: 0.5 + x, y: 0.5 + y)).opacity(0.25 + b.strength * 0.75)
        case .glow:
            ZStack {
                GeometryReader { g in
                    GlowSpot(color: first, opacity: 0.2 + b.strength * 0.7).frame(width: g.size.width * 1.7, height: g.size.width * 1.7).position(x: g.size.width * 0.1, y: g.size.height * 0.08)
                    GlowSpot(color: colors.last ?? first, opacity: 0.2 + b.strength * 0.7).frame(width: g.size.width * 1.6, height: g.size.width * 1.6).position(x: g.size.width, y: g.size.height * 0.62)
                }
            }
        case .picture:
            if let picture {
                Color.clear.overlay { Image(uiImage: picture).resizable().scaledToFill() }.clipped()
                    .overlay { page(0.78 - b.strength * 0.5) }   // so what's on it can be read
            } else if colors.count > 1 { LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing).opacity(b.strength) }
        case .dots, .grid, .lines, .stars, .waves, .paper:
            Canvas { c, size in Self.draw(b, &c, size, first, scale) }.opacity(0.1 + b.strength * 0.9)
        }
    }

    private func page(_ opacity: Double) -> some View {
        (look.map { Skin.paint($0)[.background] ?? Theme.Base.background } ?? Theme.Palette.background).opacity(opacity)
    }

    private static func draw(_ b: AppProfile.Backdrop, _ c: inout GraphicsContext, _ size: CGSize, _ color: Color, _ k: CGFloat) {
        let named = b.colors.isEmpty ? 0.22 : 0.6
        switch b.kind {
        case .dots:
            var p = Path()
            for y in stride(from: 11 * k, to: size.height, by: 22 * k) { for x in stride(from: 11 * k, to: size.width, by: 22 * k) { p.addEllipse(in: CGRect(x: x, y: y, width: 2.4 * k, height: 2.4 * k)) } }
            c.fill(p, with: .color(color.opacity(named)))
        case .grid:
            var p = Path()
            for x in stride(from: 0, to: size.width, by: 28 * k) { p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height)) }
            for y in stride(from: 0, to: size.height, by: 28 * k) { p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y)) }
            c.stroke(p, with: .color(color.opacity(named * 0.6)), lineWidth: 0.7 * k)
        case .lines:
            var p = Path()
            let steep = abs(b.angle.truncatingRemainder(dividingBy: 180)) > 10 ? tan(Angle.degrees(b.angle).radians) : 0
            let lean = max(-1.5, min(1.5, steep)) * size.width
            for y in stride(from: min(0, -lean), to: size.height + max(0, -lean) + abs(lean), by: 4 * k) { p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y + lean)) }
            c.stroke(p, with: .color(color.opacity(named * 0.35)), lineWidth: 1 * k)
        case .stars:
            var r = Dice(seed: 7)
            for _ in 0..<Int(size.width * size.height / (2_400 * k * k)) {
                let s = CGFloat(r.next(0.6...2.2)) * k
                c.fill(Path(ellipseIn: CGRect(x: CGFloat(r.next(0...1)) * size.width, y: CGFloat(r.next(0...1)) * size.height, width: s, height: s)), with: .color(color.opacity(r.next(0.25...1))))
            }
        case .waves:
            for y in stride(from: 24 * k, to: size.height + 24 * k, by: 26 * k) {
                var p = Path()
                for x in stride(from: 0, through: size.width + 6, by: 6) {
                    let at = CGPoint(x: x, y: y + sin(x / (34 * k) + y / (90 * k)) * 7 * k)
                    if x == 0 { p.move(to: at) } else { p.addLine(to: at) }
                }
                c.stroke(p, with: .color(color.opacity(named * 0.7)), lineWidth: 1 * k)
            }
        case .paper:
            var r = Dice(seed: 3)
            for _ in 0..<Int(size.width * size.height / (190 * k * k)) {
                let x = CGFloat(r.next(0...1)) * size.width, y = CGFloat(r.next(0...1)) * size.height
                c.fill(Path(CGRect(x: x, y: y, width: CGFloat(r.next(0.6...2.6)) * k, height: 0.8 * k)), with: .color(color.opacity(r.next(0.05...0.3))))
            }
        default: break
        }
    }

    /// The same places every time.
    private struct Dice {
        var seed: UInt64
        mutating func next(_ range: ClosedRange<Double>) -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return range.lowerBound + Double(seed >> 33) / Double(UInt32.max >> 1) * (range.upperBound - range.lowerBound)
        }
    }
}
