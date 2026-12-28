/*
 * ProjectStore.swift — projects: a group of chats with shared instructions,
 * a default model and a folder of reference files (Workspace/Projects/<name>).
 *
 * Every chat in a project gets the instructions, and the text of the project's
 * files up to a budget, in its system prompt; larger or binary files are
 * listed so the model can open them with read_file.
 */

import Foundation
import Observation
import HubKit

struct Project: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var instructions = ""
    /// model for new chats in this project (nil: the app default)
    var model: ModelRef?
    var symbol = "folder"
    var createdAt = Date()
    /// folder under Workspace/Projects, fixed when the project is made
    var folderName: String
}

@MainActor
@Observable
final class ProjectStore {
    static let shared = ProjectStore()

    private(set) var projects: [Project] = []
    private var file: URL { HubPaths.root.appendingPathComponent("projects.json") }

    private init() {
        if let d = try? Data(contentsOf: file), let p = try? JSONDecoder().decode([Project].self, from: d) { projects = p }
    }

    func project(_ id: UUID?) -> Project? {
        guard let id else { return nil }
        return projects.first { $0.id == id }
    }

    @discardableResult
    func create(name: String) -> Project {
        let base = Self.safeName(name)
        var folder = base
        var n = 2
        while projects.contains(where: { $0.folderName == folder }) || FileManager.default.fileExists(atPath: Self.projectsRoot.appendingPathComponent(folder).path) {
            folder = "\(base) \(n)"; n += 1
        }
        let p = Project(name: name, folderName: folder)
        projects.append(p)
        _ = self.folder(p)
        save()
        return p
    }

    func update(_ p: Project) {
        guard let i = projects.firstIndex(where: { $0.id == p.id }) else { return }
        projects[i] = p
        save()
    }

    /// Removes the project; its chats stay (moved out of it) and so do its files.
    func delete(_ id: UUID, chats: ConversationStore) {
        for c in chats.conversations where c.projectId == id { chats.update(c.id, touch: false) { $0.projectId = nil } }
        projects.removeAll { $0.id == id }
        save()
    }

    private func save() {
        try? JSONEncoder().encode(projects).write(to: file, options: .atomic)
    }

    static var projectsRoot: URL { Workspace.root.appendingPathComponent("Projects", isDirectory: true) }

    func folder(_ p: Project) -> URL {
        let url = Self.projectsRoot.appendingPathComponent(p.folderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func safeName(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?*\"<>|").union(.controlCharacters)
        let s = name.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return s.isEmpty ? "Project" : String(s.prefix(60))
    }

    struct FileInfo: Identifiable {
        var id: String { path }
        let url: URL
        let path: String   // relative to the project folder
        let size: Int
    }

    /// Files in the project folder (nested folders included), smallest first.
    func files(_ p: Project) -> [FileInfo] {
        let root = folder(p)
        let base = root.standardizedFileURL.path
        var out: [FileInfo] = []
        if let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles]) {
            for case let u as URL in e {
                guard let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), v.isRegularFile == true else { continue }
                out.append(FileInfo(url: u, path: String(u.standardizedFileURL.path.dropFirst(base.count + 1)), size: v.fileSize ?? 0))
            }
        }
        return out.sorted { ($0.size, $0.path) < ($1.size, $1.path) }
    }

    private static let textExtensions: Set<String> = [
        "txt", "md", "markdown", "csv", "tsv", "json", "yaml", "yml", "xml", "html", "htm", "css", "js", "jsx", "ts", "tsx",
        "py", "swift", "c", "h", "m", "mm", "cpp", "hpp", "cs", "java", "kt", "go", "rs", "rb", "php", "sh", "sql", "toml", "ini", "log", "tex",
    ]

    /// The project's part of a chat's system prompt. `inlineBudget` is how many
    /// characters of file text to include (0: list the files only).
    func promptSection(_ p: Project, inlineBudget: Int) -> String {
        var parts = ["This chat is part of the project \"\(p.name)\"."]
        let instructions = p.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !instructions.isEmpty { parts.append("Project instructions:\n\(instructions)") }
        let files = files(p)
        guard !files.isEmpty else { return parts.joined(separator: "\n\n") }

        let where_ = "Projects/\(p.folderName)"
        var budget = inlineBudget
        var inlined: [String] = []
        var listed: [String] = []
        for f in files {
            let ext = f.url.pathExtension.lowercased()
            if budget > 0, Self.textExtensions.contains(ext), f.size <= budget * 2,
               let d = try? Data(contentsOf: f.url), let text = String(data: d, encoding: .utf8), text.count <= budget {
                inlined.append("<file path=\"\(where_)/\(f.path)\">\n\(text)\n</file>")
                budget -= text.count
            } else {
                listed.append("- \(where_)/\(f.path) (\(Workspace.byteString(f.size)))")
            }
        }
        if !inlined.isEmpty { parts.append("Project files:\n" + inlined.joined(separator: "\n")) }
        if !listed.isEmpty {
            parts.append("More project files in the workspace (open them with read_file when they're relevant):\n" + listed.prefix(60).joined(separator: "\n"))
        }
        return parts.joined(separator: "\n\n")
    }
}
