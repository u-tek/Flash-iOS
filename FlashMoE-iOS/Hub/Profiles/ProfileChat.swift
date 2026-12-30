/*
 * ProfileChat.swift — changing the app by saying what you want. Each profile has a chat; its
 * model gets what the profile is now and how to change it, and what it changes is on the
 * screen right away, all around the chat. Any other chat can do it too, with the same tools.
 *
 * A model that can't call tools (or a small one on the phone, which does better without)
 * answers with the change as JSON and its pages after it; the app makes the change and, when
 * something in it didn't work, asks once more.
 */

import Foundation
import HubKit

struct ProfileReadTool: AgentTool {
    static let name = "profile_read"
    var spec: ToolSpec {
        ToolSpec(name: Self.name, description: "This app itself can be changed to the user’s wishes: its look, Home, places, buttons, its own new pages and tools. A set of changes is a profile. Read how that works and what a profile has now; read before profile_edit.",
                 parameters: AppTools.takes(["profile": AppTools.says("a name; leave out for the one that’s on"),
                                             "parts": ["type": "array", "items": ["type": "string", "enum": .array(ProfileGuide.Part.allCases.map { .string($0.rawValue) })], "description": "which parts of the guide you need"],
                                             "page": AppTools.says("the id of a page of its own, to read its HTML")], []))
    }
    func run(_ a: JSONValue, context: ToolContext) async throws -> ToolOutput { await Self.read(a, context.conversationId) }

    @MainActor private static func read(_ a: JSONValue, _ chat: UUID) -> ToolOutput {
        let shelf = ProfileShelf.shared, p = ProfileChat.target(a["profile"]?.stringValue, chat)
        if let page = a["page"]?.stringValue {
            guard let p, let html = shelf.html(AppProfile.slug(page), p.id) else { return .error("There’s no page “\(page)”.") }
            return ToolOutput(html)
        }
        let parts = Set((a["parts"]?.arrayValue ?? []).compactMap(\.stringValue).compactMap(ProfileGuide.Part.init))
        return ToolOutput(ProfileGuide.text(parts.isEmpty ? Set(ProfileGuide.Part.allCases) : parts) + "\n\n" + ProfileChat.state(p) + "\nProfiles: "
                          + (shelf.all.isEmpty ? "none yet" : shelf.all.map { $0.name + ($0.id == shelf.active ? " (on)" : "") }.joined(separator: ", ")) + ".")
    }
}

struct ProfileEditTool: AgentTool {
    static let name = "profile_edit"
    /// how a result starts when something changed (MessageView looks for it)
    static let changed = "Changed "

    var spec: ToolSpec {
        ToolSpec(name: Self.name, description: "Change this app for the user, live: colours, type, shapes, background, Home, places, buttons, rules, whole new pages (HTML) and tools. Send only what’s different. It can be undone. Learn the format with profile_read first.",
                 parameters: Self.parameters)
    }
    private static let parameters: JSONValue = {
        var p: [String: JSONValue] = [:]
        p["profile"] = AppTools.says("which one, by name; “new” makes one; leave out for the one that’s on")
        p["change"] = ["type": "object", "description": "what’s different, as profile_read describes it"]
        p["html"] = ["type": "object", "description": "whole pages: {page id: HTML}"]
        p["swap"] = ["type": "array", "description": "small changes in a page that’s there", "items": ["type": "object", "properties": ["page": ["type": "string"], "find": ["type": "string", "description": "text that’s in it once"], "with": ["type": "string"]], "required": ["page", "find", "with"]]]
        p["undo"] = ["type": "boolean", "description": "take back the last change instead"]
        return ["type": "object", "properties": .object(p)]
    }()

    /// Something read outside may have put the idea there.
    func asksFirst(_ arguments: JSONValue, after: [String]) -> Bool { AppTools.hasReadOutside(after) }
    func run(_ a: JSONValue, context: ToolContext) async throws -> ToolOutput { await Self.edit(a, context.conversationId) }

    @MainActor static func edit(_ a: JSONValue, _ chat: UUID) async -> ToolOutput {
        let shelf = ProfileShelf.shared, named = a["profile"]?.stringValue, store = HubServices.shared.store
        let isNew = named.map { ["new", "a new one"].contains($0.lowercased()) } ?? false
        var target = isNew ? nil : ProfileChat.target(named, chat)
        // in a profile's chat "new" is that one while there's nothing in it yet
        if target == nil, let own = shelf.profile(store.conversation(chat)?.profileId), own.isEmpty { target = own }
        if let named, !isNew, target == nil, !shelf.all.isEmpty { return .error("There’s no profile “\(named)”. There are: \(shelf.all.map(\.name).joined(separator: ", ")). Use “new” for a new one.") }
        if a["undo"]?.boolValue == true {
            guard let target, shelf.goBack(target.id) else { return .error("There’s nothing to take back.") }
            return ToolOutput("\(changed)\(target.name): back to how it was before the last change.")
        }
        var pages = (a["html"]?.objectValue ?? [:]).compactMapValues(\.stringValue), problems: [String] = []
        for s in a["swap"]?.arrayValue ?? [] {
            guard let page = s["page"]?.stringValue.map(AppProfile.slug), let find = s["find"]?.stringValue, let with = s["with"]?.stringValue else { continue }
            guard let target, let html = pages[page] ?? shelf.html(page, target.id) else { problems.append("There’s no page “\(page)”."); continue }
            let n = html.components(separatedBy: find).count - 1
            if n == 1 { pages[page] = html.replacingOccurrences(of: find, with: with) } else { problems.append(n == 0 ? "“\(find.prefix(40))” isn’t in \(page)." : "“\(find.prefix(40))” is in \(page) \(n) times: take more of the text around it.") }
        }
        let change = a["change"] ?? .object([:])
        guard change.objectValue?.isEmpty == false || !pages.isEmpty else { return .error(problems.isEmpty ? "Send what’s different as change, or a page as html." : problems.joined(separator: " ")) }
        let id = target?.id ?? shelf.create(wears: false)
        let r = await ProfileChat.make(change, pages, id, chat)
        guard let p = shelf.profile(id) else { return .error("That profile was deleted.") }
        problems += r.problems
        if r.changed { shelf.wear(id) } else if target == nil { shelf.delete(id) }
        if r.changed { AppDesk.shared.did("the change to \(p.name)") { shelf.goBack(id) } }
        guard r.changed else { return .error(problems.isEmpty ? "It’s like that already." : problems.joined(separator: " ")) }
        return ToolOutput("\(changed)\(p.name): it’s on the screen now." + (problems.isEmpty ? "" : " Not right yet: " + problems.joined(separator: " ")))
    }
}

struct ProfileUseTool: AgentTool {
    static let name = "profile_use"
    var spec: ToolSpec {
        ToolSpec(name: Self.name, description: "Put one of the user’s profiles of this app on, by name, or take it off (“standard”).", parameters: AppTools.takes(["profile": AppTools.words], ["profile"]))
    }
    func asksFirst(_ arguments: JSONValue, after: [String]) -> Bool { AppTools.hasReadOutside(after) }
    func run(_ a: JSONValue, context: ToolContext) async throws -> ToolOutput {
        await MainActor.run {
            let n = a["profile"]?.stringValue ?? "", shelf = ProfileShelf.shared
            if ["standard", "none", "off", "", "normal", "default"].contains(n.lowercased()) { return AppTools.output(AppDesk.shared.run(.wear(""))) }
            guard let p = ProfileChat.target(n, nil) else { return .error("There’s no profile “\(n)”. There are: \(shelf.all.map(\.name).joined(separator: ", ")).") }
            return AppTools.output(AppDesk.shared.run(.wear(p.id.uuidString)))
        }
    }
}

/// A tool that was made for a profile. In chats it goes by `my_…`.
struct MadeTool: AgentTool {
    static let prefix = "my_"
    let profile: UUID
    let tool: AppProfile.Tool
    /// What it says is only read by a model on the phone or the PC.
    let staysHere: Bool
    var spec: ToolSpec {
        ToolSpec(name: Self.prefix + tool.id, description: tool.says, parameters: AppTools.takes(tool.takes.mapValues { AppTools.says($0) }, []))
    }
    func run(_ a: JSONValue, context: ToolContext) async throws -> ToolOutput {
        var args = tool.takes.mapValues { _ in JSONValue.null }
        for (k, v) in a.objectValue ?? [:] { args[k] = v }
        let filled = args
        do {
            let out = try await ProfileScript.run(tool.run, filled, profile, who: PageUser.tool(tool).id, staysHere: staysHere)
            guard staysHere || !out.staysHere else { return Self.kept }
            return ToolOutput(out.text.isEmpty ? "Done." : String(out.text.prefix(20_000)))
        } catch {
            if !staysHere, (error as? ProfileScript.Failed)?.staysHere == true { return Self.kept }
            return .error("The tool’s script failed: \(error.localizedDescription)")
        }
    }
    private static let kept = ToolOutput.error("It reads something private, so its answer only goes to a model on this phone or the user’s PC. Tell the user to ask in a chat with one of those.")
}

extension AppProfile {
    /// Nothing in it but perhaps a name.
    var isEmpty: Bool { (doc.objectValue ?? [:]).keys.allSatisfy { $0 == "name" } }
}

@MainActor
enum ProfileChat {
    /// The label on replies the app wrote itself, shown as a status line.
    static let label = "Profile"

    /// The profile a name means, or the chat's own, or the one that's on.
    static func target(_ named: String?, _ chat: UUID?) -> AppProfile? {
        let shelf = ProfileShelf.shared
        if let n = named?.trimmingCharacters(in: .whitespaces), !n.isEmpty, n.lowercased() != "this" {
            return shelf.all.first { $0.name.localizedCaseInsensitiveCompare(n) == .orderedSame } ?? shelf.all.first { $0.name.localizedCaseInsensitiveContains(n) }
        }
        return shelf.profile(chat.flatMap { HubServices.shared.store.conversation($0)?.profileId }) ?? shelf.current
    }

    /// What it is now, for a model.
    static func state(_ p: AppProfile?) -> String {
        guard let p, !p.isEmpty else { return "The profile is empty: the app looks as it came (a pale blue or near-black page, system type, quiet hairlines, Home with a greeting over the ask box)." }
        var s = "The profile now: \(p.doc.jsonString)"
        if !p.pages.isEmpty { s += "\nIts pages’ HTML isn’t shown here." }
        return s
    }

    // MARK: its chat

    /// The chat a profile is changed in; `about`: what's being changed, already in the box.
    static func open(_ id: UUID, about: String? = nil) {
        let hub = HubServices.shared, chat = chat(id)
        if let about { AskStage.shared.model(for: .chat(chat)).text = "On \(about): " }
        hub.router.push(.chat(chat))
        AskStage.shared.putCursorIn()
    }

    static func chat(_ id: UUID) -> UUID {
        let hub = HubServices.shared, store = hub.store
        if let c = store.conversations.filter({ $0.profileId == id }).max(by: { $0.updatedAt < $1.updatedAt }) { return c.id }
        let chat = store.create(model: hub.providers.resolvedDefault(), toolsEnabled: true)
        store.update(chat) { $0.profileId = id; $0.title = ProfileShelf.shared.profile(id)?.name ?? "Profile" }
        return chat
    }

    /// Something was asked for on the Profiles page: a new profile, put on, with its chat open.
    static func begin(_ text: String, _ attachments: [Attachment] = [], for id: UUID? = nil) {
        let shelf = ProfileShelf.shared, hub = HubServices.shared
        let id = id ?? shelf.create()
        shelf.wear(id)
        let c = chat(id)
        hub.router.push(.chat(c))
        hub.runner.submit(text, attachments: attachments, mode: .chat, in: c)
    }

    /// What can be asked for next with a tap: what this profile hasn't touched yet.
    static func chips(_ id: UUID, _ chat: UUID, _ typing: Bool) -> [AskChip] {
        guard !typing, !HubServices.shared.runner.isRunning, let p = ProfileShelf.shared.profile(id) else { return [] }
        let doc = p.doc.objectValue ?? [:]
        var all: [(String, String)] = []
        if doc["look"] == nil { all.append(("A look of its own", "Give this profile a look of its own that fits what it’s for.")) }
        if doc["home"] == nil { all.append(("Another front page", "Rearrange the front page so what matters for this profile comes first.")) }
        if p.pages.isEmpty { all.append(("A page of its own", "Make the page that would help most in this profile, and put it on the front page.")) }
        if p.buttons.isEmpty { all.append(("Buttons under answers", "Add two or three buttons under answers that fit this profile.")) }
        if !p.isEmpty { all.append(("Surprise me", "Take this further in a way I wouldn’t have thought of, without breaking what’s there.")) }
        return all.prefix(4).map { t, says in AskChip(title: t) { HubServices.shared.runner.submit(says, attachments: [], mode: .chat, in: chat) } }
    }

    /// What a model is sent in a profile's chat.
    static func shape(_ conv: Conversation, _ request: inout ChatRequest, _ tools: inout [AgentTool], canCall: Bool, onPhone: Bool) {
        guard let p = ProfileShelf.shared.profile(conv.profileId) else { return }
        let asked = request.messages.filter { $0.role == .user }.suffix(2).map(\.text).joined(separator: " ")
        // a small model reads slowly: only what this is about
        let parts = onPhone ? ProfileGuide.parts(for: asked, having: p) : Set(ProfileGuide.Part.allCases)
        var system = """
        You’re changing the app the user is in, as they ask: an AI app on their iPhone, with Home (a greeting and one ask box), chats, a journal, companions, learning a language, pictures, a browser, files and routines (called Tonight before). \
        What you change is on their screen at once, around this chat. Have taste: make it feel designed as one thing, do all of what they asked, and add what makes it good rather than the least that counts. \
        Don’t ask before trying; they can undo. Give a new profile a short name and a symbol that fit.

        \(ProfileGuide.text(parts))
        """
        if canCall, !onPhone {
            system += "\n\nMake the change with \(ProfileEditTool.name) (you’ve read the guide already), fix what it says isn’t right, then answer in one or two short sentences: what’s different, and where to find anything new."
            let own: [AgentTool] = [ProfileEditTool(), ProfileReadTool()]
            tools = own + tools.filter { ["web_search", "fetch_page", "generate_image", "app_undo"].contains($0.spec.name) }
        } else {
            system += """
            \n\nAnswer with one short sentence, then the change in a ```json block. Then, for each page that’s new or different, its whole HTML in a block that starts with ```html and the page’s id. For example:
            Everything is in warm paper tones now.
            ```json
            {"name": "Paper", "symbol": "book", "look": {"colors": {"background": {"light": "#F6EFE0", "dark": "#1B1813"}, "text": {"light": "#33291B", "dark": "#EFE6D3"}, "accent": "#B4552D"}, "font": "serif", "backdrop": {"kind": "paper", "strength": 0.3}}}
            ```
            """
            tools = []
        }
        request.system = system
        request.tools = tools.map(\.spec)
        guard let k = request.messages.lastIndex(where: { $0.role == .user }) else { return }
        var state = Self.state(p)
        // to change a page it has to see it
        if !canCall || onPhone, parts.contains(.pages) {
            for x in p.pages where p.pages.count == 1 || asked.localizedCaseInsensitiveContains(x.title) { if let h = ProfileShelf.shared.html(x.id, p.id), h.count < 14_000 { state += "\nThe page “\(x.id)” now:\n```html \(x.id)\n\(h)\n```" } }
        }
        if onPhone { request.messages[k].parts.append(.text("\n\n(\(state))")) } else { request.messages.tell(Aside(.state, "(\(state))")) }
    }

    // MARK: making a change

    /// Makes it, tries the pages that are new, and says what isn't right.
    static func make(_ change: JSONValue, _ pages: [String: String], _ id: UUID, _ chat: UUID) async -> (changed: Bool, problems: [String]) {
        let shelf = ProfileShelf.shared, before = shelf.profile(id), store = HubServices.shared.store
        let asked = store.conversation(chat)?.messages.last { $0.role == .user }?.text ?? ""
        // a picture of the user's own behind the pages
        if change["look"]?["backdrop"]?["picture"]?.stringValue == ProfileShelf.theirs,
           let a = store.conversation(chat)?.messages.reversed().lazy.flatMap(\.attachments).first(where: { $0.kind == .image }), let d = try? Data(contentsOf: AttachmentStore.url(a)) {
            shelf.setPicture(id, d, about: ProfileShelf.theirs)
        }
        var problems = shelf.change(id, change, pages: pages, note: String(asked.prefix(80)))
        let did = shelf.profile(id) != before || pages.contains { shelf.html(AppProfile.slug($0.key), id) == $0.value }
        // the title of its chat follows its name
        if let n = shelf.profile(id)?.name { for c in store.conversations where c.profileId == id && c.title != n { store.update(c.id, touch: false) { $0.title = n } } }
        for k in pages.keys.map(AppProfile.slug).sorted() where shelf.profile(id)?.pages.contains(where: { $0.id == k }) == true { problems += await tryOut(k, id).map { "On the page \(k): \($0)" } }
        return (did, problems)
    }

    /// Opens a page where nobody sees it and presses its buttons.
    private static func tryOut(_ page: String, _ id: UUID) async -> [String] {
        guard let html = ProfileShelf.shared.html(page, id) else { return [] }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("page-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? ProfilePageStyle.whole(html, card: false, trial: true).write(to: dir.appendingPathComponent("index.html"), atomically: true, encoding: .utf8)
        guard let (found, _) = await SiteTester.look(dir, id: UUID()) else { return [] }
        let r = PageReport(found, files: ["index.html": html], there: ["index.html"], online: false)
        return r.problems.prefix(5).map(\.text)
    }

    /// A model without tools wrote its change in the reply: makes it, and leaves what it said.
    static func replied(_ chat: UUID, _ store: ConversationStore, ref: ModelRef, provider: ChatProvider) async {
        guard let conv = store.conversation(chat), let id = conv.profileId, let last = conv.messages.last, last.role == .assistant,
              last.error == nil, last.toolCalls.isEmpty, let sent = ProfileGuide.read(last.text) else { return }
        var r = await make(sent.change, sent.pages, id, chat)
        var mended = false
        if !r.problems.isEmpty, !Task.isCancelled {
            // once more, with what was wrong
            let parts = Set(ProfileGuide.Part.allCases.filter { sent.change[$0.rawValue] != nil } + (sent.pages.isEmpty ? [] : [.pages]))
            let again = try? await OneShot(provider: provider, model: ref.model).ask(
                "You sent this:\n\(last.text)\n\nNot right yet:\n\(r.problems.joined(separator: "\n"))\n\nSend only what has to change: a ```json block, and whole pages in ```html blocks with their id.",
                system: ProfileGuide.text(parts), maxTokens: 6000)
            if let again, let fix = ProfileGuide.read(again) {
                let f = await make(fix.change, fix.pages, id, chat)
                r = (r.changed || f.changed, f.problems)
                mended = true
            }
        }
        let said = Self.words(last.text), name = ProfileShelf.shared.profile(id)?.name ?? ""
        store.update(chat) { c in
            guard let i = c.messages.firstIndex(where: { $0.id == last.id }) else { return }
            let call = ToolCall(id: "p\(UUID().uuidString.prefix(8))", name: ProfileEditTool.name, argumentsJSON: "{}")
            let out = r.changed ? "\(ProfileEditTool.changed)\(name)." + (r.problems.isEmpty ? "" : " Not right yet: " + r.problems.joined(separator: " ")) : r.problems.joined(separator: " ")
            c.messages[i].parts = c.messages[i].parts.filter { if case .reasoning = $0 { return true }; return false } + [.toolCall(call)]
            c.messages.insert(Message(role: .tool, parts: [.toolResult(ToolResult(callId: call.id, name: call.name, content: out.isEmpty ? "It’s like that already." : out, isError: !r.changed))]), at: i + 1)
            if !said.isEmpty { c.messages.insert(Message(role: .assistant, parts: [.text(said)], modelLabel: last.modelLabel), at: i + 2) }
        }
        store.flush()
        if r.changed { AppDesk.shared.did("the change to \(name)") { ProfileShelf.shared.goBack(id) }; Feel.done() }
        DiagnosticsCenter.shared.log("profile: changed from a reply\(mended ? ", mended once" : ""), \(r.problems.count) problems left")
    }

    /// The reply without its blocks.
    private static func words(_ reply: String) -> String {
        var out: [Substring] = [], inside = false
        for l in reply.split(separator: "\n", omittingEmptySubsequences: false) {
            if l.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inside.toggle(); continue }
            if !inside { out.append(l) }
        }
        let t = out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("{") ? "" : String(t.prefix(600))
    }

    /// While it's being written: what's said, and that the rest is on its way.
    static func soFar(_ reply: String) -> (words: String, doing: String?) {
        guard let r = reply.range(of: "```") ?? reply.range(of: "{\"") else { return (reply, nil) }
        let html = reply.range(of: "```html", options: .backwards)
        return (String(reply[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines), html == nil ? "Writing the change" : "Writing the page")
    }
}
