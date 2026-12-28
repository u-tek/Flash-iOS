/*
 * DeviceProfile.swift — what this phone can run (for ModelFit's badges).
 *
 * RAM and the app's memory limit are read live (the limit is what iOS actually
 * grants with this build's entitlements: footprint + os_proc_available_memory).
 * Memory bandwidth comes from a table of known chips; on a phone the table
 * doesn't know (a newer model), it is measured once with a short read test and
 * remembered. Speeds measured while chatting (ModelSpeeds) replace estimates
 * for that model and calibrate the rest.
 */

import Foundation
import HubKit
import Metal
import UIKit

enum DeviceProfile {
    struct Chip { var device: String; var chip: String; var bandwidthGBps: Double }

    /// Model identifiers → marketing name, chip, LPDDR bandwidth (GB/s).
    static let known: [String: Chip] = {
        var t: [String: Chip] = [:]
        func add(_ ids: [String], _ names: [String], _ chip: String, _ bw: Double) {
            for (id, n) in zip(ids, names) { t[id] = Chip(device: n, chip: chip, bandwidthGBps: bw) }
        }
        add(["iPhone14,2", "iPhone14,3", "iPhone14,4", "iPhone14,5", "iPhone14,6", "iPhone14,7", "iPhone14,8"],
            ["iPhone 13 Pro", "iPhone 13 Pro Max", "iPhone 13 mini", "iPhone 13", "iPhone SE (3rd gen)", "iPhone 14", "iPhone 14 Plus"],
            "A15", 34.1)
        add(["iPhone15,2", "iPhone15,3", "iPhone15,4", "iPhone15,5"],
            ["iPhone 14 Pro", "iPhone 14 Pro Max", "iPhone 15", "iPhone 15 Plus"], "A16", 51.2)
        add(["iPhone16,1", "iPhone16,2"], ["iPhone 15 Pro", "iPhone 15 Pro Max"], "A17 Pro", 51.2)
        add(["iPhone17,1", "iPhone17,2"], ["iPhone 16 Pro", "iPhone 16 Pro Max"], "A18 Pro", 60)
        add(["iPhone17,3", "iPhone17,4", "iPhone17,5"], ["iPhone 16", "iPhone 16 Plus", "iPhone 16e"], "A18", 60)
        add(["iPhone18,1", "iPhone18,2", "iPhone18,4"], ["iPhone 17 Pro", "iPhone 17 Pro Max", "iPhone Air"], "A19 Pro", 68)
        add(["iPhone18,3"], ["iPhone 17"], "A19", 68)
        return t
    }()

    static var identifier: String { DiagnosticsCenter.deviceModelIdentifier() }

    private static let measuredKey = "device.measuredBandwidth"

    /// GB/s from the read test, if it has run on this phone.
    static var measuredBandwidth: Double? {
        let v = UserDefaults.standard.double(forKey: measuredKey + "." + identifier)
        return v > 0 ? v : nil
    }

    /// The GPU's own name ("Apple A20 Pro GPU" → "A20 Pro"): names the chip of phones
    /// newer than the table.
    static let gpuChip: String? = {
        guard let n = MTLCreateSystemDefaultDevice()?.name,
              let r = n.range(of: #"A\d+( Pro)?"#, options: .regularExpression) else { return nil }
        return String(n[r])
    }()

    /// iPhone Duo (the foldable, A20 Pro): Apple doesn't publish its model identifier,
    /// so it's recognised by its chip and either of its two screens (inner 1878×2670,
    /// outer 1398×2034 pixels).
    static let isIPhoneDuo: Bool = {
        guard gpuChip?.hasPrefix("A20") == true else { return false }
        let b = UIScreen.main.nativeBounds.size
        let px = [Int(min(b.width, b.height)), Int(max(b.width, b.height))]
        return px == [1878, 2670] || px == [1398, 2034]
    }()

    /// Chips newer than the table. A20 Pro: 96 GB/s by the read test on an iPhone Duo. A20: an
    /// estimate, which the read test raises if the phone measures more.
    static let newerChips: [String: Double] = ["A20 Pro": 96, "A20": 77]

    /// Performance cores (A20 Pro: 2), for engines that run threads on the CPU.
    static let performanceCores: Int = {
        var n: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &n, &size, nil, 0) == 0, n > 0 { return Int(n) }
        return max(2, ProcessInfo.processInfo.activeProcessorCount / 2)
    }()

    private static let lock = NSLock()
    nonisolated(unsafe) private static var recent: (device: DeviceSpec, at: TimeInterval)?

    /// The device as ModelFit sees it. Lists of models ask for it once per model, and iOS takes
    /// its time to say how much space is free, so it's read every two seconds at most.
    static var current: DeviceSpec {
        lock.lock()
        let r = recent
        lock.unlock()
        if let r, ProcessInfo.processInfo.systemUptime - r.at < 2 { return r.device }
        return read()
    }

    /// Read now.
    @discardableResult static func read() -> DeviceSpec {
        let d = measure()
        lock.lock()
        recent = (d, ProcessInfo.processInfo.systemUptime)
        lock.unlock()
        return d
    }

    private static func measure() -> DeviceSpec {
        if UIDemo.isOn { return UIDemo.device }
        let id = identifier
        var chip = known[id]
        if chip == nil, let g = gpuChip, let bw = newerChips[g] {
            chip = Chip(device: isIPhoneDuo ? "iPhone Duo" : id, chip: g, bandwidthGBps: max(bw, measuredBandwidth ?? 0))
        }
        let mem = DiagnosticsCenter.snapshot()
        let ram = ProcessInfo.processInfo.physicalMemory
        // newer than the table: at least the newest known chip, or what the test measured
        let bandwidth = chip?.bandwidthGBps ?? max(68, measuredBandwidth ?? 0)
        let allowed = max(0, mem.limitMB) * 1_048_576
        let limit = UInt64(max(0, allowed - MemoryRoom.heldBack(of: allowed)))
        return DeviceSpec(name: chip?.device ?? id, chip: chip?.chip, ramBytes: ram,
                          appMemoryLimitBytes: limit > 0 ? limit : ram / 2,
                          bandwidthGBps: bandwidth,
                          freeDiskBytes: UInt64(max(0, DiagnosticsCenter.diskFree().important)),
                          inPlaceLimitBytes: MemoryRoom.inPlace)
    }

    /// One line for the diagnostics report and the model browser.
    static var summary: String {
        let d = current
        let gb = { (b: UInt64) in String(format: "%.1f GB", Double(b) / 1_073_741_824) }
        var s = "\(d.name) (\(identifier))"
        if let c = d.chip { s += " · \(c)" }
        let allowed = UIDemo.isOn ? d.appMemoryLimitBytes : UInt64(max(0, MemoryRoom.limit))
        s += " · \(gb(d.ramBytes)) RAM · app limit \(gb(allowed))"
        if allowed > d.appMemoryLimitBytes + 100_000_000 { s += " (models up to \(gb(d.appMemoryLimitBytes)))" }
        s += " · \(Int(d.bandwidthGBps)) GB/s"
        if known[identifier] == nil {
            s += measuredBandwidth.map { " (measured \(Int($0)) GB/s)" } ?? " (not measured yet)"
        }
        return s
    }

    /// Runs the read test once on phones the table doesn't know. About half a second.
    static func measureIfNeeded() async {
        guard known[identifier] == nil, measuredBandwidth == nil else { return }
        let gbps = await Task.detached(priority: .utility) { DeviceProfile.measureReadBandwidth() }.value
        if gbps > 0 { UserDefaults.standard.set(gbps, forKey: measuredKey + "." + identifier); read() }
    }

    /// Reads a 256 MB buffer from every core and reports the best of three passes, GB/s.
    /// CPU reads reach a little under the GPU's bandwidth, so this is a floor.
    static func measureReadBandwidth() -> Double {
        let bytes = 256 << 20
        let count = bytes / 8
        let raw = UnsafeMutableRawPointer.allocate(byteCount: bytes, alignment: 64)
        defer { raw.deallocate() }
        let buf = raw.bindMemory(to: UInt64.self, capacity: count)
        buf.initialize(repeating: 1, count: count)
        let threads = max(2, ProcessInfo.processInfo.activeProcessorCount)
        let chunk = count / threads
        var best = 0.0
        var sink: UInt64 = 0
        for _ in 0..<3 {
            var sums = [UInt64](repeating: 0, count: threads)
            let t0 = DispatchTime.now().uptimeNanoseconds
            sums.withUnsafeMutableBufferPointer { out in
                DispatchQueue.concurrentPerform(iterations: threads) { t in
                    let p = buf + t * chunk
                    var a: UInt64 = 0, b: UInt64 = 0, c: UInt64 = 0, d: UInt64 = 0
                    var i = 0
                    while i + 4 <= chunk {
                        a &+= p[i]; b &+= p[i + 1]; c &+= p[i + 2]; d &+= p[i + 3]
                        i += 4
                    }
                    out[t] = a &+ b &+ c &+ d
                }
            }
            let secs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
            sink &+= sums.reduce(0, &+)
            if secs > 0 { best = max(best, Double(chunk * threads * 8) / secs / 1e9) }
        }
        return sink == 0 ? 0 : best
    }
}

/// Speeds measured on this phone, per downloaded model.
enum ModelSpeeds {
    private static let key = "models.speeds"

    struct Entry: Codable { var runtime: String; var tps: Double; var estimate: Double? }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var kept: [String: Entry]?

    private static var all: [String: Entry] {
        get {
            lock.lock(); defer { lock.unlock() }
            if let kept { return kept }
            let read = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
            kept = read
            return read
        }
        set {
            lock.lock(); defer { lock.unlock() }
            kept = newValue
            UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key)
        }
    }

    static func measured(_ modelKey: String) -> Double? { all[modelKey]?.tps }

    /// Records a run's decoding speed (smoothed with earlier runs).
    static func record(_ modelKey: String, runtime: ModelRuntime, tps: Double, estimate: Double?) {
        guard tps.isFinite, tps > 0.2 else { return }
        var a = all
        let old = a[modelKey]?.tps
        a[modelKey] = Entry(runtime: runtime.rawValue, tps: old.map { $0 * 0.6 + tps * 0.4 } ?? tps, estimate: estimate)
        all = a
    }

    /// How measured speeds compare with estimates for this runtime (1 when unknown).
    static func calibration(_ runtime: ModelRuntime) -> Double {
        let ratios = all.values.filter { $0.runtime == runtime.rawValue }.compactMap { e in
            e.estimate.flatMap { $0 > 0 ? e.tps / $0 : nil }
        }.sorted()
        guard !ratios.isEmpty else { return 1 }
        return ratios[ratios.count / 2]
    }
}
