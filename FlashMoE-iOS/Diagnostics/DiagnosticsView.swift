/*
 * DiagnosticsView.swift — memory, storage and heat, and a "Copy report" button whose text
 * (with everything else that's measured) can be pasted back to whoever is debugging.
 * Settings → Developer.
 */

import SwiftUI
import UIKit
import HubKit

struct DiagnosticsView: View {
    @Environment(FlashMoEEngine.self) private var engine
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage("cacheIOSplit") private var cacheIOSplit: Int = 1
    @State private var copied = false
    @State private var railSlot = BezelRailSlot()
    private let diag = DiagnosticsCenter.shared
    private let downloads = DownloadManager.shared

    private var wide: Bool { sizeClass == .regular }

    var body: some View {
        ScrollView {
            PageColumns {
                HStack(alignment: .top, spacing: 0) {
                    freeMemory.frame(maxWidth: .infinity, alignment: .leading)
                    if !wide { BezelRailSpace(slot: railSlot) { rings } }
                }
                .bezelRailRow(railSlot)
            } second: {
                if wide { HStack(alignment: .top) { rings }.frame(maxWidth: .infinity) }
                Button { copyReport() } label: {
                    Label(copied ? "Copied" : "Copy report", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.wideMain)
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
        .modifier(LeadsToSetting())
        .navigationTitle("Developer")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: pieces

    private var freeMemory: some View {
        let free = diag.memory.availableMB / 1024
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                Text(String(format: "%.1f", free)).font(Theme.Typography.heroSmall).tracking(-1).rolling(Int(free * 10))
                Text("GB").font(.system(size: 24, weight: .light)).foregroundStyle(Theme.Palette.textSecondary)
            }
            .foregroundStyle(Theme.Palette.text)
            Text(String(format: "free of %.1f GB", diag.memory.limitMB / 1024)).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var rings: some View {
        let m = diag.memory, heat = HeatWatch.shared.heat
        RingGauge(fraction: m.limitMB > 0 ? m.footprintMB / m.limitMB : 0, color: Theme.Glows.reading.a,
                  symbol: "memorychip", label: "Memory used", onPage: wide)
        if wide { Spacer(minLength: 0) }
        RingGauge(fraction: diskUsed, color: Theme.Glows.teal.a, symbol: "internaldrive", label: "Storage used", onPage: wide)
        if wide { Spacer(minLength: 0) }
        RingGauge(fraction: Double(heat.level), color: heat.color, symbol: "thermometer.medium", caption: heat.word, label: "Heat", onPage: wide)
        if wide { Spacer(minLength: 0) }
        RingGauge(fraction: Double(min(diag.memoryWarnings, 5)) / 5, color: Theme.Glows.loading.a,
                  symbol: "exclamationmark.triangle", caption: "\(diag.memoryWarnings)", label: "Memory warnings", onPage: wide)
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            RowGroup {
                RowLine(title: "Extra memory from iOS", value: diag.signing.has(SigningInfo.memoryKeys[0]) ? "On" : "Off")
                RowLine(title: "Last crash", value: diag.previousSessionWarning == nil ? "None" : "Last run")
                NavigationLink { LogsView() } label: { RowLine(title: SettingsDesk.name("dev.logs")) { RowArrow() } }
                    .buttonStyle(RowStyle()).setting("dev.logs")
                ActRow(title: SettingsDesk.name("dev.clear"), danger: true) { withAnimation(Theme.Motion.quick) { diag.clearErrors() } }
                    .disabled(diag.errors.isEmpty).setting("dev.clear")
            }
            RowGroup {
                SegRow(id: "dev.io", all: [(1, "Off"), (2, "2"), (4, "4"), (8, "8")], picked: cacheIOSplit) { cacheIOSplit = $0 }
            }
        }
    }

    private var diskUsed: Double {
        let d = DiagnosticsCenter.diskFree()
        return d.total > 0 && d.important >= 0 ? 1 - Double(d.important) / Double(d.total) : 0
    }

    private func copyReport() {
        let report = diag.buildReport(engine: engine, downloads: downloads)
        UIPasteboard.general.string = report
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
