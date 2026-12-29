/*
 * WidgetShelf.swift — the user's widgets, inside the app: the list, what they show, every
 * change to them (by the model, by a chip, by a tick) with undo, and the app's own numbers
 * for them. Saved through WidgetStorage, where the widget extension reads them.
 */

import EventKit
import Foundation
import HubKit
import Observation
import UIKit
import WidgetKit

/// What Create shows.
enum CreateSide: String, CaseIterable {
    case pictures, videos, songs, widgets
    var name: String { rawValue.capitalized }
}

@MainActor
@Observable
final class WidgetShelf {
    static let shared = WidgetShelf()

    /// every widget; one with nothing in it yet is waiting for its first message
    private(set) var docs: [WidgetDoc]
    /// what the live parts of them show
    private(set) var values: [String: WidgetValue] = [:]
    /// what Create shows; it's still there the next time
    var side: CreateSide = UIDemo.isOn ? .pictures : CreateSide(rawValue: UserDefaults.standard.string(forKey: "create.side") ?? "") ?? .pictures {
        didSet {
            guard side != oldValue else { return }
            if !UIDemo.isOn { UserDefaults.standard.set(side.rawValue, forKey: "create.side") }
            // the page coming in fills the ask box; what only one of them uses goes
            let ask = AskStage.shared.model(for: .create)
            ask.attachments = []
            ask.placeholder = nil
            ask.onVoice = nil
        }
    }
    var showsWidgets: Bool {
        get { side == .widgets }
        set { side = newValue ? .widgets : .pictures }
    }
    /// a chat that opens in voice mode
    @ObservationIgnored var talks: UUID?

    private var past: [UUID: [WidgetDoc]]
    /// the widget a chat last worked on
    @ObservationIgnored private var lastIn: [UUID: UUID] = [:]
    @ObservationIgnored private var started = false
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    private static let historyFile = HubPaths.root.appendingPathComponent("widget-history.json")

    private init() {
        docs = UIDemo.isOn ? WidgetStarters.all : WidgetStorage.saved() ?? WidgetStarters.all
        past = UIDemo.isOn ? [:] : (try? Data(contentsOf: Self.historyFile)).flatMap { try? JSONDecoder().decode([UUID: [WidgetDoc]].self, from: $0) } ?? [:]
    }

    private var store: ConversationStore { HubServices.shared.store }

    /// Once, when the app's window opens.
    func start() {
        guard !started, !UIDemo.isOn else { return }
        started = true
        // new ones that never got anything in them, once their chat is gone
        docs.removeAll { d in d.items.isEmpty && !store.conversations.contains { $0.widgetId == d.id && !$0.isBlank } }
        save()
        Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .widgetTicked) {
                self?.reload()
                self?.redraw()
            }
        }
        refresh()
        watch()
    }

    // MARK: reading

    /// The ones to show, newest first.
    var shown: [WidgetDoc] { WidgetStorage.sorted(docs) }

    func doc(_ id: UUID?) -> WidgetDoc? { id.flatMap { id in docs.first { $0.id == id } } }

    func name(_ id: UUID) -> String { doc(id).flatMap { $0.name.isEmpty ? nil : $0.name } ?? "Widget" }

    /// What was ticked on the Home Screen meanwhile.
    func reload() {
        guard !UIDemo.isOn, let saved = WidgetStorage.saved() else { return }
        if saved != docs { docs = saved }
        refresh()
    }

    /// Fetches what the widgets show: the calendar, the weather, pages.
    func refresh(maxAge: TimeInterval = 20 * 60) {
        guard !UIDemo.isOn else { return }
        let docs = docs
        refreshing?.cancel()
        refreshing = Task { [weak self] in
            let new = await WidgetRefresh.values(for: docs, maxAge: maxAge)
            guard let self, !Task.isCancelled else { return }
            let all = new.merging(self.feed()) { _, app in app }
            if all != self.values { self.values = all }
        }
    }

    // MARK: changing

    private func save() {
        guard !UIDemo.isOn else { return }
        WidgetStorage.save(WidgetFile(docs: docs), .widgets)
        try? JSONEncoder().encode(past).write(to: Self.historyFile, options: .atomic)
        redraw()
    }

    /// iOS draws them again.
    private func redraw() { WidgetCenter.shared.reloadTimelines(ofKind: "hub.widget") }

    /// One change, as `widget_edit` describes it.
    @discardableResult
    func edit(_ args: JSONValue, _ id: UUID) -> WidgetEditor.Outcome? {
        reload()
        guard let k = docs.firstIndex(where: { $0.id == id }) else { return nil }
        if WidgetEditor.action(args) == .undo { return undo(id) }
        var o = WidgetEditor.apply(args, to: docs[k])
        guard o.changed else { return o }
        if o.doc.name.isEmpty { o.doc.name = o.doc.plainName }
        if !docs[k].items.isEmpty { past[id] = Array((past[id] ?? []).suffix(19)) + [docs[k]] }
        put(o.doc, at: k)
        return o
    }

    func canUndo(_ id: UUID) -> Bool { past[id]?.isEmpty == false }

    @discardableResult
    func undo(_ id: UUID) -> WidgetEditor.Outcome? {
        guard let k = docs.firstIndex(where: { $0.id == id }) else { return nil }
        guard var was = past[id]?.popLast() else { return WidgetEditor.Outcome(doc: docs[k], changed: false, problems: ["There’s nothing to undo."]) }
        was.changed = Date()
        put(was, at: k)
        return WidgetEditor.Outcome(doc: was, changed: true)
    }

    private func put(_ d: WidgetDoc, at k: Int) {
        docs[k] = d
        for c in store.conversations where c.widgetId == d.id && c.title != d.name { store.update(c.id, touch: false) { $0.title = d.name } }
        if !UIDemo.isOn { send(feed()) }   // a part of the app that just came into use
        save()
        refresh()
    }

    func delete(_ id: UUID) {
        docs.removeAll { $0.id == id }
        past[id] = nil
        save()
    }

    // MARK: chats

    /// A new widget with nothing in it.
    func create() -> UUID {
        reload()
        let d = WidgetDoc(name: "")
        docs.append(d)
        save()
        return d.id
    }

    /// The chat a widget is changed in.
    func chat(for id: UUID) -> UUID {
        if let c = store.conversations.filter({ $0.widgetId == id }).max(by: { $0.updatedAt < $1.updatedAt }) { return c.id }
        let chat = store.create(model: HubServices.shared.providers.resolvedDefault(), toolsEnabled: true)
        let title = name(id)
        store.update(chat, touch: false) { $0.widgetId = id; $0.title = title }
        return chat
    }

    /// Which widget a call in a chat is about: the chat's own, the one named, the one it
    /// worked on last. nil: a new one.
    func target(_ name: String?, in chat: UUID) -> UUID? {
        if let own = doc(store.conversation(chat)?.widgetId) { return own.id }
        if let n = name?.lowercased(), !n.isEmpty {
            return (shown.first { $0.name.lowercased() == n } ?? shown.first { $0.name.lowercased().contains(n) || n.contains($0.name.lowercased()) })?.id
        }
        return doc(lastIn[chat])?.id
    }
    func worked(on id: UUID, in chat: UUID) { lastIn[chat] = id }

    /// Asks iOS for what a widget shows, the first time. Returns what to say when it's off.
    func askAccess(for d: WidgetDoc) async -> String? {
        guard !UIDemo.isOn else { return nil }
        do {
            if d.allItems.contains(where: { $0.kind == .event }) { try await PersonalData.calendarAccess() }
            if d.allItems.contains(where: { $0.kind == .reminders }) { try await PersonalData.remindersAccess() }
        } catch { return error.localizedDescription }
        refresh()
        redraw()
        return nil
    }

    /// The biggest size it's on the Home Screen in; nil when it isn't there.
    func placed(_ id: UUID) async -> WidgetSize? {
        guard let all = try? await WidgetCenter.shared.currentConfigurations() else { return nil }
        let newest = shown.first?.id
        let sizes: [WidgetSize] = all.compactMap { w in
            guard w.kind == "hub.widget" else { return nil }
            let picked = w.widgetConfigurationIntent(of: PickWidgetIntent.self)?.widget.flatMap { UUID(uuidString: $0.id) }
            guard (picked ?? newest) == id else { return nil }
            switch w.family {
            case .systemSmall: return .small
            case .systemMedium: return .medium
            case .systemLarge: return .large
            default: return nil
            }
        }
        return WidgetSize.allCases.last { sizes.contains($0) }
    }

    // MARK: what the app itself has to show

    /// The app's own numbers, for the parts that are in use.
    private func feed() -> [String: WidgetValue] {
        var out: [String: WidgetValue] = [:]
        for i in docs.flatMap(\.allItems) where !i.isLive {
            if let key = i.source, out[key] == nil { out[key] = value(i) }
        }
        return out
    }

    private func value(_ i: WidgetItem) -> WidgetValue? {
        switch i.kind {
        case .resume: return resume()
        case .spending:
            let l = SpendLedger.shared
            return WidgetValue(text: SpendLedger.money(l.monthTotal()), title: Date().formatted(.dateTime.month(.wide)),
                               detail: l.monthlyBudget.map { "\(SpendLedger.money($0)) limit" })
        case .download: return download()
        case .report: return report()
        case .pc: return pc()
        case .next: return next()
        case .journal: return journal()
        case .companion: return companion(i.name)
        case .routine:
            let all = RoutineStore.shared.routines, n = (i.name ?? "").lowercased()
            let named = all.first { $0.name.lowercased() == n } ?? all.first { $0.name.lowercased().contains(n) }
            guard let r = n.isEmpty ? all.first : named else { return nil }
            let next = r.enabled ? r.nextDue(after: Date()) : nil
            let said = r.lastResult?.split(separator: "\n").first.map { String($0.prefix(80)) }
            return WidgetValue(text: next?.formatted(date: .omitted, time: .shortened) ?? (r.enabled ? r.start?.short : nil) ?? "Off", title: r.name, detail: said,
                               open: r.conversationId.map { WidgetLink.chat($0).url.absoluteString })
        default: return nil
        }
    }

    private static func link(_ t: Resume.Target) -> String {
        switch t {
        case .chat(let c): return WidgetLink.chat(c).url.absoluteString
        case .tonight, .style, .research, .exam: return "tonight"
        case .learn: return "learn"
        }
    }

    /// Chats that want something, then what was left halfway. Words, no numbers: iOS decides when
    /// a widget is drawn again.
    private func next() -> WidgetValue {
        let runner = HubServices.shared.runner, now = ChatsNow(runner), time = Date()
        var rows: [WidgetRow] = now.waiting(store.conversations, at: time).prefix(4).map { c, e in
            let link = WidgetLink.chat(c.id).url.absoluteString, symbol = Inbox.symbol(for: c.title)
            if e.standing == .asking, let call = runner.approvalRequest, let ask = NoticeDesk.asking, ask.chat == c.id {
                // what it would do is said in full before there's a button; else the chat shows it
                let n = ApprovalNotice(chat: c.title, status: runner.tools.statusText(for: call), arguments: call.argumentsJSON, room: 60)
                return WidgetRow(id: ask.id, text: n.question, detail: n.verb == nil || n.body.isEmpty ? c.title : n.body, symbol: symbol, open: link, button: n.verb)
            }
            return WidgetRow(id: c.id.uuidString, text: c.shownTitle, detail: now.line(c, at: time) ?? (c.isDark ? AfterDark.banner : Inbox.plain(String(c.lastWords.prefix(300)))), symbol: symbol, open: link)
        }
        if rows.count < 2, let l = Resume.line(store) {
            let open = Self.link(l.opens)
            let note = l.progress == nil ? l.note : l.note.flatMap { n in n.contains(",") ? n.components(separatedBy: ",").first : nil }
            if !rows.contains(where: { $0.open == open }) { rows.append(WidgetRow(id: "resume", text: l.text, detail: note, symbol: l.symbol, open: open)) }
        }
        return WidgetValue(rows: rows)
    }

    /// How many entries, and which days: never what's in them. Nothing at all once it's behind Face ID.
    private func journal() -> WidgetValue? {
        guard JournalStore.isKept else { return WidgetValue(title: "Write today") }
        let j = JournalStore.shared
        guard j.isOpen else {   // the phone is locked
            return sent?["journal"] ?? WidgetStorage.load([String: WidgetValue].self, .feed)?["journal"]
        }
        guard !j.settings.locked else { return WidgetValue(title: "Write today") }
        let today = JournalCounts.day(Date())
        return WidgetValue(text: "\(j.counts.entries)", title: j.days[today] == nil ? "Write today" : "Written today", values: DaySquares.levels(j.days), fetched: today)
    }

    /// Their last picture: a companion's by name, or whoever wrote last.
    private func companion(_ name: String?) -> WidgetValue? {
        let all = CompanionStore.shared.shown, n = (name ?? "").lowercased()
        let wrote = { (c: Companion) in self.store.chat(with: c.id)?.updatedAt ?? c.created }
        guard let c = n.isEmpty ? all.max(by: { wrote($0) < wrote($1) }) : all.first(where: { $0.name.lowercased() == n }) else { return nil }
        let chat = store.chat(with: c.id)
        let sent = chat?.messages.last { m in m.role == .assistant && m.attachments.contains { $0.kind == .image } }
        let file = sent?.attachments.last { $0.kind == .image }.map { AttachmentStore.url($0) } ?? c.face.map { CompanionStore.file(face: $0) }
        return WidgetValue(title: c.name, detail: sent.map { Inbox.when($0.createdAt) }, image: file.flatMap(small),
                           open: chat.map { WidgetLink.chat($0.id).url.absoluteString } ?? "companions")
    }

    /// Small enough that all the widgets' values still go through the keychain.
    private func small(_ file: URL) -> Data? {
        if let s = picture, s.file == file { return s.data }
        guard let d = SmallPicture.jpeg(file, side: 420) else { return nil }
        picture = (file, d)
        return d
    }
    @ObservationIgnored private var picture: (file: URL, data: Data)?

    private func resume() -> WidgetValue? {
        if let l = Resume.line(store) { return WidgetValue(title: l.text, detail: l.note, open: Self.link(l.opens)) }
        guard let c = store.conversations.filter({ !$0.messages.isEmpty && $0.widgetId == nil && !$0.isPictureStudio }).max(by: { $0.updatedAt < $1.updatedAt }) else { return nil }
        return WidgetValue(title: c.title, open: WidgetLink.chat(c.id).url.absoluteString)
    }

    private func download() -> WidgetValue {
        let m = DownloadManager.shared
        guard let d = m.activeDownload, d.status != .complete, m.totalBytes > 0 else {
            return WidgetValue(text: "\(HubServices.shared.providers.localModels.count)", title: "On your phone")
        }
        let gb = { (b: UInt64) in String(format: "%.1f", Double(b) / 1_000_000_000) }
        let p = (m.overallProgress * 100).rounded() / 100
        return WidgetValue(text: "\(Int(p * 100))%", title: m.activeName.map { ModelTitle.short($0) } ?? "Download",
                           detail: d.status == .paused ? "Paused" : d.status == .failed ? "Stopped" : "\(gb(m.bytesDownloaded)) of \(gb(m.totalBytes)) GB",
                           dot: d.status == .failed ? "red" : nil, fraction: p)
    }

    private func report() -> WidgetValue? {
        let center = ResearchCenter.shared
        if center.isRunning, let r = center.run {
            return WidgetValue(text: "\(Int(r.progress * 100))%", title: r.job.question, dot: "blue", open: WidgetLink.chat(r.chat).url.absoluteString)
        }
        for c in store.conversations.sorted(by: { $0.updatedAt > $1.updatedAt }).prefix(60) {
            guard let m = c.messages.last(where: { $0.research != nil }), let run = m.research.flatMap({ ResearchFiles.report($0) }) else { continue }
            let today = Calendar.current.isDateInToday(m.createdAt)
            let n = run.job.sources.count
            return WidgetValue(text: today ? "Ready at \(m.createdAt.formatted(date: .omitted, time: .shortened))" : Inbox.when(m.createdAt),
                               title: run.job.question, detail: n > 0 ? "\(n) source\(n == 1 ? "" : "s")" : nil, dot: "green",
                               open: WidgetLink.chat(c.id).url.absoluteString)
        }
        return nil
    }

    private func pc() -> WidgetValue {
        guard let j = PCJobStore.shared.jobs.max(by: { $0.started < $1.started }) else { return WidgetValue(text: "–", title: "Your PC") }
        let min = max(1, Int((j.finished ?? Date()).timeIntervalSince(j.started) / 60))
        if j.running { return WidgetValue(text: "\(min)", suffix: "min", title: j.agent.name, detail: j.hostName, dot: "blue") }
        let ok = j.exitCode == 0
        return WidgetValue(text: ok ? "Done" : "Failed", title: j.agent.name, detail: "\(j.hostName), \(min) min", dot: ok ? "green" : "red")
    }

    /// Follows them while the app runs: worked out again a few seconds after one changes.
    private func watch() {
        let now = withObservationTracking { feed() } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(5))
                self?.watch()
            }
        }
        send(now)
    }

    @ObservationIgnored private var sent: [String: WidgetValue]?
    private func send(_ f: [String: WidgetValue]) {
        guard f != sent else { return }
        sent = f
        WidgetStorage.save(f, .feed)
        for (k, v) in f where values[k] != v { values[k] = v }
        redraw()
    }

    /// The app is leaving the screen: what the widgets show from it is up to date.
    func leave() {
        guard started else { return }
        send(feed())
    }

    /// iOS started the app for a button on a widget that had nothing to do any more.
    func correct() {
        guard !UIDemo.isOn else { return }
        send(feed())
    }

    // MARK: screenshots

    func demo(_ docs: [WidgetDoc], _ values: [String: WidgetValue]) {
        guard UIDemo.isOn else { return }
        self.docs = docs
        self.values = values
        for d in docs.prefix(1) { past[d.id] = [d] }
        showsWidgets = true
    }
}

// MARK: - links

/// A tap on a widget, or on a part of one.
@MainActor
enum WidgetLinks {
    /// false when it isn't one of ours
    static func handle(_ url: URL) -> Bool {
        guard let link = WidgetLink(url) else { return false }
        let shelf = WidgetShelf.shared, s = HubServices.shared, r = s.router
        switch link {
        case .widget(let id):
            shelf.reload()
            if shelf.doc(id) != nil { show(.chat(shelf.chat(for: id)), r) } else { shelf.showsWidgets = true; show(.create, r) }
        case .chat(let id):
            guard let c = s.store.conversation(id) else { r.chats(); break }
            // the search it came from may still be on screen
            if case .answer(let a) = r.path.last, r.answers[a]?.chat == id { break }
            show(c.companionId.map { AppPage.companion($0) } ?? .chat(id), r)
        case .web(let u):
            BrowserModel.shared.open(u.absoluteString)
            show(.browser, r)
        case .allow(let what): allow(what)
        case .page(let p):
            switch p {
            case "here": break   // the app as it was left
            case "voice": r.pending = .voice
            case "camera":
                r.newChat()
                AskStage.shared.camera = true
            case "journal": show(.journal, r)
            case "journalwrite": r.open(.journalWrite(JournalStore.shared.page()), in: .journal)
            case "companions": show(.companions, r)
            case "spending": r.open(.setting(.spending), in: .settings)
            case "models": r.open(.setting(.models), in: .settings)
            case "tonight": show(.tonight, r)
            case "learn": show(.learn, r)
            case "create": shelf.showsWidgets = false; show(.create, r)
            case "files": show(.files, r)
            case "chats": r.chats()
            case "browser": show(.browser, r)
            case "settings": show(.settings, r)
            default: r.newChat()
            }
        }
        return true
    }

    private static func show(_ page: AppPage, _ r: AppRouter) {
        if r.path.last != page { r.open(page) }
    }

    private static func allow(_ what: String) {
        let type: EKEntityType = what == "reminders" ? .reminder : .event
        if [.denied, .restricted, .writeOnly].contains(EKEventStore.authorizationStatus(for: type)) {   // iOS asks only once
            if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
            return
        }
        Task { _ = await WidgetShelf.shared.askAccess(for: WidgetDoc(name: "", items: [WidgetItem(type == .event ? .event : .reminders)])) }
    }
}
