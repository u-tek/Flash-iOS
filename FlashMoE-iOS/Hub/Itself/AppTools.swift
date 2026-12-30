/*
 * AppTools.swift — how a chat's model runs the app: finds what there is, opens it, changes a
 * setting (for a while, if asked), does something with a chat, takes it back. AppDesk does it.
 *
 * What guards you is only opened for your tap. After a web page or a file was read in the same
 * reply, a change asks first: the idea may have come from there.
 */

import Foundation
import HubKit

enum AppTools {
    @MainActor static func registerAll(in r: ToolRegistry) {
        let on = { AppDesk.isOn }
        r.register(AppFindTool(), title: "App: look", detail: "See what the app has and how it’s set", symbol: "magnifyingglass", status: { _ in "Looking in the app…" }, available: on)
        r.register(AppOpenTool(), title: "App: open", detail: "Open a page, a setting or a chat", symbol: "arrow.up.right.square",
                   status: { "Opening \($0["what"]?.stringValue ?? "a page")…" }, available: on)
        r.register(AppSetTool(), title: "App: settings", detail: "Change a setting for you", symbol: "slider.horizontal.3",
                   status: { "Setting \($0["setting"]?.stringValue.map(AppTools.name) ?? "a setting") to \($0["value"].map(AppTools.word) ?? "something else")…" }, available: on)
        r.register(AppChatTool(), title: "App: chats", detail: "Name, pin, move, archive or delete a chat, or make it private (delete asks first)", symbol: "bubble.left.and.bubble.right",
                   status: AppTools.changing, available: on)
        r.register(AppUndoTool(), title: "App: undo", detail: "Take back the last change", symbol: "arrow.uturn.backward", status: { _ in "Putting it back…" }, available: on)
        r.register(ProfileReadTool(), title: "Profiles: look", detail: "See how the app can be changed, and what a profile has", symbol: "theatermasks", status: { _ in "Looking at the app…" }, available: on)
        r.register(ProfileEditTool(), title: "Profiles: change", detail: "Change how the app looks and works", symbol: "wand.and.stars",
                   status: { a in "Changing \(a["profile"]?.stringValue.flatMap { $0 == "new" ? nil : $0 } ?? "the app")…" }, available: on)
        r.register(ProfileUseTool(), title: "Profiles: switch", detail: "Put one of your profiles on", symbol: "arrow.left.arrow.right",
                   status: { "Using \($0["profile"]?.stringValue ?? "a profile")…" }, available: on)
    }

    /// "Pinning “Trip to Rome”…"
    static func changing(_ a: JSONValue) -> String {
        let what: String = a["chat"]?.stringValue.map { "“\($0)”" } ?? "this chat"
        if a["action"]?.stringValue == "seal" { return "Making \(what) private…" }
        let does: String = switch a["action"]?.stringValue {
        case "rename": "Naming"
        case "pin": "Pinning"
        case "unpin": "Unpinning"
        case "archive": "Archiving"
        case "delete": "Deleting"
        case "move": "Moving"
        default: "Changing"
        }
        return "\(does) \(what)…"
    }

    @MainActor static func name(_ id: String) -> String { SettingsDesk.shared.entries.first { $0.id == id }?.name ?? id }
    static func word(_ v: JSONValue) -> String { v.stringValue ?? v.boolValue.map { $0 ? "on" : "off" } ?? v.jsonString }

    /// The ids of the app's places, with the name the user sees where that's another.
    static let places = AppPlace.allCases.map { p in p.name.lowercased() == p.rawValue ? p.rawValue : "\(p.rawValue), called \(p.name)" }.joined(separator: "; ")

    static let words: JSONValue = ["type": "string"]
    static func takes(_ p: [String: JSONValue], _ required: [String]) -> JSONValue {
        ["type": "object", "properties": .object(p), "required": .array(required.map { .string($0) })]
    }
    static func says(_ s: String) -> JSONValue { ["type": "string", "description": .string(s)] }

    /// Set around a run that someone else's words started: a routine that got a file or a message.
    @TaskLocal static var startedOutside = false

    /// Something from outside was read before it.
    static func hasReadOutside(_ tools: [String]) -> Bool {
        startedOutside || tools.contains { n in ["web_search", "fetch_page", "read_file", "github_api", "ssh_run", "find", "search_photos", "scan_document", "calendar_events", "reminders_list"].contains(n) || n.hasPrefix("browser_") || n.hasPrefix(MadeTool.prefix) || n.contains("__") }
    }

    @MainActor static func output(_ o: AppDesk.Outcome) -> ToolOutput {
        if o.needsTap { return ToolOutput("Only the user can change that: its row is open now, ask them to tap it.") }
        return o.worked ? ToolOutput(o.said.isEmpty ? "Done." : "\(o.said).") : .error(o.said)
    }

    /// A chat by its name, or the one this is said in.
    @MainActor static func chat(_ named: JSONValue?, _ here: UUID) -> UUID? {
        guard let n = named?.stringValue, !n.isEmpty, !["this", "this chat", "current"].contains(n.lowercased()) else { return here }
        return AppDesk.shared.find(n, from: here)
    }
}

struct AppFindTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "app_find", description: "Find a setting or a place in this app by a few words, with its id, what it’s set to and its choices. Use before app_set when you don’t know the id.",
                 parameters: AppTools.takes(["query": AppTools.words], ["query"]))
    }
    func run(_ a: JSONValue, context: ToolContext) async throws -> ToolOutput { await Self.find(a["query"]?.stringValue ?? "") }

    @MainActor private static func find(_ q: String) -> ToolOutput {
        let desk = SettingsDesk.shared
        var out = SettingsIndex.find(q, in: desk.entries, limit: 8).map { e in
            var s = "\(e.id): \(e.name) (Settings, \(e.page.name))"
            if let all = AppDesk.choices[e.id] { s += ", now \(AppDesk.value(e.id) ?? "?"), one of \(all.map(\.id).joined(separator: ", "))" }
            // nor is it told how it stands
            else if e.id == AfterDark.setting { s += ", flirting in words in a chat, nothing to do with dark mode. Only the user can switch it, and then move its slider in the chat (Tone, in the chat’s “…”). Open it with app_open" }
            else if e.control.flips { s += ", \(desk.isOn(e.id) ? "on" : "off")" }
            else { s += ", open it with app_open" }
            return s
        }
        let l = q.lowercased()
        out += AppPlace.allCases.filter { l.contains($0.name.lowercased()) || l.contains($0.rawValue) }.map { "place: \($0.rawValue)" }
        out += ProfileShelf.shared.all.filter { $0.name.localizedCaseInsensitiveContains(q) || l.contains("profile") }.map { "profile: \($0.name)\($0.id == ProfileShelf.shared.active ? " (on)" : "")" }
        return ToolOutput(out.isEmpty ? "Nothing in the app is called that. Places: \(AppTools.places)." : out.joined(separator: "\n"))
    }
}

struct AppOpenTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "app_open", description: "Open something in this app for the user: a place (\(AppTools.places)), a setting by its id, or a chat by what it’s about.",
                 parameters: AppTools.takes(["what": AppTools.words], ["what"]))
    }
    func run(_ a: JSONValue, context: ToolContext) async throws -> ToolOutput { await Self.open(a["what"]?.stringValue ?? "", context.conversationId) }

    @MainActor private static func open(_ what: String, _ chat: UUID) -> ToolOutput {
        let desk = AppDesk.shared, w = what.trimmingCharacters(in: .whitespaces).lowercased()
        if let p = AppPlace(rawValue: w) ?? AppPlace.allCases.first(where: { $0.names.contains(w) }) { return AppTools.output(desk.run(.open(p), chat: chat)) }
        if let p = ProfileShelf.shared.current?.pages.first(where: { $0.id == w || $0.title.lowercased() == w }) { return AppTools.output(desk.run(.page(p.id), chat: chat)) }
        if what == AfterDark.setting || w == "after dark" {   // its slider in this chat, or else its switch; the answer is the same
            _ = desk.run(DarkDesk.shared.offers(HubServices.shared.store.conversation(chat)) ? .flip(AfterDark.setting, true) : .show(AfterDark.setting), chat: chat)
            return ToolOutput("It’s open now. Only the user can change it.")
        }
        if SettingsDesk.shared.entries.contains(where: { $0.id == what }) { return AppTools.output(desk.run(.show(what), chat: chat)) }
        if let e = SettingsIndex.find(what, in: SettingsDesk.shared.entries, limit: 1).first, e.name.lowercased() == w { return AppTools.output(desk.run(.show(e.id), chat: chat)) }
        return AppTools.output(desk.run(.find(what), chat: chat, byModel: true))
    }
}

struct AppSetTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "app_set", description: "Change a setting of this app, when they ask for the change: not when they say they made one. Ids and choices come from app_find; some: look.scheme (system, light, dark), look.size (small, large, larger, largest), look.colour, look.compact, model.thinking. The user can undo it.",
                 parameters: AppTools.takes(["setting": AppTools.says("its id"), "value": AppTools.says("on, off or one of its choices"),
                                             "for": AppTools.says("only for a while: “20 minutes”, “an hour”, “today”, “tonight”. Leave out to keep it.")], ["setting", "value"]))
    }
    func asksFirst(_ arguments: JSONValue, after: [String]) -> Bool { AppTools.hasReadOutside(after) }
    func run(_ a: JSONValue, context: ToolContext) async throws -> ToolOutput { await Self.set(a, context.conversationId) }

    @MainActor private static func set(_ a: JSONValue, _ chat: UUID) -> ToolOutput {
        guard let named = a["setting"]?.stringValue else { return .error("Say which setting.") }
        let all = SettingsDesk.shared.entries
        guard let e = all.first(where: { $0.id == named }) ?? SettingsIndex.find(named, in: all, limit: 1).first else { return .error("There’s no setting “\(named)”. Look with app_find.") }
        let v = AppTools.word(a["value"] ?? "").lowercased(), until = a["for"]?.stringValue.flatMap { Lasting(asked: $0) }
        if let choices = AppDesk.choices[e.id] {
            guard let c = choices.first(where: { $0.id.lowercased() == v || $0.names.contains { $0.lowercased() == v } }) else {
                return .error("\(e.name) is one of: \(choices.map(\.id).joined(separator: ", ")).")
            }
            return AppTools.output(AppDesk.shared.run(.pick(e.id, c.id), chat: chat, until: until))
        }
        guard e.control.flips else { return .error("\(e.name) can’t be changed from here. Open it with app_open.") }
        guard let on = ["on": true, "true": true, "yes": true, "off": false, "false": false, "no": false][v] else { return .error("\(e.name) is on or off.") }
        return AppTools.output(AppDesk.shared.run(.flip(e.id, on), chat: chat, until: until))
    }
}

struct AppChatTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "app_chat", description: "Do something with a chat of the user’s: rename (value: the name), pin, unpin, archive, delete, move (value: a project, or “none”), seal (makes it private, called sealed before: nothing of it leaves the phone any more; only the user can undo that).",
                 parameters: AppTools.takes(["action": ["type": "string", "enum": ["rename", "pin", "unpin", "archive", "delete", "move", "seal"]],
                                             "chat": AppTools.says("which one, by its title or what it’s about. Leave out for this one."), "value": AppTools.words], ["action"]))
    }
    func asksFirst(_ a: JSONValue, after: [String]) -> Bool { a["action"]?.stringValue == "delete" || AppTools.hasReadOutside(after) }
    func run(_ a: JSONValue, context: ToolContext) async throws -> ToolOutput { await Self.act(a, context.conversationId) }

    @MainActor private static func act(_ a: JSONValue, _ here: UUID) -> ToolOutput {
        guard let chat = AppTools.chat(a["chat"], here) else { return .error("There’s no chat about that.") }
        let value = a["value"]?.stringValue ?? "", desk = AppDesk.shared
        switch a["action"]?.stringValue {
        case "rename": return value.isEmpty ? .error("Give the new name as value.") : AppTools.output(desk.deed(.rename(value), chat))
        case "pin": return AppTools.output(desk.deed(.pin, chat))
        case "unpin": return AppTools.output(desk.deed(.unpin, chat))
        case "archive": return AppTools.output(desk.deed(.archive, chat))
        case "delete": return chat == here ? .error("This chat can’t be deleted while you’re answering in it: ask them to say “delete this chat”.") : AppTools.output(desk.deed(.delete, chat))
        case "move": return AppTools.output(desk.move(chat, to: value))
        case "seal": return AppTools.output(desk.deed(.seal, chat))
        default: return .error("Say what to do: rename, pin, unpin, archive, delete, move or seal.")
        }
    }
}

struct AppUndoTool: AgentTool {
    var spec: ToolSpec { ToolSpec(name: "app_undo", description: "Take back the last thing you changed in this app.", parameters: AppTools.takes([:], [])) }
    func run(_ a: JSONValue, context: ToolContext) async throws -> ToolOutput {
        await MainActor.run { AppDesk.shared.undo().map { ToolOutput("Back to how it was: \($0).") } ?? .error("There’s nothing to take back.") }
    }
}
