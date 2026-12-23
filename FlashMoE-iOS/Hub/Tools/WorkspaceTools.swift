/*
 * WorkspaceTools.swift — a folder of files the AI can read and write.
 *
 * The workspace is Documents/Workspace: it shows up in the Files app (On My iPhone
 * → Flash-MoE → Workspace), in the Library tab, and as /workspace (the current
 * directory) inside the Python sandbox, so code can read and write the same files.
 */

import Foundation
import HubKit

enum Workspace {
    static var root: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Workspace", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    struct PathError: LocalizedError {
        var errorDescription: String?
    }

    /// A path the model gave ("notes/a.txt", "/workspace/notes/a.txt"), kept inside the workspace.
    static func resolve(_ path: String) throws -> URL {
        var p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["/workspace/", "workspace/", "/workspace", "./"] where p.hasPrefix(prefix) {
            p = String(p.dropFirst(prefix.count)); break
        }
        while p.hasPrefix("/") { p.removeFirst() }
        let base = root.standardizedFileURL
        let url = (p.isEmpty ? base : base.appendingPathComponent(p)).standardizedFileURL
        guard url.path == base.path || url.path.hasPrefix(base.path + "/") else {
            throw PathError(errorDescription: "\(path) is outside the workspace.")
        }
        return url
    }

    static func relative(_ url: URL) -> String {
        let base = root.standardizedFileURL.path
        let p = url.standardizedFileURL.path
        return p.hasPrefix(base + "/") ? String(p.dropFirst(base.count + 1)) : url.lastPathComponent
    }

    struct Stamp: Equatable { var size: Int; var modified: Double }

    /// Every file under the workspace (relative path → size and date), skipping files over `maxSize`.
    static func manifest(maxSize: Int = 20_000_000) -> [String: Stamp] {
        var out: [String: Stamp] = [:]
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                     options: [.skipsHiddenFiles]) else { return out }
        for case let url as URL in e {
            guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            let size = v.fileSize ?? 0
            if size > maxSize { continue }
            out[relative(url)] = Stamp(size: size, modified: v.contentModificationDate?.timeIntervalSince1970 ?? 0)
        }
        return out
    }

    static func write(_ data: Data, to rel: String) throws {
        let url = try resolve(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// `url`, or "name 2.ext", "name 3.ext"… if it's taken.
    static func uniqueURL(_ url: URL) -> URL {
        var candidate = url
        var n = 2
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = url.deletingLastPathComponent().appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return candidate
    }

    static func byteString(_ n: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
    }
}

struct ListFilesTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "list_files", description: "List files in the user's workspace folder (shared with run_python as /workspace).",
                 parameters: ["type": "object", "properties": [
                    "path": ["type": "string", "description": "Folder inside the workspace; empty for the top"],
                 ]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let dir = try Workspace.resolve(arguments["path"]?.stringValue ?? "")
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey]
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else {
            return .error("No such folder.")
        }
        var lines: [String] = []
        var more = 0
        for case let url as URL in e {
            if lines.count >= 300 { more += 1; continue }
            let v = try? url.resourceValues(forKeys: Set(keys))
            let rel = Workspace.relative(url)
            lines.append(v?.isDirectory == true ? rel + "/" : "\(rel)  (\(Workspace.byteString(v?.fileSize ?? 0)))")
        }
        if lines.isEmpty { return ToolOutput("(empty)") }
        return ToolOutput(lines.sorted().joined(separator: "\n") + (more > 0 ? "\n… and \(more) more" : ""))
    }
}

struct ReadFileTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "read_file", description: "Read a text file from the workspace. Long files come in parts: pass offset (a line number) to continue.",
                 parameters: ["type": "object", "required": ["path"], "properties": [
                    "path": ["type": "string"],
                    "offset": ["type": "integer", "description": "First line to read, from 1"],
                 ]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let url = try Workspace.resolve(arguments["path"]?.stringValue ?? "")
        guard let data = try? Data(contentsOf: url) else { return .error("No such file.") }
        guard let text = String(data: data, encoding: .utf8) else {
            return ToolOutput("Binary file, \(Workspace.byteString(data.count)). Use run_python to work with it.")
        }
        let lines = text.components(separatedBy: "\n")
        let start = max(1, arguments["offset"]?.intValue ?? 1)
        var out = ""
        var line = start
        while line <= lines.count, out.count < 30_000 {
            out += lines[line - 1] + "\n"
            line += 1
        }
        if line <= lines.count { out += "[… \(lines.count - line + 1) more lines; continue with offset \(line)]" }
        return ToolOutput(out.isEmpty ? "(empty file)" : out)
    }
}

struct WriteFileTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "write_file", description: "Create or overwrite a text file in the workspace (folders are created as needed), or add to the end of one with append.",
                 parameters: ["type": "object", "required": ["path", "content"], "properties": [
                    "path": ["type": "string"], "content": ["type": "string"],
                    "append": ["type": "boolean", "description": "Add to the end of the file, to go on with a long one"],
                 ]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let path = arguments["path"]?.stringValue, let content = arguments["content"]?.stringValue else {
            return .error("Missing path or content")
        }
        var data = Data(content.utf8)
        if arguments["append"]?.boolValue == true, let old = try? Data(contentsOf: Workspace.resolve(path)) { data = old + data }
        try Workspace.write(data, to: path)
        return ToolOutput("Wrote \(Workspace.byteString(data.count)) to \(Workspace.relative(try Workspace.resolve(path))).")
    }
}

struct EditFileTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "edit_file", description: "Replace text in a workspace file. old_text must appear exactly once unless replace_all is true.",
                 parameters: ["type": "object", "required": ["path", "old_text", "new_text"], "properties": [
                    "path": ["type": "string"], "old_text": ["type": "string"], "new_text": ["type": "string"],
                    "replace_all": ["type": "boolean"],
                 ]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let path = arguments["path"]?.stringValue, let old = arguments["old_text"]?.stringValue,
              let new = arguments["new_text"]?.stringValue, !old.isEmpty else { return .error("Missing path, old_text or new_text") }
        let url = try Workspace.resolve(path)
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { return .error("No such text file.") }
        let count = text.components(separatedBy: old).count - 1
        if count == 0 {
            // the same lines with other spacing
            if let changed = PageWriting.replacing(old, with: new, in: text) {
                try Data(changed.utf8).write(to: url, options: .atomic)
                return ToolOutput("Replaced 1 occurrence in \(path).")
            }
            return .error("old_text was not found in \(path)." + (PageWriting.closest(to: old, in: text).map { " The nearest there is:\n\($0)" } ?? ""))
        }
        if count > 1 && arguments["replace_all"]?.boolValue != true {
            return .error("old_text appears \(count) times; add surrounding text to make it unique, or set replace_all.")
        }
        try Data(text.replacingOccurrences(of: old, with: new).utf8).write(to: url, options: .atomic)
        return ToolOutput("Replaced \(count) occurrence\(count == 1 ? "" : "s") in \(path).")
    }
}

struct DeleteFileTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "delete_file", description: "Delete a file or folder from the workspace. The user is asked first.",
                 parameters: ["type": "object", "required": ["path"], "properties": ["path": ["type": "string"]]])
    }
    var needsApproval: Bool { true }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let url = try Workspace.resolve(arguments["path"]?.stringValue ?? "")
        guard url.standardizedFileURL.path != Workspace.root.standardizedFileURL.path else { return .error("Won't delete the whole workspace.") }
        guard FileManager.default.fileExists(atPath: url.path) else { return .error("No such file.") }
        try FileManager.default.removeItem(at: url)
        return ToolOutput("Deleted \(Workspace.relative(url)).")
    }
}
