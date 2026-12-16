/*
 * WorkspaceView.swift — browse the AI's workspace folder: preview, share, import,
 * delete. The same folder is in the Files app and is /workspace in Python.
 */

import SwiftUI
import QuickLook
import UniformTypeIdentifiers

struct WorkspaceView: View {
    var dir: URL = Workspace.root
    @State private var items: [URL] = []
    @State private var preview: URL?
    @State private var importing = false
    @State private var newFolder = false
    @State private var folderName = ""
    @State private var error: String?

    var body: some View {
        List {
            ForEach(items, id: \.self) { url in
                if isDirectory(url) {
                    NavigationLink {
                        WorkspaceView(dir: url).navigationTitle(url.lastPathComponent)
                    } label: {
                        Label(url.lastPathComponent, systemImage: "folder")
                    }
                } else {
                    Button { preview = url } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(url.lastPathComponent).foregroundStyle(.primary)
                                Text(detail(url)).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: symbol(url)) }
                    }
                    .contextMenu { ShareLink(item: url) }
                }
            }
            .onDelete { idx in
                for i in idx { try? FileManager.default.removeItem(at: items[i]) }
                reload()
            }
        }
        .overlay {
            if items.isEmpty {
                ContentUnavailableView("No files yet", systemImage: "folder",
                                       description: Text("Files the AI writes, and files you add here, are shared with it and with Python. They are also in the Files app under On My iPhone."))
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Add files", systemImage: "doc.badge.plus") { importing = true }
                    Button("New folder", systemImage: "folder.badge.plus") { folderName = ""; newFolder = true }
                } label: { Image(systemName: "plus") }
            }
        }
        .quickLookPreview($preview, in: items.filter { !isDirectory($0) })
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for src in urls {
                let scoped = src.startAccessingSecurityScopedResource()
                defer { if scoped { src.stopAccessingSecurityScopedResource() } }
                let dest = uniqueURL(dir.appendingPathComponent(src.lastPathComponent))
                do { try FileManager.default.copyItem(at: src, to: dest) } catch { self.error = error.localizedDescription }
            }
            reload()
        }
        .alert("New folder", isPresented: $newFolder) {
            TextField("Name", text: $folderName)
            Button("Create") {
                let name = folderName.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-")
                if !name.isEmpty { try? FileManager.default.createDirectory(at: dir.appendingPathComponent(name), withIntermediateDirectories: true) }
                reload()
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Couldn't add the file", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
        .onAppear(perform: reload)
        .refreshable { reload() }
    }

    private func reload() {
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
                                                                 options: [.skipsHiddenFiles])) ?? []
        items = urls.sorted { a, b in
            let da = isDirectory(a), db = isDirectory(b)
            if da != db { return da }
            return a.lastPathComponent.localizedStandardCompare(b.lastPathComponent) == .orderedAscending
        }
    }

    private func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    private func detail(_ url: URL) -> String {
        let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = Workspace.byteString(v?.fileSize ?? 0)
        guard let d = v?.contentModificationDate else { return size }
        return "\(size) · \(d.formatted(date: .abbreviated, time: .shortened))"
    }

    private func symbol(_ url: URL) -> String {
        guard let t = UTType(filenameExtension: url.pathExtension) else { return "doc" }
        if t.conforms(to: .image) { return "photo" }
        if t.conforms(to: .pdf) { return "doc.richtext" }
        if t.conforms(to: .sourceCode) || t.conforms(to: .script) { return "chevron.left.forwardslash.chevron.right" }
        if t.conforms(to: .commaSeparatedText) || t.conforms(to: .spreadsheet) { return "tablecells" }
        if t.conforms(to: .text) { return "doc.text" }
        if t.conforms(to: .audiovisualContent) { return "play.rectangle" }
        return "doc"
    }

    private func uniqueURL(_ url: URL) -> URL {
        var candidate = url
        var n = 2
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = url.deletingLastPathComponent().appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return candidate
    }
}
