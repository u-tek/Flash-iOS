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
            } footer: {
                Text("Before a message goes to a cloud model, this phone swaps personal details for placeholders like [NAME_1]. The model answers with the placeholders and the phone puts the real details back, in its reply and in anything a tool does. Models on your own network (LM Studio, Ollama) and on this phone aren't affected.")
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
            } footer: {
                Text("Places and organisations are off at first: hiding \"Paris\" makes questions about Paris impossible to answer. Names of famous people are hidden too, so turn the shield off to ask about someone well known.")
            }

            Section {
                if status.lastHidden.isEmpty {
                    Text(status.lastDate == nil ? "Nothing sent with the shield yet." : "Nothing needed hiding in the last message.")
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
            } footer: {
                Text("Images and PDFs are sent as they are. Text files you attach are shielded. Tools run on this phone with the real details, so a web search sends them to the search engine, not to the AI.")
            }
        }
        .navigationTitle("Privacy shield")
    }
}
