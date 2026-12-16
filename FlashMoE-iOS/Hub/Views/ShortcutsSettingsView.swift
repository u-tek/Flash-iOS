/*
 * ShortcutsSettingsView.swift — Settings → Shortcuts: which of the user's Shortcuts
 * the AI may run (run_shortcut), what each one does, and a test button.
 */

import SwiftUI
import HubKit

struct ShortcutsSettingsView: View {
    @State private var list: [UserShortcut] = UserShortcuts.all
    @State private var askFirst = UserShortcuts.askFirst
    @State private var allowAny = UserShortcuts.allowAny
    @State private var editing: UserShortcut?
    @State private var adding = false

    var body: some View {
        Form {
            Section {
                ForEach(list) { s in
                    Button { editing = s } label: {
                        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                            Text(s.name).foregroundStyle(Theme.Palette.prominent)
                            if !s.about.isEmpty {
                                Text(s.about).font(Theme.Typography.meta).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }
                }
                .onDelete { idx in list.remove(atOffsets: idx); UserShortcuts.all = list }
                Button { adding = true } label: { Label("Add a shortcut", systemImage: "plus") }
            } header: {
                Text("Shortcuts the AI can run")
            } footer: {
                Text("Type each name exactly as it appears in the Shortcuts app, and say what it does so the AI knows when to use it. Swipe to remove.")
            }

            Section {
                Toggle("Ask before each run", isOn: $askFirst)
                    .onChange(of: askFirst) { UserDefaults.standard.set(askFirst, forKey: UserShortcuts.askKey) }
                Toggle("Allow any shortcut by name", isOn: $allowAny)
                    .onChange(of: allowAny) { UserDefaults.standard.set(allowAny, forKey: UserShortcuts.anyKey) }
            } footer: {
                Text("With \"any shortcut\" on, the AI can also run shortcuts that aren't listed here if you tell it their name.")
            }

            Section("How it works") {
                Text("""
                When the AI runs a shortcut, the phone switches to the Shortcuts app, runs it, and comes back here with whatever the shortcut outputs as text. \
                A shortcut gets the AI's text as its Shortcut Input. To send something back, end the shortcut with an action whose result is text (for example Text, or Get Contents of URL).

                Ideas: "Lights off" (Home), "Text Sam" (Send Message with Shortcut Input), "Add to shopping list" (Reminders), "Today's steps" (Find Health Samples → Calculate Statistics), "Play focus music".
                """)
                .font(Theme.Typography.secondary)
            }
        }
        .navigationTitle("Shortcuts")
        .onAppear { list = UserShortcuts.all }
        .sheet(item: $editing) { s in
            ShortcutEditor(shortcut: s) { updated in
                if let i = list.firstIndex(where: { $0.id == updated.id }) { list[i] = updated }
                UserShortcuts.all = list
            }
        }
        .sheet(isPresented: $adding) {
            ShortcutEditor(shortcut: UserShortcut(name: "")) { added in
                list.append(added)
                UserShortcuts.all = list
            }
        }
    }
}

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
                Section {
                    TextField("Name in the Shortcuts app", text: $shortcut.name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("What it does (and what input it wants)", text: $shortcut.about, axis: .vertical)
                        .lineLimit(2...5)
                }
                Section {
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
                } header: {
                    Text("Test")
                } footer: {
                    Text("Opens the Shortcuts app, runs it, and shows what came back.")
                }
            }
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
