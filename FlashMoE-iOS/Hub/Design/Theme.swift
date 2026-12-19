/*
 * Theme.swift — the app's look in one place.
 *
 * Colours, glows, corner radii, spacing, type and sizes used across the hub's
 * screens. Change a value here and every screen that uses it follows; the
 * shared building blocks (ask box, glow, status pill, mode switch, source
 * cards, chips) are in Components.swift. See Design/README.md.
 *
 * The look, "Aurora": a dark night page (pale "polar mist" in light mode),
 * soft coloured light behind the things that matter (the ask box glows in the
 * colour of what the model is doing), Liquid Glass for the few floating
 * controls, small mono labels, thin numbers and dot-matrix digits for live
 * readouts. Glows are plain gradients (no blur filters, no running animation),
 * so the GPU stays free for the models.
 */

import SwiftUI
import UIKit

enum Theme {
    enum Palette {
        // MARK: brand
        /// The default accent: ink, no colour (colour is kept for status and glows).
        /// Settings → Appearance can pick a colour instead.
        static let mono = Color(light: 0x10121A, dark: 0xECEAF2)
        /// Orchid, the old default (still a choice in Appearance).
        static let orchid = Color(light: 0x6B3FA0, dark: 0xC2A3FF)
        /// Switches when the accent is ink (ink tracks hide a white knob).
        static let switchOn = Color(light: 0x1C8F4C, dark: 0x34C77B)
        static var accent: Color { Appearance.shared.accent.color }
        /// Blackberry Jam: deep fields such as the selected chip.
        static let blackberry = Color(light: 0x5B2C6F, dark: 0x5B2C6F)

        // MARK: backgrounds, from the page up
        /// Behind every screen (Night / Polar Mist).
        static let background = Color(light: 0xEDF4FE, dark: 0x0B0B10)
        /// Raised panels on the background: sheets, menus, cards that must be opaque.
        static let elevated = Color(light: 0xFFFFFF, dark: 0x1E1E28)
        /// Tiles and cards (Diagnostics, artifact cards).
        static let card = Color(light: 0xFFFFFF, dark: 0x15151C)
        /// Fills for cards, fields and secondary buttons, from faint to strong.
        static let surfaceSubtle = Color(light: (0x10121A, 0.035), dark: (0xFFFFFF, 0.04))
        static let surface = Color(light: (0x10121A, 0.06), dark: (0xFFFFFF, 0.07))
        static let surfaceStrong = Color(light: (0x10121A, 0.09), dark: (0xFFFFFF, 0.12))
        /// Thin borders and dividers.
        static let hairline = Color(light: (0x10121A, 0.08), dark: (0xFFFFFF, 0.09))
        static let hairlineStrong = Color(light: (0x10121A, 0.14), dark: (0xFFFFFF, 0.15))

        // MARK: text
        static let text = Color(light: 0x10121A, dark: 0xF4F2F8)
        static let textSecondary = Color(light: 0x4A5163, dark: 0xA9A6B8)
        static let textTertiary = Color(light: 0x5E6577, dark: 0x8A8799)

        // MARK: roles
        /// your messages when Settings → Appearance → Messages is Bubble
        static var userBubble: Color { surface }
        /// tinted panels (artifact links, highlights)
        static var accentSurface: Color { accent.opacity(0.1) }
        /// a selected chip or row
        static let selected = Color(light: (0x10121A, 0.08), dark: (0xFFFFFF, 0.13))
        static let selectedBorder = Color(light: (0x10121A, 0.28), dark: (0xFFFFFF, 0.3))
        static let danger = Color(light: 0xD03A3A, dark: 0xFF5A5A)
        static let dangerSurface = Color(light: (0xD03A3A, 0.1), dark: (0xFF5A5A, 0.12))
        /// the round send button: white on Night, ink on Polar Mist
        static let prominent = Color(light: 0x10121A, dark: 0xF4F2F8)
        static let onProminent = Color(light: 0xFFFFFF, dark: 0x0B0B10)
        /// composer modes (text and icons; their glows are in Theme.Glows)
        static let searchMode = Color(light: 0x0E8C84, dark: 0x2ED3C6)
        static let chatMode = Color(light: 0x5B43D6, dark: 0x8B6CFF)
        static let researchMode = Color(light: 0xC2307A, dark: 0xFF4FA3)
        static let imageMode = Color(light: 0xB06A00, dark: 0xFFC24D)
        static let pinned = Color(light: 0xC45A12, dark: 0xFF8A3D)
        // compatibility badges (FitBadge)
        static let fitGood = Color(light: 0x1C8F4C, dark: 0x5BE38A)
        static let fitWarn = Color(light: 0xC45A12, dark: 0xFF8A3D)
        static let fitBad = Color(light: 0xD03A3A, dark: 0xFF5A5A)

        /// Bars and lines in charts (one series).
        static var chart: Color { accent }
    }

    /// Two colours of soft light: behind the ask box, in status pills and tiles.
    struct Glow: Hashable {
        let a: Color
        let b: Color
        init(_ a: UInt32, _ b: UInt32) { self.a = Color(hex: a); self.b = Color(hex: b) }
    }

    /// What each state and mode glows in. The ask box shows the model's state while it
    /// works and the mode's colour at rest.
    enum Glows {
        // model states
        static let ready = Glow(0x5BE38A, 0x2ED3C6)
        static let loading = Glow(0xFF8A3D, 0xFFC24D)
        static let reading = Glow(0xFF4FA3, 0xB15CFF)
        static let thinking = Glow(0x8B6CFF, 0x5B8CFF)
        static let writing = Glow(0x2ED3C6, 0x5BE38A)
        static let error = Glow(0xFF5A5A, 0xFF8A3D)
        // modes, at rest
        static let search = Glow(0x2ED3C6, 0x2E6BFF)
        static let chat = Glow(0x8B6CFF, 0xC2A3FF)
        static let research = Glow(0xFF4FA3, 0xFF8A3D)
        static let image = Glow(0xFFC24D, 0xFF8A3D)

        /// How strong glows are: light pages need less to read as colour.
        static func strength(_ scheme: ColorScheme) -> Double { scheme == .dark ? 0.55 : 0.32 }
        /// How long a glow takes to change colour (none with Reduce Motion).
        static let change = Animation.easeInOut(duration: 0.7)
    }

    enum Radius {
        static let bubble: CGFloat = 20
        /// the ask box
        static let askBox: CGFloat = 26
        static let field: CGFloat = 20
        /// source cards, artifact cards
        static let card: CGFloat = 16
        /// Diagnostics tiles
        static let tile: CGFloat = 22
        static let control: CGFloat = 12
        static let small: CGFloat = 8
        /// a segment of the mode switch
        static let segment: CGFloat = 14
        /// the Home menu's glass pane
        static let panel: CGFloat = 32
    }

    enum Space {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 6
        static let m: CGFloat = 10
        static let l: CGFloat = 14
        static let xl: CGFloat = 16
        static let xxl: CGFloat = 24
        static let xxxl: CGFloat = 32
        /// left/right margin of a screen's content
        static let page: CGFloat = 20
        /// gap between messages in a chat (Settings → Appearance → Compact)
        static var message: CGFloat { Appearance.shared.compact ? 12 : 20 }
        /// extra space between lines of answer text
        static let line: CGFloat = 4
    }

    enum Typography {
        static let body = Font.body
        static let secondary = Font.callout
        static let meta = Font.footnote
        static let tiny = Font.caption2
        static let code = Font.caption.monospaced()
        static let chip = Font.subheadline
        static let title = Font.title3.weight(.semibold)
        /// a question at the top of its answer
        static let question = Font.title2.weight(.medium)
        static let answerTitle = question
        /// small uppercase labels ("SOURCES · 6", "SPEED"): use `.monoLabel()`
        static let label = Font.system(.caption2, design: .monospaced).weight(.medium)
        /// "Sources", "Answer", "Related"
        static let section = label
        /// a thread in the Library list
        static let rowTitle = Font.body.weight(.medium)
        static let rowDetail = Font.subheadline
        /// Home's greeting: large and light
        static let display = Font.system(size: 38, weight: .light)
        /// month headers in the Library
        static let month = Font.system(size: 40, weight: .thin)
        /// a group's name in a list ("Pinned", "December"): solid, not thin
        static let groupTitle = Font.system(size: 26, weight: .semibold)
        /// the app's name
        static let wordmark = Font.system(size: 30, weight: .light)
        /// A headline number (Spending's month total): thin
        static let figure = Font.system(size: 40, weight: .thin)
        /// the one headline number on a screen (Spending's month total)
        static let hero = Font.system(size: 60, weight: .thin)
        /// a number in a gauge or tile
        static let numeral = Font.system(size: 28, weight: .thin)
        /// Dot-matrix digits for live readouts (speed, tokens, memory).
        static func dots(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
            .custom("Doto-Bold", size: size, relativeTo: style)
        }
    }

    enum Size {
        /// round buttons in the ask box
        static let iconButton: CGFloat = 36
        static let favicon: CGFloat = 16
        static let sourceCard = CGSize(width: 156, height: 78)
        /// the widest a column of text gets (unfolded / iPad)
        static let readableWidth: CGFloat = 720
        /// a screen at least this wide gets the roomy layout (iPhone Duo unfolded)
        static let wide: CGFloat = 600
        /// the mode switch: tall with labels; short on small screens (Duo folded)
        static let segment: CGFloat = 58
        static let segmentCompact: CGFloat = 44
    }

    enum Shadow {
        static let askBox = Color.black.opacity(0.06)
        static let askBoxRadius: CGFloat = 12
    }
}

extension Color {
    /// One colour for light appearance and one for dark (0xRRGGBB).
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light) })
    }

    /// Light and dark colours with their own opacity: `Color(light: (0x10121A, 0.08), dark: (0xFFFFFF, 0.09))`.
    init(light: (UInt32, Double), dark: (UInt32, Double)) {
        self.init(uiColor: UIColor {
            $0.userInterfaceStyle == .dark ? UIColor(rgb: dark.0, alpha: dark.1) : UIColor(rgb: light.0, alpha: light.1)
        })
    }

    /// The same colour in light and dark (glows).
    init(hex: UInt32) { self.init(uiColor: UIColor(rgb: hex)) }
}

extension UIColor {
    convenience init(rgb: UInt32, alpha: Double = 1) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255, alpha: CGFloat(alpha))
    }
}
