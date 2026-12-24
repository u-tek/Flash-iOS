/*
 * PCViews.swift — the PC app in Settings → Computers, and the question before pairing.
 */

import HubKit
import SwiftUI

struct PCSection: View {
    @State private var link = PCLink.shared
    static let download = URL(string: "https://github.com/u-tek/Flash-iOS/releases/download/pc-app/FlashMoE-PC.exe")!

    var body: some View {
        Section("PC app") {
            if let pc = link.pc {
                HStack(spacing: Theme.Space.m) {
                    Circle().fill(link.answers == true ? Theme.Palette.good : link.answers == false ? Theme.Palette.danger : Theme.Palette.textTertiary).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pc.name)
                        Text(link.answers == false ? "Not answering" : [pc.model, pc.pictures ? "ComfyUI" : nil].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                Button("Unpair", role: .destructive) { link.unpair() }
            } else {
                Button("Paste pairing link", systemImage: "link") {
                    if !link.open(UIPasteboard.general.string ?? "") { _ = link.open("flashmoe://pc") }
                }
                ShareLink(item: Self.download) { Label("Send the PC app to your PC", systemImage: "desktopcomputer.and.arrow.down") }
            }
            if let p = link.problem { Text(p).foregroundStyle(Theme.Palette.danger) }
        }
        .task { await link.refresh() }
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
