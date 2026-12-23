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
    Pages and components can use the app: `await hub.ask(prompt)` returns an AI reply as a string, \
    `hub.storage.get(key)` / `set(key, value)` keep data between opens, and `await hub.fetch(url)` loads live data without CORS limits. \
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
        "Drafting": "Drafted",
        "Setting": "Set", "Cancelling": "Cancelled", "Translating": "Translated",
    ]

    func entry(_ name: String) -> Entry? { entries.first { $0.id == name } }
}


extension ToolRegistry {
    /// For models with a small context (on-device): every tool's description costs
    /// prompt tokens, so they get the core tools plus the groups the user's messages
    /// mention. Depends only on the chat's user messages, so it changes rarely and the
    /// on-device KV cache keeps working.
    static func compactSet(_ tools: [AgentTool], userTexts: [String]) -> [AgentTool] {
        let t = " " + userTexts.joined(separator: " ").lowercased() + " "
        func says(_ words: [String]) -> Bool { words.contains { t.contains($0) } }
        let groups: [(prefixes: [String], words: [String])] = [
            (["browser_"], ["browser", "website", "web site", "web page", "webpage", "click", "log in", "login", "sign in", "fill in", "form", "scroll", "screenshot"]),
            (["github_"], ["github", "repo", "pull request", " pr ", "issue", "commit", "push", "clone", "branch"]),
            (["ssh_"], ["computer", " pc", "server", " mac", "ssh", "terminal", "command", "laptop", "desktop", "windows"]),
            (["pc_agent_"], ["claude code", "codex", "gemini cli", "aider", "coding agent", " agent", " pc", "computer", "laptop", "repo"]),
            (["calendar_"], ["calendar", "meeting", "event", "schedule", "appointment", "agenda", "today", "tomorrow", "this week", "brief", "busy", "free time"]),
            (["reminders_"], ["remind", "todo", "to-do", "to do", "task", "due", "brief", "errand"]),
            (["list_files", "read_file", "write_file", "edit_file", "delete_file"], ["file", "workspace", "folder", "document", "save", ".md", ".txt", ".py", ".csv", ".json", "write it", "edit"]),
            (["run_javascript"], ["javascript", " js ", "node"]),
            (["alarm_", "timer_"], ["alarm", "timer", "wake me", "wake up", "countdown", "count down", "snooze"]),
            (["scan_"], ["scan", "paper", "letter", "receipt", "document", "invoice", " bill", "camera"]),
            (["translate_"], ["translat", "language", "in english", "into english", "what does this say"]),
            (["search_photos"], ["photo", "screenshot", "picture", "receipt", "ticket", "password", "code", "find"]),
            (["widget_"], ["widget", "home screen", "lock screen"]),
            (["generate_image"], ["image", "picture", "photo", "draw", "logo", "illustrat", "poster", "wallpaper", "icon"]),
            (["run_shortcut"], ["shortcut", "light", "lamp", "music", "play ", "message", "text ", "home", "thermostat", "focus"]),
            (["weather"], ["weather", " rain", " snow", "forecast", "temperature", "umbrella", "sunny", " windy", "how hot", "how cold", "how warm", "sunrise", "sunset", "outside", "brief"]),
            (["places_", "directions"], [" near", "directions", " route", " map", "how far", "how long to", "get to", "get there", "get from", "drive", "walk", "transit", " bus ", " train ", "restaurant", "cafe", "café", "coffee", "hotel", "pharmacy", "supermarket", "gas station", "petrol", "parking", "address", "place to", "places"]),
            (["contacts_", "message_", "email_"], ["contact", "phone number", "'s number", "’s number", "email", "e-mail", " mail", "message", " text ", " sms", "write to", "reply to", "send"]),
        ]
        return tools.filter { tool in
            let name = tool.spec.name
            guard let g = groups.first(where: { grp in grp.prefixes.contains { name.hasPrefix($0) } }) else { return true }
            return says(g.words)
        }
    }
}
