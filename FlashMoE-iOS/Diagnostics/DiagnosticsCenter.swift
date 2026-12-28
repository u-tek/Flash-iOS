/*
 * DiagnosticsCenter.swift — collects everything needed to debug the app remotely.
 *
 * The person running the app has no Mac and no debugger, so the app has to
 * explain itself: memory limits actually granted (os_proc_available_memory),
 * which entitlements the installed signature really carries, how much address
 * space we can reserve, tok/s from a fixed benchmark, errors, a log tail that
 * survives jetsam kills, and a "Copy report" text blob to paste into chat.
 */

import Foundation
import Observation
import MetricKit
import OSLog
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Records

struct BenchmarkResult: Codable, Identifiable {
    var id = UUID()
    var date: Date
    var model: String
    var maxTokens: Int
    var tokensGenerated: Int
    var decodeTokPerSec: Double
    var ttftMs: Double
    var wallSeconds: Double
    var peakFootprintMB: Double
    var minAvailableMB: Double
    var limitMB: Double
    var ioSplit: Int
    var thermalAtEnd: String
    var sample: String
}

struct DiagError: Codable, Identifiable {
    var id = UUID()
    var date: Date
    var source: String
    var message: String
}

struct SessionRecord: Codable {
    var id: String
    var start: Date
    var build: String
    var phase: String
    var phaseSince: Date
    var foreground: Bool
    var endedCleanly: Bool
    var lastFootprintMB: Double
    var peakFootprintMB: Double
    var lastAvailableMB: Double
    var limitMB: Double
    var memoryWarnings: Int
    var lastUpdate: Date
}

struct MemorySample {
    var footprintMB: Double = 0
    var peakFootprintMB: Double = 0
    var residentMB: Double = 0
    var availableMB: Double = 0
    var limitMB: Double = 0          // footprint + available ≈ jetsam limit
    var virtualGB: Double = 0
    var maxAddress: UInt64 = 0
    /// the whole phone's memory
    var phoneFreeMB: Double = 0
    var phoneReclaimableMB: Double = 0
    var phoneCompressedMB: Double = 0
    var phoneWiredMB: Double = 0
    var date = Date()

    /// "app 2257 MB, 3886 left · phone 310 free + 1240 files, 2100 compressed, 3050 wired"
    var line: String {
        func n(_ v: Double) -> String { String(Int(v)) }
        return "app \(n(footprintMB)) MB, \(n(availableMB)) left · phone \(n(phoneFreeMB)) free + \(n(phoneReclaimableMB)) files, "
            + "\(n(phoneCompressedMB)) compressed, \(n(phoneWiredMB)) wired"
    }
}

struct SigningInfo {
    var channel = "unknown"
    var signer = ""
    var teamID = ""
    var bundleID = ""
    var signedEntitlements: [String: String] = [:]
    var signatureError: String?
    var profileName: String?
    var profileExpires: Date?
    var profileDeviceCount: Int?
    var profileEntitlements: [String: String] = [:]

    static let memoryKeys = [
        "com.apple.developer.kernel.increased-memory-limit",
        "com.apple.developer.kernel.extended-virtual-addressing",
        "com.apple.developer.kernel.increased-debugging-memory-limit",
    ]

    func has(_ key: String) -> Bool {
        guard let v = signedEntitlements[key] else { return false }
        return v == "true" || v == "1"
    }
}

// MARK: - DiagnosticsCenter

@Observable
final class DiagnosticsCenter: @unchecked Sendable {
    static let shared = DiagnosticsCenter()

    // Observable state (mutated on the main thread only)
    private(set) var memory = MemorySample()
    private(set) var signing = SigningInfo()
    private(set) var vmProbe: (largestGB: Double, totalGB: Double)?
    private(set) var errors: [DiagError] = []
    private(set) var benchmarks: [BenchmarkResult] = []
    private(set) var previousSessionWarning: String?
    private(set) var memoryWarnings = 0
    private(set) var phase = "launch"
    private(set) var benchmarkRunning = false
    private(set) var benchmarkProgress = ""
    private(set) var modelSummary: String?
    private(set) var metricKitSummary: [String] = []

    // Private
    private var started = false
    private var session: SessionRecord?
    private var timer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "com.flashmoe.diagnostics", qos: .utility)
    private var windowPeakFootprint: Double = 0
    private var windowMinAvailable: Double = .greatestFiniteMagnitude
    private var lastSessionWrite = Date.distantPast
    private var metricSubscriber: MetricSubscriber?
    let launchDate = Date()

    // What's going on, for the log (any thread)
    private let traceLock = NSLock()
    @ObservationIgnored private var active: [(id: String, what: String, since: Date)] = []
    @ObservationIgnored private var enginePhase = "launch"
    @ObservationIgnored private var pressure: DispatchSourceMemoryPressure?
    @ObservationIgnored private var lastLists: [String: [String]] = [:]
    /// What MLX holds on the GPU, asked for with every memory line.
    @ObservationIgnored var gpuMemory: @Sendable () -> String? = { nil }

    private init() {}

    // MARK: Paths

    var diagDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Diagnostics", isDirectory: true)
    }
    var currentLogURL: URL { diagDirectory.appendingPathComponent("current.log") }
    var previousLogURL: URL { diagDirectory.appendingPathComponent("previous.log") }
    private var sessionURL: URL { diagDirectory.appendingPathComponent("session.json") }
    private var benchmarksURL: URL { diagDirectory.appendingPathComponent("benchmarks.json") }
    private var errorsURL: URL { diagDirectory.appendingPathComponent("errors.json") }
    var metricKitURL: URL { diagDirectory.appendingPathComponent("metrickit.txt") }

    // MARK: Build info

    var appVersion: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(v) (\(b))"
    }
    var gitSHA: String { Bundle.main.object(forInfoDictionaryKey: "FMGitSHA") as? String ?? "unknown" }

    // MARK: Lifecycle

    /// Call once, as early as possible (App init).
    func start() {
        guard !started else { return }
        started = true

        let fm = FileManager.default
        try? fm.createDirectory(at: diagDirectory, withIntermediateDirectories: true)

        // Rotate logs: the previous run's log is what explains a jetsam kill.
        if fm.fileExists(atPath: currentLogURL.path) {
            endLog(currentLogURL)
            for i in stride(from: Self.keptLogs, to: 1, by: -1) {
                try? fm.removeItem(at: logURL(i))
                try? fm.moveItem(at: logURL(i - 1), to: logURL(i))
            }
            try? fm.removeItem(at: previousLogURL)
            try? fm.moveItem(at: currentLogURL, to: previousLogURL)
        }
        fm_log_capture_start(currentLogURL.path)
        fm_crash_capture_start()
        NSSetUncaughtExceptionHandler { e in
            fm_log_line("=== uncaught exception \(e.name.rawValue): \(e.reason ?? "") ===")
            for f in e.callStackSymbols.prefix(40) { fm_log_line(f) }
        }
        log("=== launch \(appVersion) git \(gitSHA) ===")
        let pi = ProcessInfo.processInfo
        log("device: \(Self.deviceModelIdentifier()), \(pi.operatingSystemVersionString), RAM \(pi.physicalMemory >> 20) MB, thermal \(Self.thermalString(pi.thermalState))" +
            "\(pi.isLowPowerModeEnabled ? ", low power mode" : ""), disk free \(Self.diskFree().important / 1_000_000_000) GB, up \(Int(pi.systemUptime / 3600)) h")
        log("memory: \(Self.snapshot().line)")

        // Persisted history (written by persist(), ISO-8601 dates)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: benchmarksURL),
           let list = try? dec.decode([BenchmarkResult].self, from: data) {
            benchmarks = list
        }
        if let data = try? Data(contentsOf: errorsURL),
           let list = try? dec.decode([DiagError].self, from: data) {
            errors = list
        }

        inspectPreviousSession()
        session = SessionRecord(
            id: UUID().uuidString, start: launchDate, build: "\(appVersion) \(gitSHA)",
            phase: "launch", phaseSince: launchDate, foreground: true, endedCleanly: false,
            lastFootprintMB: 0, peakFootprintMB: 0, lastAvailableMB: 0, limitMB: 0,
            memoryWarnings: 0, lastUpdate: launchDate)
        writeSession(force: true)

        signing = Self.readSigningInfo()
        log("signing: channel=\(signing.channel) signer=\(signing.signer) " +
            SigningInfo.memoryKeys.map { "\($0.split(separator: ".").last ?? ""): \(signing.has($0))" }.joined(separator: " "))

        installObservers()
        startSampler()

        let subscriber = MetricSubscriber()
        metricSubscriber = subscriber
        MXMetricManager.shared.add(subscriber)
        subscriber.ingest(diagnostics: MXMetricManager.shared.pastDiagnosticPayloads)
        loadMetricKitSummary()

        // Address-space probe: reservation only (PROT_NONE), costs no RAM. Do it
        // before a model is loaded so it doesn't compete with engine allocations.
        queue.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.runVMProbeNow() }
    }

    // MARK: Logging & errors

    func log(_ line: String) {
        fm_log_line(line)
    }

    /// A step of something heavy: the line, with the memory at that moment. No message text,
    /// prompts or searches: people paste these logs into chats.
    func trace(_ line: String) {
        let gpu = gpuMemory().map { " · \($0)" } ?? ""
        fm_log_line("\(line) [\(Self.snapshot().line)\(gpu)]")
    }

    /// Lines worth writing only when they've changed since last time.
    func logChanges(_ key: String, _ lines: [String]) {
        traceLock.lock()
        let same = lastLists[key] == lines
        lastLists[key] = lines
        traceLock.unlock()
        if !same { lines.forEach { log("\(key): \($0)") } }
    }

    /// Something long started or moved on, or ended (nil). It's what the next launch says was
    /// going on if the app dies. Any thread.
    func doing(_ id: String, _ what: String?) {
        traceLock.lock()
        let i = active.firstIndex { $0.id == id }
        let old = i.map { active[$0] }
        if let what {
            if let i { active[i].what = what } else { active.append((id, what, Date())) }
        } else if let i { active.remove(at: i) }
        let now = phaseNow
        traceLock.unlock()
        guard old?.what != what else { return }
        if let what { trace("> \(id): \(what)") } else if let old { trace("< \(id) done after \(String(format: "%.1f", Date().timeIntervalSince(old.since))) s") }
        show(now)
    }

    /// Everything going on, or the engine's own state. Call with `traceLock` held.
    private var phaseNow: String { active.isEmpty ? enginePhase : active.map { "\($0.id): \($0.what)" }.joined(separator: " + ") }
    private var isBusy: Bool { traceLock.lock(); defer { traceLock.unlock() }; return !active.isEmpty }

    private func show(_ now: String) {
        DispatchQueue.main.async {
            self.phase = now
            self.session?.phase = now
            self.session?.phaseSince = Date()
            self.writeSession(force: true)
        }
    }

    func recordError(_ source: String, _ message: String) {
        log("ERROR [\(source)] \(message)")
        let err = DiagError(date: Date(), source: source, message: message)
        DispatchQueue.main.async {
            self.errors.append(err)
            if self.errors.count > 50 { self.errors.removeFirst(self.errors.count - 50) }
            self.persist(self.errors, to: self.errorsURL)
        }
    }

    func clearHistory() {
        errors.removeAll()
        benchmarks.removeAll()
        try? FileManager.default.removeItem(at: errorsURL)
        try? FileManager.default.removeItem(at: benchmarksURL)
    }

    /// What the app is doing right now; persisted so that after a jetsam kill the
    /// next launch can say what was in progress.
    func setPhase(_ newPhase: String) {
        trace("phase: \(newPhase)")
        traceLock.lock()
        enginePhase = newPhase
        let now = phaseNow
        traceLock.unlock()
        show(now)
    }

    func setModelSummary(_ text: String?) {
        DispatchQueue.main.async { self.modelSummary = text }
    }

    // MARK: Previous session

    /// How many earlier runs' logs are kept.
    static let keptLogs = 6
    /// The log of `n` runs ago (1 = the previous run).
    func logURL(_ n: Int) -> URL { n <= 1 ? previousLogURL : diagDirectory.appendingPathComponent("previous-\(n).log") }

    /// Writes how a run ended at the end of its log, so the log says it wherever it's pasted.
    private func endLog(_ url: URL) {
        guard let data = try? Data(contentsOf: sessionURL), let s = try? JSONDecoder().decode(SessionRecord.self, from: data),
              let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        let t = DateFormatter()
        t.dateFormat = "HH:mm:ss"
        let how = s.endedCleanly ? "closed in the background" : Self.wasNeverOpened(s) ? "ended, never on screen" : s.foreground ? "DIED IN THE FOREGROUND" : "ended"
        let text = "=== \(how), last seen \(t.string(from: s.lastUpdate)), \(Int(s.lastUpdate.timeIntervalSince(s.start))) s after launch, " +
            "while: \(s.phase) (for \(Int(s.lastUpdate.timeIntervalSince(s.phaseSince))) s). App memory \(Int(s.lastFootprintMB)) MB, most \(Int(s.peakFootprintMB)) MB, " +
            "\(Int(s.lastAvailableMB)) MB left of \(Int(s.limitMB)) MB, \(s.memoryWarnings) memory warnings ===\n"
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: Data(text.utf8))
    }

    /// iOS starts the app without showing it, for a download or a background job. Opening it gets
    /// it out of "launch" within seconds: iOS ends an app that takes longer than 20 of them.
    private static func wasNeverOpened(_ s: SessionRecord) -> Bool {
        s.phase == "launch" && s.lastUpdate.timeIntervalSince(s.start) > 30
    }

    private func inspectPreviousSession() {
        guard let data = try? Data(contentsOf: sessionURL),
              let prev = try? JSONDecoder().decode(SessionRecord.self, from: data) else { return }
        if !prev.endedCleanly && prev.foreground && !Self.wasNeverOpened(prev) && !UIDemo.isOn {   // (CI ends the app after each picture)
            let f = { (v: Double) in String(format: "%.0f", v) }
            let msg = "Previous run (\(prev.build)) ended unexpectedly in the foreground while '\(prev.phase)' " +
                "(for \(Int(prev.lastUpdate.timeIntervalSince(prev.phaseSince)))s). Last footprint \(f(prev.lastFootprintMB)) MB, " +
                "peak \(f(prev.peakFootprintMB)) MB, available \(f(prev.lastAvailableMB)) MB, limit ≈ \(f(prev.limitMB)) MB, " +
                "memory warnings \(prev.memoryWarnings). Likely a crash or jetsam (out-of-memory) kill — see previous log tail."
            previousSessionWarning = msg
            log("WARNING: \(msg)")
            let err = DiagError(date: prev.lastUpdate, source: "previous-session", message: msg)
            errors.append(err)
            persist(errors, to: errorsURL)
        }
    }

    private func writeSession(force: Bool) {
        guard var s = session else { return }
        let now = Date()
        if !force && now.timeIntervalSince(lastSessionWrite) < 3 { return }
        lastSessionWrite = now
        s.lastUpdate = now
        session = s
        if let data = try? JSONEncoder().encode(s) {
            try? data.write(to: sessionURL, options: .atomic)
        }
    }

    private func installObservers() {
        #if canImport(UIKit)
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.memoryWarnings += 1
            self.session?.memoryWarnings = self.memoryWarnings
            self.trace("memory warning #\(self.memoryWarnings) while \(self.phase)")
            self.writeSession(force: true)
        }
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.log("entered background")
            self.session?.foreground = false
            self.session?.endedCleanly = true
            self.writeSession(force: true)
        }
        nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.log("entering foreground")
            self.session?.foreground = true
            self.session?.endedCleanly = false
            self.writeSession(force: true)
        }
        nc.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            self?.log("terminating")
            self?.session?.endedCleanly = true
            self?.writeSession(force: true)
        }
        nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.log("not active") }
        nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.log("active")
            self.traceLock.lock()
            if self.enginePhase == "launch" { self.enginePhase = "idle" }
            let now = self.phaseNow
            self.traceLock.unlock()
            if self.phase == "launch" { self.show(now) }
        }
        nc.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.log("thermal: \(Self.thermalString(ProcessInfo.processInfo.thermalState))")
        }
        nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.log("low power mode: \(ProcessInfo.processInfo.isLowPowerModeEnabled)")
        }
        #endif
        // the phone running out, which can end the app long before its own limit
        let p = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: queue)
        p.setEventHandler { [weak self, weak p] in
            guard let e = p?.data else { return }
            self?.trace("phone memory pressure: \(e.contains(.critical) ? "critical" : e.contains(.warning) ? "warning" : "normal")")
        }
        p.resume()
        pressure = p
    }

    // MARK: Memory sampling

    static func snapshot() -> MemorySample {
        var s = FMMemorySnapshot()
        fm_memory_snapshot(&s)
        let mb = { (v: UInt64) in Double(v) / 1_048_576 }
        var m = MemorySample()
        m.footprintMB = mb(s.phys_footprint)
        m.peakFootprintMB = mb(s.phys_footprint_peak)
        m.residentMB = mb(s.resident_size)
        m.availableMB = mb(s.available)
        m.limitMB = m.footprintMB + m.availableMB
        if UIDemo.isOn { m.footprintMB = 3324; m.availableMB = 6199; m.limitMB = 9523 }   // a simulator has no limit
        m.virtualGB = Double(s.virtual_size) / 1_073_741_824
        m.maxAddress = s.max_address
        m.phoneFreeMB = mb(s.sys_free)
        m.phoneReclaimableMB = mb(s.sys_reclaimable)
        m.phoneCompressedMB = mb(s.sys_compressed)
        m.phoneWiredMB = mb(s.sys_wired)
        m.date = Date()
        return m
    }

    private func startSampler() {
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(250))
        var last = MemorySample(), tick = 0, high = 0.0, limit = 0.0
        t.setEventHandler { [weak self] in
            guard let self else { return }
            let m = Self.snapshot()
            // Game Mode comes and goes while the app runs
            if abs(m.limitMB - limit) > 1000 {
                limit = m.limitMB
                self.log(String(format: "memory: iOS allows the app %.1f GB", limit / 1024))
            }
            // written here and not on the main thread, which can be busy when it matters
            let busy = self.isBusy
            let moved = abs(m.footprintMB - last.footprintMB), since = m.date.timeIntervalSince(last.date)
            // a picture's memory goes up and down all the time: only new heights right away
            if !busy { high = 0 }
            let higher = moved >= (busy ? 100 : 200) && m.footprintMB >= high + 100
            // the same figures again say nothing: while busy, a line when they move, else one a minute
            let phone = abs(m.phoneFreeMB + m.phoneReclaimableMB - last.phoneFreeMB - last.phoneReclaimableMB)
            let news = busy && since >= 10 && (moved >= 50 || phone >= 300 || since >= 60)
            if higher || (m.availableMB < 1200 && moved >= 50) || (moved >= 200 && since >= 5) || news {
                last = m
                high = max(high, m.footprintMB)
                self.trace("memory")
            }
            tick += 1
            guard tick % 2 == 0 else { return }
            DispatchQueue.main.async {
                var m2 = m
                m2.peakFootprintMB = max(m.peakFootprintMB, self.memory.peakFootprintMB, m.footprintMB)
                self.memory = m2
                self.windowPeakFootprint = max(self.windowPeakFootprint, m.footprintMB)
                self.windowMinAvailable = min(self.windowMinAvailable, m.availableMB)
                if var s = self.session {
                    s.lastFootprintMB = m.footprintMB
                    s.peakFootprintMB = m2.peakFootprintMB
                    s.lastAvailableMB = m.availableMB
                    s.limitMB = m.limitMB
                    self.session = s
                }
                self.writeSession(force: false)
            }
        }
        t.resume()
        timer = t
    }

    // MARK: VM probe

    func runVMProbe() {
        queue.async { [weak self] in self?.runVMProbeNow() }
    }

    private func runVMProbeNow() {
        var p = FMVMProbe()
        fm_vm_probe(&p, UInt64(512) << 30)
        let gb = { (v: UInt64) in Double(v) / 1_073_741_824 }
        let res = (largestGB: gb(p.largest_single), totalGB: gb(p.total_reserved))
        log(String(format: "vm probe: largest single reservation %.1f GiB, total reservable %.1f GiB (%d chunks)",
                   res.largestGB, res.totalGB, p.chunks))
        DispatchQueue.main.async { self.vmProbe = res }
    }

    // MARK: Benchmark

    static let benchmarkPrompt =
        "<|im_start|>system\nYou are a helpful assistant.<|im_end|>\n" +
        "<|im_start|>user\nExplain in two short paragraphs why the sky is blue.<|im_end|>\n" +
        "<|im_start|>assistant\n"

    @MainActor
    func runBenchmark(engine: FlashMoEEngine, maxTokens: Int, ioSplit: Int) async {
        guard engine.state == .ready, !benchmarkRunning else {
            recordError("benchmark", "Load a model first (engine state: \(engine.state))")
            return
        }
        benchmarkRunning = true
        benchmarkProgress = "prefill…"
        setPhase("benchmark (\(maxTokens) tokens)")
        windowPeakFootprint = memory.footprintMB
        windowMinAvailable = memory.availableMB

        engine.reset()
        let t0 = Date()
        var text = ""
        var generated = 0
        var lastTPS = 0.0
        let prompt = (engine.modelInfo?.isQwen4 ?? false)
            ? QwenPrompt.qwen4(history: [(isUser: true, text: "Explain in two short paragraphs why the sky is blue.")],
                               effort: "off")
            : Self.benchmarkPrompt
        for await tok in engine.generate(prompt: prompt, maxTokens: maxTokens) {
            text += tok.text
            generated = max(generated, tok.tokensGenerated)
            lastTPS = tok.tokensPerSecond
            benchmarkProgress = String(format: "%d/%d tokens · %.2f tok/s", generated, maxTokens, lastTPS)
        }
        let wall = Date().timeIntervalSince(t0)
        // The engine publishes its final stats asynchronously on the main queue.
        try? await Task.sleep(nanoseconds: 300_000_000)

        let finalTPS = engine.tokensPerSecond > 0 ? engine.tokensPerSecond : lastTPS
        let result = BenchmarkResult(
            date: Date(), model: engine.modelInfo?.name ?? "?", maxTokens: maxTokens,
            tokensGenerated: max(generated, engine.tokensGenerated), decodeTokPerSec: finalTPS,
            ttftMs: engine.timeToFirstToken, wallSeconds: wall,
            peakFootprintMB: windowPeakFootprint,
            minAvailableMB: windowMinAvailable == .greatestFiniteMagnitude ? memory.availableMB : windowMinAvailable,
            limitMB: memory.limitMB, ioSplit: ioSplit,
            thermalAtEnd: Self.thermalString(ProcessInfo.processInfo.thermalState),
            sample: String(text.prefix(400)))
        benchmarks.append(result)
        if benchmarks.count > 30 { benchmarks.removeFirst(benchmarks.count - 30) }
        persist(benchmarks, to: benchmarksURL)
        log(String(format: "benchmark: %d tok, %.2f tok/s decode, TTFT %.0f ms, wall %.1fs, peak footprint %.0f MB, min available %.0f MB",
                   result.tokensGenerated, result.decodeTokPerSec, result.ttftMs, result.wallSeconds,
                   result.peakFootprintMB, result.minAvailableMB))
        if result.tokensGenerated == 0 {
            recordError("benchmark", "No tokens generated — see log tail")
        }
        engine.reset()
        benchmarkRunning = false
        benchmarkProgress = ""
        setPhase("model ready")
    }

    // MARK: Persistence helpers

    private func persist<T: Encodable>(_ value: T, to url: URL) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(value) { try? data.write(to: url, options: .atomic) }
    }

    fileprivate func loadMetricKitSummary() {
        let text = (try? String(contentsOf: metricKitURL, encoding: .utf8)) ?? ""
        let lines = text.split(separator: "\n").suffix(40).map(String.init)
        DispatchQueue.main.async { self.metricKitSummary = lines }
    }

    // MARK: Signing inspection

    static func readSigningInfo() -> SigningInfo {
        var info = SigningInfo()
        info.bundleID = Bundle.main.bundleIdentifier ?? "?"

        var xml = [CChar](repeating: 0, count: 256 * 1024)
        var signer = [CChar](repeating: 0, count: 128)
        var team = [CChar](repeating: 0, count: 64)
        var err = [CChar](repeating: 0, count: 256)
        let n = fm_copy_signed_entitlements(&xml, xml.count, &signer, signer.count, &team, team.count, &err, err.count)
        info.signer = String(cString: signer)
        info.teamID = String(cString: team)
        if n < 0 {
            info.signatureError = String(cString: err)
        } else if n > 0, let data = String(cString: xml).data(using: .utf8),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            info.signedEntitlements = plist.mapValues { describe($0) }
        }

        // embedded.mobileprovision exists for development / ad hoc builds only.
        if let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
           let data = try? Data(contentsOf: url),
           let start = data.range(of: Data("<?xml".utf8)),
           let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex) {
            let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
            if let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] {
                info.profileName = plist["Name"] as? String
                info.profileExpires = plist["ExpirationDate"] as? Date
                info.profileDeviceCount = (plist["ProvisionedDevices"] as? [String])?.count
                if let ents = plist["Entitlements"] as? [String: Any] {
                    info.profileEntitlements = ents.mapValues { describe($0) }
                }
                let getTaskAllow = (plist["Entitlements"] as? [String: Any])?["get-task-allow"] as? Bool ?? false
                if plist["ProvisionsAllDevices"] as? Bool == true {
                    info.channel = "Enterprise"
                } else if getTaskAllow {
                    info.channel = "Development"
                } else if info.profileDeviceCount ?? 0 > 0 {
                    info.channel = "Ad hoc"
                } else {
                    info.channel = "Distribution profile"
                }
            }
        } else if Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt" {
            info.channel = "TestFlight"
        } else {
            info.channel = "App Store (or TestFlight without receipt)"
        }
        return info
    }

    private static func describe(_ v: Any) -> String {
        if let b = v as? Bool { return b ? "true" : "false" }
        if let a = v as? [Any] { return "[" + a.map { describe($0) }.joined(separator: ", ") + "]" }
        return "\(v)"
    }

    static func thermalString(_ s: ProcessInfo.ThermalState) -> String {
        switch s {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    static func deviceModelIdentifier() -> String {
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    static func diskFree() -> (important: Int64, total: Int64) {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        return (values?.volumeAvailableCapacityForImportantUsage ?? -1, Int64(values?.volumeTotalCapacity ?? -1))
    }

    // MARK: Log tails

    static func tail(of url: URL, maxBytes: Int = 80_000, maxLines: Int = 300) -> [String] {
        guard let h = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        let start = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? h.seek(toOffset: start)
        let data = (try? h.readToEnd()) ?? Data()
        let text = String(decoding: data, as: UTF8.self)
        return text.split(separator: "\n", omittingEmptySubsequences: true).suffix(maxLines).map(String.init)
    }

    var currentLogTail: [String] { Self.tail(of: currentLogURL) }
    var previousLogTail: [String] { Self.tail(of: previousLogURL) }

    /// The previous run's crash, if it crashed: the lines leading up to it (the error
    /// message is usually there) and the call stack the crash handler wrote.
    var lastCrash: [String]? {
        let lines = Self.tail(of: previousLogURL, maxLines: 400)
        guard let start = lines.lastIndex(where: { $0.contains("=== CRASH:") || $0.contains("=== uncaught exception") }) else { return nil }
        let end = lines[start...].firstIndex(where: { $0.contains("=== end of crash") }) ?? min(lines.count - 1, start + 45)
        return Array(lines[max(0, start - 12)...end])
    }

    // MARK: Report

    /// Builds the plain-text report. Call on the main thread.
    func buildReport(engine: FlashMoEEngine, downloads: DownloadManager) -> String {
        let iso = ISO8601DateFormatter()
        let pi = ProcessInfo.processInfo
        let ramGB = Double(pi.physicalMemory) / 1_073_741_824
        let m = memory
        let f0 = { (v: Double) in String(format: "%.0f", v) }
        let f1 = { (v: Double) in String(format: "%.1f", v) }
        var r: [String] = []

        r.append("=== FlashMoE diagnostics report ===")
        r.append("generated: \(iso.string(from: Date()))  uptime: \(Int(Date().timeIntervalSince(launchDate)))s  phase: \(phase)")
        r.append("app: \(appVersion)  git: \(gitSHA)  bundle: \(signing.bundleID)")
        #if canImport(UIKit)
        let os = "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"
        #else
        let os = pi.operatingSystemVersionString
        #endif
        r.append("device: \(Self.deviceModelIdentifier())  \(os)  RAM \(f1(ramGB)) GiB  cpus \(pi.activeProcessorCount)  " +
                 "thermal \(Self.thermalString(pi.thermalState))  lowPower \(pi.isLowPowerModeEnabled)")
        r.append("model fit profile: \(DeviceProfile.summary)")
        let disk = Self.diskFree()
        r.append("disk: free(important) \(f1(Double(disk.important) / 1e9)) GB of \(f1(Double(disk.total) / 1e9)) GB")

        r.append("")
        r.append("--- memory ---")
        r.append("os_proc_available_memory: \(f0(m.availableMB)) MB")
        r.append("phys_footprint: \(f0(m.footprintMB)) MB  (peak this run \(f0(m.peakFootprintMB)) MB)  resident: \(f0(m.residentMB)) MB  virtual: \(f1(m.virtualGB)) GiB")
        r.append("derived limit (footprint+available): \(f0(m.limitMB)) MB = \(f0(100 * m.limitMB / max(1, ramGB * 1024)))% of RAM")
        r.append(String(format: "task max_address: 0x%llx (%.1f GiB)", m.maxAddress, Double(m.maxAddress) / 1_073_741_824))
        if let vm = vmProbe {
            r.append("vm probe: largest single reservation \(f1(vm.largestGB)) GiB, total reservable \(f1(vm.totalGB)) GiB")
        } else {
            r.append("vm probe: not run yet")
        }
        r.append("memory warnings this run: \(memoryWarnings)")

        r.append("")
        r.append("--- signing / entitlements (read from the installed binary's code signature) ---")
        r.append("channel: \(signing.channel)  signer: \(signing.signer)  team: \(signing.teamID)")
        if let e = signing.signatureError { r.append("signature read error: \(e)") }
        for key in SigningInfo.memoryKeys {
            r.append("\(key): \(signing.signedEntitlements[key] ?? "ABSENT")")
        }
        let others = signing.signedEntitlements.keys.filter { !SigningInfo.memoryKeys.contains($0) }.sorted()
        r.append("widgets: \(WidgetStorage.route); " + (WidgetStorage.load(WidgetSeen.self, .seen).map {
            "the extension ran \(iso.string(from: $0.date)) through \($0.via), sizes \($0.families.joined(separator: " "))"
        } ?? "nothing from the extension here yet"))
        r.append("other entitlements: " + others.map { "\($0)=\(signing.signedEntitlements[$0] ?? "")" }.joined(separator: "; "))
        if let name = signing.profileName {
            r.append("embedded profile: \(name)  expires \(signing.profileExpires.map { iso.string(from: $0) } ?? "?")  devices \(signing.profileDeviceCount ?? 0)")
            for key in SigningInfo.memoryKeys {
                r.append("  profile \(key.split(separator: ".").last ?? ""): \(signing.profileEntitlements[key] ?? "ABSENT")")
            }
        } else {
            r.append("embedded profile: none (normal for TestFlight/App Store)")
        }

        if let w = previousSessionWarning {
            r.append("")
            r.append("--- previous session ---")
            r.append(w)
        }

        r.append("")
        r.append("--- engine ---")
        r.append("state: \(engine.state)")
        if let info = engine.modelInfo {
            r.append("model: \(info.name)  layers \(info.numLayers) (\(info.numLinearLayers) linear + \(info.numFullAttnLayers) full)  experts \(info.numExperts) K=\(info.activeExpertsK)  hidden \(info.hiddenDim)  vocab \(info.vocabSize)")
            r.append("quant: experts \(info.quantLabel), dense \(info.denseQuantLabel)  weights \(f0(info.weightFileMB)) MB  experts on disk \(f1(info.expertFileMB / 1024)) GB  expert \(f1(info.expertSizeEachMB)) MB each  metal buffers \(f0(Double(info.metalBufferBytes) / 1_048_576)) MB")
        } else if let s = modelSummary {
            r.append("model: \(s)")
        } else {
            r.append("model: none loaded")
        }
        r.append("last generation: \(f1(engine.tokensPerSecond)) tok/s  \(engine.tokensGenerated) tokens  TTFT \(f0(engine.timeToFirstToken)) ms")

        r.append("")
        r.append("--- benchmarks (newest last) ---")
        if benchmarks.isEmpty { r.append("none yet") }
        for b in benchmarks.suffix(6) {
            r.append("\(iso.string(from: b.date)) \(b.model): \(b.tokensGenerated)/\(b.maxTokens) tok, decode \(String(format: "%.2f", b.decodeTokPerSec)) tok/s, TTFT \(f0(b.ttftMs)) ms, wall \(f1(b.wallSeconds)) s, peak footprint \(f0(b.peakFootprintMB)) MB, min avail \(f0(b.minAvailableMB)) MB, limit \(f0(b.limitMB)) MB, fanout \(b.ioSplit), thermal \(b.thermalAtEnd)")
            r.append("  sample: \(b.sample.replacingOccurrences(of: "\n", with: "⏎").prefix(300))")
        }

        r.append("")
        r.append("--- downloads ---")
        if let d = downloads.activeDownload {
            r.append("\(d.catalogId) from \(d.repoId): \(d.status.rawValue), \(d.completedFiles.count) files done, \(f1(Double(downloads.bytesDownloaded) / 1e9))/\(f1(Double(downloads.totalBytes) / 1e9)) GB, current \(d.currentFile ?? "-"), speed \(f1(downloads.downloadSpeed / 1e6)) MB/s")
            if let e = d.errorMessage { r.append("download error: \(e)") }
        } else {
            r.append("no active download")
        }
        for entry in ModelCatalog.all {
            r.append("catalog \(entry.id): downloaded=\(downloads.isModelDownloaded(entry.id))")
        }

        r.append("")
        r.append("--- errors (newest last) ---")
        if errors.isEmpty { r.append("none") }
        for e in errors.suffix(15) {
            r.append("\(iso.string(from: e.date)) [\(e.source)] \(e.message)")
        }

        if !metricKitSummary.isEmpty {
            r.append("")
            r.append("--- MetricKit ---")
            r.append(contentsOf: metricKitSummary.suffix(20))
        }

        if let crash = lastCrash {
            r.append("")
            r.append("--- last crash (previous run) ---")
            r.append(contentsOf: crash)
        }

        r.append("")
        r.append("--- log tail (this run) ---")
        r.append(contentsOf: currentLogTail.suffix(200))
        let prev = previousLogTail
        if !prev.isEmpty {
            r.append("")
            r.append("--- log tail (previous run) ---")
            r.append(contentsOf: prev.suffix(previousSessionWarning == nil ? 40 : 250))
        }
        r.append("=== end of report ===")
        return r.joined(separator: "\n")
    }
}

// MARK: - MetricKit

/// Receives crash/hang diagnostics and daily metrics (including counts of
/// memory-limit exits) and appends one-line summaries to metrickit.txt.
final class MetricSubscriber: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    func didReceive(_ payloads: [MXMetricPayload]) {
        var lines: [String] = []
        for p in payloads {
            guard let exits = p.applicationExitMetrics else { continue }
            let fg = exits.foregroundExitData
            let bg = exits.backgroundExitData
            lines.append("metrics \(p.timeStampBegin)–\(p.timeStampEnd): fg exits normal=\(fg.cumulativeNormalAppExitCount) memoryLimit=\(fg.cumulativeMemoryResourceLimitExitCount) abnormal=\(fg.cumulativeAbnormalExitCount) watchdog=\(fg.cumulativeAppWatchdogExitCount) badAccess=\(fg.cumulativeBadAccessExitCount); bg memoryLimit=\(bg.cumulativeMemoryResourceLimitExitCount) memoryPressure=\(bg.cumulativeMemoryPressureExitCount)")
        }
        append(lines)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        ingest(diagnostics: payloads)
    }

    func ingest(diagnostics payloads: [MXDiagnosticPayload]) {
        var lines: [String] = []
        for p in payloads {
            for c in p.crashDiagnostics ?? [] {
                let meta = c.metaData
                lines.append("crash \(p.timeStampEnd) build \(meta.applicationBuildVersion): exception=\(c.exceptionType?.stringValue ?? "-") code=\(c.exceptionCode?.stringValue ?? "-") signal=\(c.signal?.stringValue ?? "-") reason=\(c.terminationReason ?? "-") vm=\(c.virtualMemoryRegionInfo ?? "-")")
            }
            for h in p.hangDiagnostics ?? [] {
                lines.append("hang \(p.timeStampEnd): duration \(h.hangDuration)")
            }
            for d in p.diskWriteExceptionDiagnostics ?? [] {
                lines.append("disk-write exception \(p.timeStampEnd): \(d.totalWritesCaused)")
            }
        }
        append(lines)
    }

    private func append(_ lines: [String]) {
        guard !lines.isEmpty else { return }
        let url = DiagnosticsCenter.shared.metricKitURL
        let existing = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let combined = (existing.split(separator: "\n").map(String.init) + lines).suffix(200).joined(separator: "\n")
        try? combined.write(to: url, atomically: true, encoding: .utf8)
        for l in lines { DiagnosticsCenter.shared.log("metrickit: \(l)") }
        DiagnosticsCenter.shared.loadMetricKitSummary()
    }
}

extension DiagnosticsCenter {
    /// Sample benchmark runs for the screenshot mode (UIDemo); not saved.
    func seedDemoBenchmarks() {
        guard benchmarks.isEmpty else { return }
        let speeds = [9.8, 11.2, 10.6, 12.4, 11.9, 11.4]
        benchmarks = speeds.enumerated().map { i, v in
            BenchmarkResult(date: Date().addingTimeInterval(Double(i - speeds.count) * 3600), model: "Qwen4 35B",
                            maxTokens: 128, tokensGenerated: 128, decodeTokPerSec: v, ttftMs: 420 + Double(i) * 12,
                            wallSeconds: 12, peakFootprintMB: 5400, minAvailableMB: 6100, limitMB: 11800, ioSplit: 1,
                            thermalAtEnd: "nominal", sample: "Sample run")
        }
    }
}
