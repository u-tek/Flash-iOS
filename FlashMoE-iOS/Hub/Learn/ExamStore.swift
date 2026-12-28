/*
 * ExamStore.swift — the exam for models: the questions, taken from the user's own chats, the
 * exams there have been, and the asking. A question from a private chat only goes to a model on
 * this phone or on the user's own computer. Nothing here starts by itself: an exam runs once its
 * owner says so, now or with the night's work (Tonight), and what it costs is said before that.
 * HubKit/Exam.swift chooses the questions, mixes the sides and counts.
 */

import Foundation
import HubKit
import Observation
import UIKit
import UserNotifications

@MainActor @Observable
final class ExamStore {
    static let shared = ExamStore()

    private(set) var book = ExamBook() { didSet { save() } }
    /// What the next exam is about: the model that takes it, and the one it's put next to.
    var new: ModelRef?
    var old: ModelRef?
    /// The questions are being looked for in the chats.
    private(set) var isPicking = false

    private var hub: HubServices { .shared }
    private static var file: URL { HubPaths.root.appendingPathComponent("exam.json") }

    private init() {
        guard !UIDemo.isOn, let d = try? Data(contentsOf: Self.file) else { return }
        do { book = try JSONDecoder().decode(ExamBook.self, from: d) }
        catch {
            DiagnosticsCenter.shared.recordError("Exam", "Couldn't read the exams: \(error.localizedDescription)")
            HubPaths.putAside(Self.file)
        }
    }

    private func save() {
        guard !UIDemo.isOn else { return }
        do { try JSONEncoder().encode(book).write(to: Self.file, options: .atomic) }
        catch { DiagnosticsCenter.shared.recordError("Exam", "Couldn't save the exams: \(error.localizedDescription)") }
    }

    // MARK: which models

    static func key(_ ref: ModelRef) -> String { "\(ref.providerId.uuidString)/\(ref.model)" }
    static func ref(_ key: String) -> ModelRef? {
        guard let slash = key.firstIndex(of: "/"), let id = UUID(uuidString: String(key[..<slash])) else { return nil }
        return ModelRef(providerId: id, model: String(key[key.index(after: slash)...]))
    }

    func name(_ ref: ModelRef) -> String { ModelTitle.short(hub.providers.label(ref)) }
    func round(_ id: UUID) -> ExamRound? { book.round(id) }
    func round(of ref: ModelRef?) -> ExamRound? { ref.flatMap { r in book.round(of: Self.key(r)) } }

    /// A model in the Models page, once it's on this phone.
    func ref(of item: ModelItem) -> ModelRef? {
        if let m = item.local { return ModelRef(providerId: ProviderStore.onDeviceId, model: m.name) }
        return item.isHere ? hub.providers.appleModel : nil
    }
    /// "Won 7 of 12", once it's done.
    func won(_ ref: ModelRef?) -> String? { round(of: ref)?.result.map { "Won \($0)" } }

    /// The one it's put next to, unless another was picked.
    var favourite: ModelRef? { hub.providers.resolvedDefault() }
    var against: ModelRef? {
        let ref = old ?? favourite
        return ref == new ? nil : ref
    }

    /// The newest model on this phone that hasn't taken it.
    var untried: ModelRef? {
        let mine = hub.providers.localModels.filter { $0.fit.runs }.filter { m in
            let r = ModelRef(providerId: ProviderStore.onDeviceId, model: m.name)
            return r != favourite && round(of: r) == nil
        }
        func came(_ m: LocalModel) -> Date { (try? FileManager.default.attributesOfItem(atPath: m.path))?[.creationDate] as? Date ?? .distantPast }
        return mine.max { came($0) < came($1) }.map { ModelRef(providerId: ProviderStore.onDeviceId, model: $0.name) }
    }

    /// Opens the exam with a model already chosen for it.
    func examine(_ ref: ModelRef) {
        new = ref
        if old == ref { old = nil }
        if hub.router.path.last != .exam { hub.router.push(.exam) }
    }
    /// From a model's row: its exam, or a new one.
    func open(_ ref: ModelRef) {
        if let r = round(of: ref) { hub.router.push(.examRound(r.id)) } else { examine(ref) }
    }

    // MARK: the questions

    /// The free places are filled from the chats. Who and what is named in them is looked at off the main thread.
    func pick() async {
        guard !isPicking, !UIDemo.isOn else { return }
        isPicking = true
        defer { isPicking = false }
        let all = hub.store.conversations.compactMap { asked($0) }.filter { Exam.fits($0) }.sorted { $0.at > $1.at }.prefix(300)
        let looked = await Task.detached(priority: .userInitiated) { all.map { Self.look($0) } }.value
        book.fill(from: looked)
    }

    /// The first thing asked in a chat. Nil: it isn't a chat about something.
    private func asked(_ c: Conversation) -> Exam.Asked? {
        guard c.companionId == nil, c.widgetId == nil, c.profileId == nil, c.projectId == nil, !c.isPictureStudio, !c.isDark,
              let i = c.messages.firstIndex(where: { $0.role == .user }) else { return nil }
        let first = c.messages[i], after = c.messages[(i + 1)...].prefix { $0.role != .user }
        let replies = after.filter { $0.role == .assistant }
        let looked = after.contains { !$0.toolCalls.isEmpty || !$0.toolResults.isEmpty || $0.research != nil || $0.text.contains("](http") }
        return Exam.Asked(chat: c.id, text: Touched.shown(first.text), at: first.createdAt, hasFiles: !first.attachments.isEmpty, usedTools: looked,
                          wasAnswered: replies.contains { !$0.saysNothing }, stays: AppPage.chat(c.id).staysHere || c.wentOut == false)
    }

    /// Someone's number or address isn't asked at all, and what names a person stays at home.
    nonisolated private static func look(_ a: Exam.Asked) -> Exam.Asked {
        var a = a
        let found = ShieldDetector.spans(in: a.text, kinds: ShieldKind.defaults)
        if found.contains(where: { $0.kind != .name }) { a.isPersonal = true }
        if !found.isEmpty { a.stays = true }
        return a
    }

    func change(_ id: UUID, to text: String) { book.change(id, to: text, stays: Self.names(text)) }
    func remove(_ id: UUID) { book.remove(id) }
    /// One the user writes for it.
    func add(_ text: String) { book.add(text, stays: Self.names(text)) }
    /// Someone, or a number or an address of theirs.
    private static func names(_ text: String) -> Bool { !ShieldDetector.spans(in: text, kinds: ShieldKind.defaults).isEmpty }

    /// Its chat was sealed: the question asked there stays from now on.
    func keepHere(from chat: UUID) {
        guard book.questions.contains(where: { $0.chat == chat }) || book.rounds.contains(where: { $0.pairs.contains { $0.question.chat == chat } }) else { return }
        book.keepHere(from: chat) { key in Self.ref(key).map { !JournalMind.isPrivate($0) } ?? true }
    }

    // MARK: what it takes

    /// How many questions a model still has to answer.
    private struct Share { var ref: ModelRef; var count: Int }

    private func isPrivate(_ ref: ModelRef?) -> Bool { ref.map { JournalMind.isPrivate($0) } ?? true }
    /// Questions leave the phone for it.
    var leaves: Bool { !isPrivate(new) || !isPrivate(against) }
    /// What would be asked of both.
    var asks: [ExamQuestion] { book.asks(leaves: leaves) }

    /// What still has to be answered, and by whom: the one it's put next to first.
    private func left(_ r: ExamRound) -> [Share] {
        var all: [Share] = []
        if let ref = Self.ref(r.old) { all.append(Share(ref: ref, count: r.open(.old).count)) }
        if let ref = Self.ref(r.new) { all.append(Share(ref: ref, count: r.open(.new).count)) }
        return all.filter { $0.count > 0 }
    }
    /// The same for the exam that's being set up.
    private var ahead: [Share] {
        guard let new, let against else { return [] }
        let all = asks, key = Self.key(against)
        let known = all.filter { q in book.answer(of: key, to: q.id) != nil }.count
        return [Share(ref: against, count: all.count - known), Share(ref: new, count: all.count)].filter { $0.count > 0 }
    }

    /// Where the questions go and about what that costs. Nil: they stay with the user.
    private func plan(_ work: [Share]) -> SendPlan? {
        let p = hub.providers
        var names: [String] = []
        var cost: Double? = 0
        for w in work {
            guard case .cloud(let who) = WhereItGoes.place(of: w.ref, p) else { continue }
            if !names.contains(who) { names.append(who) }
            if let c = cost, let one = WhereItGoes.about(w.ref, p) { cost = c + one * Double(w.count) } else { cost = nil }
        }
        return names.isEmpty ? nil : SendPlan(place: .cloud(names.joined(separator: " and ")), cost: cost)
    }
    var plan: SendPlan? { plan(ahead) }
    func plan(_ r: ExamRound) -> SendPlan? { plan(left(r)) }

    /// Seconds, about. Nil: a model for it isn't there.
    private func seconds(_ work: [Share]) -> Double? {
        var all = 0.0
        for w in work {
            guard let speed = writes(w.ref) else { return nil }
            all += Exam.seconds(w.count, writes: speed)
        }
        return all
    }
    /// Tokens a second; a guess where nobody has measured.
    private func writes(_ ref: ModelRef) -> Double? {
        if ref.providerId == ProviderStore.onDeviceId {
            guard let m = hub.providers.localModels.first(where: { $0.name == ref.model }) else { return nil }
            return ModelSpeeds.measured(m.speedKey) ?? ModelFit.tokensPerSecond(m.spec, on: DeviceProfile.current) ?? 10
        }
        guard hub.providers.provider(ref.providerId) != nil else { return nil }
        if PCLink.shared.runs(ref) { return PCLink.shared.pc?.speed ?? 40 }
        return ref.providerId == ProviderStore.appleId ? 25 : 70
    }
    func isThere(_ ref: ModelRef) -> Bool { writes(ref) != nil }
    var seconds: Double? { seconds(ahead) }
    func seconds(_ id: UUID) -> Double? { round(id).flatMap { seconds(left($0)) } }
    /// A model on this phone has something to answer: that can wait for the night.
    var isWork: Bool { ahead.contains { isHere($0.ref) } }
    func isWork(_ r: ExamRound) -> Bool { left(r).contains { isHere($0.ref) } }
    private func isHere(_ ref: ModelRef) -> Bool { ref.providerId == ProviderStore.onDeviceId || ref.providerId == ProviderStore.appleId }

    // MARK: taking it

    /// Its page is there at once, and the answers come now or tonight.
    func begin(now: Bool) {
        guard let new, let against, new != against, asks.count >= Exam.least else { return }
        if let was = round(of: new) {
            // it's being answered right now
            if let id = Tonight.shared.current, id == Tonight.shared.job(exam: was.id)?.id { hub.router.push(.examRound(was.id)); return }
            Tonight.shared.drop(exam: was.id)
        }
        var r = SystemRandomNumberGenerator()
        guard let round = book.begin(new: Self.key(new), newName: name(new), old: Self.key(against), oldName: name(against), leaves: leaves, using: &r) else { return }
        DiagnosticsCenter.shared.log("exam: \(round.pairs.count) questions, \(round.answers) answered before")
        hub.router.push(.examRound(round.id))
        self.new = nil
        self.old = nil
        Tonight.shared.examine(round.id, now: now)
    }

    /// The next thing to ask in an exam, and of whom.
    struct Ask { let who: ExamRound.Who; let question: ExamQuestion; let ref: ModelRef; let name: String; let number: Int; let count: Int }
    func next(_ id: UUID) throws -> Ask? {
        guard let r = round(id) else { throw ProviderError("This exam was deleted.") }
        for (who, key, name) in [(ExamRound.Who.old, r.old, r.oldName), (.new, r.new, r.newName)] {
            guard let q = r.open(who).first else { continue }
            guard let ref = Self.ref(key) else { throw ProviderError("\(name) isn't there any more.") }
            return Ask(who: who, question: q, ref: ref, name: name, number: (r.pairs.firstIndex { $0.id == q.id } ?? 0) + 1, count: r.pairs.count)
        }
        return nil
    }

    /// Asks it, and keeps the answer.
    func ask(_ a: Ask, in id: UUID) async throws {
        guard !a.question.stays || JournalMind.isPrivate(a.ref) else { throw ProviderError("This question stays on your phone.") }
        let pc = PCLink.shared
        if pc.runs(a.ref) {   // the phone would answer in its place, or another model that was picked there
            guard await pc.ready() else { throw ProviderError(PCLink.away) }
            guard pc.ref == a.ref else { throw ProviderError("Your PC runs another model now.") }
        }
        let made = try ProviderFactory.make(a.ref, providers: hub.providers, engine: hub.engine)
        var request = ChatRequest(model: a.ref.model, system: Exam.system, messages: [.user(a.question.text)],
                                  maxTokens: UserDefaults.standard.object(forKey: HubSettings.maxTokensKey) as? Int, reasoning: HubSettings.reasoning)
        request.stopsCircles = PhoneModel(made.provider) != nil
        let answers = stream(request, of: made, from: a.question.chat)
        let began = Date()
        var reply: Message?
        for try await ev in answers { if case .messages(let all) = ev { reply = all.last } }
        try Task.checkCancellation()
        let took = Date().timeIntervalSince(began)
        var text = reply?.text ?? ""
        if let end = text.range(of: "</think>", options: .backwards) { text = String(text[end.upperBound...]) }
        var speed = reply?.tokensPerSecond
        if speed == nil, let n = reply?.usage?.outputTokens, n > 20, took > 0.5 { speed = Double(n) / took }
        let answer = ExamAnswer(text: text.trimmingCharacters(in: .whitespacesAndNewlines), speed: speed)
        book.change(id) { $0.put(answer, a.who, to: a.question.id) }
    }

    /// What goes out is in the outbox, and stops there when the question's chat was sealed.
    private func stream(_ request: ChatRequest, of made: ProviderFactory.Resolved, from chat: UUID?) -> AsyncThrowingStream<AgentEvent, Error> {
        SentFrom.$now.withValue(SentFrom(chat: chat, page: "Exam")) {
            Agent.run(provider: made.provider, request: request, tools: [], modelLabel: made.label,
                      context: ToolContext(conversationId: UUID()), maxSteps: 1, saveImage: { _, _ in nil }, approve: { _ in false })
        }
    }

    /// Said once it can be judged, if nobody's looking.
    func say(_ id: UUID) {
        guard UIApplication.shared.applicationState != .active, let r = round(id) else { return }
        let content = UNMutableNotificationContent()
        content.title = "Your exam"
        content.body = "\(r.newName) is ready to judge"
        content.sound = .default
        content.userInfo = ["exam": id.uuidString]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "exam-\(id.uuidString)", content: content, trigger: nil))
    }

    // MARK: judging

    func judge(_ id: UUID, _ question: UUID, _ side: ExamRound.Side) { book.change(id) { $0.judge(question, side) } }
    func reopen(_ id: UUID, _ question: UUID) { book.change(id) { $0.reopen(question) } }
    /// Goes on without what wasn't answered.
    func leaveOut(_ id: UUID) {
        Tonight.shared.drop(exam: id)
        book.change(id) { $0.leaveOut() }
    }
    func delete(_ id: UUID) {
        Tonight.shared.drop(exam: id)
        book.forget(id)
    }
}
