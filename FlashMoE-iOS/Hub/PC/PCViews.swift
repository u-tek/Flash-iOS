/*
 * PCViews.swift — what the PC does for the phone, as rows (ComputersPage and the model picker), how
 * fast it is beside the phone, and the question before pairing.
 */

import HubKit
import SwiftUI

/// How fast each of them writes, side by side.
struct PCSpeeds: View {
    private let link = PCLink.shared

    private struct Side: Identifiable { let id: String; let model: String; let speed: Double?; let measured: Bool }

    private var sides: [Side] {
        let ref = link.phone, phone = link.speed(of: ref)
        return [Side(id: "PC", model: link.pc?.model ?? "", speed: link.pc?.speed.flatMap { $0 > 0 ? $0 : nil }, measured: true)]
            + (ref.map { [Side(id: "Phone", model: $0.model, speed: phone?.perSecond, measured: phone?.measured == true)] } ?? [])
    }

    /// "2.6×": the PC next to the phone.
    private func times(_ all: [Side]) -> String? {
        guard let pc = all.first?.speed, let phone = all.first(where: { $0.id == "Phone" })?.speed, phone > 0 else { return nil }
        return String(format: pc / phone >= 10 ? "%.0f×" : "%.1f×", pc / phone)
    }

    private func words(_ s: Side, _ all: [Side]) -> String {
        guard let t = s.speed else { return "Not measured yet" }
        return (s.id == "PC" ? times(all).map { $0 + " · " } ?? "" : "") + (s.measured ? "" : "About ") + ModelFit.formatSpeed(t) + " tok/s"
    }

    var body: some View {
        let all = sides, top = max(all.compactMap(\.speed).max() ?? 1, 0.1)
        VStack(spacing: Theme.Space.m) {
            ForEach(all) { s in
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                        Text(s.id).foregroundStyle(Theme.Palette.text)
                        Text(ModelTitle.short(s.model)).foregroundStyle(Theme.Palette.textSecondary).truncationMode(.middle)
                        Spacer(minLength: Theme.Space.s)
                        Text(words(s, all)).monospacedDigit().foregroundStyle(s.speed == nil ? Theme.Palette.textSecondary : Theme.Palette.text).layoutPriority(1)
                    }
                    .font(Theme.Typography.line).lineLimit(1)
                    Pill().fill(Theme.Palette.surfaceStrong).frame(height: 4)
                        .overlay(alignment: .leading) {
                            GeometryReader { g in Pill().fill(Theme.Palette.text).frame(width: s.speed.map { max(4, g.size.width * $0 / top) } ?? 0) }
                        }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .animation(Theme.Motion.quick, value: top)
    }
}

/// What your PC does for the phone: on its page, and under the phone's own models.
struct PCRows: View {
    let pair: () -> Void
    /// Not in a sheet: rows can lead to pages.
    var goes = true
    @State private var link = PCLink.shared
    @Environment(ProviderStore.self) private var providers
    static let download = URL(string: "https://github.com/u-tek/Flash-iOS/releases/download/pc-app/FlashMoE-PC.exe")!

    var body: some View {
        if link.pc == nil {
            ActRow(title: "Pair with your PC", symbol: "qrcode.viewfinder", action: pair).setting("model.pc.pair")
            ShareLink(item: Self.download) {
                RowLine(title: "Send the PC app to your PC") { Image(systemName: "square.and.arrow.up").foregroundStyle(Theme.Palette.textSecondary) }
            }
            .buttonStyle(RowStyle())
        } else {
            SwitchRow(id: "model.pc", title: "Answer with its models")
        }
        if let p = link.problem { ErrorNotice(text: p).padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.m) }
        if link.pc != nil {
            if link.use { SwitchRow(id: "model.pc.new", title: "Use for new chats") }
            PickerRow(title: "When it’s off", selection: Binding(get: { link.phone }, set: { link.phone = $0 })) {
                if standIns.isEmpty { Text("No model").tag(ModelRef?.none) }
                ForEach(standIns, id: \.self) { Text(ModelTitle.short(providers.label($0))).tag(Optional($0)) }
            }
            .setting("model.pc.off")
            if goes { GoRow(title: "Screen") { HubServices.shared.router.push(.pcScreen) }.setting("model.pc.screen") }
        }
    }

    private var standIns: [ModelRef] {
        providers.localModels.filter(\.fit.runs).map { ModelRef(providerId: ProviderStore.onDeviceId, model: $0.name) }
            + (AppleIntelligence.unavailableReason == nil ? [providers.appleModel].compactMap { $0 } : [])
    }
}

/// A link can come from anywhere, so pairing is always asked.
struct PairingQuestion: ViewModifier {
    @State private var link = PCLink.shared

    func body(content: Content) -> some View {
        content.alert("Pair with \(link.asking?.name ?? "PC")?", isPresented: Binding(get: { link.asking != nil }, set: { if !$0 { link.asking = nil } }), presenting: link.asking) { a in
            Button("Pair") { Task { await link.pair(a) } }
            Button("Cancel", role: .cancel) {}
        } message: { a in Text(a.at) }
    }
}
