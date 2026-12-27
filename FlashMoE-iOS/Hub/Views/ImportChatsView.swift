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
            SettingsGroup {
                Button { picking = true } label: { Label("Choose the export file", systemImage: "square.and.arrow.down") }
                    .disabled(working)
                if working { HStack { ProgressView(); Text("Importing…").foregroundStyle(Theme.Palette.textSecondary) } }
                if let result { Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.Palette.fitGood) }
                if let error { ErrorNotice(text: error) }
            }
            SettingsGroup(title: "Get an export file") {
                Link("ChatGPT", destination: URL(string: "https://chatgpt.com/#settings/DataControls")!)
                Link("Claude", destination: URL(string: "https://claude.ai/settings/data-privacy-controls")!)
            }
        }
        .settingsPage()
        .navigationTitle("Import chats")
        .navigationBarTitleDisplayMode(.inline)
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
                        ? "Nothing new"
                        : "\(o.added) chats added"
                } catch {
                    self.error = error.localizedDescription
                }
                working = false
            }
        }
    }
}
