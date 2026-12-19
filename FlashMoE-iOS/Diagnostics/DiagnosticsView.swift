/*
 * DiagnosticsView.swift — tok/s, memory limits, entitlements, errors, and a
 * "Copy report" button whose text can be pasted back to whoever is debugging.
 */

import SwiftUI
import Charts
#if canImport(UIKit)
import UIKit
#endif

struct DiagnosticsView: View {
    @Environment(FlashMoEEngine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    @AppStorage("cacheIOSplit") private var cacheIOSplit: Int = 1
    @State private var benchTokens = 128
    @State private var copied = false
    @State private var railSlot = BezelRailSlot()
    @State private var showLog = false
    private let diag = DiagnosticsCenter.shared
    private let downloads = DownloadManager.shared

    var body: some View {
        List {
            Section { readouts }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
            Section {
                Button {
                    copyReport()
                } label: {
                    Label(copied ? "Copied — paste it into the chat" : "Copy report",
                          systemImage: copied ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.headline)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            } footer: {
                Text("Copies a plain-text report: device, memory limits, entitlements, benchmarks, errors and a log tail.")
            }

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
        .bezelRail(railSlot) { railRings }
        .screenBackground()
        .navigationTitle("Diagnostics")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
    }

    // MARK: readouts

    /// Speed on a halo dial with first-word time and peak memory beside it, free memory in
    /// thin numbers, memory / storage / heat / warnings as rings on a rail at the screen
    /// edge, and the speed of recent benchmarks with their average.
    private var readouts: some View {
        let last = diag.benchmarks.last
        let m = diag.memory
        return VStack(alignment: .leading, spacing: Theme.Space.xl) {
            HStack(alignment: .top, spacing: Theme.Space.m) {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    HStack(alignment: .center, spacing: Theme.Space.l) {
                        HaloGauge(label: "Speed", value: last.map { String(format: "%.1f", $0.decodeTokPerSec) } ?? "–",
                                  unit: "tok/s", fraction: last.map { min(1, $0.decodeTokPerSec / 30) })
                            .frame(width: 150, height: 150)
                        VStack(alignment: .leading, spacing: Theme.Space.l) {
                            sideStat("First word", last.map { String(format: "%.0f", $0.ttftMs) } ?? "–", "ms")
                            sideStat("Peak", last.map { String(format: "%.1f", $0.peakFootprintMB / 1024) } ?? "–", "GB")
                        }
                    }
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        HStack(spacing: Theme.Space.s) {
                            GlowDot(color: stateColor, size: 7)
                            Text(stateText).monoLabel(Theme.Palette.text)
                        }
                        Text(mbShort(m.availableMB)).font(Theme.Typography.figure).foregroundStyle(Theme.Palette.text)
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                        Text("free of \(mbShort(m.limitMB)) this app may use").font(Theme.Typography.meta)
                            .foregroundStyle(Theme.Palette.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                BezelRailSpace(slot: railSlot) { railRings }
            }
            .bezelRailRow(railSlot)
            if diag.benchmarks.count >= 2 { speedChart }
        }
    }

    /// The rings on the rail at the screen edge.
    @ViewBuilder private var railRings: some View {
        let m = diag.memory
        RingGauge(fraction: m.limitMB > 0 ? m.footprintMB / m.limitMB : 0, color: Theme.Glows.reading.a,
                  symbol: "memorychip", label: "Memory used")
        RingGauge(fraction: diskUsed, color: Theme.Glows.search.a, symbol: "internaldrive", label: "Storage used")
        RingGauge(fraction: heat.0, color: heat.0 > 0.5 ? Theme.Glows.error.a : Theme.Glows.ready.a,
                  symbol: "thermometer.medium", caption: heat.1, label: "Heat")
        RingGauge(fraction: Double(min(diag.memoryWarnings, 5)) / 5, color: Theme.Glows.loading.a,
                  symbol: "exclamationmark.triangle", caption: "\(diag.memoryWarnings)", label: "Memory warnings")
    }

    /// A small labelled number beside the speed dial.
    private func sideStat(_ label: String, _ value: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            Text(label).monoLabel(Theme.Palette.textTertiary)
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.xs) {
                Text(value).font(Theme.Typography.numeral).monospacedDigit().foregroundStyle(Theme.Palette.text)
                Text(unit).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Recent benchmark speeds, with a dashed line at their average.
    private var speedChart: some View {
        let runs = Array(diag.benchmarks.suffix(12).enumerated())
        let avg = runs.map(\.element.decodeTokPerSec).reduce(0, +) / Double(max(runs.count, 1))
        return VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack {
                Text("Recent runs").monoLabel()
                Spacer()
                Text(String(format: "avg %.1f tok/s", avg)).monoLabel(Theme.Palette.textTertiary)
            }
            Chart {
                ForEach(runs, id: \.offset) { i, b in
                    LineMark(x: .value("Run", i), y: .value("tok/s", b.decodeTokPerSec))
                        .interpolationMethod(.catmullRom)
                        .foregroundStyle(Theme.Palette.text)
                        .lineStyle(StrokeStyle(lineWidth: 1.2))
                    PointMark(x: .value("Run", i), y: .value("tok/s", b.decodeTokPerSec))
                        .symbolSize(18)
                        .foregroundStyle(Theme.Palette.text)
                }
                RuleMark(y: .value("Average", avg))
                    .lineStyle(StrokeStyle(lineWidth: 0.8, dash: [3, 4]))
                    .foregroundStyle(Theme.Palette.textTertiary)
            }
            .chartXAxis(.hidden)
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
            .frame(height: 110)
        }
        .padding(Theme.Space.l)
        .background(Theme.Palette.card, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous).strokeBorder(Theme.Palette.hairline))
    }

    private var stateText: String {
        switch engine.state {
        case .generating: return "Running"
        case .loading: return "Loading"
        case .ready: return "Ready"
        default: return "No model loaded"
        }
    }

    private var stateColor: Color {
        switch engine.state {
        case .generating: return Theme.Glows.writing.a
        case .loading: return Theme.Glows.loading.a
        case .ready: return Theme.Glows.ready.a
        default: return Theme.Palette.textTertiary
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

    private func mbShort(_ v: Double) -> String {
        v >= 1024 ? String(format: "%.1f GB", v / 1024) : String(format: "%.0f MB", v)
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
            }
            .environment(engine)
        }
    }
}
