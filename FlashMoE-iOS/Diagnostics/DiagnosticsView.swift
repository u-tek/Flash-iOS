/*
 * DiagnosticsView.swift — how the phone's model runs: speed, memory, storage and heat, and
 * a "Copy report" button whose text can be pasted back to whoever is debugging. Everything
 * else that's measured (limits, entitlements, errors, build) is one tap further, under
 * Details.
 */

import SwiftUI
import Charts
#if canImport(UIKit)
import UIKit
#endif

struct DiagnosticsView: View {
    @Environment(FlashMoEEngine.self) private var engine
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage("cacheIOSplit") private var cacheIOSplit: Int = 1
    @AppStorage("diag.benchTokens") private var benchTokens = 128
    @State private var copied = false
    @State private var railSlot = BezelRailSlot()
    private let diag = DiagnosticsCenter.shared
    private let downloads = DownloadManager.shared

    private var wide: Bool { sizeClass == .regular }

    var body: some View {
        ScrollView {
            PageColumns {
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: Theme.Space.xl) {
                        speed
                        freeMemory
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !wide { BezelRailSpace(slot: railSlot) { rings } }
                }
                .bezelRailRow(railSlot)
            } second: {
                if wide { HStack(alignment: .top) { rings }.frame(maxWidth: .infinity) }
                if diag.benchmarks.count >= 2 { recentRuns }
                buttons
                facts
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.top, Theme.Space.m)
            .padding(.bottom, Theme.Space.xxxl)
            .readableWidth(wide ? 1000 : Theme.Size.readableWidth)
        }
        .softTop()
        .modifier(RailWhenNarrow(slot: railSlot, wide: wide) { rings })
        .screenBackground()
        .navigationTitle("Diagnostics")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: pieces

    /// The last test's speed on a ring, with its first-word time and peak memory beside it.
    private var speed: some View {
        let last = diag.benchmarks.last
        return HStack(alignment: .center, spacing: Theme.Space.xl) {
            HaloGauge(value: last.map { String(format: "%.1f", $0.decodeTokPerSec) } ?? "–", unit: "tok/s", label: "Speed",
                      fraction: last.map { min(1, $0.decodeTokPerSec / 30) }, active: diag.benchmarkRunning)
                .frame(width: 168, height: 168)
            VStack(alignment: .leading, spacing: Theme.Space.l) {
                Figure(label: "First word", value: last.map { String(format: "%.0f", $0.ttftMs) } ?? "–", unit: "ms")
                Figure(label: "Peak memory", value: last.map { String(format: "%.1f", $0.peakFootprintMB / 1024) } ?? "–", unit: "GB")
            }
        }
        .padding(.leading, -Theme.Space.s)   // the ring's soft edge, not its box, lines up with the text
    }

    private var freeMemory: some View {
        let m = diag.memory
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                Text(String(format: "%.1f", m.availableMB / 1024)).font(Theme.Typography.heroSmall).tracking(-1)
                    .rolling(Int(m.availableMB / 100))
                Text("GB").font(.system(size: 24, weight: .light)).foregroundStyle(Theme.Palette.textSecondary)
            }
            .foregroundStyle(Theme.Palette.text)
            Text(String(format: "free of %.1f GB for this app", m.limitMB / 1024))
                .font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var rings: some View {
        let m = diag.memory
        RingGauge(fraction: m.limitMB > 0 ? m.footprintMB / m.limitMB : 0, color: Theme.Glows.reading.a,
                  symbol: "memorychip", label: "Memory used", onPage: wide)
        if wide { Spacer(minLength: 0) }
        RingGauge(fraction: diskUsed, color: Theme.Glows.search.a, symbol: "internaldrive", label: "Storage used", onPage: wide)
        if wide { Spacer(minLength: 0) }
        RingGauge(fraction: heat.0, color: heat.0 > 0.5 ? Theme.Glows.error.a : Theme.Glows.ready.a,
                  symbol: "thermometer.medium", caption: heat.1, label: "Heat", onPage: wide)
        if wide { Spacer(minLength: 0) }
        RingGauge(fraction: Double(min(diag.memoryWarnings, 5)) / 5, color: Theme.Glows.loading.a,
                  symbol: "exclamationmark.triangle", caption: "\(diag.memoryWarnings)", label: "Memory warnings", onPage: wide)
    }

    /// The speed of the last dozen tests.
    private var recentRuns: some View {
        let runs = Array(diag.benchmarks.suffix(12).enumerated())
        let speeds = runs.map(\.element.decodeTokPerSec)
        let avg = speeds.reduce(0, +) / Double(max(speeds.count, 1))
        let top = max(1, speeds.max() ?? 1) * 1.15
        let line = Theme.Glows.search.a
        return VStack(alignment: .leading, spacing: Theme.Space.l) {
            Heading(title: "Recent runs", note: String(format: "Average %.1f tok/s", avg))
            Chart {
                ForEach(runs, id: \.offset) { i, b in
                    AreaMark(x: .value("Run", i), y: .value("tok/s", b.decodeTokPerSec))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(LinearGradient(colors: [line.opacity(0.4), line.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("Run", i), y: .value("tok/s", b.decodeTokPerSec))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(Theme.Palette.text)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                }
                if let last = runs.last {
                    PointMark(x: .value("Run", last.offset), y: .value("tok/s", last.element.decodeTokPerSec))
                        .symbolSize(60)
                        .foregroundStyle(line)
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartXScale(domain: 0...max(1, runs.count - 1), range: .plotDimension(endPadding: 5))
            .chartYScale(domain: 0...top)
            .frame(height: 96)
            .overlay(alignment: .bottom) { Hairline() }
            .accessibilityLabel("Speed of the last \(runs.count) tests")
        }
    }

    private var buttons: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack(spacing: Theme.Space.s + 2) {
                Button { copyReport() } label: {
                    Label(copied ? "Copied" : "Copy report", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.wideMain)
                Button(diag.benchmarkRunning ? "Running" : "Run test") {
                    Task { await diag.runBenchmark(engine: engine, maxTokens: benchTokens, ioSplit: cacheIOSplit) }
                }
                .buttonStyle(.wideQuiet)
                .disabled(engine.state != .ready || diag.benchmarkRunning)
            }
            if diag.benchmarkRunning {
                StatusLine(text: diag.benchmarkProgress.isEmpty ? "Starting" : diag.benchmarkProgress, color: Theme.Glows.writing.a)
            } else if engine.state != .ready, !UIDemo.isOn {
                Text("The test needs a Qwen model loaded.").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
            }
        }
        .animation(Theme.Motion.quick, value: diag.benchmarkRunning)
    }

    private var facts: some View {
        VStack(spacing: 0) {
            PageRow(title: "Extra memory from iOS", value: diag.signing.has(SigningInfo.memoryKeys[0]) ? "On" : "Off")
            PageRow(title: "Last crash", value: diag.previousSessionWarning == nil ? "None" : "Last run, see Details")
            NavigationLink { DiagnosticsDetails() } label: {
                PageRow(title: "Details", value: diag.errors.isEmpty ? nil : "\(diag.errors.count) \(diag.errors.count == 1 ? "error" : "errors")", more: true)
            }
            .buttonStyle(.press)
            NavigationLink { LogsView() } label: { PageRow(title: "Logs", more: true) }
                .buttonStyle(.press)
        }
    }

    private var diskUsed: Double {
        let v = try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        guard let total = v?.volumeTotalCapacity, total > 0, let free = v?.volumeAvailableCapacityForImportantUsage else { return 0 }
        return 1 - Double(free) / Double(total)
    }

    private var heat: (Double, String) {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return (0.25, "Cool")
        case .fair: return (0.5, "Warm")
        case .serious: return (0.75, "Hot")
        case .critical: return (1, "Too hot")
        @unknown default: return (0, "?")
        }
    }

    private func copyReport() {
        let report = diag.buildReport(engine: engine, downloads: downloads)
        #if canImport(UIKit)
        UIPasteboard.general.string = report
        #endif
        diag.log("report copied (\(report.count) chars)")
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { copied = false }
    }
}

/// The rail at the screen edge on a phone; on the unfolded Duo that edge has the app's own
/// rail, so the page lays its rings out itself.
struct RailWhenNarrow<R: View>: ViewModifier {
    let slot: BezelRailSlot
    let wide: Bool
    @ViewBuilder let rings: () -> R
    func body(content: Content) -> some View {
        if wide { content } else { content.bezelRail(slot, rail: rings) }
    }
}

/// Everything that's measured, as plain rows.
struct DiagnosticsDetails: View {
    @Environment(FlashMoEEngine.self) private var engine
    @AppStorage("cacheIOSplit") private var cacheIOSplit: Int = 1
    @AppStorage("diag.benchTokens") private var benchTokens = 128
    @State private var showLog = false
    private let diag = DiagnosticsCenter.shared

    var body: some View {
        List {
            if let warning = diag.previousSessionWarning {
                Section("Previous run") {
                    Label(warning, systemImage: "exclamationmark.octagon.fill")
                        .foregroundStyle(.red)
                        .font(.caption)
                }
            }

            Section("Memory (live)") {
                row("Available (os_proc_available_memory)", mb(diag.memory.availableMB))
                row("Footprint now / peak", "\(mb(diag.memory.footprintMB)) / \(mb(diag.memory.peakFootprintMB))")
                row("Limit ≈ footprint + available", "\(mb(diag.memory.limitMB)) (\(percentOfRAM(diag.memory.limitMB)))")
                row("Physical RAM", String(format: "%.1f GiB", Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824))
                if let vm = diag.vmProbe {
                    row("Reservable address space", String(format: "%.0f GiB (largest block %.0f GiB)", vm.totalGB, vm.largestGB))
                }
                row("Memory warnings", "\(diag.memoryWarnings)")
                Button("Re-run address-space probe") { diag.runVMProbe() }
                    .disabled(engine.state == .loading || engine.state == .generating)
            }

            Section("Entitlements in installed signature") {
                row("Channel", diag.signing.channel)
                row("Signer", diag.signing.signer)
                ForEach(SigningInfo.memoryKeys, id: \.self) { key in
                    HStack {
                        Image(systemName: diag.signing.has(key) ? "checkmark.seal.fill" : "xmark.seal")
                            .foregroundStyle(diag.signing.has(key) ? .green : .secondary)
                        Text(String(key.split(separator: ".").last ?? ""))
                            .font(.caption)
                    }
                }
                if let err = diag.signing.signatureError {
                    Text(err).font(.caption).foregroundStyle(.red)
                }
            }

            Section {
                Picker("Tokens", selection: $benchTokens) {
                    Text("32").tag(32)
                    Text("128").tag(128)
                    Text("256").tag(256)
                }
                .pickerStyle(.segmented)
                Button {
                    Task { await diag.runBenchmark(engine: engine, maxTokens: benchTokens, ioSplit: cacheIOSplit) }
                } label: {
                    if diag.benchmarkRunning {
                        HStack {
                            ProgressView()
                            Text(diag.benchmarkProgress).font(.caption.monospacedDigit())
                        }
                    } else {
                        Label("Run benchmark", systemImage: "speedometer")
                    }
                }
                .disabled(engine.state != .ready || diag.benchmarkRunning)
                ForEach(diag.benchmarks.suffix(5).reversed()) { b in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: "%.2f tok/s · %d tok · TTFT %.0f ms", b.decodeTokPerSec, b.tokensGenerated, b.ttftMs))
                            .font(.callout.monospacedDigit().bold())
                        Text(String(format: "peak %.0f MB · min avail %.0f MB · fanout %d · %@", b.peakFootprintMB, b.minAvailableMB, b.ioSplit, b.thermalAtEnd))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(b.sample)
                            .font(.caption2)
                            .lineLimit(3)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Benchmark")
            } footer: {
                Text(engine.state == .ready ? "Runs a fixed prompt and measures decode speed and memory."
                                            : "Load a model first (Models list).")
            }

            Section("Errors") {
                if diag.errors.isEmpty {
                    Text("None").foregroundStyle(.secondary)
                }
                ForEach(diag.errors.suffix(10).reversed()) { e in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("[\(e.source)] \(e.date.formatted(date: .omitted, time: .standard))")
                            .font(.caption2.bold())
                        Text(e.message).font(.caption)
                    }
                }
                if !diag.errors.isEmpty || !diag.benchmarks.isEmpty {
                    Button("Clear history", role: .destructive) { diag.clearHistory() }
                }
            }

            Section("Build") {
                row("Version", diag.appVersion)
                row("Git", diag.gitSHA)
                row("Device", DiagnosticsCenter.deviceModelIdentifier())
                row("Phase", diag.phase)
                Button(showLog ? "Hide log" : "Show log tail") { showLog.toggle() }
                if showLog {
                    Text(diag.currentLogTail.suffix(40).joined(separator: "\n"))
                        .font(.system(size: 9, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
        }
        .screenBackground()
        .navigationTitle("Details")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.caption.monospacedDigit()).multilineTextAlignment(.trailing)
        }
    }

    private func mb(_ v: Double) -> String {
        v >= 1024 ? String(format: "%.2f GB", v / 1024) : String(format: "%.0f MB", v)
    }

    private func percentOfRAM(_ v: Double) -> String {
        let ram = Double(ProcessInfo.processInfo.physicalMemory) / 1_048_576
        return String(format: "%.0f%% of RAM", 100 * v / max(ram, 1))
    }
}

/// Toolbar button that opens Diagnostics in a sheet from anywhere.
struct DiagnosticsButton: View {
    @State private var show = false
    @Environment(FlashMoEEngine.self) private var engine

    var body: some View {
        Button { show = true } label: {
            Image(systemName: "stethoscope")
        }
        .accessibilityLabel("Diagnostics")
        .sheet(isPresented: $show) {
            NavigationStack {
                DiagnosticsView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { show = false } } }
            }
            .environment(engine)
        }
    }
}
