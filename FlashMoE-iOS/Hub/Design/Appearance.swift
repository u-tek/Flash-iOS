/*
 * Appearance.swift — the look choices in Settings → Appearance (accent colour,
 * light/dark, text size, font, message style, spacing). Theme reads these, so
 * every screen follows a change at once; the defaults are the designed look.
 */

import SwiftUI
import Observation

@Observable
final class Appearance {
    static let shared = Appearance()

    enum Accent: String, CaseIterable, Identifiable {
        case system, orchid, blue, indigo, purple, pink, red, orange, green, teal, graphite
        var id: String { rawValue }
        var name: String { self == .system ? "Default (ink)" : rawValue.capitalized }
        var color: Color {
            switch self {
            case .system: return Theme.Palette.mono
            case .orchid: return Theme.Palette.orchid
            case .blue: return .blue
            case .indigo: return .indigo
            case .purple: return .purple
            case .pink: return .pink
            case .red: return .red
            case .orange: return .orange
            case .green: return .green
            case .teal: return .teal
            case .graphite: return .gray
            }
        }
    }

    /// The light behind the ask box at rest, and the app's icon.
    enum GlowColour: String, CaseIterable, Identifiable {
        case teal, ice, green, gold, coral, silver
        var id: String { rawValue }
        var name: String { rawValue.capitalized }
        var glow: Theme.Glow {
            switch self {
            case .teal: return Theme.Glows.teal
            case .ice: return Theme.Glows.ice
            case .green: return Theme.Glows.green
            case .gold: return Theme.Glows.gold
            case .coral: return Theme.Glows.coral
            case .silver: return Theme.Glows.silver
            }
        }
    }

    enum Scheme: String, CaseIterable, Identifiable {
        case system, light, dark
        var id: String { rawValue }
        var name: String { self == .system ? "Automatic" : rawValue.capitalized }
        var colorScheme: ColorScheme? { self == .light ? .light : self == .dark ? .dark : nil }
    }

    enum TextSize: String, CaseIterable, Identifiable {
        case system, small, large, larger, largest
        var id: String { rawValue }
        var name: String {
            switch self {
            case .system: return "Same as iPhone"
            case .small: return "Small"
            case .large: return "Standard"
            case .larger: return "Larger"
            case .largest: return "Largest"
            }
        }
        var size: DynamicTypeSize? {
            switch self {
            case .system: return nil
            case .small: return .small
            case .large: return .large
            case .larger: return .xLarge
            case .largest: return .xxxLarge
            }
        }
    }

    enum FontStyle: String, CaseIterable, Identifiable {
        case standard, rounded, serif, mono
        var id: String { rawValue }
        var name: String { self == .mono ? "Monospaced" : rawValue.capitalized }
        var design: Font.Design {
            switch self {
            case .standard: return .default
            case .rounded: return .rounded
            case .serif: return .serif
            case .mono: return .monospaced
            }
        }
    }

    enum MessageStyle: String, CaseIterable, Identifiable {
        /// your message as the title of its answer (the default)
        case heading, bubble, outline, plain
        var id: String { rawValue }
        var name: String { self == .heading ? "Title" : rawValue.capitalized }
    }

    var accent: Accent { didSet { save("accent", accent.rawValue) } }
    var glowColour: GlowColour { didSet { save("glowColour", glowColour.rawValue) } }
    var scheme: Scheme { didSet { save("scheme", scheme.rawValue) } }
    var textSize: TextSize { didSet { save("textSize", textSize.rawValue) } }
    var font: FontStyle { didSet { save("font", font.rawValue) } }
    var messageStyle: MessageStyle { didSet { save("messageStyle", messageStyle.rawValue) } }
    var compact: Bool { didSet { UserDefaults.standard.set(compact, forKey: "hub.look.compact") } }
    /// the coloured light behind the ask box and status (Theme.Glows); off = plain page
    var glows: Bool { didSet { UserDefaults.standard.set(!glows, forKey: "hub.look.noGlow") } }

    private init() {
        func read(_ k: String) -> String { UserDefaults.standard.string(forKey: "hub.look.\(k)") ?? "" }
        accent = Accent(rawValue: read("accent")) ?? .system
        glowColour = GlowColour(rawValue: read("glowColour")) ?? .teal
        scheme = Scheme(rawValue: read("scheme")) ?? .system
        textSize = TextSize(rawValue: read("textSize")) ?? .system
        font = FontStyle(rawValue: read("font")) ?? .standard
        messageStyle = MessageStyle(rawValue: read("messageStyle")) ?? .heading
        compact = UserDefaults.standard.bool(forKey: "hub.look.compact")
        glows = !UserDefaults.standard.bool(forKey: "hub.look.noGlow")
    }

    private func save(_ key: String, _ value: String) { if !UIDemo.isOn { UserDefaults.standard.set(value, forKey: "hub.look.\(key)") } }

    func reset() {
        accent = .system; glowColour = .teal; scheme = .system; textSize = .system; font = .standard; messageStyle = .heading; compact = false; glows = true
    }
}

/// Applies the appearance choices to everything inside (the app's root view).
struct Themed<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var look = Appearance.shared
    @State private var start = FirstLaunch.shared

    var body: some View {
        let base = content
            .tint(look.accent.color)
            .toggleStyle(InkSwitch(on: look.accent == .system ? Theme.Palette.switchOn : look.accent.color,
                                   knob: look.accent == .system ? Theme.Palette.switchKnob : .white))
            .fontDesign(look.font.design)
            .preferredColorScheme(start.phase == .showing ? .dark : look.scheme.colorScheme)   // the opening is dark
        if let size = look.textSize.size {
            base.dynamicTypeSize(size)
        } else {
            base
        }
    }
}

/// The app's switch: an ink track with a page-coloured knob when it's on (the system's knob
/// is always white, which disappears on a white track), or the accent picked in Settings.
/// The whole row is tappable. Toggles that pick their own style keep it.
struct InkSwitch: ToggleStyle {
    var on: Color = Theme.Palette.switchOn
    var knob: Color = Theme.Palette.switchKnob
    @Environment(\.isEnabled) private var enabled
    @Environment(\.labelsVisibility) private var labels

    func makeBody(configuration: Configuration) -> some View {
        Button {
            withAnimation(Theme.Motion.quick) { configuration.isOn.toggle() }
        } label: {
            HStack(spacing: Theme.Space.m) {
                if labels != .hidden {
                    configuration.label.frame(maxWidth: .infinity, alignment: .leading)
                }
                Capsule().fill(configuration.isOn ? on : Theme.Palette.switchOff)
                    .frame(width: 51, height: 31)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(configuration.isOn ? knob : .white)
                            .frame(width: 25, height: 25)
                            .padding(3)
                            .shadow(color: .black.opacity(configuration.isOn ? 0 : 0.18), radius: 2, y: 1)
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.4)
        .sensoryFeedback(.selection, trigger: configuration.isOn)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }
}
