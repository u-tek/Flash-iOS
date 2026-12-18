/*
 * Theme.swift — the app's look in one place.
 *
 * Colours, corner radii, spacing, type and sizes used across the hub's
 * screens. Change a value here and every screen that uses it follows; the
 * shared building blocks (ask box, source cards, section labels, chips) are in
 * Components.swift. See Design/README.md.
 *
 * The look: a quiet "answer engine" style — warm paper white (near-black in
 * dark mode), one teal accent, hairline borders instead of heavy fills, the
 * question as a page title and the answer as plain readable text.
 */

import SwiftUI
import UIKit

enum Theme {
    enum Palette {
        // MARK: brand
        /// The default accent (Settings → Appearance can pick another).
        static let teal = Color(light: 0x1F7F8C, dark: 0x2FB5C3)
        static var accent: Color { Appearance.shared.accent.color }

        // MARK: backgrounds, from the page up
        /// Behind every screen.
        static let background = Color(light: 0xFBFAF6, dark: 0x191A1A)
        /// Raised panels on the background: the ask box, sheets, menus.
        static let elevated = Color(light: 0xFFFFFF, dark: 0x222424)
        /// Cards, fields and secondary buttons, from faint to strong.
        static let surfaceSubtle = Color(light: 0xF4F3EE, dark: 0x1F2121)
        static let surface = Color(light: 0xEFEEE8, dark: 0x262929)
        static let surfaceStrong = Color(light: 0xE6E5DE, dark: 0x2F3333)
        /// Thin borders and dividers.
        static let hairline = Color(light: 0xE2E1DA, dark: 0x343838)

        // MARK: text
        static let text = Color(light: 0x13343B, dark: 0xE9E9E6)
        static let textSecondary = Color(light: 0x5F6866, dark: 0x9CA3A2)
        static let textTertiary = Color(light: 0x9AA09D, dark: 0x6D7473)

        // MARK: roles
        /// your messages when Settings → Appearance → Messages is Bubble
        static var userBubble: Color { surface }
        /// tinted panels (artifact links, highlights)
        static var accentSurface: Color { accent.opacity(0.1) }
        static var selected: Color { accent.opacity(0.16) }
        static let danger = Color(light: 0xC6352B, dark: 0xF0685E)
        static let dangerSurface = Color(light: 0xC6352B, dark: 0xF0685E).opacity(0.1)
        /// the round send / voice buttons
        static var prominent: Color { accent }
        static let onProminent = Color.white
        /// composer modes
        static var searchMode: Color { accent }
        static let imageMode = Color(light: 0x7A4FD6, dark: 0xA585F0)
        static let researchMode = Color(light: 0x2D6FD1, dark: 0x6EA2F0)
        static let pinned = Color(light: 0xD07A1C, dark: 0xF0A04B)
        // compatibility badges (FitBadge)
        static let fitGood = Color(light: 0x2E8A4E, dark: 0x5CC783)
        static let fitWarn = Color(light: 0xC07A12, dark: 0xF0A94B)
        static let fitBad = Color(light: 0xC6352B, dark: 0xF0685E)

        /// Bars and lines in charts (one series).
        static var chart: Color { accent }
    }

    enum Radius {
        static let bubble: CGFloat = 18
        /// the ask box
        static let askBox: CGFloat = 26
        static let field: CGFloat = 20
        static let card: CGFloat = 14
        static let control: CGFloat = 10
        static let small: CGFloat = 8
    }

    enum Space {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 6
        static let m: CGFloat = 10
        static let l: CGFloat = 14
        static let xl: CGFloat = 16
        static let xxl: CGFloat = 24
        /// left/right margin of a screen's content
        static let page: CGFloat = 18
        /// gap between messages in a chat (Settings → Appearance → Compact)
        static var message: CGFloat { Appearance.shared.compact ? 12 : 20 }
        /// extra space between lines of answer text
        static let line: CGFloat = 3
    }

    enum Typography {
        static let body = Font.body
        static let secondary = Font.callout
        static let meta = Font.footnote
        static let tiny = Font.caption2
        static let code = Font.caption.monospaced()
        static let chip = Font.subheadline.weight(.medium)
        static let title = Font.title3.weight(.semibold)
        /// a question at the top of its answer
        static let question = Font.title2.weight(.medium)
        static let answerTitle = question
        /// "Sources", "Answer", "Related"
        static let section = Font.subheadline.weight(.semibold)
        /// a thread in the Library list
        static let rowTitle = Font.body.weight(.semibold)
        static let rowDetail = Font.subheadline
        /// the app's name on Home
        static let wordmark = Font.system(size: 34, weight: .medium)
        /// A headline number (Spending's month total).
        static let figure = Font.system(size: 40, weight: .semibold, design: .rounded)
    }

    enum Size {
        /// round buttons in the ask box
        static let iconButton: CGFloat = 34
        static let favicon: CGFloat = 16
        static let sourceCard = CGSize(width: 156, height: 74)
        /// the widest a column of text gets (unfolded / iPad)
        static let readableWidth: CGFloat = 760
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
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}
