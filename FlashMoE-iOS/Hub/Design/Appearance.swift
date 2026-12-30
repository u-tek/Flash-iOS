/*
 * Appearance.swift — the look choices in Settings → Look (the glow's
 * colour, light/dark, text size, font, message style, spacing). Theme reads these, so
 * every screen follows a change at once; the defaults are the designed look.
 */

import SwiftUI
import Observation

@Observable
final class Appearance {
    static let shared = Appearance()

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
        /// Beside the others.
        var short: String {
            switch self {
            case .system: return "iPhone"
            case .small: return "S"
            case .large: return "M"
            case .larger: return "L"
            case .largest: return "XL"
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
        case standard, rounded, mono
        var id: String { rawValue }
        var name: String { rawValue.capitalized }
        var design: Font.Design {
            switch self {
            case .standard: return .default
            case .rounded: return .rounded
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
        glowColour = GlowColour(rawValue: read("glowColour")) ?? .teal
        scheme = Scheme(rawValue: read("scheme")) ?? .system
        textSize = TextSize(rawValue: read("textSize")) ?? .system
        font = FontStyle(rawValue: read("font")) ?? .standard
        messageStyle = MessageStyle(rawValue: read("messageStyle")) ?? .heading
        compact = UserDefaults.standard.bool(forKey: "hub.look.compact")
        glows = !UserDefaults.standard.bool(forKey: "hub.look.noGlow")
    }

    private func save(_ key: String, _ value: String) {
        if let id = Self.settings[key] { Task { @MainActor in AppDesk.shared.noticed(.pick(id, value)) } }
        UserDefaults.standard.set(value, forKey: "hub.look.\(key)")
    }
    private static let settings = ["glowColour": "look.colour", "scheme": "look.scheme", "textSize": "look.size", "font": "look.font", "messageStyle": "look.messages"]

    func reset() {
        glowColour = .teal; scheme = .system; textSize = .system; font = .standard; messageStyle = .heading; compact = false; glows = true
    }
}

/// The app's icon, in the light's colour.
@MainActor
enum AppIcon {
    /// iOS says so in a message of its own, so call this once the colour is settled on.
    static func match(_ c: Appearance.GlowColour) {
        let app = UIApplication.shared
        let want = c == .teal ? nil : "AppIcon-\(c.name)"
        guard app.supportsAlternateIcons, app.alternateIconName != want else { return }
        app.setAlternateIconName(want) { e in
            if let e { DiagnosticsCenter.shared.log("icon: \(e.localizedDescription)") }
        }
    }
}

/// Applies the appearance choices to everything inside (the app's root view).
struct Themed<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var look = Appearance.shared

    var body: some View {
        let base = content
            .tint(Theme.Palette.accent)
            .toggleStyle(InkSwitch())
            .fontDesign(look.font.design)
            .preferredColorScheme(look.scheme.colorScheme)
        TextSteps(own: look.textSize.size, steps: Skin.shared.typeSteps) { base }.modifier(KnowsFold())
    }
}

/// The text size picked in Settings, or the phone's, and a few steps from there for a profile.
private struct TextSteps<Content: View>: View {
    let own: DynamicTypeSize?
    let steps: Int
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var phone

    var body: some View { content.dynamicTypeSize(moved(own ?? phone)) }

    private func moved(_ s: DynamicTypeSize) -> DynamicTypeSize {
        let all = DynamicTypeSize.allCases
        guard steps != 0, let i = all.firstIndex(of: s) else { return s }
        return all[min(all.count - 1, max(0, i + steps))]
    }
}

/// The app's switch: an ink track with a page-coloured knob when it's on (the system's knob
/// is always white, which disappears on a white track).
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
            .frame(minHeight: labels == .hidden ? Theme.Size.iconButton : nil)   // on its own it's all there is to tap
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
