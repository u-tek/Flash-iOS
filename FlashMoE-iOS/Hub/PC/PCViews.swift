/*
 * PCViews.swift — the PC app in Settings → Computers and in the model picker, and the question
 * before pairing.
 */

import HubKit
import SwiftUI

/// Whether the PC is there, as a dot and a few words.
struct PCStatus: View {
    private let link = PCLink.shared

    private var words: String {
        guard let pc = link.pc, link.use else { return "Off" }
        if link.answers == false { return "Not answering" }
        if !link.thinks { return "No model running" }
        return [link.answers == true ? "Connected" : nil, pc.model, pc.pictures ? "ComfyUI" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            Circle().fill(!link.use || link.answers == nil ? Theme.Palette.textTertiary : link.answers == false ? Theme.Palette.danger : link.thinks ? Theme.Palette.good : Theme.Palette.needsYou)
                .frame(width: 8, height: 8)
            Text(words).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1).truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The switch: the PC when it's on, this phone when it isn't.
struct PCSwitch: View {
    @State private var link = PCLink.shared

    var body: some View {
        Toggle(isOn: $link.use) {
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text("Use my PC when it's on")
                PCStatus()
            }
        }
    }
}

struct PCSection: View {
    @State private var link = PCLink.shared
    @Environment(ProviderStore.self) private var providers
    static let download = URL(string: "https://github.com/u-tek/Flash-iOS/releases/download/pc-app/FlashMoE-PC.exe")!

    var body: some View {
        Section("PC app") {
            if let pc = link.pc {
                PCSwitch()
                if link.use {
                    Toggle("Use it for new chats", isOn: $link.forNewChats)
                }
                if link.phone == nil {
                    NavigationLink("Get a model for when it's off") { ModelListView() }
                } else {
                    Picker("When it's off", selection: Binding(get: { link.phone }, set: { link.phone = $0 })) {
                        ForEach(standIns, id: \.self) { Text(ModelTitle.short(providers.label($0))).tag(Optional($0)) }
                    }
                }
                Button("Unpair \(pc.name)", role: .destructive) { link.unpair() }
            } else {
                Button("Paste pairing link", systemImage: "link") {
                    if !link.open(UIPasteboard.general.string ?? "") { _ = link.open("flashmoe://pc") }
                }
                ShareLink(item: Self.download) { Label("Send the PC app to your PC", systemImage: "desktopcomputer.and.arrow.down") }
            }
            if let p = link.problem { Text(p).foregroundStyle(Theme.Palette.danger) }
        }
        .task {
            if providers.localModels.isEmpty { await providers.refreshLocalModels() }
            await link.refresh()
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
