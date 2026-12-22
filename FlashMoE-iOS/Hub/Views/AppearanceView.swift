/*
 * AppearanceView.swift — Settings → Appearance: colour, light/dark, text size,
 * font, message style and spacing, with a live sample chat. Changes apply to
 * the whole app straight away (Appearance.swift).
 */

import SwiftUI
import HubKit

struct AppearanceView: View {
    @Bindable private var look = Appearance.shared
    @Environment(AppRouter.self) private var router

    private let sample: [Message] = [
        .user("What's a good name for a grey cat?"),
        Message(role: .assistant, parts: [.text("A few ideas:\n\n- **Ash**: short and easy to call\n- **Pebble**: round and calm\n- **Earl Grey**: for a cat with dignity")],
                modelLabel: nil),
    ]

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: Theme.Space.message) {
                    ForEach(sample) { MessageView(message: $0) }
                }
                .padding(.vertical, Theme.Space.s)
            } header: { Text("Preview") }

            Section("Colour") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44))], spacing: Theme.Space.l) {
                    ForEach(Appearance.Accent.allCases) { a in
                        Button { look.accent = a } label: {
                            Circle().fill(a.color).frame(width: 34, height: 34)
                                .overlay {
                                    if look.accent == a {
                                        Image(systemName: "checkmark").font(.footnote.weight(.bold)).foregroundStyle(.white)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(a.name)
                        .accessibilityAddTraits(look.accent == a ? .isSelected : [])
                    }
                }
                .padding(.vertical, Theme.Space.xs)
                Picker("Light or dark", selection: $look.scheme) {
                    ForEach(Appearance.Scheme.allCases) { Text($0.name).tag($0) }
                }
            }

            Section("Glow and icon") {
                GlowSwatches().padding(.vertical, Theme.Space.xs)
                Toggle("Coloured glow", isOn: $look.glows)
            }

            Section("Text") {
                Picker("Size", selection: $look.textSize) {
                    ForEach(Appearance.TextSize.allCases) { Text($0.name).tag($0) }
                }
                Picker("Font", selection: $look.font) {
                    ForEach(Appearance.FontStyle.allCases) { Text($0.name).fontDesign($0.design).tag($0) }
                }
            }

            Section {
                Picker("Your messages", selection: $look.messageStyle) {
                    ForEach(Appearance.MessageStyle.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                Toggle("Compact spacing", isOn: $look.compact)
            } header: { Text("Chat") }

            Section {
                Button("Back to the default look") { look.reset() }
                Button("Play the opening") { router.path = []; FirstLaunch.shared.again() }
            }
        }
        .screenBackground()
        .onDisappear { AppIcon.match(look.glowColour) }
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
    }
}
