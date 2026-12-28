/*
 * PythonRows.swift — the packages Python has from PyPI, in Settings, Tools: a row each with its
 * size and a cross, and one to add another. Chats ask for those they need by themselves.
 */

import HubKit
import SwiftUI

struct PythonRows: View {
    @State private var shelf = PythonShelf.shared
    @State private var removed: (name: String, before: PythonPackages)?
    @State private var asks = false
    @State private var name = ""
    @State private var trouble: String?

    var body: some View {
        RowGroup(title: SettingsDesk.name("tools.python")) {
            ForEach(shelf.packages.items) { p in row(p) }
            if let r = removed { ActRow(title: "Bring back “\(r.name)”", symbol: "arrow.uturn.backward") { bringBack(r.before) } }
            if let n = shelf.installing { RowLine(title: n, value: "Installing") { ProgressView() } }
            if let trouble { ErrorNotice(text: trouble).padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.s) }
            ActRow(title: "Add a package", symbol: "plus") { name = ""; asks = true }.setting("tools.python")
        }
        .alert("Add a package", isPresented: $asks) {
            TextField("Name on PyPI", text: $name).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Install", action: add)
            Button("Cancel", role: .cancel) {}
        }
    }

    private func row(_ p: PythonPackages.Item) -> some View {
        HStack(spacing: 0) {
            RowLine(title: p.name, value: Workspace.byteString(p.bytes)) { EmptyView() }
            Button { remove(p.name) } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.Palette.textTertiary)
                    .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("Delete \(p.name)")
        }
    }

    private func add() {
        let n = PythonCode.name(name)
        guard !n.isEmpty else { return }
        guard !PythonCode.isBuiltIn(n) else { trouble = "Python already has \(n)"; return }
        trouble = nil
        Task {
            let failed = await shelf.install([n])
            withAnimation(Theme.Motion.pane) { trouble = failed[n].map { "\(n): \($0)" } }
        }
    }

    private func remove(_ n: String) {
        withAnimation(Theme.Motion.pane) {
            removed = (n, shelf.packages)
            shelf.remove(n)
        }
    }

    private func bringBack(_ before: PythonPackages) {
        withAnimation(Theme.Motion.pane) {
            shelf.restore(before)
            removed = nil
        }
    }
}
