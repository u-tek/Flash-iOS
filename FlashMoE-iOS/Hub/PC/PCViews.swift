/*
 * PCViews.swift — what the PC does for the phone, as rows (ComputersPage and the model picker), how
 * fast it is beside the phone, and the question before pairing.
 */

import HubKit
import SwiftUI

/// How fast the PC writes, and the phone's own model.
struct PCSpeeds: View {
    private let link = PCLink.shared

    var body: some View {
        let phone = link.speed(of: link.phone)
        RowLine(title: "Speed", value: words(link.pc?.speed, isMeasured: true))
        if link.phone != nil { RowLine(title: "This iPhone’s speed", value: words(phone?.perSecond, isMeasured: phone?.measured == true)) }
    }

    private func words(_ speed: Double?, isMeasured: Bool) -> String {
        guard let speed, speed > 0 else { return "Not measured yet" }
        return (isMeasured ? "" : "About ") + ModelFit.formatSpeed(speed) + " tok/s"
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
