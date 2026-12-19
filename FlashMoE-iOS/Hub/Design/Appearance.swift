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
            case .system: return "Like the rest of the iPhone"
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
        scheme = Scheme(rawValue: read("scheme")) ?? .system
        textSize = TextSize(rawValue: read("textSize")) ?? .system
        font = FontStyle(rawValue: read("font")) ?? .standard
        messageStyle = MessageStyle(rawValue: read("messageStyle")) ?? .heading
        compact = UserDefaults.standard.bool(forKey: "hub.look.compact")
        glows = !UserDefaults.standard.bool(forKey: "hub.look.noGlow")
    }

    private func save(_ key: String, _ value: String) { UserDefaults.standard.set(value, forKey: "hub.look.\(key)") }

    func reset() {
        accent = .system; scheme = .system; textSize = .system; font = .standard; messageStyle = .heading; compact = false; glows = true
    }
}

/// Applies the appearance choices to everything inside (the app's root view).
struct Themed<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var look = Appearance.shared

    var body: some View {
        let base = content
            .tint(look.accent.color)
            .toggleStyle(SwitchTint(on: look.accent == .system ? Theme.Palette.switchOn : look.accent.color))
            .fontDesign(look.font.design)
            .preferredColorScheme(look.scheme.colorScheme)
        if let size = look.textSize.size {
            base.dynamicTypeSize(size)
        } else {
            base
        }
    }
}


/// Switches in the accent colour, or green when the accent is ink (an ink track would hide
/// the white knob in dark mode). Toggles that pick their own style keep it.
struct SwitchTint: ToggleStyle {
    let on: Color
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration).toggleStyle(.switch).tint(on)
    }
}
