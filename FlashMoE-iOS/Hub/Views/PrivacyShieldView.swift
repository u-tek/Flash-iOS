/*
 * PrivacyShieldView.swift — Settings → Privacy shield.
 */

import SwiftUI
import HubKit

struct PrivacyShieldView: View {
    @AppStorage(PrivacyShieldSettings.enabledKey) private var enabled = false
    @State private var kinds = PrivacyShieldSettings.kinds
    @State private var reveal = false
    private let status = PrivacyShieldStatus.shared

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $enabled) { Label("Privacy shield", systemImage: "checkmark.shield") }
            }

            Section {
                ForEach(ShieldKind.allCases, id: \.self) { kind in
                    Toggle(kind.label, isOn: Binding(
                        get: { kinds.contains(kind) },
                        set: { on in
                            if on { kinds.insert(kind) } else { kinds.remove(kind) }
                            PrivacyShieldSettings.kinds = kinds
                        }))
                }
            } header: {
                Text("What to hide")
            }

            Section {
                if status.lastHidden.isEmpty {
                    Text("Nothing")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(status.lastHidden, id: \.placeholder) { e in
                        LabeledContent(e.placeholder, value: reveal ? e.value : String(repeating: "•", count: min(12, e.value.count)))
                            .font(Theme.Typography.code)
                    }
                    Toggle("Show the real values", isOn: $reveal)
                }
            } header: {
                Text("Hidden in the last message")
            } footer: { Text("Photos and PDFs aren’t hidden.") }
        }
        .screenBackground()
        .navigationTitle("Privacy shield")
        .navigationBarTitleDisplayMode(.inline)
    }
}
