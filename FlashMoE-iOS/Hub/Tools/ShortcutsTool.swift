/*
 * ShortcutsTool.swift — let the AI run the user's own Shortcuts.
 *
 * Anything Shortcuts can do (smart home, Messages, Music, Reminders, Health, other
 * apps' actions) becomes something the AI can do. iOS has no API to run a shortcut
 * in the background or to list them, so:
 *   - the user lists the shortcuts the AI may use (Settings → Shortcuts), each with a
 *     line on what it does, or allows any shortcut by name;
 *   - run_shortcut opens the Shortcuts app with shortcuts://x-callback-url/run-shortcut,
 *     and the shortcut's text output comes back through flashmoe://shortcut/… , which
 *     brings this app back to the front and finishes the tool call.
 */

import Foundation
import HubKit
#if canImport(UIKit)
import UIKit
#endif

struct UserShortcut: Codable, Identifiable, Hashable {
    var id = UUID()
    /// Exactly as it is named in the Shortcuts app.
    var name: String
    /// What it does and what input it wants, for the AI.
    var about: String = ""
}

enum UserShortcuts {
    private static let key = "hub.shortcuts"
    static let askKey = "hub.shortcutsAsk"
    static let anyKey = "hub.shortcutsAny"

    static var all: [UserShortcut] {
        get {
            guard let d = UserDefaults.standard.data(forKey: key) else { return [] }
            return (try? JSONDecoder().decode([UserShortcut].self, from: d)) ?? []
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    /// Ask before each run (default on).
    static var askFirst: Bool { UserDefaults.standard.object(forKey: askKey) as? Bool ?? true }
    /// Let the AI run a shortcut that isn't in the list, by its exact name (default off).
    static var allowAny: Bool { UserDefaults.standard.bool(forKey: anyKey) }

    static var usable: Bool { allowAny || !all.isEmpty }

    static func find(_ name: String) -> UserShortcut? {
        let n = name.trimmingCharacters(in: .whitespaces)
        return all.first { $0.name.compare(n, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }
}

/// Runs a shortcut through the Shortcuts app and waits for it to call back.
@MainActor
enum ShortcutRunner {
    /// Registered in Info.plist (CFBundleURLSchemes).
    static let scheme = "flashmoe"

    enum Outcome: Sendable { case output(String), failed(String), cancelled, timedOut, noShortcutsApp }

    private static var waiting: [String: CheckedContinuation<Outcome, Never>] = [:]

    static func run(_ name: String, input: String?, timeout: Double = 180) async -> Outcome {
        do { try SentLog.shared.leaves(.shortcut, to: "", name: "Shortcuts") { [SentPart(.call, name)] + (input.map { [SentPart(.you, $0)] } ?? []) } }
        catch { return .failed(error.localizedDescription) }
        let id = UUID().uuidString
        var query = [("name", name)]
        if let input, !input.isEmpty { query += [("input", "text"), ("text", input)] }
        // The id goes in the path: Shortcuts adds its own ?result= / ?errorMessage= query.
        query += [("x-success", "\(scheme)://shortcut/success/\(id)"),
                  ("x-error", "\(scheme)://shortcut/error/\(id)"),
                  ("x-cancel", "\(scheme)://shortcut/cancel/\(id)")]
        let encoded = query.map { "\($0.0)=\(encode($0.1))" }.joined(separator: "&")
        guard let url = URL(string: "shortcuts://x-callback-url/run-shortcut?\(encoded)") else { return .failed("Bad shortcut name.") }

        return await withCheckedContinuation { (c: CheckedContinuation<Outcome, Never>) in
            waiting[id] = c
            Task { @MainActor in
                #if canImport(UIKit)
                let opened = await UIApplication.shared.open(url)
                #else
                let opened = false
                #endif
                if !opened { finish(id, .noShortcutsApp); return }
                try? await Task.sleep(for: .seconds(timeout))
                finish(id, .timedOut)
            }
        }
    }

    /// Called from onOpenURL. Returns true if the link was a shortcut callback.
    @discardableResult
    static func handle(_ url: URL) -> Bool {
        guard url.scheme == scheme, url.host() == "shortcut" else { return false }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 2 else { return true }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ k: String) -> String? { items.first { $0.name == k }?.value }
        switch parts[0] {
        case "success": finish(parts[1], .output(value("result") ?? ""))
        case "error": finish(parts[1], .failed(value("errorMessage") ?? "The shortcut stopped with an error."))
        default: finish(parts[1], .cancelled)
        }
        return true
    }

    private static func finish(_ id: String, _ outcome: Outcome) {
        guard let c = waiting.removeValue(forKey: id) else { return }
        c.resume(returning: outcome)
    }

    /// Percent-encode everything but RFC 3986 unreserved characters ("+" and "&" included).
    private static func encode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}

struct RunShortcutTool: AgentTool {
    var spec: ToolSpec {
        let list = UserShortcuts.all
        var described = list.map { s in s.about.isEmpty ? "\"\(s.name)\"" : "\"\(s.name)\" (\(s.about))" }.joined(separator: "; ")
        if described.isEmpty { described = "none listed" }
        var nameParam: JSONValue = ["type": "string", "description": "The shortcut's exact name"]
        if !UserShortcuts.allowAny && !list.isEmpty {
            nameParam = ["type": "string", "description": "The shortcut's name", "enum": .array(list.map { .string($0.name) })]
        }
        let any = UserShortcuts.allowAny ? " The user also lets you run any other shortcut of theirs by its exact name." : ""
        return ToolSpec(name: "run_shortcut", description: """
            Run one of the user's Shortcuts (Apple's Shortcuts app) and get its text output. \
            Shortcuts reach the user's apps and devices: smart home, messages, reminders, music and more. \
            Available: \(described).\(any) \
            The phone switches to the Shortcuts app while it runs and comes back; use it when the user asks \
            for something one of these shortcuts does.
            """,
            parameters: ["type": "object", "required": ["name"], "properties": [
                "name": nameParam,
                "input": ["type": "string", "description": "Text passed to the shortcut as its input (optional)"],
            ]])
    }

    var needsApproval: Bool { UserShortcuts.askFirst || AppTools.startedOutside }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let asked = arguments["name"]?.stringValue ?? ""
        let name: String
        if let s = UserShortcuts.find(asked) { name = s.name }
        else if UserShortcuts.allowAny, !asked.trimmingCharacters(in: .whitespaces).isEmpty { name = asked }
        else {
            let names = UserShortcuts.all.map(\.name)
            return .error(names.isEmpty ? "No shortcuts are set up. The user can add them in Settings → Shortcuts."
                          : "No shortcut called \(asked). Choose from: \(names.joined(separator: ", ")).")
        }
        let input = arguments["input"]?.stringValue
        switch await ShortcutRunner.run(name, input: input) {
        case .output(let text):
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return ToolOutput(t.isEmpty ? "Shortcut \"\(name)\" finished (no text output)." : "Shortcut \"\(name)\" finished. Output:\n\(String(t.prefix(20000)))")
        case .failed(let msg):
            return .error("Shortcut \"\(name)\" failed: \(msg) (If it doesn't exist, the name must match the Shortcuts app exactly.)")
        case .cancelled:
            return .error("The user cancelled shortcut \"\(name)\".")
        case .timedOut:
            return .error("Shortcut \"\(name)\" didn't report back within 3 minutes.")
        case .noShortcutsApp:
            return .error("The Shortcuts app isn't installed on this phone.")
        }
    }
}
