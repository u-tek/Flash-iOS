/*
 * HubServices.swift — the app's shared objects, made once per process so the UI
 * and Siri/Shortcuts intents (which can run without any window) use the same ones.
 */

import Foundation
import Observation
import HubKit
import SwiftUI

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
        if !UIDemo.isOn { SentLog.shared.open(HubPaths.dir("sent")) }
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
        case record
    }
    var pending: Route?
    /// A file shared to the app, waiting for the user to say what to do with it.
    var incoming: IncomingFile?
    /// Attachments to put in a chat's message box when it opens.
    var attachmentsForChat: [UUID: [Attachment]] = [:]
    /// What Files should be narrowed down to when it opens.
    var librarySection: LibraryView.Kind?
    /// It opens with the recorder running.
    var records = false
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
                if path.count > oldValue.count || path.first != oldValue.first, let p = path.last {
                    if let own = p.place { AppDesk.shared.noticed(.open(own)) } else if case .made(let id) = p { AppDesk.shared.noticed(.page(id)) }
                }
                SentLog.shared.show(AppPage.called(path.last))
                DiagnosticsCenter.shared.log("page: \(path.last.map { String("\($0)".prefix { $0 != "(" }) } ?? "home")")
            }
            // drop answer threads nobody can go back to
            let open = Set(path.compactMap { if case .answer(let id) = $0 { return id }; return nil })
            if answers.keys.contains(where: { !open.contains($0) }) { answers = answers.filter { open.contains($0.key) } }
        }
    }
    /// Search answers whose page is open (Home starts them).
    var answers: [UUID: AnswerSession] = [:]

    /// Go to a page, from anywhere (closes whatever was open).
    func open(_ page: AppPage) { go([page]) }

    /// Go straight to a page inside another, with the other to go back to.
    func open(_ page: AppPage, in place: AppPage) { go([place, page]) }

    /// Open a page on top of the current one.
    func push(_ page: AppPage) { path.append(page) }

    /// The page that's opening out of its card (`GrowsFrom` with the page as its id).
    @ObservationIgnored private(set) var growing: AppPage?

    /// Opens a page out of the card that was tapped.
    func grow(_ page: AppPage, over: [AppPage]? = nil) {
        growing = page
        path = (over ?? path) + [page]
        Task { try? await Task.sleep(for: .seconds(1)); if growing == page { growing = nil } }
    }

    /// Back to Home.
    func home() { go([]) }

    /// With the page moved aside for the panel, it's another page that comes back in.
    private func go(_ to: [AppPage]) {
        let panel = PanelState.shared
        guard panel.shows else { path = to; return }
        if path != to {
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { path = to }
        }
        DispatchQueue.main.async { panel.close() }   // once the new page is there
    }

    /// Other pages in this one's place, at once: whoever asks brings them in (ChatWalk).
    func swap(to pages: [AppPage]) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { path = pages }
    }

    /// Your chats: the panel on a phone, down the left of the unfolded Duo.
    func chats(search: Bool = false) {
        if PanelState.shared.isHere { PanelState.shared.open(search: search); return }
        if !SideChats.shows(on: path) { path = [] }
        UserDefaults.standard.set(true, forKey: SideListButton.key)
        if search { DispatchQueue.main.async { self.searchTick += 1 } }
    }
    /// Goes up to put the cursor in the search of the list down the left.
    private(set) var searchTick = 0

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
    /// a chat's last question, answered by two or three models
    case compare(UUID)
    /// a chat's picture, large; nil: the newest there is
    case chatPicture(UUID?)
    case create
    /// changing a picture (a PictureSession)
    case edit(UUID)
    /// a site that was made in a chat
    case site(UUID)
    case browser
    case files
    /// a folder in Files, a PDF or text you can ask, and a recording
    case folder(URL)
    case file(FileRef)
    case recording(UUID)
    /// a computer of yours: commands, and what they said
    case console(UUID)
    /// the paired PC's screen, seen and steered from here
    case pcScreen
    case settings
    /// a page of Settings
    case setting(SettingEntry.Page)
    /// everything that left the phone, and one of them word for word
    case outbox
    case sent(SentEntry)
    case comfy
    /// what the phone does overnight
    case tonight
    /// what you said you'd do
    case looseEnds
    /// the model that writes like its owner
    case style
    /// Wikipedia and other books kept on the phone
    case offline
    /// questions about something you read; nil: the ones that are back, from all of them
    case quiz(UUID?)
    /// your exam for models, and one model's answers being judged
    case exam
    case examRound(UUID)
    /// the people you made up: all of them, one's chat, who they are, and making one
    case companions
    case companion(UUID)
    case companionAbout(UUID)
    case companionSetup(UUID)
    /// learning a language with a teacher, and what she's built on: credits, notes, voice
    case learn
    case learnAbout
    /// the journal, one page being written, the questions after it, an entry, and asking about all of it
    case journal
    case journalWrite(UUID)
    /// someone to talk to, when an entry sounds like that's needed
    case journalCare(UUID)
    case journalEntry(UUID)
    case journalAsk
    /// a month of it on one page, and asking the journal as it was on an earlier day
    case journalMonth
    case journalEarlier
    /// your versions of the app, and one of them
    case profiles
    case profile(UUID)
    /// wishes for the app itself that Claude Code on the PC works on, and one of them
    case changes
    case change(String)
    /// a page that was made for the profile that's on
    case made(String)

    var companion: UUID? {
        switch self {
        case .companion(let id), .companionAbout(let id), .companionSetup(let id): return id
        default: return nil
        }
    }
}
