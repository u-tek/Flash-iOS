import Foundation

let env = ProcessInfo.processInfo.environment
let user = env["SSH_TEST_USER"] ?? NSUserName()
let port = Int(env["SSH_TEST_PORT"] ?? "2222")!
let serverKey = (env["SSH_TEST_HOSTKEY_PUB"] ?? "").split(separator: " ").prefix(2).joined(separator: " ")

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print(ok ? "PASS  \(what)" : "FAIL  \(what)")
    if !ok { failures += 1 }
}

// this "iPhone's" key goes into the server's authorized_keys
if let path = env["SSH_TEST_AUTHKEYS"] {
    try SSH.devicePublicKey.appending("\n").write(toFile: path, atomically: true, encoding: .utf8)
    print("device key: \(SSH.devicePublicKey)")
}
var host = SSHHost(name: "test", host: "127.0.0.1", port: port, user: user, useKey: true)

// 1. stdout, stderr, exit status, host key
do {
    let o = try await SSH.run(host, "echo hi; echo err 1>&2; exit 3")
    check(o.text == "hi\n", "stdout (\(o.text.debugDescription))")
    check(o.errorText == "err\n", "stderr (\(o.errorText.debugDescription))")
    check(o.exitStatus == 3, "exit status (\(String(describing: o.exitStatus)))")
    check(o.hostKey == serverKey, "host key seen matches the server's (\(o.hostKey ?? "nil"))")
    check(SSH.fingerprint(o.hostKey ?? "").hasPrefix("SHA256:"), "fingerprint \(SSH.fingerprint(o.hostKey ?? ""))")
    host.hostKey = o.hostKey
} catch { check(false, "basic command threw \(error)") }

// 2. pinned key passes; a different key is refused
do {
    let o = try await SSH.run(host, "true")
    check(o.exitStatus == 0, "pinned key accepted")
} catch { check(false, "pinned key threw \(error)") }
do {
    var wrong = host
    wrong.hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl"
    _ = try await SSH.run(wrong, "true")
    check(false, "changed host key should be refused")
} catch let e as SSHError {
    if case .hostKeyChanged = e { check(true, "changed host key refused: \(e.localizedDescription.prefix(60))…") }
    else { check(false, "changed host key gave \(e)") }
} catch { check(false, "changed host key gave \(error)") }

// 3. stdin is closed, so `cat` ends at once
do {
    let t = Date()
    let o = try await SSH.run(host, "cat; echo done", timeout: 10)
    check(o.text == "done\n" && Date().timeIntervalSince(t) < 5, "stdin at EOF (\(o.text.debugDescription))")
} catch { check(false, "cat threw \(error)") }

// 4. timeout stops a long command and keeps earlier output
do {
    let t = Date()
    let o = try await SSH.run(host, "echo started; sleep 30", timeout: 2)
    let dt = Date().timeIntervalSince(t)
    check(o.timedOut && dt < 6 && o.text == "started\n", "timeout after \(String(format: "%.1f", dt)) s, output kept")
} catch { check(false, "timeout threw \(error)") }

// 5. output cap
do {
    let o = try await SSH.run(host, "head -c 3000000 /dev/zero | tr '\\0' a", maxBytes: 2_000_000)
    check(o.truncated && o.stdout.count == 2_000_000, "output capped at 2 MB (\(o.stdout.count), truncated \(o.truncated))")
} catch { check(false, "big output threw \(error)") }

// 6. cancelling the task ends the command
do {
    let t = Date()
    let task = Task { [host] in try await SSH.run(host, "sleep 30", timeout: 60) }
    try await Task.sleep(for: .seconds(1))
    task.cancel()
    _ = try? await task.value
    check(Date().timeIntervalSince(t) < 5, "cancel ends the command (\(String(format: "%.1f", Date().timeIntervalSince(t))) s)")
}

// 7. probe
do {
    let (system, key) = try await SSH.probe(host)
    check(system.hasPrefix("Darwin"), "probe: \(system)")
    check(key == serverKey, "probe returns host key")
} catch { check(false, "probe threw \(error)") }

// 8. a user the server doesn't know
do {
    var bad = host
    bad.user = "no-such-user-xyz"
    _ = try await SSH.run(bad, "true", timeout: 15)
    check(false, "unknown user should fail")
} catch let e as SSHError {
    if case .noLogin = e { check(true, "unknown user refused: \(e.localizedDescription)") }
    else { check(false, "unknown user gave \(e)") }
} catch { check(false, "unknown user gave \(error)") }

// 9. password login with no password saved is caught before connecting
do {
    var pw = host
    pw.useKey = false
    _ = try await SSH.run(pw, "true")
    check(false, "missing password should fail")
} catch { check("\(error)".contains("noLogin"), "missing password: \(error.localizedDescription)") }

// 10. nothing listening
do {
    var closed = host
    closed.port = 2299
    _ = try await SSH.run(closed, "true", timeout: 15)
    check(false, "closed port should fail")
} catch let e as SSHError {
    if case .connect = e { check(true, "closed port: \(e.localizedDescription.prefix(70))…") }
    else { check(false, "closed port gave \(e)") }
} catch { check(false, "closed port gave \(error)") }

// 11. several commands at once share the event loop
do {
    let results = try await withThrowingTaskGroup(of: String.self) { g in
        for i in 0..<5 { g.addTask { [host] in try await SSH.run(host, "echo \(i)").text } }
        var all: [String] = []
        for try await r in g { all.append(r) }
        return all
    }
    check(results.sorted() == (0..<5).map { "\($0)\n" }, "5 parallel commands")
} catch { check(false, "parallel threw \(error)") }

// 13. stdin data, and a binary round trip through upload/download
do {
    let o = try await SSH.run(host, "wc -c", input: Data(repeating: 7, count: 100_000))
    check(o.text.trimmingCharacters(in: .whitespacesAndNewlines) == "100000", "stdin data (\(o.text.trimmingCharacters(in: .whitespacesAndNewlines)) bytes)")
    var bytes = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
    bytes.append(contentsOf: [0, 255, 10, 13, 26])
    let remote = "flashmoe test/it's here/blob.bin"
    try await SSHTransfer.upload(bytes, to: remote, on: host)
    let back = try await SSHTransfer.download(remote, from: host, maxBytes: 1_000_000)
    check(back == bytes, "upload + download round trip (\(back.count) bytes, odd path)")
    do { _ = try await SSHTransfer.download(remote, from: host, maxBytes: 1000); check(false, "size limit") }
    catch { check("\(error)".contains("over"), "download size limit") }
    do { _ = try await SSHTransfer.download("no/such/file", from: host, maxBytes: 1000); check(false, "missing file") }
    catch { check(error.localizedDescription.contains("Couldn't read"), "missing file: \(error.localizedDescription.prefix(70))") }
    _ = try await SSH.run(host, "rm -rf 'flashmoe test'")
} catch { check(false, "transfer threw \(error)") }
check(SSHTransfer.powershell("echo hi").hasSuffix("ZQBjAGgAbwAgAGgAaQA="), "PowerShell encoded command")
check(SSHTransfer.shQuote("it's") == "'it'\\''s'", "shell quoting")

// 14. PC agents: a (fake) coding agent started in the background over SSH, its
// log read back, a long one stopped. The Windows scripts are written out for the
// Windows job of this workflow to run.
do {
    let fake = "#!/bin/sh\necho \"args: $*\"; echo \"pwd: $(pwd)\"; echo \"task: $(cat)\"; printf '\\033[32mgreen\\033[0m done\\n'; sleep 1; exit 3\n"
    _ = try await SSH.run(host, "mkdir -p ~/.local/bin && cat > ~/.local/bin/claude && chmod +x ~/.local/bin/claude", input: Data(fake.utf8))
    _ = try await SSH.run(host, "printf '#!/bin/sh\\necho started-long\\nsleep 60\\n' > ~/.local/bin/codex && chmod +x ~/.local/bin/codex")
    SSHHosts.update(host)
    let task = "Fix it's \"parser\" & add tests; $HOME 100% `date`"
    let job = try await PCJobStore.shared.start(host: host, folder: "~", agent: .claude, task: task, fullAccess: false)
    var done: PCJob?
    for _ in 0..<40 {
        try await Task.sleep(for: .milliseconds(500))
        if let j = try await PCJobStore.shared.refresh(job.id), !j.running { done = j; break }
    }
    check(done?.exitCode == 3, "agent finished with its exit status (\(String(describing: done?.exitCode)))")
    let out = done?.output ?? ""
    check(out.contains("task: " + task), "agent got the task intact on stdin (\(out.debugDescription.prefix(200)))")
    check(out.contains("args: -p --permission-mode acceptEdits"), "agent arguments")
    check(out.contains("green done") && !out.contains("\u{1B}"), "colour codes stripped")
    let long = try await PCJobStore.shared.start(host: host, folder: "~", agent: .codex, task: "long", fullAccess: false)
    try await Task.sleep(for: .seconds(2))
    let mid = try await PCJobStore.shared.refresh(long.id)
    check(mid?.running == true && (mid?.output.contains("started-long") ?? false), "long job running, output so far (\(mid?.output.debugDescription ?? "nil"))")
    try await PCJobStore.shared.stop(long.id)
    check(PCJobStore.shared.job(long.id)?.exitCode == 130, "stop ends it (\(String(describing: PCJobStore.shared.job(long.id)?.exitCode)))")
    do {
        _ = try await PCJobStore.shared.start(host: host, folder: "/no/such/dir", agent: .claude, task: "x", fullAccess: false)
        check(false, "missing folder should fail")
    } catch { check(error.localizedDescription.contains("Couldn't start"), "missing folder: \(error.localizedDescription.prefix(90))") }
} catch { check(false, "pc agents threw \(error)") }

if let dirPath = env["PCAGENT_WIN_DIR"] {
    let dir = URL(fileURLWithPath: dirPath)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let task = "Fix it's \"parser\" & add tests; $HOME 100% `date` – ünïcødé"
    let jobs = [PCJob(id: "win1", hostId: UUID(), hostName: "pc", folder: "~/proj dir", agent: .claude, task: task, fullAccess: false),
                PCJob(id: "win2", hostId: UUID(), hostName: "pc", folder: "~", agent: .codex, task: "long", fullAccess: false)]
    for j in jobs {
        for (path, data) in PCAgentScripts.windowsFiles(j) {
            try? data.write(to: dir.appendingPathComponent((path as NSString).lastPathComponent))
        }
        try? PCAgentScripts.startWindows(j).write(to: dir.appendingPathComponent("\(j.id).start.txt"), atomically: true, encoding: .utf8)
        try? PCAgentScripts.statusWindows(j.id).write(to: dir.appendingPathComponent("\(j.id).status.txt"), atomically: true, encoding: .utf8)
        try? PCAgentScripts.stopWindows(j.id).write(to: dir.appendingPathComponent("\(j.id).stop.txt"), atomically: true, encoding: .utf8)
        check(PCAgentScripts.startWindows(j).count < 8000, "Windows start command fits cmd.exe (\(PCAgentScripts.startWindows(j).count) chars)")
    }
    try? task.write(to: dir.appendingPathComponent("expected-task.txt"), atomically: true, encoding: .utf8)
}

// 12. clip keeps head and tail
let long = String(repeating: "x", count: 30_000) + "END"
let clipped = SSHRunTool.clip(long)
check(clipped.hasSuffix("END") && clipped.count < 19_000, "clip keeps the end (\(clipped.count) chars)")

print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
