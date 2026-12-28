/*
 * PCAgents.swift — run a coding agent (Claude Code, Codex CLI, Gemini CLI, Aider)
 * on one of the user's computers from the phone. The phone connects over SSH,
 * writes the task to a file, starts the agent in the background so it keeps
 * going after the connection closes, and reads its log when you look.
 *
 * Files on the computer: ~/.hub-agent/<id>.task, .log, .pid, .exit
 * Windows: the agent is started through WMI (Win32_Process.Create), because
 * Windows' SSH server ends ordinary background processes when the session closes.
 */

import Foundation
import Observation
import HubKit

enum PCAgentKind: String, Codable, CaseIterable, Identifiable {
    case claude, codex, gemini, aider
    var id: String { rawValue }

    var name: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex CLI"
        case .gemini: return "Gemini CLI"
        case .aider: return "Aider"
        }
    }

    var install: String {
        switch self {
        case .claude: return "npm install -g @anthropic-ai/claude-code"
        case .codex: return "npm install -g @openai/codex"
        case .gemini: return "npm install -g @google/gemini-cli"
        case .aider: return "python -m pip install aider-install && aider-install"
        }
    }

    /// The command line; the task arrives on standard input (or as a file for Aider).
    func command(taskFile: String, fullAccess: Bool) -> String {
        switch self {
        case .claude: return "claude -p " + (fullAccess ? "--dangerously-skip-permissions" : "--permission-mode acceptEdits")
        case .codex: return "codex exec " + (fullAccess ? "--dangerously-bypass-approvals-and-sandbox" : "--full-auto") + " -"
        case .gemini: return "gemini " + (fullAccess ? "--yolo" : "--approval-mode auto_edit")
        case .aider: return "aider --yes-always --no-pretty --no-stream --message-file " + taskFile
        }
    }

    var readsStdin: Bool { self != .aider }
}

struct PCJob: Codable, Identifiable, Hashable {
    var id: String
    var hostId: UUID
    var hostName: String
    var folder: String
    var agent: PCAgentKind
    var task: String
    var fullAccess: Bool
    var started = Date()
    var exitCode: Int?
    var finished: Date?
    var output = ""
    var lastChecked: Date?
    /// the chat that started it
    var chat: UUID?

    var running: Bool { exitCode == nil }
    /// The last thing it wrote.
    var lastLine: String? {
        output.split(whereSeparator: \.isNewline).last { !$0.allSatisfy(\.isWhitespace) }.map { $0.trimmingCharacters(in: .whitespaces) }
    }
    var summary: String { task.count > 80 ? String(task.prefix(80)) + "…" : task }
}

@MainActor
@Observable
final class PCJobStore {
    static let shared = PCJobStore()
    private(set) var jobs: [PCJob] = []
    private let key = "hub.pcJobs"

    private init() {
        if let d = UserDefaults.standard.data(forKey: key), let j = try? JSONDecoder().decode([PCJob].self, from: d) { jobs = j }
    }

    private func save() {
        // keep the last 40 jobs, and only the end of their logs
        var keep = Array(jobs.suffix(40))
        for i in keep.indices where keep[i].output.count > 20_000 { keep[i].output = String(keep[i].output.suffix(20_000)) }
        jobs = keep
        UserDefaults.standard.set(try? JSONEncoder().encode(keep), forKey: key)
    }

    func job(_ id: String) -> PCJob? { jobs.first { $0.id == id } }

    func remove(_ id: String) {
        jobs.removeAll { $0.id == id }
        save()
    }

    /// Start an agent; returns the new job.
    func start(host: SSHHost, folder: String, agent: PCAgentKind, task: String, fullAccess: Bool, chat: UUID? = nil) async throws -> PCJob {
        var h = host
        try await SSHTransfer.ensureSystem(&h)
        let id = String(UUID().uuidString.prefix(8)).lowercased()
        var job = PCJob(id: id, hostId: h.id, hostName: h.name, folder: folder, agent: agent,
                        task: String(task.prefix(8000)), fullAccess: fullAccess)
        job.chat = chat
        let windows = SSHTransfer.isWindows(h)
        if windows {
            // the script and task go up as files: a command line over cmd.exe's 8191-character limit would fail
            for (path, data) in PCAgentScripts.windowsFiles(job) { try await SSHTransfer.upload(data, to: path, on: h, isWords: true) }
        }
        let cmd = windows ? PCAgentScripts.startWindows(job) : PCAgentScripts.startUnix(job)
        let out = try await SSH.run(h, cmd, timeout: 60)
        guard out.exitStatus == 0, out.text.contains("started") else {
            let why = [out.errorText, out.text].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
            throw SSHError.connect("Couldn't start \(agent.name) on \(h.name): \(why ?? "exit status \(out.exitStatus.map(String.init) ?? "unknown")")")
        }
        jobs.append(job)
        save()
        return job
    }

    /// Read the job's log and whether it has finished.
    @discardableResult
    func refresh(_ id: String) async throws -> PCJob? {
        guard var job = job(id) else { return nil }
        guard let host = SSHHosts.all.first(where: { $0.id == job.hostId }) else {
            throw SSHError.connect("The computer \(job.hostName) was removed from Settings → Connections.")
        }
        let cmd = SSHTransfer.isWindows(host) ? PCAgentScripts.statusWindows(job.id) : PCAgentScripts.statusUnix(job.id)
        let out = try await SSH.run(host, cmd, timeout: 40, maxBytes: 200_000, isNews: false)
        let (exit, log) = PCAgentScripts.parseStatus(out.text)
        job.output = log ?? job.output
        if job.exitCode == nil, let exit {
            job.exitCode = exit; job.finished = Date()
            if let chat = job.chat { HubServices.shared.store.arrived(chat) }
        }
        job.lastChecked = Date()
        if let i = jobs.firstIndex(where: { $0.id == id }) { jobs[i] = job }
        save()
        return job
    }

    func stop(_ id: String) async throws {
        guard let job = job(id), let host = SSHHosts.all.first(where: { $0.id == job.hostId }) else { return }
        let cmd = SSHTransfer.isWindows(host) ? PCAgentScripts.stopWindows(id) : PCAgentScripts.stopUnix(id)
        _ = try await SSH.run(host, cmd, timeout: 30)
        try await refresh(id)
    }
}

/// The shell scripts (kept apart so they can be read and tested on their own).
enum PCAgentScripts {
    static let dir = ".hub-agent"

    // MARK: Unix (macOS, Linux)

    /// "~/code/app" → "$HOME"/'code/app'
    static func unixFolder(_ folder: String) -> String {
        let f = folder.trimmingCharacters(in: .whitespaces)
        if f.isEmpty || f == "~" { return "\"$HOME\"" }
        if f.hasPrefix("~/") { return "\"$HOME\"/" + SSHTransfer.shQuote(String(f.dropFirst(2))) }
        return SSHTransfer.shQuote(f)
    }

    static func startUnix(_ job: PCJob) -> String {
        let d = "\"$HOME/\(dir)\""
        let taskFile = "\"$HOME/\(dir)/\(job.id).task\""
        var run = job.agent.command(taskFile: taskFile, fullAccess: job.fullAccess)
        if job.agent.readsStdin { run += " < \(taskFile)" }
        // a login shell finds tools installed with npm, Homebrew, nvm or pipx. It ignores hang-ups so it
        // outlives the SSH session (nohup does the same, but macOS's refuses to run without a console).
        let inner = """
        export PATH="$HOME/.local/bin:$HOME/.npm-global/bin:$HOME/.bun/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"; \
        [ -s "$HOME/.nvm/nvm.sh" ] && . "$HOME/.nvm/nvm.sh" >/dev/null 2>&1; \
        \(run); echo $? > "$HOME/\(dir)/\(job.id).exit"
        """
        return """
        mkdir -p \(d) && printf '%s' \(SSHTransfer.shQuote(job.task)) > \(taskFile) && cd \(unixFolder(job.folder)) && \
        { ( trap '' HUP; exec "${SHELL:-/bin/sh}" -lc \(SSHTransfer.shQuote(inner)) ) > "$HOME/\(dir)/\(job.id).log" 2>&1 < /dev/null & \
        echo $! > "$HOME/\(dir)/\(job.id).pid"; echo started; }
        """
    }

    static func statusUnix(_ id: String) -> String {
        """
        f="$HOME/\(dir)/\(id)"; if [ -f "$f.exit" ]; then echo "EXIT $(cat "$f.exit")"; \
        elif [ -f "$f.pid" ] && ! kill -0 "$(cat "$f.pid")" 2>/dev/null; then echo "EXIT 137"; else echo RUNNING; fi; \
        tail -c 30000 "$f.log" 2>/dev/null | base64
        """
    }

    /// Nothing to do if it already finished; otherwise kill it and record 130 ("stopped").
    static func stopUnix(_ id: String) -> String {
        """
        f="$HOME/\(dir)/\(id)"; if [ ! -f "$f.exit" ]; then p=$(cat "$f.pid" 2>/dev/null); \
        if [ -n "$p" ]; then pkill -TERM -P "$p" 2>/dev/null; kill "$p" 2>/dev/null; fi; \
        sleep 0.3; echo 130 > "$f.exit"; fi; echo stopped
        """
    }

    // MARK: Windows (PowerShell 5.1)

    static func psFolder(_ folder: String) -> String {
        let f = folder.trimmingCharacters(in: .whitespaces)
        if f.isEmpty || f == "~" { return "$env:USERPROFILE" }
        if f.hasPrefix("~/") || f.hasPrefix("~\\") { return "(Join-Path $env:USERPROFILE \(SSHTransfer.psQuote(String(f.dropFirst(2)))))" }
        return SSHTransfer.psQuote(f)
    }

    /// The script the background PowerShell runs.
    static func innerWindows(_ job: PCJob) -> String {
        var run = job.agent.command(taskFile: "$task", fullAccess: job.fullAccess)
        if job.agent.readsStdin { run = "Get-Content -Raw -Encoding UTF8 -LiteralPath $task | " + run }
        return """
        $ErrorActionPreference = 'Continue'
        $OutputEncoding = [Text.UTF8Encoding]::new($false)
        [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
        $d = Join-Path $env:USERPROFILE '\(dir)'
        $log = Join-Path $d '\(job.id).log'
        $task = Join-Path $d '\(job.id).task'
        Set-Content -LiteralPath (Join-Path $d '\(job.id).pid') -Value $PID
        $code = 0
        try {
          Set-Location -LiteralPath \(psFolder(job.folder))
          & { \(run) } 2>&1 | ForEach-Object { [IO.File]::AppendAllText($log, "$_`n") }
          if ($LASTEXITCODE) { $code = $LASTEXITCODE }
        } catch {
          [IO.File]::AppendAllText($log, "$_`n")
          $code = 1
        }
        Set-Content -LiteralPath (Join-Path $d '\(job.id).exit') -Value $code
        """
    }

    /// Files to upload first (paths relative to the home folder): the task and the
    /// script the background PowerShell runs (UTF-8 with a BOM, which PowerShell 5.1 needs).
    static func windowsFiles(_ job: PCJob) -> [(String, Data)] {
        [("\(dir)/\(job.id).task", Data(job.task.utf8)),
         ("\(dir)/\(job.id).ps1", Data([0xEF, 0xBB, 0xBF]) + Data(innerWindows(job).utf8))]
    }

    /// Starts the uploaded script outside the SSH session, so it outlives it.
    static func startWindows(_ job: PCJob) -> String {
        SSHTransfer.powershell("""
        $d = Join-Path $env:USERPROFILE '\(dir)'
        New-Item -ItemType File -Force -Path (Join-Path $d '\(job.id).log') | Out-Null
        $cmd = 'powershell -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + (Join-Path $d '\(job.id).ps1') + '"'
        $r = ([wmiclass]'Win32_Process').Create($cmd, $env:USERPROFILE, $null)
        if ($r.ReturnValue -ne 0) { Write-Error "Windows didn't start it (code $($r.ReturnValue))"; exit 1 }
        "started $($r.ProcessId)"
        """)
    }

    static func statusWindows(_ id: String) -> String {
        SSHTransfer.powershell("""
        $d = Join-Path $env:USERPROFILE '\(dir)'
        $e = Join-Path $d '\(id).exit'; $l = Join-Path $d '\(id).log'; $p = Join-Path $d '\(id).pid'
        if (Test-Path $e) { 'EXIT ' + (Get-Content -Raw $e).Trim() }
        elseif ((Test-Path $p) -and -not (Get-Process -Id ((Get-Content -Raw $p).Trim()) -ErrorAction SilentlyContinue)) { 'EXIT 137' }
        else { 'RUNNING' }
        if (Test-Path $l) {
          $s = [IO.FileStream]::new($l, 'Open', 'Read', 'ReadWrite')
          $t = ([IO.StreamReader]::new($s, [Text.Encoding]::UTF8)).ReadToEnd(); $s.Close()
          if ($t.Length -gt 30000) { $t = $t.Substring($t.Length - 30000) }
          [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($t))
        }
        """)
    }

    static func stopWindows(_ id: String) -> String {
        SSHTransfer.powershell("""
        $d = Join-Path $env:USERPROFILE '\(dir)'
        $p = Join-Path $d '\(id).pid'; $e = Join-Path $d '\(id).exit'
        if (-not (Test-Path $e)) {
          if (Test-Path $p) { taskkill /PID ((Get-Content -Raw $p).Trim()) /T /F | Out-Null }
          Start-Sleep -Milliseconds 300
          Set-Content -LiteralPath $e -Value 130
        }
        'stopped'
        """)
    }

    // MARK: Reading the status

    /// "EXIT 0" / "RUNNING" on the first line, then the log's end in base64.
    static func parseStatus(_ text: String) -> (exit: Int?, log: String?) {
        var lines = text.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n")
        guard let first = lines.first else { return (nil, nil) }
        lines.removeFirst()
        let exit = first.hasPrefix("EXIT ") ? Int(first.dropFirst(5).trimmingCharacters(in: .whitespaces)) : nil
        let b64 = lines.joined()
        guard !b64.isEmpty, let d = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else { return (exit, nil) }
        return (exit, stripANSI(String(decoding: d, as: UTF8.self)))
    }

    static func stripANSI(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\u{1B}\\][^\u{07}]*\u{07}", with: "", options: .regularExpression)
    }
}

// MARK: - Chat tools

struct PCAgentStartTool: AgentTool {
    var spec: ToolSpec {
        let hosts = SSHHosts.all
        var hostParam: JSONValue = ["type": "string", "description": "Name of the computer"]
        if !hosts.isEmpty { hostParam = ["type": "string", "description": "Name of the computer", "enum": .array(hosts.map { .string($0.name) })] }
        return ToolSpec(name: "pc_agent_start", description: """
            Hand a coding task to a coding agent (Claude Code, Codex CLI, Gemini CLI or Aider) installed on one of the user's \
            computers. It works in the given folder on its own, for as long as it needs; this returns at once with a job id. \
            Check on it later with pc_agent_status. Write the task as a complete brief: the agent can't see this chat.
            """,
            parameters: ["type": "object", "required": ["host", "folder", "task"], "properties": [
                "host": hostParam,
                "folder": ["type": "string", "description": "Project folder on that computer, e.g. ~/code/app or C:\\\\Users\\\\me\\\\app"],
                "task": ["type": "string", "description": "What the agent should do"],
                "agent": ["type": "string", "enum": .array(PCAgentKind.allCases.map { .string($0.rawValue) }), "description": "Default claude"],
                "full_access": ["type": "boolean", "description": "Let it run any command without asking (default false: it may edit files only)"],
            ]])
    }

    var needsApproval: Bool { true }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let host = SSHHosts.find(arguments["host"]?.stringValue ?? "") else {
            let names = SSHHosts.all.map(\.name)
            return .error(names.isEmpty ? "No computers are set up. The user can add one in Settings → Connections."
                          : "No computer called \(arguments["host"]?.stringValue ?? ""). Choose from: \(names.joined(separator: ", ")).")
        }
        guard let task = arguments["task"]?.stringValue, !task.isEmpty else { return .error("Missing task.") }
        let agent = PCAgentKind(rawValue: arguments["agent"]?.stringValue ?? "claude") ?? .claude
        let folder = arguments["folder"]?.stringValue ?? "~"
        let full = arguments["full_access"]?.boolValue ?? false
        let job = try await PCJobStore.shared.start(host: host, folder: folder, agent: agent, task: task, fullAccess: full,
                                                       chat: context.conversationId)
        return ToolOutput("Started \(agent.name) on \(host.name) in \(folder) (job \(job.id)). It keeps working on its own; check it with pc_agent_status. The user can follow it in Settings → Coding agents.")
    }
}

struct PCAgentStatusTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "pc_agent_status", description: "What a coding agent started with pc_agent_start is doing: running or finished, and the end of its output.",
                 parameters: ["type": "object", "properties": [
                    "job": ["type": "string", "description": "Job id (default: the latest job)"],
                 ]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let wanted = arguments["job"]?.stringValue ?? ""
        let id: String? = await MainActor.run {
            let jobs = PCJobStore.shared.jobs
            return wanted.isEmpty ? jobs.last?.id : jobs.first(where: { $0.id == wanted })?.id
        }
        guard let id else { return .error(wanted.isEmpty ? "No coding-agent jobs yet." : "No job \(wanted).") }
        guard let job = try await PCJobStore.shared.refresh(id) else { return .error("No job \(id).") }
        let state = job.running ? "still running (started \(job.started.formatted(.relative(presentation: .named))))"
            : "finished with exit status \(job.exitCode ?? 0)\(job.exitCode == 130 ? " (stopped)" : "")"
        let tail = job.output.count > 6000 ? "…" + String(job.output.suffix(6000)) : job.output
        return ToolOutput("\(job.agent.name) on \(job.hostName), job \(job.id): \(state).\n\n\(tail.isEmpty ? "(no output yet)" : tail)")
    }
}
