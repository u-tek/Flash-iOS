/*
 * SkillEditor.swift — the skills in Settings, About you, and the sheet where one is written or
 * changed by hand: its name, when it applies, the steps. SkillStore keeps them.
 */

import SwiftUI
import HubKit

struct SkillRows: View {
    @State private var store = SkillStore.shared
    @State private var editing: Skill?
    @State private var deleted: Skill?

    var body: some View {
        RowGroup(title: SettingsDesk.name("skills")) {
            ForEach(store.skills) { s in
                GoRow(title: s.name, value: s.isOn ? nil : "Off") { editing = s }
            }
            if let s = deleted { ActRow(title: "Bring back “\(s.name)”", symbol: "arrow.uturn.backward") { bringBack(s) } }
            ActRow(title: "Add a skill", symbol: "plus") { editing = Skill() }.setting("skills")
        }
        .sheet(item: $editing) { s in
            SkillEditor(skill: s) { delete(s) }
        }
    }

    private func delete(_ s: Skill) {
        withAnimation(Theme.Motion.pane) { store.delete(s.id); deleted = s }
    }

    private func bringBack(_ s: Skill) {
        withAnimation(Theme.Motion.pane) { store.save(s); deleted = nil }
    }
}

struct SkillEditor: View {
    let onDelete: () -> Void
    @State private var skill: Skill
    /// It was there when this opened.
    @State private var isKept: Bool
    @Environment(\.dismiss) private var dismiss

    init(skill: Skill, onDelete: @escaping () -> Void) {
        self.onDelete = onDelete
        _skill = State(initialValue: skill)
        _isKept = State(initialValue: SkillStore.shared.skills.contains { $0.id == skill.id })
    }

    var body: some View {
        NavigationStack {
            Form {
                SettingsGroup {
                    TextField("Name", text: $skill.name)
                    TextField("When it applies", text: $skill.when, axis: .vertical).lineLimit(1...4)
                }
                SettingsGroup {
                    TextField("Steps", text: $skill.steps, axis: .vertical).lineLimit(6...24)
                }
                SettingsGroup {
                    if isKept { Toggle("On", isOn: $skill.isOn) }
                    Toggle("Cloud models too", isOn: $skill.isOpen)
                }
                if isKept { more }
            }
            .settingsPage()
            .navigationTitle(isKept ? skill.name : "Add a skill")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let s = skill.tidied { SkillStore.shared.save(s) }
                        dismiss()
                    }
                    .disabled(skill.tidied == nil)
                }
            }
        }
    }

    private var more: some View {
        SettingsGroup {
            if let chat = MemoryStore.chat(skill.chat) {
                Button {
                    dismiss()
                    HubServices.shared.router.push(.chat(chat.id))
                } label: { SettingsLabel(chat.title, "bubble.left") }
            }
            Button("Delete", role: .destructive) {
                onDelete()
                dismiss()
            }
        }
    }
}
