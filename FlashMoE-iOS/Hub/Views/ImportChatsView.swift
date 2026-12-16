/*
 * ImportChatsView.swift — Settings → Import chats: ChatGPT and Claude exports.
 */

import SwiftUI
import UniformTypeIdentifiers

struct ImportChatsView: View {
    @Environment(ConversationStore.self) private var store
    @State private var picking = false
    @State private var working = false
    @State private var result: String?
    @State private var error: String?

    var body: some View {
        List {
            Section {
                Button { picking = true } label: { Label("Choose the export file", systemImage: "square.and.arrow.down") }
                    .disabled(working)
                if working { HStack { ProgressView(); Text("Importing…").foregroundStyle(.secondary) } }
                if let result { Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.Palette.fitGood) }
                if let error { ErrorNotice(text: error) }
            } footer: {
                Text("Pick the .zip exactly as you downloaded it, or the conversations.json inside. Chats you imported before are skipped, so importing a newer export only adds what's new.")
            }
            Section("From ChatGPT") {
                Text("chatgpt.com → your name → Settings → Data controls → Export data. You get an email with a link to a .zip; download it to Files.")
                    .font(Theme.Typography.secondary)
            }
            Section("From Claude") {
                Text("claude.ai → Settings → Privacy → Export data. You get an email with a link to a .zip; download it to Files.")
                    .font(Theme.Typography.secondary)
            }
        }
        .navigationTitle("Import chats")
        .fileImporter(isPresented: $picking, allowedContentTypes: [.zip, .json], allowsMultipleSelection: false) { r in
            guard case .success(let urls) = r, let url = urls.first else {
                if case .failure(let e) = r { error = e.localizedDescription }
                return
            }
            working = true
            error = nil
            result = nil
            Task {
                do {
                    let o = try await ChatImport.run(url, into: store)
                    result = o.added == 0 && o.skipped > 0
                        ? "Nothing new: all \(o.skipped) \(o.source) chats were imported before."
                        : "Imported \(o.added) chats from \(o.source)." + (o.skipped > 0 ? " \(o.skipped) were already here." : "")
                } catch {
                    self.error = error.localizedDescription
                }
                working = false
            }
        }
    }
}
