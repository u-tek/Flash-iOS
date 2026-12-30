/*
 * AskStage.swift — what the ask box holds and does on each page.
 *
 * There is one ask box for the whole app (AskBar), drawn over the pages, so it and its
 * light stay put while pages change behind them. Each page that uses it (Home, a chat, an
 * answer, Create) has an `AskModel`: the page fills it in when it appears, and the box
 * shows the one belonging to the page on top.
 */

import SwiftUI
import Observation
import HubKit

/// What the ask box shows and does while one page is on top.
@MainActor @Observable
final class AskModel {
    var text = ""
    var attachments: [Attachment] = []
    /// the message in the chat that's being written again, and what the box had in it before
    var editing: UUID?
    @ObservationIgnored var wasTyped = ""
    var mode: AskMode = .search
    /// what can be done with the question; the first is the page's normal one, unless `first` says another
    var modes: [AskMode] = [.search, .chat, .research, .image]
    /// The first page: the modes stand in a row over the box, and this one is picked at the start.
    var first: AskMode?
    var placeholder: String?
    /// photos and files can go with it
    var allowsAttachments = true
    /// only pictures can be attached (Create starts from one)
    var photosOnly = false
    /// What the page's answers drew on, and the one that's open: shown beside the page when
    /// there's room (SourceColumn), which then takes `column` points of it.
    var sources: [AnswerSource] = []
    var stop: SourceStop?
    /// The site that's open beside the chat.
    var site: UUID?
    /// The file or recording that's open beside the page.
    var beside: AppPage?
    /// The drawing, diagram or small page from a reply that's open large beside the chat.
    var drawn: ArtifactContent?
    /// What's asked on the side, beside the chat.
    var aside: SideSpot?
    /// What's typed there and not asked yet: it's still there when the phone was shut in between.
    @ObservationIgnored var asideText = ""
    /// What there is to choose from beside a chat, and whether the choice stands over it.
    var goesWith: [BesideKind] = []
    var hasTabs = false
    /// The file that was open last, for the way back to it.
    @ObservationIgnored var lastFile: AppPage?
    /// It came up because the phone was opened, not because it was asked for: closed, the chat is alone again.
    @ObservationIgnored var cameByOpening = false
    /// What it was then, for the next time.
    @ObservationIgnored var was: BesideKind?
    /// The site what's typed is about, and the part of it that was tapped.
    var look: SiteLook?
    var column: CGFloat = 0
    /// The page has a colour of its own (the teacher's); nil: the mode's.
    var glow: Theme.Glow?
    /// The chat on the page: what it asks before doing something stands over the box.
    var chat: UUID?

    /// The page has something else to press where the box would be (a song on the standing Duo).
    var isAway = false

    /// a message can be sent while the page's reply is still being written: it waits
    var queues = false

    // Asked again whenever the box is drawn, so they follow the stores they read.
    @ObservationIgnored var actions: () -> [ComposerAction] = { [] }
    @ObservationIgnored var light: () -> LightState = { .rest }
    /// the language the microphone listens for, such as "zh-CN"; nil: your own
    @ObservationIgnored var hears: () -> String? = { nil }
    /// who wants the sound of what's dictated, beside its words: the words, the sound at 16 kHz, whether it goes on from words in the box. Nil: nobody, and it isn't kept
    @ObservationIgnored var onSound: () -> ((String, [Float], Bool) -> Void)? = { nil }
    /// the page listens itself just now: the microphone's button begins and ends that. False: it's dictation's
    @ObservationIgnored var onMic: () -> Bool = { false }
    @ObservationIgnored var isListening: () -> Bool = { false }
    @ObservationIgnored var isRunning: () -> Bool = { false }
    @ObservationIgnored var canSend: () -> Bool = { true }
    @ObservationIgnored var canTalk: () -> Bool = { true }
    /// what waits for the reply to be done, over the box
    @ObservationIgnored var waiting: () -> [WaitingMessage] = { [] }
    @ObservationIgnored var canSendNow: () -> Bool = { true }
    /// stop the reply and send this one
    @ObservationIgnored var onSendNow: (UUID) -> Void = { _ in }
    /// take it out of the line
    @ObservationIgnored var onDrop: (UUID) -> Void = { _ in }
    @ObservationIgnored var onSend: () -> Void = {}
    @ObservationIgnored var onStop: () -> Void = {}
    /// A row of choices over the box: what can be said with a tap, or what goes along with
    /// what's typed. Asked with whether the cursor is in the box.
    @ObservationIgnored var chips: (Bool) -> [AskChip] = { _ in [] }
    /// The answer to what was asked on the page, lying over the box.
    @ObservationIgnored var over: () -> AnyView? = { nil }
    /// what's on the page, for how dictation spells its names
    @ObservationIgnored var context: () -> String = { "" }
    /// the text changed (a model on the phone can start reading it)
    @ObservationIgnored var onTyping: (String) -> Void = { _ in }
    /// the cursor went into the empty box (a model on the phone can get ready)
    @ObservationIgnored var onCursor: () -> Void = {}
    /// the cursor left the box with nothing in it
    @ObservationIgnored var onCursorOut: () -> Void = {}
    /// nil hides voice (the button then waits for text); needs `canTalk` too
    @ObservationIgnored var onVoice: (() -> Void)?

    /// the round button's pictures, and whether it works with nothing typed
    var voiceSymbol = "waveform"
    var sendSymbol = "arrow.up"
    var sendsEmpty = false

    /// goes up when a page fills the model in, so the box redraws with its closures
    private(set) var version = 0
    func configure(_ fill: (AskModel) -> Void) { fill(self); version += 1 }

    /// Whatever stands beside the page goes: something else comes in its place.
    func alone() { site = nil; beside = nil; stop = nil; aside = nil; drawn = nil; cameByOpening = false }

    /// Something is open beside the page that needs the room of the list down the left.
    var isSplit: Bool { !sources.isEmpty || site != nil || beside != nil || drawn != nil || aside != nil }

    var baseMode: AskMode { first ?? modes.first ?? .chat }
    var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty }
}

/// One of the choices over the box.
struct AskChip: Identifiable {
    let title: String
    var symbol: String? = nil
    var isOn = false
    /// a wider gap before it: another kind of choice starts here
    var starts = false
    let act: () -> Void
    var id: String { title }
}

@MainActor @Observable
final class AskStage {
    static let shared = AskStage()

    /// where Search looks (web, news, offline books…), the same everywhere
    var focus: AnswerFocus = .web
    /// the room pages keep free at the bottom for the box
    var height: CGFloat = 84
    /// the camera is open, for a photo that goes in the box
    var camera = false
    /// the page for the Duo's back screen is open
    var back = false
    /// the cursor is in the box
    @ObservationIgnored var isTyping = false
    /// a few words over the box that go away by themselves ("Added to tonight")
    private(set) var toast: String?
    /// what takes it back, for as long as the words are there
    @ObservationIgnored private(set) var undo: (() -> Void)?
    @ObservationIgnored private var toastEnds: Task<Void, Never>?

    /// goes up with every send (the light's streak)
    private(set) var sends = 0
    /// goes up to put the cursor in the box / take it out
    private(set) var focusTick = 0
    private(set) var blurTick = 0

    /// the box on screen
    @ObservationIgnored var boxFrame = CGRect.null
    /// what voice mode grows out of: the round button, "go" in this space
    @ObservationIgnored var goSpace: Namespace.ID?

    /// one per page that has the box; nil is Home
    @ObservationIgnored private var models: [AppPage?: AskModel] = [:]

    func model(for page: AppPage?) -> AskModel {
        if let m = models[page] { return m }
        let m = AskModel()
        models[page] = m
        return m
    }

    /// Forget the pages that were closed (Home's text stays).
    func keep(_ open: [AppPage]) {
        models = models.filter { key, _ in key.map(open.contains) ?? true }
    }

    func say(_ words: String, undo: (() -> Void)? = nil) {
        self.undo = undo
        toast = words
        AccessibilityNotification.Announcement(words).post()
        toastEnds?.cancel()
        toastEnds = Task { try? await Task.sleep(for: .seconds(undo == nil ? 2.4 : 6)); if !Task.isCancelled { hush() } }
    }
    func hush() { toast = nil; undo = nil }

    func sent() { sends += 1; Feel.send() }
    func putCursorIn() { focusTick += 1 }
    func takeCursorOut() { blurTick += 1 }
}

extension AppPage {
    /// The page uses the ask box.
    @MainActor var hasAskBox: Bool {
        switch self {
        case .create: return !AskStage.shared.model(for: self).isAway && (WidgetShelf.shared.side != .songs || SongMaker.shared.isReady)
        case .chat, .answer, .edit, .site, .companion, .companionAbout, .companionSetup, .journal, .journalAsk, .journalEarlier, .compare, .file, .recording, .console: return !(isJournal && JournalLock.shared.isShut)
        case .journalWrite(let id): return JournalWriting.on(id).asks && !JournalLock.shared.isShut
        case .tonight: return RoutineDesk.shared.isWriting
        case .files, .folder: return AskStage.shared.model(for: self).beside != nil   // it asks what's open beside them
        case .profiles, .profile, .changes: return true
        case .learn: return LearnDesk.shared.hasAsk
        case .pcScreen: return PCScreenDesk.shared.isOpen
        case .change(let id): return ChangeDesk.shared.change(id)?.state != .done
        case .browser, .settings, .setting, .outbox, .sent, .comfy, .looseEnds, .style, .offline, .quiz, .exam, .examRound, .companions, .journalCare, .journalEntry, .journalMonth, .made, .chatPicture, .learnAbout: return false
        }
    }
}

extension AppPage {
    /// The journal page that's being written: photo and talk stand where the ask box would.
    @MainActor var writes: UUID? {
        guard case .journalWrite(let id) = self, JournalWriting.on(id).step == nil, !JournalLock.shared.isShut else { return nil }
        return id
    }

    /// The light is there without the box: while a page is written or talked, and while it's asked how the day was.
    @MainActor var isLit: Bool {
        guard case .journalWrite(let id) = self, !JournalLock.shared.isShut else { return false }
        let step = JournalWriting.on(id).step
        return step == .mood || step == .about || step == nil && Dictation.shared.isOn(AskStage.shared.model(for: self))
    }
}

extension View {
    /// Keeps a page's content clear of the ask box floating over it.
    func roomForAskBox(_ isThere: Bool = true) -> some View { modifier(AskBoxRoom(isThere: isThere)) }
}

private struct AskBoxRoom: ViewModifier {
    let isThere: Bool
    @State private var stage = AskStage.shared
    func body(content: Content) -> some View {
        content.safeAreaPadding(.bottom, isThere ? stage.height : 0)
    }
}
