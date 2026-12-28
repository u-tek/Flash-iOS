/*
 * ProfilePaint.swift — every shade the app draws with, mixed from the few colours a profile
 * names. Text is made darker or lighter until it can be read on what's behind it.
 */

import Foundation

public enum ProfilePaint {
    /// The app's shades (Theme.Palette).
    public enum Shade: Int, CaseIterable, Sendable {
        case accent, switchOn, switchKnob, switchOff
        case background, elevated, card, surfaceSubtle, surface, surfaceStrong, hairline, hairlineStrong
        case text, textSecondary, textTertiary, placeholder, paneTint, askTint
        case selected, selectedBorder, slider, danger, dangerSurface, prominent, onProminent
        case fitGood, fitWarn, fitBad, phoneDot, needsYou, pinned, newReply, good, bar, tick, chart
    }

    public struct Paint: Equatable, Sendable {
        public var rgb: UInt32, alpha: Double
        public init(_ rgb: UInt32, _ alpha: Double = 1) { self.rgb = rgb; self.alpha = alpha }
    }

    /// The app's own page, for a profile that doesn't name one.
    static let page = AppProfile.Tint(0xEDF4FE, 0x0B0B0C)
    static let ink = AppProfile.Tint(0x10121A, 0xF5F5F5)

    /// Only what the profile changes: the rest stays the app's own.
    public static func shades(_ look: AppProfile.Look, dark: Bool) -> [Shade: Paint] {
        let c = look.colors.mapValues { dark ? $0.dark : $0.light }
        guard !c.isEmpty else { return [:] }
        var out: [Shade: Paint] = [:]
        let bg = c[.background] ?? (dark ? page.dark : page.light)
        let white: UInt32 = 0xFFFFFF
        let isDark = luminance(bg) < 0.22
        let card = c[.card] ?? (isDark ? mix(bg, white, 0.05) : mix(bg, white, 0.8))
        let panel = c[.panel] ?? (isDark ? mix(bg, white, 0.09) : card)
        // text has to be read on the page and on cards
        let text = readable(c[.text] ?? (isDark ? ink.dark : ink.light), on: [bg, card], 7)
        if c[.background] != nil || c[.card] != nil || c[.panel] != nil || c[.text] != nil || c[.fill] != nil || c[.quiet] != nil {
            out[.background] = Paint(bg); out[.card] = Paint(card); out[.elevated] = Paint(panel)
            out[.text] = Paint(text)
            out[.textSecondary] = Paint(readable(c[.quiet] ?? mix(text, bg, 0.34), on: [bg, card], 4.5))
            out[.textTertiary] = Paint(readable(c[.quiet].map { mix($0, bg, 0.12) } ?? mix(text, bg, 0.44), on: [bg, card], 4))
            out[.placeholder] = Paint(text, 0.68)
            let fill = c[.fill] ?? text, much = c[.fill] == nil ? 1.0 : 3.0
            out[.surfaceSubtle] = Paint(fill, (isDark ? 0.04 : 0.035) * much)
            out[.surface] = Paint(fill, (isDark ? 0.07 : 0.06) * much)
            out[.surfaceStrong] = Paint(fill, (isDark ? 0.12 : 0.09) * much)
            out[.selected] = Paint(text, isDark ? 0.13 : 0.08)
            out[.selectedBorder] = Paint(text, 0.3)
            out[.slider] = isDark ? Paint(text, 0.2) : Paint(mix(bg, white, 0.9))
            out[.paneTint] = Paint(isDark ? bg : panel, isDark ? 0.6 : 0.86)
            out[.askTint] = Paint(isDark ? bg : panel, isDark ? 0.42 : 0.3)
            out[.bar] = Paint(text, 0.28); out[.tick] = Paint(text, 0.32); out[.chart] = Paint(text, 0.68)
            out[.switchOff] = Paint(text, isDark ? 0.2 : 0.16)
            out[.hairline] = Paint(text, 0.09); out[.hairlineStrong] = Paint(text, 0.15)
        }
        if let l = c[.line] { out[.hairline] = Paint(l, 0.7); out[.hairlineStrong] = Paint(l) }
        if c[.accent] != nil || out[.text] != nil {
            // a button has to stand out from the page, and its words from the button
            let accent = apart(c[.accent] ?? text, from: bg, 1.7)
            let on = readable(c[.onAccent] ?? (luminance(accent) < 0.4 ? white : 0x0B0B0C), on: [accent], 4.5)
            out[.accent] = Paint(readable(accent, on: [bg, card], 3))
            out[.prominent] = Paint(accent); out[.onProminent] = Paint(on)
            out[.switchOn] = Paint(accent); out[.switchKnob] = Paint(on)
        }
        if let g = c[.good].map({ readable($0, on: [bg, card], 3) }) { for s in [Shade.good, .fitGood, .phoneDot, .newReply] { out[s] = Paint(g) } }
        if let w = c[.warn].map({ readable($0, on: [bg, card], 3) }) { for s in [Shade.fitWarn, .needsYou, .pinned] { out[s] = Paint(w) } }
        if let d = c[.danger].map({ readable($0, on: [bg, card], 3.5) }) { out[.danger] = Paint(d); out[.fitBad] = Paint(d); out[.dangerSurface] = Paint(d, 0.12) }
        return out
    }

    // MARK: colours

    static func parts(_ c: UInt32) -> [Double] { [Double(c >> 16 & 255) / 255, Double(c >> 8 & 255) / 255, Double(c & 255) / 255] }

    public static func mix(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
        zip(parts(a), parts(b)).reduce(UInt32(0)) { $0 << 8 | UInt32((($1.0 + ($1.1 - $1.0) * t) * 255).rounded()) }
    }

    public static func luminance(_ c: UInt32) -> Double {
        let p = parts(c).map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * p[0] + 0.7152 * p[1] + 0.0722 * p[2]
    }

    public static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// The same colour, moved towards black or white until it can be read on all of these.
    public static func readable(_ c: UInt32, on behind: [UInt32], _ least: Double) -> UInt32 {
        func worst(_ x: UInt32) -> Double { behind.map { contrast(x, $0) }.min() ?? 21 }
        if worst(c) >= least { return c }
        let to: UInt32 = worst(0xFFFFFF) > worst(0x000000) ? 0xFFFFFF : 0x000000
        for k in 1...20 { let x = mix(c, to, Double(k) / 20); if worst(x) >= least { return x } }
        return to
    }

    /// Not the same as what it lies on.
    static func apart(_ c: UInt32, from bg: UInt32, _ least: Double) -> UInt32 { contrast(c, bg) >= least ? c : readable(c, on: [bg], 3) }
}
