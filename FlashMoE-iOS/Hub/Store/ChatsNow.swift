/*
 * ChatsNow.swift — what each chat is doing, for its row in Chats: waiting for your answer,
 * at work (the reply being written, messages in line, a coding agent on your PC), or done
 * with something you haven't seen.
 */

import Foundation
import HubKit

/// Taken once each time the list is drawn. The words are only asked for the rows you see.
@MainActor
struct ChatsNow {
    private let runner: ChatRunner
    private let jobs: [UUID: PCJob]

    init(_ runner: ChatRunner) {
        self.runner = runner
        jobs = Dictionary(PCJobStore.shared.jobs.compactMap { j in j.chat.map { ($0, j) } }, uniquingKeysWith: { _, last in last })
    }

    func standing(_ c: Conversation) -> ChatStanding {
        if let d = UIDemo.rows[c.id] { return d.standing }
        if runner.activeConversation == c.id { return runner.approvalRequest == nil ? .working : .asking }
        if jobs[c.id]?.running == true { return .working }
        if !c.waiting.isEmpty { return runner.isHeld(c.id) ? .stopped : .working }
        if c.isNew { return c.messages.last?.problem == nil ? .new : .stopped }
        return .quiet
    }

    func entry(_ c: Conversation) -> InboxEntry {
        InboxEntry(id: c.id, updated: c.updatedAt, standing: standing(c), pinned: c.pinned, snoozedUntil: c.snoozedUntil, doneAt: c.doneAt)
    }

    /// The chats that want an answer, were stopped or have a new reply, the most pressing first.
    func waiting(_ all: [Conversation], at now: Date) -> [(chat: Conversation, entry: InboxEntry)] {
        var out: [(chat: Conversation, entry: InboxEntry)] = []
        for c in all where !c.isBlank {
            let e = Inbox.settled(entry(c), now: now)
            if e.standing.needsYou || e.standing == .new, Inbox.box(e, now: now) == .chats { out.append((c, e)) }
        }
        out.sort { a, b in a.entry.standing == b.entry.standing ? a.entry.updated > b.entry.updated : a.entry.standing < b.entry.standing }
        return out
    }

    /// Its second line, when that's something else than the last thing said.
    func line(_ c: Conversation, at now: Date) -> String? {
        if let d = UIDemo.rows[c.id] { return d.line }
        if runner.activeConversation == c.id {
            if let call = runner.approvalRequest { return runner.tools.question(for: call) ?? "Allow this action?" }
            if let s = ResearchCenter.shared.progressLine(of: c.id) { return s }
            return ModelActivity.shared.words(at: now)
                // what a tool looks for has the chat's words, and the Lock Screen shows this
                ?? (c.isDark && runner.status != nil ? "Working" : Self.doing(runner, writing: c.messages.last.map { $0.role == .assistant && !$0.text.isEmpty } ?? false))
        }
        if let j = jobs[c.id], j.running || (c.isNew && (j.finished ?? .distantPast) > (c.messages.last?.createdAt ?? .distantPast)) {
            return j.lastLine ?? "\(j.agent.name) on \(j.hostName)"
        }
        if let next = c.waiting.first { return c.isDark ? nil : next.line }   // widgets show this too
        return c.messages.last?.problem
    }

    /// How far it is, 0...1, when that's known: a model loading or reading, a picture's steps, research.
    func progress(_ c: Conversation) -> Double? {
        guard UIDemo.rows[c.id] == nil, runner.activeConversation == c.id, runner.approvalRequest == nil else { return nil }
        let art = LocalDiffusion.shared, center = ResearchCenter.shared, model = ModelActivity.shared
        if art.isBusy, art.step > 0 { return Double(art.step) / Double(max(art.step, art.stepCount)) }
        if center.isRunning, let r = center.run, r.chat == c.id { return r.progress }
        return model.phase == .loading || model.phase == .reading ? model.progress : nil
    }

    /// The reply's own words while it's being written.
    func said(_ c: Conversation) -> String? {
        guard UIDemo.rows[c.id] == nil, !c.isDark, runner.activeConversation == c.id, runner.approvalRequest == nil, !LocalDiffusion.shared.isBusy,
              ResearchCenter.shared.progressLine(of: c.id) == nil, ModelActivity.shared.phase == .writing || ModelActivity.shared.phase == nil,
              let m = c.messages.last, m.role == .assistant, !m.text.isEmpty else { return nil }
        return String(InReply.plain(m.text).suffix(160))
    }

    /// The word on the button that lets it go on: "Send" for "Send an email?".
    func yes(_ c: Conversation) -> String {
        guard let call = runner.approvalRequest, let q = runner.tools.question(for: call),
              let verb = q.split(separator: " ").first else { return "Allow" }
        return String(verb)
    }

    /// What stands where the time does: how many messages wait, or how long it's been at work.
    func note(_ c: Conversation, at now: Date) -> String? {
        if let d = UIDemo.rows[c.id] { return d.note }
        if !c.waiting.isEmpty { return "\(c.waiting.count) waiting" }
        if runner.activeConversation == c.id {
            guard runner.approvalRequest == nil else { return nil }
            return c.messages.last { $0.role == .user }.flatMap { Inbox.elapsed(since: $0.createdAt, now: now) }
        }
        if let j = jobs[c.id], j.running { return Inbox.elapsed(since: j.started, now: now) }
        return nil
    }

    /// Coding agents on your PC that a chat started: asked how they're doing while the list shows.
    static func checkJobs() async {
        while !Task.isCancelled {
            for j in PCJobStore.shared.jobs where j.running && j.chat != nil { _ = try? await PCJobStore.shared.refresh(j.id) }
            try? await Task.sleep(for: .seconds(20))
        }
    }

    /// The dot on the way to Chats: something came in, or needs you.
    func waitsForYou(_ all: [Conversation]) -> ChatStanding? {
        let now = Date()
        var found: ChatStanding?
        for c in all where !c.isBlank {
            let e = Inbox.settled(entry(c), now: now)
            guard e.standing == .new || e.standing.needsYou, Inbox.box(e, now: now) == .chats else { continue }
            if e.standing == .new { return .new }
            found = e.standing
        }
        return found
    }

    /// The words for a reply on its way when the model reports nothing: a tool at work, a
    /// picture coming in, or a cloud model.
    static func doing(_ runner: ChatRunner, writing: Bool) -> String {
        let art = LocalDiffusion.shared
        if art.isBusy, art.step > 0 { return "Step \(art.step) of \(max(art.step, art.stepCount))" }
        if let s = ResearchCenter.shared.status { return s }
        if let s = runner.status { return s.hasSuffix("…") ? String(s.dropLast()) : s }
        return writing ? "Writing" : "Thinking"
    }
}

extension ResearchCenter {
    /// How far the research in a chat is: "Reading 5 of 12 pages".
    func progressLine(of chat: UUID) -> String? {
        guard isRunning, let r = run, r.chat == chat else { return nil }
        return waiting == nil ? Research.progressLine(r.job, r.budget) : status
    }
}
