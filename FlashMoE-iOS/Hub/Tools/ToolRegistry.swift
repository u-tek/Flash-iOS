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

    func entry(_ name: String) -> Entry? { entries.first { $0.id == name } }

    func isEnabled(_ name: String) -> Bool { !disabled.contains(name) }

    func setEnabled(_ name: String, _ on: Bool) {
        if on { disabled.remove(name) } else { disabled.insert(name) }
    }

    func enabledTools() -> [AgentTool] { entries.filter { isEnabled($0.id) && $0.available() }.map(\.tool) }

    func statusText(for call: ToolCall) -> String {
        entries.first { $0.id == call.name }?.status(call.arguments) ?? "Using \(call.name)…"
    }

    /// The question it waits on: "Send an email?", "Install pypdf for Python?". nil when there are no words for it.
    func question(for call: ToolCall) -> String? {
        let wants = call.name == "run_python" ? PythonShelf.wants(call.arguments) : []
        return wants.isEmpty ? Inbox.question(statusText(for: call)) : "Install \(wants.joined(separator: ", ")) for Python?"
    }

    /// The same line once the tool has run: "Searched for “tides”".
    func doneText(for call: ToolCall) -> String {
        var s = statusText(for: call)
        if s.hasSuffix("…") { s.removeLast() }
        guard let verb = s.split(separator: " ").first, let past = Self.past[String(verb)] else { return s }
        return past + s.dropFirst(verb.count)
    }
    private static let past = [
        "Searching": "Searched", "Reading": "Read", "Running": "Ran", "Creating": "Created", "Opening": "Opened",
        "Clicking": "Clicked", "Typing": "Typed", "Scrolling": "Scrolled", "Going": "Went", "Taking": "Took",
        "Looking": "Looked", "Writing": "Wrote", "Editing": "Edited", "Deleting": "Deleted", "Downloading": "Downloaded",
        "Checking": "Checked", "Pushing": "Pushed", "Sending": "Sent", "Fetching": "Fetched", "Starting": "Started",
        "Adding": "Added", "Saving": "Saved", "Using": "Used",
        "Drafting": "Drafted", "Learning": "Learned", "Forgetting": "Forgot", "Making": "Made",
        "Setting": "Set", "Cancelling": "Cancelled", "Translating": "Translated",
    ]
}


extension ToolRegistry {
    /// For models with a small context (on-device): every tool's description costs
    /// prompt tokens, so they get the core tools plus the groups the user's messages
    /// mention. Depends only on the chat's user messages, so it changes rarely and the
    /// on-device KV cache keeps working.
    static func compactSet(_ tools: [AgentTool], userTexts: [String]) -> [AgentTool] {
        let fit = ToolWords.fitting(tools.map(\.spec.name), said: userTexts)
        return tools.filter { fit.contains($0.spec.name) }
    }
}
