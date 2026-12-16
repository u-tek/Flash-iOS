/*
 * Theme.swift — the app's look in one place.
 *
 * Colours, corner radii, spacing, type and sizes used across the hub's
 * screens. Change a value here and every screen that uses it follows; the
 * shared building blocks (cards, chips, round buttons, bubbles) are in
 * Components.swift. See Design/README.md.
 */

import SwiftUI

enum Theme {
    enum Palette {
        static let accent = Color.accentColor
        /// your messages
        static let userBubble = Color.accentColor.opacity(0.16)
        /// cards, fields and secondary buttons, from faint to strong
        static let surfaceSubtle = Color.secondary.opacity(0.06)
        static let surface = Color.secondary.opacity(0.1)
        static let surfaceStrong = Color.secondary.opacity(0.12)
        static let selected = Color.accentColor.opacity(0.2)
        static let danger = Color.red
        static let dangerSurface = Color.red.opacity(0.08)
        /// the round send / stop / voice buttons
        static let prominent = Color.primary
        static let onProminent = Color.white
        /// composer modes
        static let imageMode = Color.purple
        static let researchMode = Color.blue
        static let searchMode = Color.teal
        static let pinned = Color.orange
        // compatibility badges (FitBadge)
        static let fitGood = Color.green
        static let fitWarn = Color.orange
        static let fitBad = Color.red

        /// Bars and lines in charts (one series).
        static let chart = Color.accentColor
    }

    enum Radius {
        static let bubble: CGFloat = 18
        static let field: CGFloat = 20
        static let card: CGFloat = 12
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
        /// gap between messages in a chat
        static let message: CGFloat = 16
    }

    enum Typography {
        static let body = Font.body
        static let secondary = Font.callout
        static let meta = Font.caption
        static let tiny = Font.caption2
        static let code = Font.caption.monospaced()
        static let chip = Font.caption.weight(.medium)
        static let title = Font.title3.weight(.semibold)
        static let answerTitle = Font.title2.weight(.semibold)
        /// A headline number (Spending's month total).
        static let figure = Font.system(size: 40, weight: .semibold, design: .rounded)
    }

    enum Size {
        /// round buttons in the composer
        static let iconButton: CGFloat = 36
        static let favicon: CGFloat = 16
    }
}
