/*
 * DiagnosticsView.swift — tok/s, memory limits, entitlements, errors, and a
 * "Copy report" button whose text can be pasted back to whoever is debugging.
 */

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct DiagnosticsView: View {
    @Environment(FlashMoEEngine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    @AppStorage("cacheIOSplit") private var cacheIOSplit: Int = 1
    @State private var benchTokens = 128
    @State private var copied = false
    @State private var showLog = false
    private let diag = DiagnosticsCenter.shared
    private let downloads = DownloadManager.shared

    var body: some View {
        List {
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
                .buttonStyle(.borderedProminent)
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
