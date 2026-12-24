/*
 * HubServices.swift — the app's shared objects, made once per process so the UI
 * and Siri/Shortcuts intents (which can run without any window) use the same ones.
 */

import Foundation
import Observation
import HubKit

@MainActor
final class HubServices {
    static let shared = HubServices()

    let engine: FlashMoEEngine
    let store: ConversationStore
    let providers: ProviderStore
    let tools: ToolRegistry
    let runner: ChatRunner
    let mcp: MCPStore
    let projects = ProjectStore.shared
    let router = AppRouter()

    private init() {
        engine = FlashMoEEngine()
        store = ConversationStore()
        providers = ProviderStore()
        tools = ToolRegistry()
        BuiltinTools.registerAll(in: tools, providers: providers)
        runner = ChatRunner(store: store, providers: providers, engine: engine, tools: tools)
        mcp = MCPStore(registry: tools)
    }

    /// The model for a new chat, as the chat list would pick it.
    var newChatTools: Bool { UserDefaults.standard.object(forKey: HubSettings.toolsDefaultKey) as? Bool ?? true }
}

/// Where an intent (or a link) asks the UI to go.
@MainActor
@Observable
final class AppRouter {
    enum Route: Equatable {
        case newChat(prompt: String?)
        case voice
        case chat(UUID)
    }
    var pending: Route?
    /// A file shared to the app, waiting for the user to say what to do with it.
    var incoming: IncomingFile?
    /// Attachments to put in a chat's message box when it opens.
    var attachmentsForChat: [UUID: [Attachment]] = [:]
    /// Ask the Library tab to show a section (3 = Recordings).
    var librarySection: Int?
    /// Screenshot mode's sample chat (UIDemo).
    var demoChat: UUID?
    /// Last time the user typed or sent in a chat (watchers wait for a quiet moment).
    var lastInteraction = Date()

    func takeAttachments(for chat: UUID) -> [Attachment] {
        attachmentsForChat.removeValue(forKey: chat) ?? []
    }

    // MARK: navigation (Home is the root; everything else slides in over it)

    /// The pages open over Home, last on top.
    var path: [AppPage] = [] {
        didSet {
            if path != oldValue {
                // the page's kind, without what's in it
                DiagnosticsCenter.shared.log("page: \(path.last.map { String("\($0)".prefix { $0 != "(" }) } ?? "home")")
            }
            // drop answer threads nobody can go back to
            let open = Set(path.compactMap { if case .answer(let id) = $0 { return id }; return nil })
            if answers.keys.contains(where: { !open.contains($0) }) { answers = answers.filter { open.contains($0.key) } }
            if let r = fromRow, !path.contains(.chat(r)) { fromRow = nil }
        }
    }
    /// Search answers whose page is open (Home starts them).
    var answers: [UUID: AnswerSession] = [:]
    /// The Home menu (hamburger) is down.
    var menuOpen = false
    /// A chat opened from its row in Chats: it grows out of the row and closes back into it.
    private(set) var fromRow: UUID?

    /// Show a page over Home, from anywhere (closes whatever was open).
    func open(_ page: AppPage) {
        menuOpen = false
        path = [page]
    }

    /// Open a page on top of the current one.
    func push(_ page: AppPage) {
        menuOpen = false
        path.append(page)
    }

    /// Open a chat out of its row in a list.
    func pushFromRow(_ chat: UUID) {
        fromRow = chat
        push(.chat(chat))
    }

    /// Back to Home.
    func home() {
        menuOpen = false
        path = []
    }

    /// Bumped by "New chat" (menu, rail): Home empties its ask box and puts the cursor in it.
    private(set) var newChatTick = 0

    /// Back to Home, ready for a new question.
    func newChat() {
        home()
        newChatTick += 1
    }

    /// The chat open on top, if the top page is a chat.
    var openChat: UUID? {
        if case .chat(let id)? = path.last { return id }
        return nil
    }
}

/// A page that opens over Home.
enum AppPage: Hashable {
    case chat(UUID)
    case answer(UUID)
    case library
    case create
    /// changing a picture (a PictureSession)
    case edit(UUID)
    case browser
    case files
    case settings
    case models
    case diagnostics
    case spending
    case comfy
    /// what the phone does overnight
    case tonight
    /// the model that writes like its owner
    case style
    /// how long a chat each on-device model holds
    case context
    /// who speaks, and dictation's model
    case voice
    /// the people you made up: all of them, one's chat, who they are, making or changing one, their portrait
    case companions
    case companion(UUID)
    case companionAbout(UUID)
    case companionSetup(UUID, step: Int?)
    case companionPortrait(UUID)
    /// the journal, one page being written, the questions after it, an entry, and asking about all of it
    case journal
    case journalWrite(UUID)
    case journalBrief(UUID, JournalStep)
    case journalEntry(UUID)
    case journalAsk

    var companion: UUID? {
        switch self {
        case .companion(let id), .companionAbout(let id), .companionSetup(let id, _), .companionPortrait(let id): return id
        default: return nil
        }
    }
}
