/*
 * MCPServers.swift — remote MCP servers (Streamable HTTP) whose tools the agent
 * can use. Tokens are kept in the Keychain.
 */

import Foundation
import Observation
import HubKit

struct MCPServerConfig: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var url: String
    var enabled = true
    /// Ask before each tool call from this server.
    var askBeforeUse = true
    /// Header for the token ("Authorization" sends "Bearer <token>").
    var authHeader = "Authorization"
}

struct MCPToolAdapter: AgentTool {
    let client: MCPClient
    let info: MCPToolInfo
    let exposedName: String
    let ask: Bool

    var spec: ToolSpec { ToolSpec(name: exposedName, description: info.description, parameters: info.inputSchema) }
    var needsApproval: Bool { ask || AppTools.startedOutside }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let r = try await client.callTool(info.name, arguments: arguments)
        let atts = r.images.compactMap { AttachmentStore.save($0.data, mimeType: $0.mimeType, displayName: "Image") }
        var text = r.text.isEmpty ? "(no text)" : r.text
        if text.count > 30_000 { text = String(text.prefix(30_000)) + "\n…[truncated]" }
        return ToolOutput(text, isError: r.isError, images: atts)
    }
}

@MainActor
@Observable
final class MCPStore {
    private let kept = KeptFile(HubPaths.root.appendingPathComponent("mcp.json"), "mcp", [MCPServerConfig]())
    private(set) var servers: [MCPServerConfig] {
        get { kept.value }
        set { kept.change { $0 = newValue } }
    }
    /// Tools found per server, or the error from connecting.
    private(set) var status: [UUID: String] = [:]
    private let registry: ToolRegistry

    init(registry: ToolRegistry) {
        self.registry = registry
    }

    func token(_ id: UUID) -> String? { Keychain.get("mcp.\(id.uuidString)") }

    func add(_ s: MCPServerConfig, token: String?) async {
        Keychain.set(token, for: "mcp.\(s.id.uuidString)")
        servers.append(s)
        await connect(s.id)
    }

    func update(_ s: MCPServerConfig) async {
        guard let i = servers.firstIndex(where: { $0.id == s.id }) else { return }
        servers[i] = s
        await connect(s.id)
    }

    func setToken(_ token: String?, for id: UUID) async {
        Keychain.set(token, for: "mcp.\(id.uuidString)")
        await connect(id)
    }

    func remove(_ id: UUID) {
        if let s = servers.first(where: { $0.id == id }) { registry.unregister(prefix: mcpToolName(server: s.name, tool: "")) }
        servers.removeAll { $0.id == id }
        Keychain.set(nil, for: "mcp.\(id.uuidString)")
        status[id] = nil
    }

    func connectAll() async {
        for s in servers { await connect(s.id) }
    }

    func connect(_ id: UUID) async {
        guard let s = servers.first(where: { $0.id == id }) else { return }
        registry.unregister(prefix: mcpToolName(server: s.name, tool: ""))
        guard s.enabled else { status[id] = "Off"; return }
        guard let url = URL(string: s.url) else { status[id] = "Invalid URL"; return }
        var headers: [String: String] = [:]
        if let t = token(id), !t.isEmpty {
            headers[s.authHeader] = s.authHeader.lowercased() == "authorization" && !t.lowercased().hasPrefix("bearer ") ? "Bearer \(t)" : t
        }
        SentLog.shared.call(url.host() ?? "", s.name)
        let client = MCPClient(url: url, headers: headers)
        status[id] = "Connecting…"
        do {
            let tools = try await client.listTools()
            for t in tools {
                let name = mcpToolName(server: s.name, tool: t.name)
                registry.register(MCPToolAdapter(client: client, info: t, exposedName: name, ask: s.askBeforeUse),
                                  title: "\(s.name): \(t.name)", detail: String(t.description.prefix(120)), symbol: "puzzlepiece.extension",
                                  status: { _ in "Using \(s.name) · \(t.name)…" }, group: s.name)
            }
            status[id] = "\(tools.count) tools"
        } catch {
            status[id] = "Error: \(error.localizedDescription)"
        }
    }
}
