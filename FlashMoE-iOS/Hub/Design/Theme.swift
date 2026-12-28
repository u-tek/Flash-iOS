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
import HubKit

enum Theme {
    /// the marker over a sentence in a file (its words are then black)
    static let marker = UIColor(red: 1, green: 0.88, blue: 0.54, alpha: 1)

    /// The app's own colours. Screens use `Palette`, where a profile may have others.
    enum Base {
        // MARK: brand
        /// Ink, no colour (colour is kept for status and glows).
        static let accent = Color(light: 0x10121A, dark: 0xEDEDED)
        /// Switches: an ink track with a page-coloured knob.
        static let switchOn = Color(light: 0x10121A, dark: 0xF5F5F5)
        /// the knob of a switch that's on, over `switchOn`
        static let switchKnob = Color(light: 0xFFFFFF, dark: 0x0B0B0C)
        static let switchOff = Color(light: (0x10121A, 0.16), dark: (0xFFFFFF, 0.18))

        // MARK: backgrounds, from the page up
        /// Behind every screen (Night / Polar Mist).
        static let background = Color(light: 0xEDF4FE, dark: 0x0B0B0C)
        /// Raised panels on the background: sheets, menus, cards that must be opaque.
        static let elevated = Color(light: 0xFFFFFF, dark: 0x1F1F21)
        /// Tiles and cards (Diagnostics, artifact cards).
        static let card = Color(light: 0xFFFFFF, dark: 0x161617)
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
        static let text = Color(light: 0x10121A, dark: 0xF5F5F5)
        static let textSecondary = Color(light: 0x4A5163, dark: 0xA9A9AC)
        /// inside the glass: menus (nothing behind may read through) and the ask box (the
        /// light behind it should)
        static let paneTint = Color(light: (0xFFFFFF, 0.86), dark: (0x0B0B0C, 0.6))
        static let askTint = Color(light: (0xFFFFFF, 0.3), dark: (0x0B0B0C, 0.42))
        /// the hint in the ask box, which has the light behind it
        static let placeholder = Color(light: (0x10121A, 0.62), dark: (0xF5F5F5, 0.68))
        static let textTertiary = Color(light: 0x5E6577, dark: 0x8B8B8F)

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
        static let prominent = Color(light: 0x10121A, dark: 0xF5F5F5)
        static let onProminent = Color(light: 0xFFFFFF, dark: 0x0B0B0C)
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
        static let chart = Color(light: (0x10121A, 0.72), dark: (0xF5F5F5, 0.62))
        /// Several in one chart, always in this order: next to each other they can be told apart, colour-blind too.
        static let series = [barTop, Color(light: 0xC45A12, dark: 0xE8712E), Color(light: 0x1F6FBF, dark: 0x4A94E0), Color(light: 0xB38600, dark: 0xC09212),
                             Color(light: 0xC8436F, dark: 0xE0648C), Color(light: 0x3C8F2E, dark: 0x5AA845)]
    }

    /// Every colour, as the profile that's on has it (Skin), or else the app's own.
    enum Palette {
        private static func own(_ s: ProfilePaint.Shade, _ base: Color) -> Color { Skin.shared.colors.isEmpty ? base : Skin.shared.colors[s] ?? base }
        static var accent: Color { own(.accent, Base.accent) }
        static var switchOn: Color { own(.switchOn, Base.switchOn) }
        static var switchKnob: Color { own(.switchKnob, Base.switchKnob) }
        static var switchOff: Color { own(.switchOff, Base.switchOff) }
        static var background: Color { own(.background, Base.background) }
        static var elevated: Color { own(.elevated, Base.elevated) }
        static var card: Color { own(.card, Base.card) }
        static var surfaceSubtle: Color { own(.surfaceSubtle, Base.surfaceSubtle) }
        static var surface: Color { own(.surface, Base.surface) }
        static var surfaceStrong: Color { own(.surfaceStrong, Base.surfaceStrong) }
        static var hairline: Color { own(.hairline, Base.hairline) }
        static var shade: Color { Base.shade }
        static var hairlineStrong: Color { own(.hairlineStrong, Base.hairlineStrong) }
        static var text: Color { own(.text, Base.text) }
        static var textSecondary: Color { own(.textSecondary, Base.textSecondary) }
        static var paneTint: Color { own(.paneTint, Base.paneTint) }
        static var askTint: Color { own(.askTint, Base.askTint) }
        static var placeholder: Color { own(.placeholder, Base.placeholder) }
        static var userBubble: Color { surface }
        static var textTertiary: Color { own(.textTertiary, Base.textTertiary) }
        static var selected: Color { own(.selected, Base.selected) }
        static var slider: Color { own(.slider, Base.slider) }
        static var selectedBorder: Color { own(.selectedBorder, Base.selectedBorder) }
        static var danger: Color { own(.danger, Base.danger) }
        static var dangerSurface: Color { own(.dangerSurface, Base.dangerSurface) }
        static var prominent: Color { own(.prominent, Base.prominent) }
        static var onProminent: Color { own(.onProminent, Base.onProminent) }
        static var searchMode: Color { Base.searchMode }
        static var chatMode: Color { Base.chatMode }
        static var researchMode: Color { Base.researchMode }
        static var imageMode: Color { Base.imageMode }
        static var pinned: Color { own(.pinned, Base.pinned) }
        static var fitGood: Color { own(.fitGood, Base.fitGood) }
        static var fitWarn: Color { own(.fitWarn, Base.fitWarn) }
        static var fitBad: Color { own(.fitBad, Base.fitBad) }
        static var doubt: Color { Base.doubt }
        static var phoneDot: Color { own(.phoneDot, Base.phoneDot) }
        static var cloudDot: Color { Base.cloudDot }
        static var needsYou: Color { own(.needsYou, Base.needsYou) }
        static var working: Color { Base.working }
        static var newReply: Color { own(.newReply, Base.newReply) }
        static var good: Color { own(.good, Base.good) }
        static var barTop: Color { Base.barTop }
        static var bar: Color { own(.bar, Base.bar) }
        static var tick: Color { own(.tick, Base.tick) }
        static var chart: Color { own(.chart, Base.chart) }
        static var series: [Color] { Base.series }
    }

    /// Two colours of soft light: behind the ask box, in status pills and tiles.
    struct Glow: Hashable {
        let a: Color
        let b: Color
        init(_ a: UInt32, _ b: UInt32) { self.a = Color(hex: a); self.b = Color(hex: b) }
        init(_ a: Color, _ b: Color) { self.a = a; self.b = b }
    }

    /// What each state and mode glows in. The ask box shows the model's state while it
    /// works and the mode's colour at rest.
    enum Glows {
        // model states
        static let ready = Glow(0x5BE38A, 0x2ED3C6)
        static let sending = Glow(0x8FE9FF, 0x2E6BFF)
        private static let ownLoading = Glow(0xFF8A3D, 0xFFC24D)
        static var loading: Glow { Skin.shared.states["loading"] ?? ownLoading }
        private static let ownReading = Glow(0xFF4FA3, 0xFF8A5C)
        static var reading: Glow { Skin.shared.states["reading"] ?? ownReading }
        private static let ownThinking = Glow(0x2E6BFF, 0x7CC4FF)
        static var thinking: Glow { Skin.shared.states["thinking"] ?? ownThinking }
        private static let ownWriting = Glow(0x2ED3C6, 0x5BE38A)
        static var writing: Glow { Skin.shared.states["writing"] ?? ownWriting }
        static let done = Glow(0x5BE38A, 0x2ED3C6)
        private static let ownError = Glow(0xFF5A5A, 0xFF7A4D)
        static var error: Glow { Skin.shared.states["error"] ?? ownError }
        private static let ownVoice = Glow(0x7CC4FF, 0x2ED3C6)
        static var voice: Glow { Skin.shared.states["voice"] ?? ownVoice }
        // modes, at rest (search and chat rest in the colour picked in Appearance)
        private static let ownResearch = Glow(0xFF4FA3, 0xFF8A5C)
        static var research: Glow { Skin.shared.states["research"] ?? ownResearch }
        private static let ownImage = Glow(0xFFC24D, 0xFF4FA3)
        static var image: Glow { Skin.shared.states["image"] ?? ownImage }
        /// how a day was, rough to great
        static var moods: [Glow] { [thinking, voice, writing, image, reading] }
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
        static var bubble: CGFloat { 20 * Skin.shared.corners }
        /// the ask box (half its height: a pill until the text wraps)
        static var askBox: CGFloat { 27 * Skin.shared.corners }
        static var field: CGFloat { 20 * Skin.shared.corners }
        /// source cards, artifact cards
        static var card: CGFloat { 16 * Skin.shared.corners }
        /// Diagnostics tiles
        static var tile: CGFloat { 22 * Skin.shared.corners }
        static var control: CGFloat { 12 * Skin.shared.corners }
        static var small: CGFloat { 8 * Skin.shared.corners }
        /// the Home menu's glass pane
        static var panel: CGFloat { 34 * Skin.shared.corners }
        /// small glass panes
        static var pane: CGFloat { 30 * Skin.shared.corners }
        /// a picture on the Create page
        static var canvas: CGFloat { 28 * Skin.shared.corners }
        /// a selected row inside a glass pane
        static var row: CGFloat { 18 * Skin.shared.corners }
        /// the square before a chat, a model, a project
        static var tileSmall: CGFloat { 13 * Skin.shared.corners }
        /// rows that belong together
        static var group: CGFloat { 24 * Skin.shared.corners }
    }

    enum Space {
        static var xxs: CGFloat { 2 * Skin.shared.space }
        static var xs: CGFloat { 4 * Skin.shared.space }
        static var s: CGFloat { 6 * Skin.shared.space }
        static var m: CGFloat { 10 * Skin.shared.space }
        static var l: CGFloat { 14 * Skin.shared.space }
        static var xl: CGFloat { 16 * Skin.shared.space }
        static var xxl: CGFloat { 24 * Skin.shared.space }
        static var xxxl: CGFloat { 32 * Skin.shared.space }
        /// left/right margin of a screen's content
        static var page: CGFloat { 24 * Skin.shared.space }
        /// the same for the list down the left of the unfolded Duo
        static var wideEdge: CGFloat { 44 * Skin.shared.space }
        /// from a row's text back to the dot before it
        static var dot: CGFloat { 15 * Skin.shared.space }
        /// the ask box's distance from the screen's sides
        static var askBox: CGFloat { 12 * Skin.shared.space }
        /// gap between messages in a chat (Settings → Appearance → Compact)
        static var message: CGFloat { (Appearance.shared.compact ? 12 : 20) * Skin.shared.space }
        /// between one question and the next
        static var turn: CGFloat { 40 * Skin.shared.space }
        /// extra space between lines of answer text
        static var line: CGFloat { 4 * Skin.shared.space }
    }

    enum Typography {
        static var body: Font { Skin.shared.type(.body, .regular) }
        static var secondary: Font { Skin.shared.type(.callout, .regular) }
        static var meta: Font { Skin.shared.type(.footnote, .regular) }
        static var tiny: Font { Skin.shared.type(.caption2, .regular) }
        static let code = Font.caption.monospaced()
        static var chip: Font { Skin.shared.type(.subheadline, .regular) }
        static var title: Font { Skin.shared.type(.title3, .semibold) }
        /// a page's name where it stands at the left, large (Chats on the Duo's cover)
        static var pageTitle: Font { Skin.shared.type(size: 26, .semibold) }
        /// a question at the top of its answer: quieter than the answer under it
        static var question: Font { Skin.shared.type(.body, .medium) }
        static var answerTitle: Font { Skin.shared.type(.title2, .semibold) }
        /// what's written in the journal
        static var entry: Font { Skin.shared.type(.title3, .regular) }
        /// text in a small panel under an answer, a chart's labels
        static var aside: Font { Skin.shared.type(.subheadline, .regular) }
        /// small quiet labels (badges, notes): use `.quietLabel()`
        static var label: Font { Skin.shared.type(.caption, .medium) }
        /// a thread in the Library list
        static var rowTitle: Font { Skin.shared.type(.body, .medium) }
        static var rowDetail: Font { Skin.shared.type(.subheadline, .regular) }
        /// Home's greeting: large and light
        static func display(_ size: CGFloat = 36) -> Font { Skin.shared.type(size: size, .light) }
        /// the few words of the opening: large and solid
        static func statement(_ size: CGFloat = 34) -> Font { Skin.shared.type(size: size, .semibold) }
        /// a group's name in a list ("Pinned", "December"): solid, not thin
        static var groupTitle: Font { Skin.shared.type(.title3, .semibold) }
        /// one line about something: the model on Home, a status, a caption
        static var line: Font { Skin.shared.type(.subheadline, .regular) }
        /// the name over a group of rows or a chart ("On your phone", "Last 14 days")
        static var heading: Font { Skin.shared.type(.subheadline, .semibold) }
        /// A headline number (Spending's month total): thin
        static var figure: Font { Skin.shared.type(size: 40, .thin) }
        /// the one headline number on a screen (Spending's month total)
        static var hero: Font { Skin.shared.type(size: 68, .thin) }
        /// a message written your way
        static var sample: Font { Skin.shared.type(size: 26, .medium) }
        /// how long tonight's work takes, and its units
        static var nightTotal: Font { Skin.shared.type(size: 60, .thin) }
        static var nightUnit: Font { Skin.shared.type(size: 25, .light) }
        /// a second headline number (free memory)
        static var heroSmall: Font { Skin.shared.type(size: 52, .thin) }
        /// a number in a gauge or tile
        static var numeral: Font { Skin.shared.type(size: 32, .light) }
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
        static var page: Animation { Skin.shared.spring(0.42, 0.88) }
        /// what unfolds or changes its height: comes to rest without going past
        static var pane: Animation { Skin.shared.spring(0.46, 1) }
        /// a choice sliding to its place, a row under a swipe
        static var quick: Animation { Skin.shared.spring(0.34, 0.76) }
        /// a menu growing out of what was tapped
        static var pop: Animation { Skin.shared.spring(0.38, 0.74) }
        /// a card or a picture growing to a page
        static var grow: Animation { Skin.shared.spring(0.44, 0.84) }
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
