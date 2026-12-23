// LogsView — the app's log (this run, or the run before, which survives a crash),
// with a Copy button that puts the device line and the last lines on the clipboard,
// ready to paste into a chat or a bug report.

import SwiftUI
import UIKit

struct LogsView: View {
    enum Source: String, CaseIterable, Identifiable {
        case current = "This run", previous = "Previous run", errors = "Errors"
        var id: String { rawValue }
    }

    @State private var source: Source = .current
    @State private var lines: [String] = []
    @State private var filter = ""
    @State private var copied = false
    /// Which earlier run is shown (1 = the last one).
    @State private var run = 1
    @State private var runs: [Run] = []

    private struct Run: Identifiable { var id: Int; var ended: Date }

    private var shown: [String] {
        let f = filter.trimmingCharacters(in: .whitespaces)
        return f.isEmpty ? lines : lines.filter { $0.localizedCaseInsensitiveContains(f) }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Log", selection: $source) {
                ForEach(Source.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal).padding(.vertical, 8)

            ScrollViewReader { proxy in
                ScrollView([.vertical]) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if shown.isEmpty {
                            Text(lines.isEmpty ? "Nothing logged yet." : "No lines match.").foregroundStyle(.secondary).padding()
                        }
                        ForEach(Array(shown.enumerated()), id: \.offset) { i, line in
                            Text(line)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Self.isError(line) ? Color.red : Color.primary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(i)
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .onChange(of: shown.count) { _, n in if n > 0 { proxy.scrollTo(n - 1, anchor: .bottom) } }
            }
        }
        .searchable(text: $filter, prompt: "Filter")
        .screenBackground()
        .navigationTitle("Logs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if source == .previous, runs.count > 1 {
                    Menu {
                        Picker("Run", selection: $run) {
                            ForEach(runs) { r in
                                Text(r.ended.formatted(date: .abbreviated, time: .shortened)).tag(r.id)
                            }
                        }
                    } label: { Image(systemName: "clock.arrow.circlepath") }
                    .accessibilityLabel("Earlier runs")
                }
                Button(copied ? "Copied" : "Copy") { copy() }
                ShareLink(item: shareText()) { Image(systemName: "square.and.arrow.up") }
            }
        }
        .task(id: "\(source.rawValue) \(run)") {
            // follows the log live while this run is shown
            while !Task.isCancelled {
                load()
                if source == .previous { break }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    static func isError(_ line: String) -> Bool {
        let l = line.lowercased()
        return l.contains("error") || l.contains("fail") || l.contains("crash") || l.contains("fatal") || l.contains("died in")
    }

    private func load() {
        let d = DiagnosticsCenter.shared
        if runs.isEmpty {
            runs = (1...DiagnosticsCenter.keptLogs).compactMap { n in
                (try? d.logURL(n).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate.map { Run(id: n, ended: $0) }
            }
        }
        switch source {
        case .current: lines = DiagnosticsCenter.tail(of: d.currentLogURL, maxBytes: 400_000, maxLines: 3000)
        case .previous: lines = DiagnosticsCenter.tail(of: d.logURL(run), maxBytes: 400_000, maxLines: 3000)
        case .errors:
            lines = (DiagnosticsCenter.tail(of: d.previousLogURL, maxBytes: 400_000, maxLines: 3000).map { "[previous] " + $0 }
                     + DiagnosticsCenter.tail(of: d.currentLogURL, maxBytes: 400_000, maxLines: 3000)).filter(Self.isError)
        }
    }

    /// The device line and the last 700 shown lines: enough to diagnose, small enough to paste.
    private func shareText() -> String {
        let dev = DeviceProfile.summary
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "Flash-MoE logs (\(source.rawValue)) · build \(v)\n\(dev)\n\n" + shown.suffix(700).joined(separator: "\n")
    }

    private func copy() {
        UIPasteboard.general.string = shareText()
        copied = true
        Task { try? await Task.sleep(for: .seconds(2)); copied = false }
    }
}
