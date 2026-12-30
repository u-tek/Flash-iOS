/*
 * SystemPromptSheet.swift — the system prompt of one chat, or the one for every chat: written by
 * hand or picked from the ones that were saved, and whether it stands in for the app's own.
 */

import SwiftUI
import HubKit

/// What the sheet is opened for from a chat's menu.
enum PromptDraft: String, Identifiable {
    case new, edit
    var id: String { rawValue }
}

struct SystemPromptSheet: View {
    /// Nil: the one for every chat.
    let chat: UUID?
    /// It starts with nothing, whatever the chat has.
    var isNew = false
    @Environment(ConversationStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var shelf = PromptShelf.shared
    @State private var text = ""
    @State private var alone = false
    /// The saved one it came from.
    @State private var picked: UUID?
    @State private var isNaming = false
    @State private var name = ""
    @State private var renaming: SavedPrompt?
    @State private var deleting: SavedPrompt?

    private var isEmpty: Bool { SavedPrompt.trimmed(text).isEmpty }
    /// Nothing from After dark is kept anywhere else, and the app's own rules stay in there.
    private var isDark: Bool { store.conversation(chat)?.isDark == true }
    private var kept: SavedPrompt? { shelf.prompts.first { $0.says(text, alone: alone) } }
    private var canSave: Bool { !isDark && !isEmpty && kept == nil }
    private var source: SavedPrompt? { shelf.prompts.first { $0.id == picked } }

    var body: some View {
        NavigationStack {
            Form {
                SettingsGroup {
                    TextField(chat == nil ? "For every chat" : "For this chat", text: $text, axis: .vertical).lineLimit(5...16)
                }
                if !isDark {
                    SettingsGroup { Toggle("Replace the app's own", isOn: $alone).disabled(isEmpty) }
                }
                if !shelf.prompts.isEmpty || canSave { saved }
            }
            .settingsPage()
            .navigationTitle("System prompt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { keep(); dismiss() } }
            }
            .onAppear(perform: read)
            .alert("Name", isPresented: $isNaming) {
                TextField("Name", text: $name)
                Button("Save") { add() }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { p in
                TextField("Name", text: $name)
                Button("Save") { rename(p) }
                Button("Cancel", role: .cancel) {}
            }
            .asksToDelete($deleting, name: \.name) { shelf.delete($0.id) }
        }
        .presentationDetents([.medium, .large])
    }

    private var saved: some View {
        SettingsGroup(title: "Saved") {
            ForEach(shelf.prompts) { p in row(p) }
            if canSave {
                if let s = source {
                    Button { change(s) } label: { SettingsLabel("Update “\(s.name)”", "arrow.triangle.2.circlepath") }
                }
                Button { name = ""; isNaming = true } label: { SettingsLabel("Save as new", "plus") }
            }
        }
    }

    private func row(_ p: SavedPrompt) -> some View {
        let isOn = kept?.id == p.id
        return HStack(spacing: 0) {
            Button { pick(p) } label: { SettingsLabel(p.name, isOn ? "checkmark" : "text.quote").frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }
                .buttonStyle(.press)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            MoreMenu(of: p.name) { menu(p) }
        }
        .contextMenu { menu(p) }
    }

    @ViewBuilder private func menu(_ p: SavedPrompt) -> some View {
        Button("Rename", systemImage: "pencil") { name = p.name; renaming = p }
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = p }
    }

    // MARK: what the buttons do

    private func read() {
        if isNew { return }
        if let chat {
            text = store.conversation(chat)?.systemPrompt ?? ""
            alone = store.conversation(chat)?.promptAlone ?? false
        } else {
            text = HubSettings.systemPrompt
            alone = HubSettings.promptAlone
        }
        picked = kept?.id
    }

    private func pick(_ p: SavedPrompt) {
        text = p.text
        alone = p.alone
        picked = p.id
    }

    private func add() {
        let p = SavedPrompt(name: name, text: text, alone: alone)
        shelf.save(p)
        picked = p.id
    }

    private func change(_ p: SavedPrompt) {
        shelf.save(SavedPrompt(id: p.id, name: p.name, text: text, alone: alone))
    }

    private func rename(_ p: SavedPrompt) {
        guard !SavedPrompt.trimmed(name).isEmpty else { return }
        shelf.save(SavedPrompt(id: p.id, name: name, text: p.text, alone: p.alone))
    }

    private func keep() {
        if isNew, isEmpty { return }
        let own = isEmpty ? nil : text, only = !isEmpty && alone
        if let chat {
            store.update(chat, touch: false) { c in
                c.systemPrompt = own
                c.promptAlone = only
            }
        } else {
            UserDefaults.standard.set(own ?? "", forKey: HubSettings.systemPromptKey)
            UserDefaults.standard.set(only, forKey: HubSettings.promptAloneKey)
        }
    }
}
