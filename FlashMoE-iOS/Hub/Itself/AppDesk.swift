/*
 * AppDesk.swift — the app running itself. What's typed or said to it ("turn on dark mode",
 * "open my journal") is read by AppSpeech (HubKit) without a model and done here; longer things
 * go through the chat's model, whose app_ tools (AppTools.swift) end up here too.
 *
 * Whatever is done can be taken back, and says so. Changes can be for a while: they go back by
 * themselves, also when the app was closed meanwhile. Hide personal details, the journal's lock and
 * the "ask first" switches are never turned off from here: their row is opened, for your tap.
 * "Watch this" writes down what you do by hand and keeps it under a name of its own.
 */

import SwiftUI
import Observation
import HubKit

@MainActor
@Observable
final class AppDesk {
    static let shared = AppDesk()

    /// What came of a step.
    struct Outcome {
        /// "Dark", "Memory off", "Opened Journal"
        var said: String
        var worked = true
        /// it's for the user to tap
        var needsTap = false
        /// another page is on the screen now
        var moved = false
    }

    private struct Done { let said: String; let at: Date; let undo: () -> Void }
    /// A change that's only for a while: what puts it back, and when.
    private struct Loan: Codable { var step: AppStep; var said: String; var at: Date }

    /// The user's own commands.
    private(set) var commands: [OwnCommand] = []
    /// It's being shown something.
    private(set) var isWatching = false
    private(set) var seen: [AppStep] = []
    /// What was shown, waiting for a name.
    var naming: [AppStep]?

    @ObservationIgnored private var done: [Done] = []
    @ObservationIgnored private var loans: [Loan] = []
    @ObservationIgnored private var waits: Task<Void, Never>?
    /// it's doing things itself: those aren't written down
    @ObservationIgnored private var isActing = false

    private static let commandsFile = HubPaths.root.appendingPathComponent("commands.json")
    private static let loansFile = HubPaths.root.appendingPathComponent("for-a-while.json")
    static var isOn: Bool { UserDefaults.standard.object(forKey: "hub.app.itself") as? Bool ?? true }

    private var hub: HubServices { .shared }

    private init() {
        if let d = try? Data(contentsOf: Self.commandsFile) { commands = (try? JSONDecoder().decode([OwnCommand].self, from: d)) ?? [] }
        if let d = try? Data(contentsOf: Self.loansFile) { loans = (try? JSONDecoder().decode([Loan].self, from: d)) ?? [] }
    }

    // MARK: what's said

    /// What there is to talk about right now.
    var speech: AppSpeech {
        AppSpeech(settings: SettingsDesk.shared.entries, choices: Self.choices,
                  models: models.map { .init(Self.key($0.ref), $0.names) },
                  own: commands.map { .init($0.id, [$0.name]) } + (ProfileShelf.shared.current?.phrases.keys.map { .init(Self.phrase + $0, [$0]) } ?? []),
                  profiles: ProfileShelf.shared.all.map { .init($0.id.uuidString, [$0.name]) },
                  pages: ProfileShelf.shared.current?.pages.map { .init($0.id, [$0.title]) } ?? [])
    }

    /// a phrase of the profile that's on, among the commands
    private static let phrase = "phrase:"

    /// Does what was typed or said, if it's for the app itself. Nil: it isn't.
    /// `chat`: the one it was written in; `spoken`: in voice mode.
    func obey(_ text: String, chat: UUID? = nil, spoken: Bool = false) -> String? {
        let conv = hub.store.conversation(chat)
        var speech = speech
        speech.inTalk = conv?.isBlank == false
        guard Self.isOn, let order = speech.read(text) else { return nil }
        // to a companion everything is said to them; about a page or a widget, looks are its own
        if conv?.companionId != nil { return order.steps == [.voice(false)] && spoken ? "" : nil }
        if order.steps.contains(where: \.isLook), conv?.widgetId != nil || conv?.profileId != nil || chat.map({ SiteShelf.shared.site(of: $0) != nil }) == true { return nil }
        for s in order.steps {
            switch s {
            case .undo: if done.last.map({ Date().timeIntervalSince($0.at) > 600 }) ?? true { return nil }
            case .voice(let on): if on == spoken { return nil }
            case .chat(.tone): if MoodDesk.model(conv) == nil { return nil }
            case .chat: if chat == nil { return nil }
            case .find(let words): if find(words) == nil { return nil }
            case .watch(let on):
                if on == isWatching { return nil }
                // "learn this" in a chat is about what was done there (SkillStore)
                if on, Teaching(text) != nil, conv?.messages.contains(where: { $0.role == .assistant }) == true { return nil }
            case .quiz: if !QuizStore.shared.canAsk(in: chat) { return nil }
            case .wish:
                // it goes on to Claude Code: nothing from a sealed chat does. In a chat about a profile, a widget or a site it's meant for that.
                if conv?.sealed == true || conv?.profileId != nil || conv?.widgetId != nil || chat.map({ SiteShelf.shared.site(of: $0) != nil }) == true { return nil }
                if PCLink.shared.pc == nil || !PCLink.shared.use { return nil }   // then the chat's model does what it can
            default: break
            }
        }
        DiagnosticsCenter.shared.log("app: \(order.steps.count) steps done by itself")
        let before = done.count
        var said: [String] = [], moved = false
        for s in order.steps {
            let o = run(s, chat: chat, until: order.until, shows: spoken)
            if !o.said.isEmpty { said.append(o.said) }
            moved = moved || o.moved
            if !o.worked || o.needsTap { break }
        }
        let made = done.count - before
        // several things at once are taken back at once
        if made > 1 {
            let last = Array(done.suffix(made))
            done.removeLast(made)
            done.append(Done(said: said.joined(separator: ", "), at: Date()) { last.reversed().forEach { $0.undo() } })
        }
        let line = Self.sentence(said)
        if !line.isEmpty, made > 0 || !moved { AskStage.shared.say(line, undo: made > 0 ? { [weak self] in _ = self?.undo() } : nil) }
        return line
    }

    static func sentence(_ parts: [String]) -> String {
        guard var s = parts.first else { return "" }
        for p in parts.dropFirst() { s += ", " + p.prefix(1).lowercased() + p.dropFirst() }
        return s
    }

    // MARK: doing it

    /// `shows`: the setting's page opens first, so it's seen to change (voice mode, where nothing else is).
    /// `byModel`: it wasn't the user who said it, but the model of that chat.
    @discardableResult
    func run(_ step: AppStep, chat: UUID? = nil, until: Lasting? = nil, shows: Bool = false, byModel: Bool = false) -> Outcome {
        let was = isActing
        isActing = true
        defer { isActing = was }
        let desk = SettingsDesk.shared, router = hub.router
        // its switch is on: what's left is the slider, which is the chat's
        if case .flip(AfterDark.setting, true) = step, DarkDesk.shared.isOn {
            guard let chat else { return Outcome(said: "Open a chat first", worked: false) }
            guard DarkDesk.shared.offers(hub.store.conversation(chat)) else { return Outcome(said: "Not in this chat", worked: false) }
            stepAside(); MoodDesk.shared.show(chat)
            return Outcome(said: "", needsTap: true, moved: true)
        }
        if AppGuard.needsTap(step), case .flip(let id, let on) = step {
            if desk.isOn(id) == on { return Outcome(said: "It’s \(on ? "on" : "off") already") }
            if let e = entry(id) { stepAside(); desk.show(e) }
            return Outcome(said: "\(name(id)) needs your tap", needsTap: true, moved: true)
        }
        switch step {
        case .open(let p):
            stepAside()
            go(to: p)
            return Outcome(said: p.name, moved: true)
        case .show(let id):
            guard let e = entry(id) else { return Outcome(said: "There’s no such setting", worked: false) }
            stepAside(); desk.show(e)
            return Outcome(said: e.name, moved: true)
        case .flip(let id, let on):
            guard let e = entry(id), e.control.flips else { return Outcome(said: "That can’t be switched", worked: false) }
            let old = desk.isOn(e.id)
            guard old != on else { return Outcome(said: "\(e.name) is \(on ? "on" : "off") already") }
            if shows { show(e) }
            withAnimation(Theme.Motion.quick) { desk.set(e.id, on) }
            finished("\(e.name) \(on ? "on" : "off")", until, back: .flip(e.id, old)) { SettingsDesk.shared.set(e.id, old) }
            return Outcome(said: "\(e.name) \(on ? "on" : "off")" + Self.words(until), moved: shows)
        case .pick(let id, let value):
            return pick(id, value, until, shows)
        case .nudge(let id, let by):
            guard let all = Self.choices[id], let now = Self.value(id) else { return Outcome(said: "That can’t be changed", worked: false) }
            let at = all.firstIndex { $0.id == now } ?? 1, to = min(all.count - 1, max(0, at + by))
            guard to != at else { return Outcome(said: "\(name(id)) can’t go any \(by > 0 ? "further" : "lower")") }
            return pick(id, all[to].id, until, shows)
        case .model(let key):
            guard let m = models.first(where: { Self.key($0.ref) == key }) else { return Outcome(said: "I can’t find that model", worked: false) }
            let label = m.names.last ?? key
            if let chat, let c = hub.store.conversation(chat) {
                guard Seal.may(c, m.ref) else { return Outcome(said: Sealing.word, worked: false) }
                let old = c.model
                hub.store.update(chat, touch: false) { $0.model = m.ref }
                remember("\(label) in this chat") { HubServices.shared.store.update(chat, touch: false) { $0.model = old } }
                return Outcome(said: "\(label) answers this chat")
            }
            let old = hub.providers.defaultModel
            hub.providers.defaultModel = m.ref
            remember(label) { HubServices.shared.providers.defaultModel = old }
            return Outcome(said: "\(label) answers new chats")
        case .newChat:
            stepAside(); router.newChat()
            return Outcome(said: "", moved: true)
        case .find(let words):
            guard let id = find(words, from: byModel ? chat : nil) else { return Outcome(said: "No chat about that", worked: false) }
            stepAside(); router.open(.chat(id))
            // a sealed one opens without its name being said: a cloud's voice, or a page that asked, would have it
            let c = hub.store.conversation(id)
            return Outcome(said: c?.sealed == true ? "" : c?.title ?? "", moved: true)
        case .chat(let deed):
            guard let chat else { return Outcome(said: "Open a chat first", worked: false) }
            return self.deed(deed, chat)
        case .voice(let on):
            if on { router.pending = .voice } else { VoiceStage.shared.end() }
            return Outcome(said: "", moved: true)
        case .back:
            if VoiceStage.shared.isFull { stepAside() } else if !router.path.isEmpty { router.path.removeLast() }
            return Outcome(said: "", moved: true)
        case .undo:
            return undo().map { Outcome(said: "Back: \($0)") } ?? Outcome(said: "Nothing to take back", worked: false)
        case .page(let id):
            guard let p = ProfileShelf.shared.current?.pages.first(where: { $0.id == id }) else { return Outcome(said: "That page is gone", worked: false) }
            stepAside(); router.open(.made(id))
            return Outcome(said: p.title, moved: true)
        case .wear(let id):
            let shelf = ProfileShelf.shared, old = shelf.active, new = UUID(uuidString: id)
            guard new == nil || shelf.profile(new) != nil else { return Outcome(said: "That profile is gone", worked: false) }
            guard old != new else { return Outcome(said: new == nil ? "It’s the standard look already" : "\(shelf.profile(new)?.name ?? "") is on already") }
            shelf.wear(new)
            let said = shelf.profile(new)?.name ?? "Standard"
            remember(said) { ProfileShelf.shared.wear(old) }
            return Outcome(said: said)
        case .own(let id) where id.hasPrefix(Self.phrase):
            let name = String(id.dropFirst(Self.phrase.count))
            var said: [String] = [], moved = false
            for l in ProfileShelf.shared.current?.phrases[name] ?? [] {
                // a phrase can't call another
                guard let o = AppSpeech(settings: SettingsDesk.shared.entries, choices: Self.choices, models: speech.models, own: commands.map { .init($0.id, [$0.name]) }, pages: speech.pages).read(l) else { continue }
                for s in o.steps { let r = run(s, chat: chat, until: o.until, shows: shows); said.append(r.said); moved = moved || r.moved; if r.needsTap { return r } }
            }
            return Outcome(said: Self.sentence(said.filter { !$0.isEmpty }), worked: !said.isEmpty, moved: moved)
        case .own(let id):
            guard let c = commands.first(where: { $0.id == id }) else { return Outcome(said: "That command is gone", worked: false) }
            return play(c, chat: chat)
        case .watch(let on):
            if on { watch() } else { stopWatching() }
            return Outcome(said: "", moved: true)
        case .quiz:
            let quizzes = QuizStore.shared, new = chat.flatMap { id in quizzes.about(chat: id) }
            guard new != nil || quizzes.due > 0 else { return Outcome(said: "There’s nothing to ask about yet", worked: false) }
            stepAside(); router.push(.quiz(new))
            return Outcome(said: "", moved: true)
        case .wish(let words):
            guard !byModel else { return Outcome(said: "Only the user can wish for that", worked: false) }
            stepAside(); ChangeDesk.shared.write(words)
            return Outcome(said: "", moved: true)
        }
    }

    private func pick(_ id: String, _ value: String, _ until: Lasting?, _ shows: Bool) -> Outcome {
        guard let e = entry(id), let choice = Self.choices[id]?.first(where: { $0.id == value }), let old = Self.value(id) else { return Outcome(said: "That can’t be set", worked: false) }
        let named = "\(e.name): \(choice.names[0].prefix(1).uppercased() + choice.names[0].dropFirst())"
        guard old != value else { return Outcome(said: "\(named) already") }
        if shows { show(e) }
        withAnimation(Theme.Motion.quick) { Self.setValue(id, value) }
        finished(named, until, back: .pick(id, old)) { Self.setValue(id, old) }
        return Outcome(said: named + Self.words(until), moved: shows)
    }

    /// Its page, with the row lit, behind voice mode's bar.
    private func show(_ e: SettingEntry) { stepAside(); SettingsDesk.shared.show(e) }

    /// Voice mode makes room for the page.
    private func stepAside() { VoiceStage.shared.shrink() }

    private func go(to p: AppPlace) {
        let r = hub.router
        switch p {
        case .home: r.home()
        case .chats: r.chats()
        case .journal: r.open(.journal)
        case .companions: r.open(.companions)
        case .create: WidgetShelf.shared.side = .pictures; r.open(.create)
        case .videos: WidgetShelf.shared.side = .videos; r.open(.create)
        case .songs: WidgetShelf.shared.side = .songs; r.open(.create)
        case .tonight: r.open(.tonight)
        case .learn: r.open(.learn)
        case .browser: r.open(.browser)
        case .files: r.open(.files)
        case .recordings: r.librarySection = .recordings; r.open(.files)
        case .quizzes: r.librarySection = .quizzes; r.open(.files)
        case .offline: r.open(.offline, in: .files)
        case .exam: r.open(.exam)
        case .changes: r.open(.changes)
        case .settings: r.open(.settings)
        case .screen: r.open(.pcScreen)
        case .loose: r.open(.looseEnds)
        case .chatPictures:
            // the open chat's, when it has one
            if let c = r.openChat, ExpertShelf.shared.chats[c] != nil { r.push(.chatPicture(c)) } else { r.open(.chatPicture(nil)) }
        }
    }

    // MARK: the open chat

    /// Also for the model's tool, which can name another chat.
    func deed(_ d: ChatDeed, _ chat: UUID) -> Outcome {
        guard let was = hub.store.conversation(chat) else { return Outcome(said: "That chat is gone", worked: false) }
        let store = hub.store
        switch d {
        case .rename(let name):
            store.update(chat, touch: false) { $0.title = String(name.prefix(80)) }
            remember("Name") { HubServices.shared.store.update(chat, touch: false) { $0.title = was.title } }
            return Outcome(said: "Named “\(name.prefix(80))”")
        case .pin, .unpin:
            store.update(chat, touch: false) { $0.pinned = d == .pin }
            remember("Pin") { HubServices.shared.store.update(chat, touch: false) { $0.pinned = was.pinned } }
            return Outcome(said: d == .pin ? "Pinned" : "Unpinned")
        case .archive:
            store.finish(chat)
            remember("Archive") { HubServices.shared.store.restore(was) }
            return Outcome(said: "Archived")
        case .delete:
            if hub.runner.activeConversation == chat { hub.runner.stop() }
            let r = hub.router, path = r.path
            if r.path.contains(.chat(chat)) { r.path.removeAll { $0 == .chat(chat) } }
            store.delete(chat)
            remember("Delete") { HubServices.shared.store.restore(was); HubServices.shared.router.path = path }
            return Outcome(said: "Deleted “\(was.title)”", moved: true)
        case .seal:
            guard Seal.fits(was) else { return Outcome(said: "This chat can’t be made private", worked: false) }
            Seal.close(chat)
            return Outcome(said: "Private")
        case .unseal:
            // only its switch does that
            guard was.sealed else { return Outcome(said: "It isn’t private") }
            stepAside()
            if hub.router.openChat != chat { hub.router.open(.chat(chat)) }
            return Outcome(said: "Turning Private off needs your tap", needsTap: true, moved: true)
        case .tone(let levels):
            guard let m = MoodDesk.model(was) else { return Outcome(said: "This model’s tone can’t be changed", worked: false) }
            store.update(chat, touch: false) { $0.mood = levels.isResting ? nil : levels }
            remember("Tone") { HubServices.shared.store.update(chat, touch: false) { $0.mood = was.mood } }
            // the first time it has to be found out what moves this model's: the sliders say how far that is
            if !MoodDesk.shared.isKnown(m) { stepAside(); MoodDesk.shared.show(chat) }
            return Outcome(said: "Tone: \(levels.name ?? "Normal")")
        }
    }

    func move(_ chat: UUID, to project: String) -> Outcome {
        guard let was = hub.store.conversation(chat) else { return Outcome(said: "That chat is gone", worked: false) }
        let all = hub.projects.projects, name = project.trimmingCharacters(in: .whitespaces)
        let none = ["", "none", "no project"].contains(name.lowercased())
        let p = none ? nil : all.first { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame } ?? hub.projects.create(name: name)
        hub.store.update(chat, touch: false) { $0.projectId = p?.id }
        remember("Project") { HubServices.shared.store.update(chat, touch: false) { $0.projectId = was.projectId } }
        return Outcome(said: p.map { "Moved to \($0.name)" } ?? "Taken out of its project")
    }

    /// The chat these words are about: in its title, or else in what was written; the newest of the best.
    /// `from`: another chat's model wants to know, and isn't told about sealed ones.
    func find(_ words: String, from: UUID? = nil) -> UUID? {
        let q = SettingsIndex.words(words)
        guard !q.isEmpty else { return nil }
        var best: (id: UUID, score: Int, at: Date)?
        for c in hub.store.conversations where !c.isBlank && (from == nil || from == c.id || Sealing.may(c.sealed, .share)) {
            let title = Set(SettingsIndex.words(c.title))
            let named = q.filter { (w: String) -> Bool in
                title.contains(w) || w.count > 3 && title.contains { (t: String) -> Bool in t.hasPrefix(w) }
            }
            var score = named.count * 3
            if score < q.count * 3 {
                let text = c.messages.prefix(40).map(\.text).joined(separator: " ").lowercased()
                score += q.filter { text.contains($0) }.count
            }
            guard score >= q.count else { continue }
            if best == nil || score > best!.score || score == best!.score && c.updatedAt > best!.at { best = (c.id, score, c.updatedAt) }
        }
        return best?.id
    }

    // MARK: taking it back

    private func remember(_ said: String, _ undo: @escaping () -> Void) {
        done.append(Done(said: said, at: Date(), undo: undo))
        if done.count > 20 { done.removeFirst() }
    }

    /// Something else that changes the app did: it can be taken back from here too.
    func did(_ said: String, undo: @escaping () -> Void) { remember(said, undo) }

    @discardableResult
    func undo() -> String? {
        guard let d = done.popLast() else { return nil }
        let was = isActing
        isActing = true
        withAnimation(Theme.Motion.quick) { d.undo() }
        isActing = was
        return d.said
    }

    private func finished(_ said: String, _ until: Lasting?, back: AppStep, _ undo: @escaping () -> Void) {
        // changed again meanwhile: the older loan would put it back too soon
        let id = back.setting
        let owed = loans.first { $0.step.setting == id }
        loans.removeAll { $0.step.setting == id }
        if let until {
            loans.append(Loan(step: owed?.step ?? back, said: said, at: until.end(from: Date())))
        }
        saveLoans()
        remember(said) { [weak self] in
            undo()
            self?.loans.removeAll { $0.step.setting == id }
            self?.saveLoans()
        }
    }

    private func saveLoans() {
        try? JSONEncoder().encode(loans).write(to: Self.loansFile, options: .atomic)
        keepTime()
    }

    /// Puts back what was only for a while and is past that; the app calls it when it comes to the front.
    func keepTime() {
        waits?.cancel()
        let now = Date(), due = loans.filter { $0.at <= now }
        if !due.isEmpty {
            loans.removeAll { $0.at <= now }
            try? JSONEncoder().encode(loans).write(to: Self.loansFile, options: .atomic)
            isActing = true
            for l in due {
                switch l.step {
                case .flip(let id, let on): SettingsDesk.shared.set(id, on)
                case .pick(let id, let v): Self.setValue(id, v)
                default: break
                }
            }
            isActing = false
            AskStage.shared.say(due.count == 1 ? "Back to how it was: \(due[0].said.components(separatedBy: ":")[0])" : "\(due.count) settings are back to how they were")
        }
        guard let next = loans.map(\.at).min() else { return }
        waits = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, next.timeIntervalSinceNow + 0.5)))
            if !Task.isCancelled { self?.keepTime() }
        }
    }

    private static func words(_ l: Lasting?) -> String {
        switch l {
        case nil: ""
        case .today: " for today"
        case .morning: " until the morning"
        case .minutes(let m): m % 60 == 0 ? (m == 60 ? " for an hour" : " for \(m / 60) hours") : " for \(m) minutes"
        }
    }

    // MARK: watch this

    func watch() {
        seen = []
        withAnimation(Theme.Motion.pane) { isWatching = true }
        stepAside()
        Feel.send()
    }

    /// Something was done by hand. Everything that can be shown calls this.
    func noticed(_ step: AppStep) {
        guard isWatching, !isActing else { return }
        withAnimation(Theme.Motion.quick) { seen.append(step) }
    }

    func stopWatching() {
        let steps = OwnCommand.tidy(seen)
        withAnimation(Theme.Motion.pane) { isWatching = false }
        seen = []
        if steps.isEmpty { AskStage.shared.say("Nothing to remember") } else { naming = steps }
    }

    func keep(_ steps: [AppStep], as name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        commands.removeAll { $0.name.localizedCaseInsensitiveCompare(n) == .orderedSame }
        commands.append(OwnCommand(name: n, steps: steps))
        saveCommands()
        AskStage.shared.say("“\(n)” saved")
    }

    func forget(_ c: OwnCommand) {
        commands.removeAll { $0.id == c.id }
        saveCommands()
    }

    private func saveCommands() { try? JSONEncoder().encode(commands).write(to: Self.commandsFile, options: .atomic) }

    @discardableResult
    func play(_ c: OwnCommand, chat: UUID? = nil) -> Outcome {
        var moved = false
        for s in c.steps {
            if case .own = s { continue }
            let o = run(s, chat: chat)
            moved = moved || o.moved
            if o.needsTap { return o }
        }
        return Outcome(said: c.name, moved: moved)
    }

    /// A step in words, for the list of commands.
    func line(_ s: AppStep) -> String {
        switch s {
        case .open(let p): "Open \(p.name)"
        case .show(let id): "Open \(name(id))"
        case .flip(let id, let on): "\(name(id)) \(on ? "on" : "off")"
        case .pick(let id, let v): "\(name(id)): \(Self.choices[id]?.first { $0.id == v }?.names[0] ?? v)"
        case .nudge(let id, let by): "\(name(id)) \(by > 0 ? "up" : "down")"
        case .model(let k): models.first { Self.key($0.ref) == k }?.names.last ?? "Another model"
        case .newChat: "New chat"
        case .find(let w): "Chat about \(w)"
        case .voice: "Voice mode"
        case .page(let id): "Open \(ProfileShelf.shared.current?.title(of: id) ?? id)"
        case .wear(let id): ProfileShelf.shared.profile(UUID(uuidString: id))?.name ?? "Standard look"
        default: ""
        }
    }

    // MARK: what things are

    private func entry(_ id: String) -> SettingEntry? { SettingsDesk.shared.entries.first { $0.id == id } }
    private func name(_ id: String) -> String { entry(id)?.name ?? id }

    static func key(_ r: ModelRef) -> String { "\(r.providerId.uuidString)/\(r.model)" }

    /// Models that can be switched to by name: those on the phone, and the ones shown in the cloud accounts.
    var models: [(ref: ModelRef, names: [String])] {
        let p = hub.providers
        return p.providers.filter(\.enabled).flatMap { a in
            (a.isCloud && !a.favoriteModels.isEmpty ? a.favoriteModels : p.models(for: a)).map { m in
                let ref = ModelRef(providerId: a.id, model: m), label = a.kind == .appleIntelligence ? "Apple Intelligence" : m
                return (ref, [label, "\(a.name) \(label)", ModelTitle.short(label)])
            }
        }
    }

    /// The settings with choices that can be made from here, smallest first.
    static let choices: [String: [AppSpeech.Choice]] = [
        "look.scheme": Appearance.Scheme.allCases.map { .init($0.rawValue, [$0.name] + ($0 == .system ? ["auto", "system"] : [])) },
        "look.colour": Appearance.GlowColour.allCases.map { .init($0.rawValue, [$0.name] + ($0 == .ice ? ["blue"] : [])) },
        "look.size": [Appearance.TextSize.small, .large, .larger, .largest].map { .init($0.rawValue, [$0.name, $0.short]) },
        "look.font": Appearance.FontStyle.allCases.map { .init($0.rawValue, [$0.name]) },
        "look.messages": Appearance.MessageStyle.allCases.map { .init($0.rawValue, [$0.name]) },
        "model.thinking": Thinking.allCases.map { .init($0.rawValue, [$0 == .medium ? "Medium" : $0.name] + ($0 == .auto ? ["automatic"] : [])) },
        "tools.search": SearchBackend.allCases.map { .init($0.rawValue, [$0.title]) },
    ]

    static func value(_ id: String) -> String? {
        let look = Appearance.shared
        switch id {
        case "look.scheme": return look.scheme.rawValue
        case "look.colour": return look.glowColour.rawValue
        case "look.size": return look.textSize == .system ? Appearance.TextSize.large.rawValue : look.textSize.rawValue
        case "look.font": return look.font.rawValue
        case "look.messages": return look.messageStyle.rawValue
        case "model.thinking": return Thinking.now.rawValue
        case "tools.search": return UserDefaults.standard.string(forKey: "hub.searchBackend") ?? SearchBackend.duckduckgo.rawValue
        default: return nil
        }
    }

    static func setValue(_ id: String, _ v: String) {
        let look = Appearance.shared
        switch id {
        case "look.scheme": if let x = Appearance.Scheme(rawValue: v) { look.scheme = x }
        case "look.colour": if let x = Appearance.GlowColour(rawValue: v) { look.glowColour = x; AppIcon.match(x) }
        case "look.size": if let x = Appearance.TextSize(rawValue: v) { look.textSize = x }
        case "look.font": if let x = Appearance.FontStyle(rawValue: v) { look.font = x }
        case "look.messages": if let x = Appearance.MessageStyle(rawValue: v) { look.messageStyle = x }
        case "model.thinking": if let x = Thinking(rawValue: v) { Thinking.now = x }
        case "tools.search": UserDefaults.standard.set(v, forKey: "hub.searchBackend")
        default: break
        }
    }
}

extension AppStep {
    /// The setting it changes.
    var setting: String? {
        switch self {
        case .flip(let id, _), .pick(let id, _), .nudge(let id, _), .show(let id): id
        default: nil
        }
    }
}

extension AppPage {
    /// The place it is, when it has a name of its own.
    @MainActor var place: AppPlace? {
        switch self {
        case .journal: .journal
        case .companions: .companions
        case .create:
            switch WidgetShelf.shared.side {
            case .videos: .videos
            case .songs: .songs
            case .pictures, .widgets: .create
            }
        case .tonight: .tonight
        case .learn, .learnAbout: .learn
        case .browser: .browser
        case .files: .files
        case .offline: .offline
        case .exam: .exam
        case .changes: .changes
        case .settings: .settings
        case .pcScreen: .screen
        case .looseEnds: .loose
        case .chatPicture: .chatPictures
        default: nil
        }
    }
}
