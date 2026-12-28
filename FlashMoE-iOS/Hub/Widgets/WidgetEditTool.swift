/*
 * WidgetEditTool.swift — `widget_edit`, the tool models make and change widgets with, and
 * what a widget's own chat sends to a model.
 */

import Foundation
import HubKit

struct WidgetEditTool: AgentTool {
    static let name = "widget_edit"
    /// how a result starts when something changed (MessageView looks for it)
    static let changed = "Changed."

    /// The parts, for the tool's description and for models that can't call tools.
    static let parts = """
    Item types: text {text, big}; event (the next calendar event); reminders {name: a list, count}; weather {place}; \
    countdown {label, date, big}; list {items: lines to tick}; number {value, label}; progress or ring {value, total, label}; \
    chart {values, label}; web {url, find, label} (a number on a web page or JSON API, kept up to date; find is the words just before it, or a JSON path); \
    image {url}; timer {minutes, label}; date; button {text, open}; row {items}; \
    ask (box to ask the AI), next (chats that wait for an answer), journal (days written), companion {name} (their last photo), resume, spending, download, report, routine {name}, pc (from this app). Dates: YYYY-MM-DD HH:mm.
    """

    var spec: ToolSpec {
        ToolSpec(name: Self.name, description: "Make or change a widget on the user’s Home Screen. \(Self.parts)", parameters: Self.parameters)
    }

    // in pieces: one big literal is slow to compile
    private static let words: JSONValue = ["type": "string"]
    private static let number: JSONValue = ["type": "number"]
    private static let item: JSONValue = {
        var fields: [String: JSONValue] = [:]
        for k in ["type", "text", "label", "value", "date", "place", "name", "url", "find", "unit", "color", "open"] { fields[k] = words }
        for k in ["total", "minutes", "count"] { fields[k] = number }
        fields["big"] = ["type": "boolean"]
        fields["items"] = ["type": "array", "items": words]
        fields["values"] = ["type": "array", "items": number]
        return ["type": "object", "properties": .object(fields), "required": ["type"]]
    }()
    private static let parameters: JSONValue = {
        var p: [String: JSONValue] = [:]
        p["action"] = ["type": "string", "enum": ["new", "add", "change", "remove", "replace", "undo", "read"],
                       "description": "change: only the fields to change. replace: write all of it again."]
        p["widget"] = ["type": "string", "description": "Its name, when there are several"]
        p["items"] = ["type": "array", "items": item]
        p["name"] = words
        p["size"] = ["type": "string", "enum": ["auto", "small", "medium", "large"]]
        p["background"] = ["type": "string", "description": "auto, dark, light, teal, blue, green, gold, coral, red, silver or #RRGGBB"]
        return ["type": "object", "properties": .object(p), "required": ["action"]]
    }()

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        await Self.run(arguments, in: context.conversationId)
    }

    @MainActor
    static func run(_ args: JSONValue, in chat: UUID) async -> ToolOutput {
        let shelf = WidgetShelf.shared
        shelf.reload()
        let act = WidgetEditor.action(args), named = args["widget"]?.stringValue
        let own = shelf.doc(HubServices.shared.store.conversation(chat)?.widgetId) != nil
        let id = act == .new && !own ? nil : shelf.target(named, in: chat)

        if act == .read {
            let docs = id.flatMap { shelf.doc($0) }.map { [$0] } ?? shelf.shown
            return ToolOutput(docs.map { WidgetEditor.describe($0) }.joined(separator: "\n"))
        }
        if id == nil, named != nil, act != .new {
            return .error("There’s no widget called “\(named!)”. There are: \(shelf.shown.map(\.name).joined(separator: ", ")).")
        }
        if id == nil, [.change, .remove, .undo].contains(act), args["items"] == nil || act != .change {
            return .error("Which widget? There are: \(shelf.shown.map(\.name).joined(separator: ", ")).")
        }
        let fresh = id == nil
        let widget = id ?? shelf.create()
        guard let o = shelf.edit(args, widget) else { return .error("That widget was deleted.") }
        if fresh, o.doc.items.isEmpty { shelf.delete(widget) }
        guard o.changed else {
            return o.problems.isEmpty ? ToolOutput("It’s like that already: \(WidgetEditor.describe(o.doc))") : .error(o.problems.joined(separator: " "))
        }
        shelf.worked(on: widget, in: chat)

        var out = ["\(changed) Now: \(WidgetEditor.describe(o.doc))."]
        out += o.problems
        if let off = await shelf.askAccess(for: o.doc) { out.append(off) }
        let need = o.doc.shownSize
        if let on = await shelf.placed(widget) {
            if rank(on) < rank(need) { out.append("It’s on the Home Screen in \(on.rawValue) and needs \(need.rawValue) to show everything: hold it and drag its corner.") }
        } else {
            out.append("It isn’t on the Home Screen yet. Tell them: hold your Home Screen, tap Edit, then Add Widget, and pick Flash-MoE.")
        }
        return ToolOutput(out.joined(separator: " "))
    }

    private static func rank(_ s: WidgetSize) -> Int { WidgetSize.allCases.firstIndex(of: s) ?? 0 }
}

/// A widget's own chat.
@MainActor
enum WidgetChat {
    /// The label on replies the app wrote itself, shown as a status line.
    static let label = "Widget"

    /// What a model is sent in a widget's chat: a short prompt of its own, the widget as it
    /// is now with the last message (so what a model on the phone has read stays true), and
    /// the tool to change it.
    static func shape(_ conv: Conversation, _ request: inout ChatRequest, _ tools: inout [AgentTool], canCall: Bool, onPhone: Bool) {
        guard let doc = WidgetShelf.shared.doc(conv.widgetId) else { return }
        let day = DateFormatter()
        day.dateStyle = .full
        var system = "You’re changing one widget on the user’s Home Screen; they see it above this chat. Today is \(day.string(from: Date()))."
        if canCall {
            system += " Make each change with \(WidgetEditTool.name), then answer in one short sentence. If you need a fact (a date, a page’s address), look it up; ask only if you can’t."
            let edit: AgentTool = tools.first { $0.spec.name == WidgetEditTool.name } ?? WidgetEditTool()
            let rest = tools.filter { t in
                let n = t.spec.name
                return n != WidgetEditTool.name && (onPhone ? n == "web_search" : !n.hasPrefix("widget_"))
            }
            tools = [edit] + rest
        } else {
            system += " Answer with one JSON object and nothing else: {\"action\": \"add\", \"items\": [{\"type\": \"weather\", \"place\": \"Oslo\"}]}. "
                + "Actions: new, add, change (only the fields to change), remove, replace, undo. It can also have name, size (small, medium, large) and background (a colour). \(WidgetEditTool.parts)"
            tools = []
        }
        request.system = system
        request.tools = tools.map(\.spec)
        request.nativeWebSearch = false
        guard let k = request.messages.lastIndex(where: { $0.role == .user }) else { return }
        let state = doc.items.isEmpty ? "The widget is new and empty." : "The widget now: \(WidgetEditor.describe(doc))."
        if onPhone { request.messages[k].parts.append(.text("\n\n(\(state))")) } else { request.messages.tell(Aside(.state, "(\(state))")) }
    }

    /// A model without tools wrote its change in the reply: makes it, and says so instead.
    static func replied(_ chat: UUID, _ store: ConversationStore) async {
        guard let conv = store.conversation(chat), conv.widgetId != nil, let last = conv.messages.last, last.role == .assistant,
              last.error == nil, last.toolCalls.isEmpty, let args = WidgetEditor.call(in: last.text) else { return }
        await apply(args, in: chat, store, replacing: last.id)
    }

    /// A suggestion was tapped: the change is made without a model.
    static func apply(_ s: WidgetSuggestion, in chat: UUID, _ store: ConversationStore) async {
        store.update(chat) { $0.messages.append(.user(s.title)) }
        await apply(s.change, in: chat, store, replacing: nil)
    }

    private static func apply(_ args: JSONValue, in chat: UUID, _ store: ConversationStore, replacing id: UUID?) async {
        guard let widget = store.conversation(chat)?.widgetId, let o = WidgetShelf.shared.edit(args, widget) else { return }
        var m = Message(role: .assistant, parts: o.changed ? [.text("Changed")] : [], modelLabel: label)
        var off: String?
        if o.changed { off = await WidgetShelf.shared.askAccess(for: o.doc) }
        let wrong = o.problems + [off].compactMap { $0 }
        if !wrong.isEmpty { m.error = wrong.joined(separator: " ") }
        else if !o.changed { m.parts = [.text("No change")] }
        store.update(chat) { c in
            if let id { c.messages.removeAll { $0.id == id } }
            c.messages.append(m)
        }
        store.flush()
        if o.changed { Feel.done() }
    }
}

/// A change to tap instead of typing it.
struct WidgetSuggestion: Identifiable, Hashable {
    let title: String
    let change: JSONValue
    var id: String { title }

    @MainActor
    static func all(for d: WidgetDoc) -> [WidgetSuggestion] {
        var out: [WidgetSuggestion] = []
        if WidgetShelf.shared.canUndo(d.id) { out.append(WidgetSuggestion(title: "Undo", change: ["action": "undo"])) }
        guard !d.items.isEmpty else { return out }
        let all = d.allItems
        func has(_ k: WidgetItem.Kind) -> Bool { all.contains { $0.kind == k } }
        func add(_ title: String, _ type: String) { out.append(WidgetSuggestion(title: title, change: ["action": "add", "items": [["type": .string(type)]]])) }
        if let c = all.first(where: { $0.kind == .countdown }), c.big != true, d.items.count > 1 {
            var item: [String: JSONValue] = ["type": "countdown", "big": true]
            if let l = c.label { item["label"] = .string(l) }
            out.append(WidgetSuggestion(title: "Bigger countdown", change: ["action": "change", "items": [.object(item)]]))
        }
        if !has(.weather) { add("Add weather", "weather") }
        if !has(.reminders), !has(.list) { add("Add reminders", "reminders") }
        if !has(.event) { add("Add next event", "event") }
        return out
    }
}
