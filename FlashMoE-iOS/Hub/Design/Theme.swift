/*
 * Theme.swift — the app's look in one place.
 *
 * Colours, glows, corner radii, spacing, type and sizes used across the hub's
 * screens. Change a value here and every screen that uses it follows; the
 * shared building blocks (chips, suggestion rows, gauges, buttons) are in
 * Components.swift, the moving light in AskLight.swift. See Design/README.md.
 *
 * The look, "Aurora": a dark night page (pale "polar mist" in light mode), ink
 * text, and one band of soft coloured light behind the ask box that shows what
 * the model is doing. Liquid Glass is only on floating controls (the ask box,
 * its menu, the Home menu, the model pill). Everything else is monochrome:
 * colour means status. The light is plain gradients that move by transform (no
 * blur), and it's still whenever nothing is happening, so the GPU stays free
 * for the models.
 */

import SwiftUI
import UIKit

enum Theme {
    /// the marker over a sentence in a file (its words are then black)
    static let marker = UIColor(red: 1, green: 0.88, blue: 0.54, alpha: 1)

    enum Palette {
        // MARK: brand
        /// Ink, no colour (colour is kept for status and glows).
        static let accent = Color(light: 0x10121A, dark: 0xECEAF2)
        /// Switches: an ink track with a page-coloured knob.
        static let switchOn = Color(light: 0x10121A, dark: 0xF4F2F8)
        /// the knob of a switch that's on, over `switchOn`
        static let switchKnob = Color(light: 0xFFFFFF, dark: 0x0B0B10)
        static let switchOff = Color(light: (0x10121A, 0.16), dark: (0xFFFFFF, 0.18))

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
        /// over a page that's been moved aside
        static let shade = Color(light: (0x141E3C, 0.24), dark: (0x000000, 0.5))
        static let hairlineStrong = Color(light: (0x10121A, 0.14), dark: (0xFFFFFF, 0.15))

        // MARK: text
        static let text = Color(light: 0x10121A, dark: 0xF4F2F8)
        static let textSecondary = Color(light: 0x4A5163, dark: 0xA9A6B8)
        /// inside the glass: menus (nothing behind may read through) and the ask box (the
        /// light behind it should)
        static let paneTint = Color(light: (0xFFFFFF, 0.86), dark: (0x0B0B10, 0.6))
        static let askTint = Color(light: (0xFFFFFF, 0.3), dark: (0x0B0B10, 0.42))
        /// the hint in the ask box, which has the light behind it
        static let placeholder = Color(light: (0x10121A, 0.62), dark: (0xF4F2F8, 0.68))
        static let textTertiary = Color(light: 0x5E6577, dark: 0x8A8799)

        // MARK: roles
        /// your messages when Settings → Appearance → Messages is Bubble
        static var userBubble: Color { surface }
        /// a selected chip or row
        static let selected = Color(light: (0x10121A, 0.08), dark: (0xFFFFFF, 0.13))
        /// what slides along a row of choices
        static let slider = Color(light: (0xFFFFFF, 1), dark: (0xFFFFFF, 0.2))
        static let selectedBorder = Color(light: (0x10121A, 0.28), dark: (0xFFFFFF, 0.3))
        static let danger = Color(light: 0xD03A3A, dark: 0xFF5A5A)
        static let dangerSurface = Color(light: (0xD03A3A, 0.1), dark: (0xFF5A5A, 0.12))
        /// the round send button: white on Night, ink on Polar Mist
        static let prominent = Color(light: 0x10121A, dark: 0xF4F2F8)
        static let onProminent = Color(light: 0xFFFFFF, dark: 0x0B0B10)
        /// composer modes (text and icons; their glows are in Theme.Glows)
        static let searchMode = Color(light: 0x0E8C84, dark: 0x2ED3C6)
        static let chatMode = Color(light: 0x1F6FBF, dark: 0x7CC4FF)
        static let researchMode = Color(light: 0xC2307A, dark: 0xFF4FA3)
        static let imageMode = Color(light: 0xB06A00, dark: 0xFFC24D)
        static let pinned = Color(light: 0xC45A12, dark: 0xFF8A3D)
        // compatibility badges (FitBadge)
        static let fitGood = Color(light: 0x1C8F4C, dark: 0x5BE38A)
        static let fitWarn = Color(light: 0xC45A12, dark: 0xFF8A3D)
        static let fitBad = Color(light: 0xD03A3A, dark: 0xFF5A5A)

        /// Words the model wasn't sure of: a dotted line under them.
        static let doubt = Color(light: (0xB06A00, 0.9), dark: (0xFFC24D, 0.85))
        /// where a question goes: stays on the phone, or leaves it
        static let phoneDot = Color(light: 0x1C8F4C, dark: 0x5BE38A)
        static let cloudDot = Color(light: 0x1F6FBF, dark: 0x7CC4FF)
        /// a chat's dot in the list: it needs you, it's working, it has a reply you haven't seen
        static let needsYou = Color(light: 0xB06A00, dark: 0xFFC24D)
        static let working = Color(light: 0x1F6FBF, dark: 0x7CC4FF)
        static let newReply = Color(light: 0x1C8F4C, dark: 0x5BE38A)
        /// something that was checked and holds
        static let good = Color(light: 0x1C8F4C, dark: 0x5BE38A)
        /// the longest bar in an answer's chart, and the others
        static let barTop = Color(light: 0x12A89C, dark: 0x2ED3C6)
        static let bar = Color(light: (0x10121A, 0.24), dark: (0xFFFFFF, 0.3))
        /// marks for the questions in a long chat
        static let tick = Color(light: (0x10121A, 0.3), dark: (0xFFFFFF, 0.35))

        /// Bars and lines in charts (one series).
        static let chart = Color(light: (0x10121A, 0.72), dark: (0xF4F2F8, 0.62))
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
        static let sending = Glow(0x8FE9FF, 0x2E6BFF)
        static let loading = Glow(0xFF8A3D, 0xFFC24D)
        static let reading = Glow(0xFF4FA3, 0xFF8A5C)
        static let thinking = Glow(0x2E6BFF, 0x7CC4FF)
        static let writing = Glow(0x2ED3C6, 0x5BE38A)
        static let done = Glow(0x5BE38A, 0x2ED3C6)
        static let error = Glow(0xFF5A5A, 0xFF7A4D)
        static let voice = Glow(0x7CC4FF, 0x2ED3C6)
        // modes, at rest (search and chat rest in the colour picked in Appearance)
        static let research = Glow(0xFF4FA3, 0xFF8A5C)
        static let image = Glow(0xFFC24D, 0xFF4FA3)
        /// how a day was, rough to great
        static let moods = [thinking, voice, writing, image, reading]
        // the colours to pick from (the app icons are drawn from these: tools/icons/make_icons.py)
        static let teal = Glow(0x2ED3C6, 0x2E6BFF)
        static let ice = Glow(0x8CCBF5, 0x4A86DC)
        static let green = Glow(0x5BE38A, 0x12A89C)
        static let gold = Glow(0xFFC24D, 0xFF7A3D)
        static let coral = Glow(0xFF8A5C, 0xFF4FA3)
        static let silver = Glow(0xA9AEBD, 0x666D80)

        /// How strong the light is: pale pages need less to read as colour.
        static func strength(_ scheme: ColorScheme) -> Double { scheme == .dark ? 1 : 0.62 }
        /// How long a glow takes to change colour (none with Reduce Motion).
        static let change = Animation.easeInOut(duration: 0.7)
    }

    enum Radius {
        static let bubble: CGFloat = 20
        /// the ask box (half its height: a pill until the text wraps)
        static let askBox: CGFloat = 27
        static let field: CGFloat = 20
        /// source cards, artifact cards
        static let card: CGFloat = 16
        /// Diagnostics tiles
        static let tile: CGFloat = 22
        static let control: CGFloat = 12
        static let small: CGFloat = 8
        /// the Home menu's glass pane
        static let panel: CGFloat = 34
        /// small glass panes
        static let pane: CGFloat = 30
        /// a picture on the Create page
        static let canvas: CGFloat = 28
        /// a selected row inside a glass pane
        static let row: CGFloat = 18
        /// the square before a chat, a model, a project
        static let tileSmall: CGFloat = 13
        /// rows that belong together
        static let group: CGFloat = 24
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
        static let page: CGFloat = 24
        /// the same for the list down the left of the unfolded Duo
        static let wideEdge: CGFloat = 44
        /// from a row's text back to the dot before it
        static let dot: CGFloat = 15
        /// the ask box's distance from the screen's sides
        static let askBox: CGFloat = 12
        /// gap between messages in a chat (Settings → Appearance → Compact)
        static var message: CGFloat { Appearance.shared.compact ? 12 : 20 }
        /// between one question and the next
        static let turn: CGFloat = 40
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
        /// a page's name where it stands at the left, large (Chats on the Duo's cover)
        static let pageTitle = Font.system(size: 26, weight: .semibold)
        /// a question at the top of its answer: quieter than the answer under it
        static let question = Font.body.weight(.medium)
        static let answerTitle = Font.title2.weight(.semibold)
        /// what's written in the journal
        static let entry = Font.title3.weight(.regular)
        /// text in a small panel under an answer, a chart's labels
        static let aside = Font.subheadline
        /// small quiet labels (badges, notes): use `.quietLabel()`
        static let label = Font.caption.weight(.medium)
        /// a thread in the Library list
        static let rowTitle = Font.body.weight(.medium)
        static let rowDetail = Font.subheadline
        /// Home's greeting: large and light
        static func display(_ size: CGFloat = 36) -> Font { .system(size: size, weight: .light) }
        /// the few words of the opening: large and solid
        static func statement(_ size: CGFloat = 34) -> Font { .system(size: size, weight: .semibold) }
        /// a group's name in a list ("Pinned", "December"): solid, not thin
        static let groupTitle = Font.title3.weight(.semibold)
        /// one line about something: the model on Home, a status, a caption
        static let line = Font.subheadline
        /// the name over a group of rows or a chart ("On your phone", "Last 14 days")
        static let heading = Font.subheadline.weight(.semibold)
        /// A headline number (Spending's month total): thin
        static let figure = Font.system(size: 40, weight: .thin)
        /// the one headline number on a screen (Spending's month total)
        static let hero = Font.system(size: 68, weight: .thin)
        /// a message written your way
        static let sample = Font.system(size: 26, weight: .medium)
        /// how long tonight's work takes, and its units
        static let nightTotal = Font.system(size: 60, weight: .thin)
        static let nightUnit = Font.system(size: 25, weight: .light)
        /// a second headline number (free memory)
        static let heroSmall = Font.system(size: 52, weight: .thin)
        /// a number in a gauge or tile
        static let numeral = Font.system(size: 32, weight: .light)
        /// Dot-matrix digits for live readouts (speed, tokens, memory).
        static func dots(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
            .custom("Doto-Bold", size: size, relativeTo: style)
        }
    }

    /// The panel under the page: search, the places and your chats.
    enum Panel {
        static let width: CGFloat = 334
        /// on the Duo's cover
        static let cover: CGFloat = 374
        static let edge: CGFloat = 20
        /// how far it comes in with the page
        static let slide: CGFloat = 70
        /// the moved page's corners
        static let corner: CGFloat = 44
    }

    enum Size {
        /// the square before a chat, a model, a project
        static let tile: CGFloat = 42
        /// a place in the panel
        static let place: CGFloat = 74
        static let placeSmall: CGFloat = 52
        static let searchField: CGFloat = 46
        /// a choice you can slide along
        static let seg: CGFloat = 40
        /// round buttons in the ask box and the menus
        static let iconButton: CGFloat = 44
        /// a row in a glass pane
        static let paneRow: CGFloat = 48
        /// a row in a short list of choices at the foot of the screen
        static let choiceRow: CGFloat = 52
        /// the search field and the round button beside it
        static let footBar: CGFloat = 54
        /// the pane of snooze choices beside the list (Duo unfolded)
        static let sidePane: CGFloat = 380
        static let favicon: CGFloat = 20
        /// the widest a column of text gets (unfolded / iPad)
        static let readableWidth: CGFloat = 720
        /// the widest a picture in a chat gets
        static let chatPicture: CGFloat = 360
        /// the short answer at the start of a reply (LeadText), and longer ones
        static let lead: CGFloat = 30
        static let leadLong: CGFloat = 25
        /// a bar in an answer's chart
        static let bar: CGFloat = 8
        /// the chat list beside the page (iPhone Duo unfolded)
        static let sideList: CGFloat = 340
        /// how far it can be dragged, and where letting go folds it away
        static let sideListRange: ClosedRange<CGFloat> = 290...430
        static let sideListFolds: CGFloat = 170
        /// a small menu that opens out of a title
        static let titleMenu: CGFloat = 236
        /// an answer's sources beside it, and one of their pages: about as wide as a phone
        static let sourceList: CGFloat = 220
        static let sourcePage: CGFloat = 390
        /// the chat list shows from this window width up (not on the unfolded Duo held upright)
        static let sideNeeds: CGFloat = 850
        /// how far down the clock and the battery reach on the unfolded Duo's right edge, and how wide they are
        static let clockColumn: CGFloat = 118
        static let clockWidth: CGFloat = 84
        /// a screen at least this wide gets the roomy layout (iPhone Duo unfolded)
        static let wide: CGFloat = 600
    }

    /// How things move: springs, so a thing can be caught and turned round on its way. Nothing
    /// repeats on its own.
    enum Motion {
        /// pages, panels and rows that change places; what a finger lets go of
        static let page = Animation.spring(response: 0.42, dampingFraction: 0.88)
        /// what unfolds or changes its height: comes to rest without going past
        static let pane = Animation.spring(response: 0.46, dampingFraction: 1)
        /// a choice sliding to its place, a row under a swipe
        static let quick = Animation.spring(response: 0.34, dampingFraction: 0.76)
        /// a menu growing out of what was tapped
        static let pop = Animation.spring(response: 0.38, dampingFraction: 0.74)
        /// a card or a picture growing to a page
        static let grow = Animation.spring(response: 0.44, dampingFraction: 0.84)
        /// with Reduce Motion on
        static let plain = Animation.easeOut(duration: 0.16)
        /// `page` for something let go of at a speed (in parts of the way that's left, a second)
        static func thrown(_ speed: Double) -> Animation {
            .interpolatingSpring(Spring(response: 0.42, dampingRatio: 0.88), initialVelocity: min(14, max(-14, speed)))
        }
        /// numbers rolling to a new value
        static let roll = Animation.snappy(duration: 0.6)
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
