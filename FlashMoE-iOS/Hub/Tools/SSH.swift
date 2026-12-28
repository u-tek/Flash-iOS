/*
 * SSH.swift — run commands on the user's own computers (a Windows PC, a Mac,
 * a Linux server or a Raspberry Pi) over SSH, from the chat or the console.
 *
 * Built on Apple's swift-nio-ssh. Each command opens a connection, runs one
 * exec request and closes, so there is no session state to go stale while the
 * app is suspended. A host's key is pinned the first time it connects; a later
 * mismatch refuses to connect. Login is a password or this iPhone's own
 * ed25519 key (generated once, private half in the Keychain).
 */

import Foundation
import CryptoKit
import NIOCore
import NIOPosix
import NIOSSH
import HubKit

struct SSHHost: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var host: String
    var port: Int = 22
    var user: String
    /// log in with this iPhone's key instead of a password
    var useKey = false
    /// pinned at the first connection ("ssh-ed25519 AAAA…")
    var hostKey: String?
    /// what the last connection test found ("Windows (cmd.exe)", "Linux 6.6.31")
    var system: String?

    var passwordAccount: String { "ssh.password.\(id.uuidString)" }
    var label: String { system.map { "\(name) — \($0)" } ?? name }
}

/// Saved hosts. Read from any thread; the views write through `save`.
enum SSHHosts {
    private static let key = "hub.sshHosts"
    static let askKey = "hub.sshAsk"

    static var all: [SSHHost] {
        guard let d = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([SSHHost].self, from: d)) ?? []
    }

    static func save(_ hosts: [SSHHost]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(hosts), forKey: key)
    }

    static func update(_ host: SSHHost) {
        var hosts = all
        if let i = hosts.firstIndex(where: { $0.id == host.id }) { hosts[i] = host } else { hosts.append(host) }
        save(hosts)
    }

    static func remove(_ id: UUID) {
        var hosts = all
        if let h = hosts.first(where: { $0.id == id }) { Keychain.set(nil, for: h.passwordAccount) }
        hosts.removeAll { $0.id == id }
        save(hosts)
    }

    static func find(_ name: String) -> SSHHost? {
        let n = name.trimmingCharacters(in: .whitespaces).lowercased()
        let hosts = all
        return hosts.first { $0.name.lowercased() == n } ?? hosts.first { $0.host.lowercased() == n }
            ?? (hosts.count == 1 && n.isEmpty ? hosts.first : nil)
    }

    /// Ask before each command the AI runs (default on).
    static var askFirst: Bool { UserDefaults.standard.object(forKey: askKey) as? Bool ?? true }
}

enum SSHError: LocalizedError {
    case hostKeyChanged(String)
    case noLogin(String)
    case connect(String)

    var errorDescription: String? {
        switch self {
        case .hostKeyChanged(let fp):
            return "The computer's identity changed (now \(fp)). If you reinstalled it or changed its SSH keys, forget the old key in Settings → Connections; otherwise someone may be intercepting the connection."
        case .noLogin(let m): return m
        case .connect(let m): return m
        }
    }
}

enum SSH {
    static let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    private static let deviceKeyAccount = "ssh.deviceKey"

    /// This iPhone's login key, made on first use.
    static func deviceKey() -> Curve25519.Signing.PrivateKey {
        if let s = Keychain.get(deviceKeyAccount), let d = Data(base64Encoded: s),
           let k = try? Curve25519.Signing.PrivateKey(rawRepresentation: d) { return k }
        let k = Curve25519.Signing.PrivateKey()
        Keychain.set(k.rawRepresentation.base64EncodedString(), for: deviceKeyAccount)
        return k
    }

    /// One line for authorized_keys.
    static var devicePublicKey: String {
        String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: deviceKey()).publicKey) + " flashmoe-iphone"
    }

    /// "SHA256:…" as `ssh-keygen -lf` prints it.
    static func fingerprint(_ openSSHKey: String) -> String {
        let parts = openSSHKey.split(separator: " ")
        guard parts.count >= 2, let blob = Data(base64Encoded: String(parts[1])) else { return openSSHKey }
        let b64 = Data(SHA256.hash(data: blob)).base64EncodedString().replacingOccurrences(of: "=", with: "")
        return "SHA256:\(b64)"
    }

    struct Output {
        var stdout = Data()
        var stderr = Data()
        var exitStatus: Int?
        var truncated = false
        var timedOut = false
        var hostKey: String?

        var text: String { String(decoding: stdout, as: UTF8.self) }
        var errorText: String { String(decoding: stderr, as: UTF8.self) }
    }

    /// Run one command. Pins the host key on first use (the caller saves `hostKey`).
    /// `isNews`: false when it only looks how something is getting on, again and again: not for the outbox.
    static func run(_ host: SSHHost, _ command: String, input: Data? = nil, timeout: TimeInterval = 60, maxBytes: Int = 2_000_000, isNews: Bool = true) async throws -> Output {
        if isNews { try SentLog.shared.leaves(.computer, to: host.host, name: host.name) { SentWords.command(command, input: input) } }
        let password = Keychain.get(host.passwordAccount)
        let key = host.useKey ? NIOSSHPrivateKey(ed25519Key: deviceKey()) : nil
        guard key != nil || !(password ?? "").isEmpty else {
            throw SSHError.noLogin("No password saved for \(host.name). Add it in Settings → Connections.")
        }
        let auth = LoginDelegate(user: host.user, password: password, key: key)
        let pin = HostKeyDelegate(expected: host.hostKey)

        let bootstrap = ClientBootstrap(group: group)
            .connectTimeout(.seconds(10))
            .channelOption(ChannelOptions.socket(SocketOptionLevel(IPPROTO_TCP), TCP_NODELAY), value: 1)
            .channelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    let ssh = NIOSSHHandler(role: .client(.init(userAuthDelegate: auth, serverAuthDelegate: pin)),
                                            allocator: channel.allocator, inboundChildChannelInitializer: nil)
                    try channel.pipeline.syncOperations.addHandler(ssh)
                    try channel.pipeline.syncOperations.addHandler(CloseOnError())
                }
            }

        let channel: Channel
        do {
            channel = try await bootstrap.connect(host: host.host, port: host.port).get()
        } catch {
            let raw = "\(error)".lowercased()
            let why = raw.contains("refused") ? "nothing is accepting SSH connections there"
                : raw.contains("timeout") || raw.contains("timedout") ? "no answer"
                : raw.contains("resolve") || raw.contains("nodename") || raw.contains("dns") ? "the name couldn't be found"
                : raw.contains("unreachable") ? "the network can't reach it" : "\(error)"
            throw SSHError.connect("Couldn't reach \(host.host):\(host.port) (\(why)). Check that the computer is on and on the same network (or Tailscale), and that its SSH server is running.")
        }

        let state = ExecState(maxBytes: maxBytes)
        let done = channel.eventLoop.makePromise(of: Void.self)
        let exec = ExecHandler(command: command, input: input, state: state, done: done)
        let childFuture: EventLoopFuture<Channel> = channel.eventLoop.flatSubmit {
            let p = channel.eventLoop.makePromise(of: Channel.self)
            do {
                let ssh = try channel.pipeline.syncOperations.handler(type: NIOSSHHandler.self)
                ssh.createChannel(p, channelType: .session) { child, _ in
                    child.eventLoop.makeCompletedFuture { try child.pipeline.syncOperations.addHandler(exec) }
                }
            } catch { p.fail(error) }
            return p.futureResult
        }
        // the connection closing (bad login, host key refused) also ends the command
        channel.closeFuture.whenComplete { _ in done.succeed(()) }

        let timer = channel.eventLoop.scheduleTask(in: .milliseconds(Int64(timeout * 1000))) {
            state.timedOut = true
            channel.close(promise: nil)
        }
        defer { timer.cancel(); channel.close(promise: nil) }

        try await withTaskCancellationHandler {
            do { _ = try await childFuture.get() } catch {
                if let e = pin.failure { throw e }
                if auth.exhausted { throw SSHError.noLogin("\(host.name) didn't accept the login for \(host.user) (\(host.useKey ? "this iPhone's key" : "password")).") }
                throw SSHError.connect("SSH failed: \(error.localizedDescription)")
            }
            try await done.futureResult.get()
        } onCancel: {
            channel.close(promise: nil)
        }

        if let e = pin.failure { throw e }
        var out = Output()
        state.withLock {
            out.stdout = state.stdout; out.stderr = state.stderr; out.exitStatus = state.exitStatus
            out.truncated = state.truncated; out.timedOut = state.timedOut
        }
        out.hostKey = pin.seen
        if out.exitStatus == nil && !out.timedOut && out.stdout.isEmpty && out.stderr.isEmpty && auth.exhausted {
            throw SSHError.noLogin("\(host.name) didn't accept the login for \(host.user).")
        }
        return out
    }

    /// What kind of machine this is, for the model's benefit.
    static func probe(_ host: SSHHost) async throws -> (system: String, hostKey: String?) {
        let a = try await run(host, "echo %OS%", timeout: 15)
        if a.text.contains("Windows_NT") { return ("Windows (cmd.exe)", a.hostKey) }
        var h = host
        h.hostKey = a.hostKey ?? host.hostKey
        let b = try await run(h, "uname -sr", timeout: 15)
        if b.exitStatus == 0, !b.text.isEmpty { return (b.text.trimmingCharacters(in: .whitespacesAndNewlines), a.hostKey) }
        let c = try await run(h, "$PSVersionTable.PSVersion.ToString()", timeout: 15)
        if c.exitStatus == 0 { return ("Windows (PowerShell \(c.text.trimmingCharacters(in: .whitespacesAndNewlines)))", a.hostKey) }
        return ("unknown system", a.hostKey)
    }
}

// MARK: - NIO plumbing

private final class LoginDelegate: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    let user: String
    let password: String?
    let key: NIOSSHPrivateKey?
    private var triedKey = false
    private var triedPassword = false
    private(set) var exhausted = false

    init(user: String, password: String?, key: NIOSSHPrivateKey?) {
        self.user = user; self.password = password; self.key = key
    }

    func nextAuthenticationType(availableMethods: NIOSSHAvailableUserAuthenticationMethods,
                                nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>) {
        if let key, !triedKey, availableMethods.contains(.publicKey) {
            triedKey = true
            nextChallengePromise.succeed(.init(username: user, serviceName: "", offer: .privateKey(.init(privateKey: key))))
        } else if let password, !password.isEmpty, !triedPassword, availableMethods.contains(.password) {
            triedPassword = true
            nextChallengePromise.succeed(.init(username: user, serviceName: "", offer: .password(.init(password: password))))
        } else {
            exhausted = true
            nextChallengePromise.succeed(nil)
        }
    }
}

private final class HostKeyDelegate: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let expected: String?
    private(set) var seen: String?
    private(set) var failure: SSHError?

    init(expected: String?) { self.expected = expected }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let s = String(openSSHPublicKey: hostKey)
        seen = s
        if let expected, expected != s {
            failure = .hostKeyChanged(SSH.fingerprint(s))
            validationCompletePromise.fail(failure!)
        } else {
            validationCompletePromise.succeed(())
        }
    }
}

private final class CloseOnError: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = Any
    func errorCaught(context: ChannelHandlerContext, error: Error) { context.close(promise: nil) }
}

private final class ExecState: @unchecked Sendable {
    let maxBytes: Int
    private let lock = NSLock()
    var stdout = Data()
    var stderr = Data()
    var exitStatus: Int?
    var truncated = false
    var timedOut = false

    init(maxBytes: Int) { self.maxBytes = maxBytes }

    func withLock(_ body: () -> Void) { lock.lock(); body(); lock.unlock() }

    func append(_ bytes: ByteBuffer, stderr isErr: Bool) {
        withLock {
            let room = maxBytes - stdout.count - stderr.count
            guard room > 0 else { truncated = true; return }
            let chunk = Data(bytes.readableBytesView.prefix(room))
            if chunk.count < bytes.readableBytes { truncated = true }
            if isErr { stderr.append(chunk) } else { stdout.append(chunk) }
        }
    }
}

private final class ExecHandler: ChannelDuplexHandler, @unchecked Sendable {
    typealias InboundIn = SSHChannelData
    typealias InboundOut = ByteBuffer
    typealias OutboundIn = ByteBuffer
    typealias OutboundOut = SSHChannelData

    let command: String
    let input: Data?
    let state: ExecState
    let done: EventLoopPromise<Void>

    init(command: String, input: Data?, state: ExecState, done: EventLoopPromise<Void>) {
        self.command = command; self.input = input; self.state = state; self.done = done
    }

    func handlerAdded(context: ChannelHandlerContext) {
        context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { _ in }
    }

    func channelActive(context: ChannelHandlerContext) {
        context.triggerUserOutboundEvent(SSHChannelRequestEvent.ExecRequest(command: command, wantReply: false), promise: nil)
        if let input, !input.isEmpty {
            var offset = 0
            while offset < input.count {
                let chunk = input[input.startIndex + offset ..< input.startIndex + min(input.count, offset + 32_768)]
                var buf = context.channel.allocator.buffer(capacity: chunk.count)
                buf.writeBytes(chunk)
                context.write(wrapOutboundOut(SSHChannelData(type: .channel, data: .byteBuffer(buf))), promise: nil)
                offset += chunk.count
            }
            context.flush()
        }
        // then end-of-file, so nothing waits for more input
        context.close(mode: .output, promise: nil)
        context.fireChannelActive()
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let d = unwrapInboundIn(data)
        guard case .byteBuffer(let bytes) = d.data else { return }
        state.append(bytes, stderr: d.type == .stdErr)
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let e = event as? SSHChannelRequestEvent.ExitStatus {
            state.withLock { state.exitStatus = e.exitStatus }
        } else if let ce = event as? ChannelEvent, case .inputClosed = ce {
            // the command finished writing; wait for exit-status and close
        } else {
            context.fireUserInboundEventTriggered(event)
        }
    }

    func channelInactive(context: ChannelHandlerContext) {
        done.succeed(())
        context.fireChannelInactive()
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        context.close(promise: nil)
    }
}

// MARK: - Tool

struct SSHRunTool: AgentTool {
    var spec: ToolSpec {
        let hosts = SSHHosts.all
        let list = hosts.isEmpty ? "None are set up yet (the user adds them in Settings → Connections)."
            : "Computers: " + hosts.map { $0.label }.joined(separator: "; ") + "."
        var hostParam: JSONValue = ["type": "string", "description": "Name of the computer"]
        if !hosts.isEmpty { hostParam = ["type": "string", "description": "Name of the computer", "enum": .array(hosts.map { .string($0.name) })] }
        return ToolSpec(name: "ssh_run", description: """
            Run a command on one of the user's own computers over SSH and get its output. \(list) \
            Each call starts a fresh shell in the user's home folder, so chain steps in one command (cd dir && make). \
            Windows hosts run cmd.exe unless noted; use `powershell -Command "…"` for PowerShell. \
            Don't run anything long-lived or interactive (editors, servers that never exit).
            """,
            parameters: ["type": "object", "required": ["host", "command"], "properties": [
                "host": hostParam,
                "command": ["type": "string"],
                "timeout_seconds": ["type": "integer", "description": "Default 60, at most 600"],
            ]])
    }

    var needsApproval: Bool { SSHHosts.askFirst || AppTools.startedOutside }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard var host = SSHHosts.find(arguments["host"]?.stringValue ?? "") else {
            let names = SSHHosts.all.map(\.name)
            return .error(names.isEmpty ? "No computers are set up. The user can add one in Settings → Connections."
                          : "No computer called \(arguments["host"]?.stringValue ?? ""). Choose from: \(names.joined(separator: ", ")).")
        }
        guard let command = arguments["command"]?.stringValue, !command.isEmpty else { return .error("Missing command.") }
        let timeout = min(600, max(1, Double(arguments["timeout_seconds"]?.intValue ?? 60)))
        let out = try await SSH.run(host, command, timeout: timeout)
        if host.hostKey == nil, let k = out.hostKey { host.hostKey = k; SSHHosts.update(host) }

        var parts: [String] = []
        if out.timedOut { parts.append("[stopped after \(Int(timeout)) s; output so far below]") }
        else { parts.append("exit status \(out.exitStatus.map(String.init) ?? "unknown")") }
        let stdout = Self.clip(out.text), stderr = Self.clip(out.errorText)
        if !stdout.isEmpty { parts.append(stdout) }
        if !stderr.isEmpty { parts.append("[stderr]\n" + stderr) }
        if out.truncated { parts.append("[output over 2 MB was cut]") }
        let failed = out.timedOut || (out.exitStatus ?? 0) != 0
        return ToolOutput(parts.joined(separator: "\n"), isError: failed && stdout.isEmpty && stderr.isEmpty)
    }

    /// Keep the start and end of long output.
    static func clip(_ s: String, head: Int = 12_000, tail: Int = 6_000) -> String {
        let t = s.trimmingCharacters(in: .newlines)
        guard t.count > head + tail + 100 else { return t }
        return String(t.prefix(head)) + "\n…[\(t.count - head - tail) characters skipped]…\n" + String(t.suffix(tail))
    }
}

// MARK: - File transfer (over the same exec channel: no SFTP needed)

enum SSHTransfer {
    static func isWindows(_ host: SSHHost) -> Bool { host.system?.hasPrefix("Windows") == true }

    /// Single-quoted for sh, or for PowerShell ('' escapes ').
    static func shQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    static func psQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "''") + "'" }

    /// A PowerShell script as one command line that works whether the account's
    /// shell is cmd.exe or PowerShell (base64 UTF-16LE, so nothing needs quoting).
    static func powershell(_ script: String) -> String {
        var utf16 = Data()
        for u in script.utf16 { utf16.append(UInt8(u & 0xff)); utf16.append(UInt8(u >> 8)) }
        return "powershell -NoProfile -NonInteractive -EncodedCommand \(utf16.base64EncodedString())"
    }

    /// Learns whether the host is Windows the first time it's needed.
    static func ensureSystem(_ host: inout SSHHost) async throws {
        guard host.system == nil else { return }
        let (system, key) = try await SSH.probe(host)
        host.system = system
        if host.hostKey == nil { host.hostKey = key }
        SSHHosts.update(host)
    }

    /// `isWords`: something that was written to be sent, not a file: the outbox has it word for word.
    static func upload(_ data: Data, to remote: String, on host: SSHHost, isWords: Bool = false) async throws {
        let cmd: String
        if isWindows(host) {
            let script = "$p=\(psQuote(remote)); $d=Split-Path -Parent $p; if ($d) { New-Item -ItemType Directory -Force -Path $d | Out-Null }; "
                + "$s=[Console]::OpenStandardInput(); $f=[IO.File]::Create([IO.Path]::GetFullPath($p)); $s.CopyTo($f); $f.Close()"
            cmd = powershell(script)
        } else {
            cmd = "mkdir -p \"$(dirname \(shQuote(remote)))\" && cat > \(shQuote(remote))"
        }
        let file = isWords ? nil : (remote.split { "/\\".contains($0) }.last.map(String.init) ?? remote)
        try SentLog.shared.leaves(.computer, to: host.host, name: host.name) { SentWords.command(cmd, input: data, file: file) }
        let out = try await SSH.run(host, cmd, input: data, timeout: 600, isNews: false)
        if out.timedOut { throw SSHError.connect("Sending the file took too long.") }
        if let s = out.exitStatus, s != 0 {
            throw SSHError.connect("Couldn't write \(remote): \(out.errorText.isEmpty ? "exit status \(s)" : out.errorText.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
    }

    static func download(_ remote: String, from host: SSHHost, maxBytes: Int) async throws -> Data {
        let cmd: String
        if isWindows(host) {
            let script = "$b=[IO.File]::ReadAllBytes([IO.Path]::GetFullPath(\(psQuote(remote)))); $o=[Console]::OpenStandardOutput(); $o.Write($b,0,$b.Length); $o.Flush()"
            cmd = powershell(script)
        } else {
            cmd = "cat \(shQuote(remote))"
        }
        let out = try await SSH.run(host, cmd, timeout: 600, maxBytes: maxBytes + 1)
        if out.timedOut { throw SSHError.connect("Fetching the file took too long.") }
        if let s = out.exitStatus, s != 0 {
            throw SSHError.connect("Couldn't read \(remote): \(out.errorText.isEmpty ? "exit status \(s)" : out.errorText.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        if out.stdout.count > maxBytes { throw SSHError.connect("\(remote) is over \(maxBytes / 1_000_000) MB.") }
        return out.stdout
    }
}

struct SSHUploadTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "ssh_upload", description: "Copy a file from the workspace to one of the user's computers (over SSH). Relative remote paths are under the user's home folder.",
                 parameters: ["type": "object", "required": ["host", "path", "remote_path"], "properties": [
                    "host": ["type": "string", "description": "Name of the computer"],
                    "path": ["type": "string", "description": "File in the workspace"],
                    "remote_path": ["type": "string", "description": "Where to put it on the computer"],
                 ]])
    }
    var needsApproval: Bool { SSHHosts.askFirst || AppTools.startedOutside }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard var host = SSHHosts.find(arguments["host"]?.stringValue ?? "") else { return .error("No computer called \(arguments["host"]?.stringValue ?? "").") }
        let local = try Workspace.resolve(arguments["path"]?.stringValue ?? "")
        guard let data = try? Data(contentsOf: local) else { return .error("No such file in the workspace.") }
        guard data.count <= 200_000_000 else { return .error("That file is over 200 MB.") }
        guard let remote = arguments["remote_path"]?.stringValue, !remote.isEmpty else { return .error("Missing remote_path.") }
        try await SSHTransfer.ensureSystem(&host)
        try await SSHTransfer.upload(data, to: remote, on: host)
        return ToolOutput("Copied \(Workspace.relative(local)) (\(Workspace.byteString(data.count))) to \(host.name):\(remote).")
    }
}

struct SSHDownloadTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "ssh_download", description: "Copy a file from one of the user's computers into the workspace (over SSH), up to 100 MB.",
                 parameters: ["type": "object", "required": ["host", "remote_path"], "properties": [
                    "host": ["type": "string", "description": "Name of the computer"],
                    "remote_path": ["type": "string", "description": "File on the computer; relative paths are under the home folder"],
                    "path": ["type": "string", "description": "Where to save it in the workspace; defaults to the file's name"],
                 ]])
    }
    var needsApproval: Bool { SSHHosts.askFirst || AppTools.startedOutside }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard var host = SSHHosts.find(arguments["host"]?.stringValue ?? "") else { return .error("No computer called \(arguments["host"]?.stringValue ?? "").") }
        guard let remote = arguments["remote_path"]?.stringValue, !remote.isEmpty else { return .error("Missing remote_path.") }
        try await SSHTransfer.ensureSystem(&host)
        let data = try await SSHTransfer.download(remote, from: host, maxBytes: 100_000_000)
        let name = remote.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? "download"
        let dest = try Workspace.resolve((arguments["path"]?.stringValue).flatMap { $0.isEmpty ? nil : $0 } ?? name)
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: dest, options: .atomic)
        return ToolOutput("Saved \(host.name):\(remote) to \(Workspace.relative(dest)) (\(Workspace.byteString(data.count))).")
    }
}
