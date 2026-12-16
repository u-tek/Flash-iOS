/*
 * ToolRegistry.swift — the tools models can use in agent mode, and which are on.
 */

import Foundation
import Observation
import HubKit

@MainActor
@Observable
final class ToolRegistry {
    struct Entry: Identifiable {
        var id: String { tool.spec.name }
        let tool: AgentTool
        let title: String
        let detail: String
        let symbol: String
        let status: (JSONValue) -> String
        /// MCP server name for server tools; nil for built-in tools.
        let group: String?
        /// Offered to models only while this holds (e.g. a computer is set up).
        var available: () -> Bool = { true }
    }

    private(set) var entries: [Entry] = []
    private var disabled: Set<String> {
        didSet { UserDefaults.standard.set(Array(disabled), forKey: "hub.disabledTools") }
    }

    /// Shown to models when tools are on.
    static let guidance = """
    You can use tools. Use them when they help (current facts, pages, calculations, files); \
    otherwise just answer. When you write a complete web page, SVG drawing, Mermaid diagram or React component, \
    put it in one fenced code block (```html, ```svg, ```mermaid or ```jsx) so the user can open it as a live preview. \
    React components should `export default` the component; Tailwind classes and npm imports (recharts, lucide-react…) work. \
    The user's workspace folder holds files you can list, read, write and edit; Python sees it as its current directory. \
    GitHub repositories can be cloned into it, edited there and pushed back.
    """

    init() {
        disabled = Set(UserDefaults.standard.stringArray(forKey: "hub.disabledTools") ?? [])
    }

    func register(_ tool: AgentTool, title: String, detail: String, symbol: String,
                  status: @escaping (JSONValue) -> String, group: String? = nil,
                  available: @escaping () -> Bool = { true }) {
        entries.removeAll { $0.id == tool.spec.name }
        entries.append(Entry(tool: tool, title: title, detail: detail, symbol: symbol, status: status, group: group, available: available))
    }

    func unregister(prefix: String) {
        entries.removeAll { $0.group != nil && $0.id.hasPrefix(prefix) }
    }

    var builtinEntries: [Entry] { entries.filter { $0.group == nil } }

    func isEnabled(_ name: String) -> Bool { !disabled.contains(name) }

    func setEnabled(_ name: String, _ on: Bool) {
        if on { disabled.remove(name) } else { disabled.insert(name) }
    }

    func enabledTools() -> [AgentTool] { entries.filter { isEnabled($0.id) && $0.available() }.map(\.tool) }

    func statusText(for call: ToolCall) -> String {
        entries.first { $0.id == call.name }?.status(call.arguments) ?? "Using \(call.name)…"
    }

    func entry(_ name: String) -> Entry? { entries.first { $0.id == name } }
}
