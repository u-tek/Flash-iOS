/*
 * QuizStore.swift — "quiz me on this": the quizzes that were made, the model that writes and
 * marks them, and the one quiet notification on a day questions come back. What a private chat
 * was about is only ever read by a model on this phone or on the user's own computer.
 * HubKit/Quiz.swift checks the questions and knows when each comes back.
 */

import Foundation
import HubKit
import Observation
import UserNotifications

@MainActor @Observable
final class QuizStore {
    static let shared = QuizStore()

    /// The newest first.
    private(set) var quizzes: [Quiz] = []

    /// A quiz whose questions are being written.
    struct Making {
        var title: String
        var stays: Bool
        /// the model that was wanted for it; nil: the one for chats
        var model: ModelRef?
        var text: @MainActor () async -> String
        var problem: String?
    }
    private(set) var making: [UUID: Making] = [:]
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]

    private var hub: HubServices { .shared }
    private static var file: URL { HubPaths.root.appendingPathComponent("quizzes.json") }

    private init() {
        guard !UIDemo.isOn, let d = try? Data(contentsOf: Self.file) else { return }
        do { quizzes = try JSONDecoder().decode([Quiz].self, from: d) }
        catch { DiagnosticsCenter.shared.recordError("Quiz", "Couldn't read the quizzes: \(error.localizedDescription)") }
    }

    private func save() {
        guard !UIDemo.isOn else { return }
        do { try JSONEncoder().encode(quizzes).write(to: Self.file, options: .atomic) }
        catch { DiagnosticsCenter.shared.recordError("Quiz", "Couldn't save the quizzes: \(error.localizedDescription)") }
        remind()
    }

    func quiz(_ id: UUID?) -> Quiz? { id.flatMap { i in quizzes.first { $0.id == i } } }
    func question(_ s: QuizSpot) -> QuizQuestion? { quiz(s.quiz)?.questions.first { $0.id == s.question } }
    /// How many questions have come back.
    var due: Int { Quizzes.due(quizzes, most: 99).count }

    /// What an answer did to a question.
    func set(_ r: Recall, at s: QuizSpot) {
        guard let i = quizzes.firstIndex(where: { $0.id == s.quiz }), let j = quizzes[i].questions.firstIndex(where: { $0.id == s.question }) else { return }
        quizzes[i].questions[j].recall = r
        save()
    }

    func delete(_ id: UUID) {
        tasks.removeValue(forKey: id)?.cancel()
        making[id] = nil
        quizzes.removeAll { $0.id == id }
        save()
    }

    // MARK: making one

    /// Has questions written about a text. Its page can open at once: they show up there.
    @discardableResult
    func make(_ title: String, stays: Bool, with model: ModelRef? = nil, text: @escaping @MainActor () async -> String) -> UUID {
        let id = UUID(), t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        making[id] = Making(title: t.isEmpty ? "Quiz" : String(t.prefix(80)), stays: stays, model: model, text: text)
        write(id)
        return id
    }

    func again(_ id: UUID) {
        making[id]?.problem = nil
        write(id)
    }

    private func write(_ id: UUID) {
        guard let m = making[id] else { return }
        tasks[id]?.cancel()
        let more = BackgroundRun.moreTime("quiz")
        tasks[id] = Task {
            defer { more() }
            do {
                let q = try await questions(m)
                try Task.checkCancellation()
                quizzes.insert(Quiz(id: id, title: m.title, questions: q, stays: m.stays), at: 0)
                making[id] = nil
                save()
                DiagnosticsCenter.shared.log("quiz: \(q.count) questions")
            } catch {
                if !Task.isCancelled { making[id]?.problem = error.localizedDescription }
            }
        }
    }

    private func questions(_ m: Making) async throws -> [QuizQuestion] {
        let text = await m.text(), model = try await mind(m.model, stays: m.stays), room = model.room
        let all = await Task.detached(priority: .userInitiated) { QuizText.sentences(text, limit: room) }.value
        guard all.count > 1 else { throw ProviderError("There's too little text to ask about.") }
        let count = QuizText.count(all.count)
        let said = try await model.once.ask(QuizWriting.prompt(title: m.title, sentences: all, count: count), system: QuizWriting.system, maxTokens: 160 * count + 100)
        let found = await Task.detached(priority: .userInitiated) { QuizWriting.read(said, sentences: all, text: text) }.value
        guard !found.isEmpty else { throw ProviderError("No good questions came back.") }
        return found
    }

    // MARK: the model

    private struct Mind {
        let once: OneShot
        /// how much of a text it's shown, in characters
        let room: Int
    }

    /// `wanted`, or the one for chats; for what stays only one on the phone or the user's computer.
    private func mind(_ wanted: ModelRef?, stays: Bool) async throws -> Mind {
        if hub.providers.localModels.isEmpty { await hub.providers.refreshLocalModels() }
        let own = wanted.flatMap { w in hub.providers.provider(w.providerId) == nil ? nil : w } ?? hub.providers.resolvedDefault()
        let may = !stays || own.map { JournalMind.isPrivate($0) } == true
        guard let ref = may ? own : JournalMind.shared.model else { throw ProviderError(stays ? "This needs a model on your phone." : "Pick a model first.") }
        let r = try ProviderFactory.make(ref, providers: hub.providers, engine: hub.engine)
        let isHere = PCLink.shared.now(ref)?.providerId == ProviderStore.onDeviceId
        // the phone does one thing at a time
        while isHere, hub.runner.isRunning || PhoneWork.isMaking { try await Task.sleep(for: .seconds(1)) }
        return Mind(once: OneShot(provider: r.provider, model: ref.model), room: !JournalMind.isPrivate(ref) ? 40_000 : PCLink.shared.runs(ref) && !isHere ? 24_000 : 8_000)
    }

    /// Whether an answer in words is right. Nil: no model could say.
    func mark(_ said: String, _ q: QuizQuestion, stays: Bool) async -> Bool? {
        if let plain = QuizJudge.plainly(said, q) { return plain }
        do {
            let model = try await mind(nil, stays: stays)
            let back = try await model.once.ask(QuizJudge.prompt(said, q), system: QuizJudge.system, maxTokens: 24)
            return QuizJudge.read(back)
        } catch {
            if !Task.isCancelled { DiagnosticsCenter.shared.log("quiz: the model didn't mark it (\((error as NSError).code))") }
            return nil
        }
    }

    // MARK: saying that some are back

    static let remindKey = "quiz.remind"
    /// Off until it's switched on.
    var reminds = UserDefaults.standard.bool(forKey: QuizStore.remindKey) {
        didSet {
            UserDefaults.standard.set(reminds, forKey: Self.remindKey)
            if reminds { BackgroundRun.requestNotifications() }
            remind()
        }
    }

    /// One a day at the most, without a sound, and it only says how many.
    private func remind() {
        guard !UIDemo.isOn else { return }
        let center = UNUserNotificationCenter.current(), c = Calendar.current, most = 10
        center.removePendingNotificationRequests(withIdentifiers: (0..<most).map { "quiz-\($0)" })
        guard reminds else { return }
        for (n, r) in Quizzes.reminders(quizzes).prefix(most).enumerated() {
            let content = UNMutableNotificationContent()
            content.title = "Quiz"
            content.body = "\(r.count) to go over"
            content.interruptionLevel = .passive
            content.userInfo = ["quiz": true]
            center.add(UNNotificationRequest(identifier: "quiz-\(n)", content: content, trigger: UNCalendarNotificationTrigger(
                dateMatching: c.dateComponents([.year, .month, .day, .hour, .minute], from: r.at), repeats: false)))
        }
    }
}

// MARK: - what there is to ask about

extension QuizStore {
    /// A reply, or a report.
    func about(_ m: Message, in chat: UUID) -> UUID {
        let c = hub.store.conversation(chat), text = m.text
        return make(c?.title ?? "", stays: AppPage.chat(chat).staysHere, with: c?.model) { QuizText.plain(text) }
    }

    /// `chat`: the one it's in, if it's in one.
    func about(_ file: FileRef, chat: UUID? = nil) -> UUID {
        let url = file.url, type = url.pathExtension.lowercased()
        return make(file.name, stays: chat.map { AppPage.chat($0).staysHere } ?? false, with: hub.store.conversation(chat)?.model) {
            await Task.detached(priority: .userInitiated) {
                let all = FileDesk.words(url, isPDF: type == "pdf").joined(separator: "\n")
                return type == "md" || type == "markdown" ? QuizText.plain(all) : QuizText.unwrapped(all)
            }.value
        }
    }

    func about(_ r: Recording) -> UUID {
        let said = r.lines.map(\.text).joined(separator: " ")
        return make(r.title, stays: false) { said }
    }

    /// "This", said in a chat: the last answer; when that says little, the file it's about.
    func about(chat: UUID) -> UUID? {
        guard let c = hub.store.conversation(chat) else { return nil }
        let last = c.messages.last { $0.role == .assistant && !$0.text.isEmpty }
        if let last, QuizText.sentences(QuizText.plain(last.text), limit: 40_000).count > 3 { return about(last, in: chat) }
        if let file = c.messages.flatMap(\.attachments).last(where: { FileRef.reads($0) }) { return about(FileRef(file), chat: chat) }
        return nil
    }

    /// Whether "quiz me" means something here.
    func canAsk(in chat: UUID?) -> Bool {
        guard let c = hub.store.conversation(chat) else { return due > 0 }
        return c.messages.contains { $0.role == .assistant && !$0.text.isEmpty || $0.attachments.contains { FileRef.reads($0) } } || due > 0
    }
}
