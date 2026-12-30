/*
 * DiagnosticsView.swift — Settings → Developer: the logs, memory, storage and heat, and a "Copy
 * report" button whose text (with everything else that's measured) can be pasted back to whoever
 * is debugging.
 */

import SwiftUI
import UIKit
import HubKit

struct DiagnosticsView: View {
    @Environment(FlashMoEEngine.self) private var engine
    @AppStorage("cacheIOSplit") private var cacheIOSplit: Int = 1
    @State private var copied = false
    private let diag = DiagnosticsCenter.shared

    var body: some View {
        SettingsPage(title: SettingEntry.Page.developer.name) {
            RowGroup {
                NavigationLink { LogsView() } label: { RowLine(title: SettingsDesk.name("dev.logs")) { RowArrow() } }
                    .buttonStyle(RowStyle()).setting("dev.logs")
                ActRow(title: copied ? "Copied" : "Copy report", symbol: copied ? "checkmark" : "doc.on.doc", action: copyReport)
                ActRow(title: SettingsDesk.name("dev.clear"), danger: true) { withAnimation(Theme.Motion.quick) { diag.clearErrors() } }
                    .disabled(diag.errors.isEmpty).setting("dev.clear")
            }
            RowGroup {
                RowLine(title: "Phone temperature", value: HeatWatch.shared.heat.word)
                RowLine(title: "Storage", value: "\(max(0, DiagnosticsCenter.diskFree().important).formatted(.byteCount(style: .file))) free")
                RowLine(title: "Memory", value: String(format: "%.1f of %.1f GB free", diag.memory.availableMB / 1024, diag.memory.limitMB / 1024))
                RowLine(title: "Memory warnings", value: "\(diag.memoryWarnings)")
                RowLine(title: "Extra memory from iOS", value: diag.signing.has(SigningInfo.memoryKeys[0]) ? "On" : "Off")
                RowLine(title: "Last crash", value: diag.previousSessionWarning == nil ? "None" : "Last run")
            }
            RowGroup {
                SegRow(id: "dev.io", all: [(1, "Off"), (2, "2"), (4, "4"), (8, "8")], picked: cacheIOSplit) { cacheIOSplit = $0 }
            }
        }
    }

    private func copyReport() {
        let report = diag.buildReport(engine: engine, downloads: DownloadManager.shared)
        UIPasteboard.general.string = report
        diag.log("report copied (\(report.count) chars)")
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { copied = false }
    }
}
