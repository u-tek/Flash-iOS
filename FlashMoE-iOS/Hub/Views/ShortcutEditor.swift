/*
 * ShortcutEditor.swift — one of the user's Shortcuts the AI may run (run_shortcut): its name,
 * what it does, and a test. They're added in AddSheet.swift.
 */

import SwiftUI
import HubKit

struct ShortcutEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var shortcut: UserShortcut
    let onSave: (UserShortcut) -> Void
    @State private var testInput = ""
    @State private var testing = false
    @State private var result: String?

    var body: some View {
        NavigationStack {
            Form {
                SettingsGroup {
                    TextField("Name in the Shortcuts app", text: $shortcut.name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("What it does", text: $shortcut.about, axis: .vertical)
                        .lineLimit(2...5)
                }
                SettingsGroup(title: "Test") {
                    TextField("Input (optional)", text: $testInput)
                    Button {
                        Task { await test() }
                    } label: {
                        if testing { ProgressView() } else { Label("Run it now", systemImage: "play.circle") }
                    }
                    .disabled(testing || shortcut.name.trimmingCharacters(in: .whitespaces).isEmpty)
                    if let result {
                        Text(result).font(Theme.Typography.code).textSelection(.enabled)
                    }
                }
            }
            .settingsPage()
            .navigationTitle(shortcut.name.isEmpty ? "Add a shortcut" : shortcut.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        shortcut.name = shortcut.name.trimmingCharacters(in: .whitespaces)
                        onSave(shortcut)
                        dismiss()
                    }
                    .disabled(shortcut.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func test() async {
        testing = true
        defer { testing = false }
        switch await ShortcutRunner.run(shortcut.name.trimmingCharacters(in: .whitespaces), input: testInput) {
        case .output(let t): result = t.isEmpty ? "Finished (no text output)." : t
        case .failed(let m): result = "Failed: \(m)"
        case .cancelled: result = "Cancelled."
        case .timedOut: result = "No answer from Shortcuts within 3 minutes."
        case .noShortcutsApp: result = "The Shortcuts app isn't installed."
        }
    }
}
