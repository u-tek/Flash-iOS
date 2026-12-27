/*
 * MCPViews.swift — MCP servers: adding one, and what one offers. Sheets over Settings →
 * Connections.
 */

import SwiftUI
import HubKit

struct MCPAddServerView: View {
    @Environment(MCPStore.self) private var mcp
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = "https://"
    @State private var token = ""
    @State private var header = "Authorization"

    var body: some View {
        Form { SettingsGroup {
            TextField("Name", text: $name)
            TextField("URL", text: $url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            SecureField("Token (optional)", text: $token).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("Token header", text: $header).textInputAutocapitalization(.never).autocorrectionDisabled()
        } }
        .settingsPage()
        .navigationTitle("Add MCP server")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") {
                    let s = MCPServerConfig(name: name, url: url.trimmingCharacters(in: .whitespaces), authHeader: header.isEmpty ? "Authorization" : header)
                    Task { await mcp.add(s, token: token.isEmpty ? nil : token) }
                    dismiss()
                }
                .disabled(name.isEmpty || URL(string: url)?.host() == nil)
            }
        }
    }
}

struct MCPServerDetail: View {
    let serverId: UUID
    @Environment(MCPStore.self) private var mcp
    @Environment(ToolRegistry.self) private var tools
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""

    var body: some View {
        if let s = mcp.servers.first(where: { $0.id == serverId }) {
            Form {
                SettingsGroup {
                    LabeledContent("URL", value: s.url)
                    LabeledContent("Status", value: mcp.status[s.id] ?? "Not connected")
                    Toggle("On", isOn: Binding(get: { s.enabled }, set: { v in var c = s; c.enabled = v; Task { await mcp.update(c) } }))
                    Toggle("Ask before each use", isOn: Binding(get: { s.askBeforeUse }, set: { v in var c = s; c.askBeforeUse = v; Task { await mcp.update(c) } }))
                    SecureField(mcp.token(s.id) == nil ? "Token" : "Replace token (saved)", text: $token)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !token.isEmpty { Button("Save token") { let t = token; token = ""; Task { await mcp.setToken(t, for: s.id) } } }
                    Button("Reconnect") { Task { await mcp.connect(s.id) } }
                }
                SettingsGroup(title: "Tools") {
                    ForEach(tools.entries.filter { $0.group == s.name }) { e in
                        Toggle(isOn: Binding(get: { tools.isEnabled(e.id) }, set: { tools.setEnabled(e.id, $0) })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.title.components(separatedBy: ": ").last ?? e.title)
                                Text(e.detail).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary).lineLimit(3)
                            }
                        }
                    }
                }
                SettingsGroup { Button("Remove server", role: .destructive) { mcp.remove(s.id); dismiss() } }
            }
            .settingsPage()
            .navigationTitle(s.name)
        }
    }
}
