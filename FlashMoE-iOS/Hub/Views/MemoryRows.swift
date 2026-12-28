/*
 * MemoryRows.swift — what the app remembers, a row each: the words, which can be put right where
 * they are, the chat they were said in, and a cross to have it forgotten. They're in Settings,
 * About you, and in the sheet with the memories a reply leans on.
 */

import SwiftUI
import HubKit

struct KnownRow: View {
    let memory: Remembered
    let open: (UUID) -> Void
    let forget: () -> Void
    @State private var text = ""
    @FocusState private var typing: Bool

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: 0) {
                TextField("What to remember", text: $text, axis: .vertical)
                    .font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                    .submitLabel(.done).focused($typing)
                    .onSubmit { typing = false }
                if let chat = MemoryStore.chat(memory.chat) { source(chat) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: forget) {
                Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.Palette.textTertiary)
                    .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("Forget \(memory.text)")
        }
        .padding(.leading, RowSpace.side).padding(.trailing, Theme.Space.xs).padding(.vertical, Theme.Space.xs)
        .onChange(of: memory.text, initial: true) { _, t in if !typing { text = t } }
        .onChange(of: text) { _, t in
            // Return in a field of several lines types one: here it means done
            if t.contains("\n") { text = t.replacingOccurrences(of: "\n", with: ""); typing = false }
        }
        .onChange(of: typing) { _, on in if !on { done() } }
        .onDisappear(perform: done)
    }

    private func source(_ chat: Conversation) -> some View {
        Button { open(chat.id) } label: {
            Text(chat.title).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
                .padding(.vertical, Theme.Space.s).contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .accessibilityLabel("Open \(chat.title)")
    }

    private func done() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t != memory.text else { return }
        if !t.isEmpty { MemoryStore.shared.correct(memory.id, to: t) }
        text = MemoryStore.shared.memories.all.first { $0.id == memory.id }?.text ?? memory.text   // as it's kept now
    }
}

/// The memories a reply leans on: opened by holding it.
struct MemoriesUsedSheet: View {
    let ids: [UUID]
    @Environment(\.dismiss) private var dismiss
    @State private var memory = MemoryStore.shared
    @State private var forgotten: (fact: Remembered, before: Memories)?

    var body: some View {
        SettingsSheet {
            SettingsPage(title: "Memories used") {
                RowGroup {
                    ForEach(used) { m in
                        KnownRow(memory: m, open: { show($0) }, forget: { forget(m) })
                    }
                    if let f = forgotten { ActRow(title: "Bring back “\(f.fact.text)”", symbol: "arrow.uturn.backward") { bringBack() } }
                }
            }
        }
        .presentationDetents([.medium, .large])
        // what's in it, and the chats it's from, stay here like on the page in Settings
        .onAppear { TouchSay.shared.isOverPrivate = true }
        .onDisappear { TouchSay.shared.isOverPrivate = false }
    }

    private var used: [Remembered] { memory.memories.all.filter { ids.contains($0.id) } }

    private func show(_ chat: UUID) {
        dismiss()
        HubServices.shared.router.pending = .chat(chat)
    }

    private func forget(_ m: Remembered) {
        let before = memory.memories
        withAnimation(Theme.Motion.pane) { memory.change { $0.remove(m.id) }; forgotten = (m, before) }
    }

    private func bringBack() {
        guard let f = forgotten else { return }
        withAnimation(Theme.Motion.pane) { memory.change { $0.putBack(f.fact.id, from: f.before) }; forgotten = nil }
    }
}
