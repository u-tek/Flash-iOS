/*
 * ProjectViews.swift — the project card at the top of a project's chat list,
 * and the editor for a project's name, instructions, model and files.
 */

import SwiftUI
import UniformTypeIdentifiers

struct ProjectHeader: View {
    let project: Project
    var onEdit: () -> Void
    @Environment(ProjectStore.self) private var projects

    var body: some View {
        Button(action: onEdit) {
            VStack(alignment: .leading, spacing: 6) {
                Text(project.instructions.isEmpty ? "Add instructions and files every chat here should know about."
                     : project.instructions)
                    .font(.callout)
                    .foregroundStyle(project.instructions.isEmpty ? .secondary : .primary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                let n = projects.files(project).count
                Label(n == 0 ? "No files" : "\(n) file\(n == 1 ? "" : "s")", systemImage: "doc.on.doc")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }
}

struct ProjectEditorView: View {
    let projectId: UUID
    var onDelete: () -> Void = {}
    @Environment(ProjectStore.self) private var projects
    @Environment(ConversationStore.self) private var chats
    @Environment(ProviderStore.self) private var providers
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Project?
    @State private var files: [ProjectStore.FileInfo] = []
    @State private var importing = false
    @State private var pickingModel = false
    @State private var confirmDelete = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if draft != nil {
                    Section("Name") {
                        TextField("Name", text: Binding(get: { draft!.name }, set: { draft!.name = $0 }))
                    }
                    Section {
                        TextEditor(text: Binding(get: { draft!.instructions }, set: { draft!.instructions = $0 }))
                            .frame(minHeight: 160)
                    } header: { Text("Instructions") } footer: {
                        Text("Every chat in this project starts with these: who you are, what you're working on, how you like answers.")
                    }
                    Section {
                        Button { pickingModel = true } label: {
                            LabeledContent("Model for new chats", value: draft!.model == nil ? "Default" : providers.label(draft!.model))
                        }
                        if draft!.model != nil {
                            Button("Use the default model") { draft!.model = nil }
                        }
                    }
                    Section {
                        ForEach(files) { f in
                            HStack {
                                Image(systemName: "doc").foregroundStyle(.secondary)
                                Text(f.path).lineLimit(1)
                                Spacer()
                                Text(Workspace.byteString(f.size)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .onDelete { idx in
                            for i in idx { try? FileManager.default.removeItem(at: files[i].url) }
                            reloadFiles()
                        }
                        Button { importing = true } label: { Label("Add files", systemImage: "plus") }
                        NavigationLink { WorkspaceView(dir: projects.folder(draft!)) } label: {
                            Label("Open the folder", systemImage: "folder")
                        }
                    } header: { Text("Files") } footer: {
                        Text("Text files (notes, code, CSV…) are given to cloud models in full, up to about 60,000 characters in all; other files are listed and the AI opens them when it needs to. They live in Files → Projects/\(draft!.folderName), so the AI can also update them.")
                    }
                    Section {
                        Button("Delete project", role: .destructive) { confirmDelete = true }
                    } footer: {
                        Text("Its chats move to your main chat list and its files stay in Files.")
                    }
                }
            }
            .navigationTitle(draft?.name ?? "Project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { if let draft { projects.update(draft) }; dismiss() }
                        .disabled((draft?.name ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .sheet(isPresented: $pickingModel) {
                ModelPickerView(selection: Binding(get: { draft?.model }, set: { draft?.model = $0 }))
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result, let draft else { return }
                let dir = projects.folder(draft)
                for src in urls {
                    let scoped = src.startAccessingSecurityScopedResource()
                    defer { if scoped { src.stopAccessingSecurityScopedResource() } }
                    do { try FileManager.default.copyItem(at: src, to: Workspace.uniqueURL(dir.appendingPathComponent(src.lastPathComponent))) }
                    catch { self.error = error.localizedDescription }
                }
                reloadFiles()
            }
            .confirmationDialog("Delete this project?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete project", role: .destructive) {
                    projects.delete(projectId, chats: chats)
                    onDelete()
                    dismiss()
                }
            }
            .alert("Couldn't add the file", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: { Text(error ?? "") }
            .onAppear {
                if draft == nil { draft = projects.project(projectId) }
                reloadFiles()
            }
        }
    }

    private func reloadFiles() {
        if let p = draft ?? projects.project(projectId) { files = projects.files(p) }
    }
}
