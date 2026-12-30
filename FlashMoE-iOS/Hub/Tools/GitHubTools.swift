/*
 * GitHubTools.swift — work on GitHub repositories from the phone, no git needed.
 *
 * github_clone downloads a repository (its tarball) into a workspace folder and
 * remembers each file's git blob id. The model edits the files with the file and
 * Python tools; github_status lists what changed; github_push makes one commit
 * through GitHub's git data API (trees and commits) and moves or creates a branch;
 * github_pull_request opens a PR; github_api reads anything else (issues, PRs,
 * files, search). Pushing and opening PRs ask first. The token is a fine-grained
 * personal access token kept in the Keychain.
 */

import Foundation
import HubKit

enum GitHub {
    static let tokenAccount = "github.token"
    /// GitHub's new token page with the name and the two permissions it needs filled in.
    static let newTokenURL = URL(string: "https://github.com/settings/personal-access-tokens/new?name=iPhone&contents=write&pull_requests=write")!
    static var token: String? { Keychain.get(tokenAccount).flatMap { $0.isEmpty ? nil : $0 } }

    static func request(_ method: String, _ path: String, body: JSONValue? = nil) async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: path.hasPrefix("https://") ? path : "https://api.github.com" + (path.hasPrefix("/") ? path : "/" + path)),
              url.host() == "api.github.com" else { throw ProviderError("Not a GitHub API path: \(path)") }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 120
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if let t = token { req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization") }
        if let body {
            req.httpBody = Data(body.jsonString.utf8)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (d, r) = try await URLSession.shared.data(for: req.leaving(.code))
        guard let http = r as? HTTPURLResponse else { throw ProviderError("No response from GitHub.") }
        return (d, http)
    }

    /// A JSON call that must succeed.
    static func call(_ method: String, _ path: String, body: JSONValue? = nil) async throws -> JSONValue {
        let (d, http) = try await request(method, path, body: body)
        guard (200..<300).contains(http.statusCode) else {
            var msg = JSONValue.parse(d)?["message"]?.stringValue ?? String(decoding: d.prefix(300), as: UTF8.self)
            if http.statusCode == 401 || (http.statusCode == 404 && token == nil) {
                msg += token == nil ? " (no GitHub token: add one in Settings → Tools → GitHub)" : " (check the GitHub token in Settings → Tools → GitHub)"
            }
            throw ProviderError(status: http.statusCode, "GitHub \(http.statusCode): \(msg)")
        }
        return JSONValue.parse(d) ?? .null
    }

    static func split(_ repo: String) throws -> (owner: String, name: String) {
        var r = repo.trimmingCharacters(in: .whitespaces)
        for p in ["https://github.com/", "http://github.com/", "github.com/"] where r.hasPrefix(p) { r = String(r.dropFirst(p.count)) }
        if r.hasSuffix(".git") { r = String(r.dropLast(4)) }
        let parts = r.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { throw ProviderError("Give the repository as owner/name.") }
        return (parts[0], parts[1])
    }
}

/// What github_clone remembers about a checkout (in <folder>/.hub-git.json).
struct Checkout: Codable {
    var owner: String
    var repo: String
    var branch: String
    var commit: String
    var tree: String
    /// path → git blob id at the last clone or push
    var files: [String: String]
    /// paths that are executable
    var executables: [String]

    static func url(_ folder: URL) -> URL { folder.appendingPathComponent(".hub-git.json") }

    static func load(_ folder: URL) throws -> Checkout {
        guard let d = try? Data(contentsOf: url(folder)), let c = try? JSONDecoder().decode(Checkout.self, from: d) else {
            throw ProviderError("\(Workspace.relative(folder)) wasn't cloned with github_clone.")
        }
        return c
    }

    func save(_ folder: URL) throws {
        try JSONEncoder().encode(self).write(to: Checkout.url(folder), options: .atomic)
    }

    struct Changes { var changed: [String] = []; var added: [String] = []; var deleted: [String] = [] }

    /// Files that differ from the last clone or push.
    func changes(in folder: URL) -> (Changes, [String: Data]) {
        var c = Changes()
        var current: [String: Data] = [:]
        let base = folder.standardizedFileURL.path
        // dotfiles (.gitignore, .github/…) count too; only this checkout's own record is skipped
        if let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let u as URL in e {
                guard (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                let rel = String(u.standardizedFileURL.path.dropFirst(base.count + 1))
                guard rel != ".hub-git.json", let d = try? Data(contentsOf: u) else { continue }
                current[rel] = d
            }
        }
        for (path, d) in current {
            if let old = files[path] { if old != GitBlob.sha(d) { c.changed.append(path) } } else { c.added.append(path) }
        }
        for path in files.keys where current[path] == nil { c.deleted.append(path) }
        c.changed.sort(); c.added.sort(); c.deleted.sort()
        return (c, current)
    }
}

struct GitHubCloneTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "github_clone", description: "Download a GitHub repository into a workspace folder so its files can be read and edited (no git history).",
                 parameters: ["type": "object", "required": ["repo"], "properties": [
                    "repo": ["type": "string", "description": "owner/name"],
                    "branch": ["type": "string", "description": "Branch, tag or commit; default branch if omitted"],
                    "folder": ["type": "string", "description": "Workspace folder; defaults to the repo name"],
                 ]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let (owner, name) = try GitHub.split(arguments["repo"]?.stringValue ?? "")
        let info = try await GitHub.call("GET", "/repos/\(owner)/\(name)")
        // size is in KB and counts all history; the files alone are usually far smaller
        if let kb = info["size"]?.intValue, kb > 1_000_000 {
            return .error("\(owner)/\(name) is about \(kb / 1000) MB, too big to download on the phone.")
        }
        var ref = arguments["branch"]?.stringValue ?? ""
        if ref.isEmpty { ref = info["default_branch"]?.stringValue ?? "main" }
        let folder = try Workspace.resolve(arguments["folder"]?.stringValue ?? name)
        if let items = try? FileManager.default.contentsOfDirectory(atPath: folder.path), !items.isEmpty {
            return .error("Workspace folder \(Workspace.relative(folder)) already has files. Pick another folder, or use github_status on it.")
        }
        let commit = try await GitHub.call("GET", "/repos/\(owner)/\(name)/commits/\(ref)")
        guard let sha = commit["sha"]?.stringValue, let tree = commit["commit"]?["tree"]?["sha"]?.stringValue else {
            return .error("Couldn't find \(ref) in \(owner)/\(name).")
        }
        let (gz, http) = try await GitHub.request("GET", "/repos/\(owner)/\(name)/tarball/\(sha)")
        guard http.statusCode == 200 else { return .error("Download failed (HTTP \(http.statusCode)).") }
        guard gz.count < 80_000_000 else { return .error("The repository is too big to download on the phone (\(gz.count / 1_000_000) MB).") }
        let entries = TarGz.stripTopFolder(try TarGz.extract(gz, maxFileSize: 5_000_000))
        var files: [String: String] = [:]
        var executables: [String] = []
        for e in entries {
            let dest = folder.appendingPathComponent(e.path)
            guard dest.standardizedFileURL.path.hasPrefix(folder.standardizedFileURL.path + "/") else { continue }
            try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try e.data.write(to: dest)
            files[e.path] = GitBlob.sha(e.data)
            if e.isExecutable { executables.append(e.path) }
        }
        let branch = ref == sha ? "" : ref
        try Checkout(owner: owner, repo: name, branch: branch, commit: sha, tree: tree, files: files, executables: executables).save(folder)
        let top = Set(entries.compactMap { $0.path.split(separator: "/").first.map(String.init) }).sorted().prefix(40)
        return ToolOutput("""
        Downloaded \(owner)/\(name) at \(ref) (\(sha.prefix(7))) into \(Workspace.relative(folder))/: \(entries.count) files (files over 5 MB skipped).
        Top level: \(top.joined(separator: ", "))
        Edit files under \(Workspace.relative(folder))/, then use github_push to commit.
        """)
    }
}

struct GitHubStatusTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "github_status", description: "List files changed, added or deleted in a cloned repository folder since it was cloned or last pushed.",
                 parameters: ["type": "object", "required": ["folder"], "properties": ["folder": ["type": "string"]]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let folder = try Workspace.resolve(arguments["folder"]?.stringValue ?? "")
        let co = try Checkout.load(folder)
        let (c, _) = co.changes(in: folder)
        var lines = ["\(co.owner)/\(co.repo) on \(co.branch.isEmpty ? "a detached commit" : co.branch) at \(co.commit.prefix(7))"]
        lines += c.changed.map { "modified: \($0)" } + c.added.map { "new:      \($0)" } + c.deleted.map { "deleted:  \($0)" }
        if lines.count == 1 { lines.append("No changes.") }
        return ToolOutput(lines.joined(separator: "\n"))
    }
}

struct GitHubPushTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "github_push", description: "Commit every change in a cloned repository folder and push it to GitHub. Pushing to a new branch is safest. The user is asked first.",
                 parameters: ["type": "object", "required": ["folder", "message"], "properties": [
                    "folder": ["type": "string"],
                    "message": ["type": "string", "description": "Commit message"],
                    "branch": ["type": "string", "description": "Branch to push to; created if it doesn't exist. Defaults to the cloned branch."],
                 ]])
    }
    var needsApproval: Bool { true }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard GitHub.token != nil else { return .error("Pushing needs a GitHub token: add one in Settings → Tools → GitHub.") }
        let folder = try Workspace.resolve(arguments["folder"]?.stringValue ?? "")
        guard let message = arguments["message"]?.stringValue, !message.isEmpty else { return .error("Missing commit message.") }
        var co = try Checkout.load(folder)
        let branch = (arguments["branch"]?.stringValue).flatMap { $0.isEmpty ? nil : $0 } ?? co.branch
        guard !branch.isEmpty else { return .error("This checkout isn't on a branch; give a branch name to push to.") }
        let (c, current) = co.changes(in: folder)
        if c.changed.isEmpty && c.added.isEmpty && c.deleted.isEmpty { return .error("Nothing to commit: no files changed.") }
        let repoPath = "/repos/\(co.owner)/\(co.repo)"

        var entries: [JSONValue] = []
        for path in c.changed + c.added {
            let d = current[path]!
            let mode = co.executables.contains(path) ? "100755" : "100644"
            if let text = String(data: d, encoding: .utf8) {
                entries.append(["path": .string(path), "mode": .string(mode), "type": "blob", "content": .string(text)])
            } else {
                let blob = try await GitHub.call("POST", "\(repoPath)/git/blobs", body: ["content": .string(d.base64EncodedString()), "encoding": "base64"])
                guard let sha = blob["sha"]?.stringValue else { return .error("GitHub didn't accept \(path).") }
                entries.append(["path": .string(path), "mode": .string(mode), "type": "blob", "sha": .string(sha)])
            }
        }
        for path in c.deleted {
            entries.append(["path": .string(path), "mode": "100644", "type": "blob", "sha": .null])
        }
        let tree = try await GitHub.call("POST", "\(repoPath)/git/trees", body: ["base_tree": .string(co.tree), "tree": .array(entries)])
        guard let treeSha = tree["sha"]?.stringValue else { return .error("GitHub didn't make the tree.") }
        let commit = try await GitHub.call("POST", "\(repoPath)/git/commits",
                                           body: ["message": .string(message), "tree": .string(treeSha), "parents": [.string(co.commit)]])
        guard let commitSha = commit["sha"]?.stringValue else { return .error("GitHub didn't make the commit.") }

        // move the branch if it exists (fast-forward only), otherwise create it
        let (_, exists) = try await GitHub.request("GET", "\(repoPath)/git/ref/heads/\(branch)")
        if exists.statusCode == 200 {
            do {
                _ = try await GitHub.call("PATCH", "\(repoPath)/git/refs/heads/\(branch)", body: ["sha": .string(commitSha), "force": false])
            } catch {
                return .error("\(branch) has new commits on GitHub that aren't in this checkout, so it wasn't overwritten. Push to a new branch instead. (\(error.localizedDescription))")
            }
        } else {
            _ = try await GitHub.call("POST", "\(repoPath)/git/refs", body: ["ref": .string("refs/heads/\(branch)"), "sha": .string(commitSha)])
        }

        for path in c.changed + c.added { co.files[path] = GitBlob.sha(current[path]!) }
        for path in c.deleted { co.files[path] = nil }
        co.commit = commitSha; co.tree = treeSha; co.branch = branch
        try co.save(folder)
        let n = c.changed.count + c.added.count + c.deleted.count
        return ToolOutput("Pushed \(commitSha.prefix(7)) to \(co.owner)/\(co.repo) \(branch): \(n) file\(n == 1 ? "" : "s"). https://github.com/\(co.owner)/\(co.repo)/commit/\(commitSha)")
    }
}

struct GitHubPullRequestTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "github_pull_request", description: "Open a pull request on GitHub. The user is asked first.",
                 parameters: ["type": "object", "required": ["repo", "head", "title"], "properties": [
                    "repo": ["type": "string", "description": "owner/name"],
                    "head": ["type": "string", "description": "Branch with the changes"],
                    "base": ["type": "string", "description": "Branch to merge into; the default branch if omitted"],
                    "title": ["type": "string"], "body": ["type": "string"],
                 ]])
    }
    var needsApproval: Bool { true }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let (owner, name) = try GitHub.split(arguments["repo"]?.stringValue ?? "")
        var base = arguments["base"]?.stringValue ?? ""
        if base.isEmpty { base = try await GitHub.call("GET", "/repos/\(owner)/\(name)")["default_branch"]?.stringValue ?? "main" }
        let pr = try await GitHub.call("POST", "/repos/\(owner)/\(name)/pulls", body: [
            "title": .string(arguments["title"]?.stringValue ?? ""), "head": .string(arguments["head"]?.stringValue ?? ""),
            "base": .string(base), "body": .string(arguments["body"]?.stringValue ?? ""),
        ])
        return ToolOutput("Opened pull request #\(pr["number"]?.intValue ?? 0): \(pr["html_url"]?.stringValue ?? "")")
    }
}

struct GitHubAPITool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "github_api", description: "Read from the GitHub REST API (GET only): issues, pull requests, comments, file contents, search, workflow runs. Example path: /repos/owner/name/issues?state=open",
                 parameters: ["type": "object", "required": ["path"], "properties": ["path": ["type": "string"]]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let j = try await GitHub.call("GET", arguments["path"]?.stringValue ?? "")
        var text = j.jsonString
        if text.count > 25_000 { text = String(text.prefix(25_000)) + "…[truncated]" }
        return ToolOutput(text)
    }
}
