/*
 * Resume.swift — the one row under Home's greeting that picks up where you left off: last
 * night's report, work that's under way or planned, or the chat you were just in.
 */

import Foundation
import HubKit

@MainActor
enum Resume {
    enum Target: Hashable { case chat(UUID), tonight, style, research, exam(UUID), learn }

    struct Line: Hashable {
        var text: String
        /// a few quiet words on the right: "6:12", "Plug in"
        var note: String?
        var opens: Target
        /// the night job it points at, to mark as seen
        var job: UUID?
        /// how far it is, 0...1, for work that's going on
        var progress: Double?
        var symbol = "moon"
    }

    static func line(_ store: ConversationStore, now: Date = Date()) -> Line? {
        let t = Tonight.shared, center = ResearchCenter.shared
        // what finished comes first, the report before the rest
        let ready = t.jobs.filter { $0.state == .done && $0.seen != true }
            .sorted { (rank($0.work), $1.finished ?? .distantPast) < (rank($1.work), $0.finished ?? .distantPast) }
        if let j = ready.first {
            let when = j.finished.map { Inbox.when($0) }
            switch j.work {
            case .research:
                if let c = j.chat, store.conversation(c) != nil { return Line(text: "Your report is ready", note: when, opens: .chat(c), job: j.id) }
            case .read(let a): return Line(text: "\(a.displayName) is read", note: when, opens: .tonight, job: j.id)
            case .learn: return Line(text: "It’s learned how you write", note: when, opens: .style, job: j.id)
            case .exam(let id):
                if let r = ExamStore.shared.round(id), !r.isDone { return Line(text: "\(r.newName) is ready to judge", note: when, opens: .exam(id), job: j.id, symbol: "checklist") }
            }
        }
        if t.isRunning {
            return Line(text: "Working: \(name(t.jobs.first { $0.id == t.current }))", note: "\(Int(t.progress * 100))%", opens: .tonight, progress: t.progress)
        }
        if let r = center.run {
            if center.isRunning { return Line(text: r.job.question, note: "Researching, \(Int(r.progress * 100))%", opens: .chat(r.chat), progress: r.progress, symbol: "books.vertical") }
            return Line(text: r.job.question, note: "Research, \(Int(r.progress * 100))% done", opens: .research, symbol: "books.vertical")
        }
        if let j = t.planned.first {
            let more = t.planned.count - 1
            return Line(text: "Tonight: \(name(j))" + (more > 0 ? " and \(more) more" : ""), note: PhoneState.now.charging ? nil : "Plug in", opens: .tonight)
        }
        // an exercise with some of its answers
        if let l = LearnDesk.halfDone(now) { return l }
        // the chat they were in, for the rest of the day
        if let c = store.conversations.filter({ !$0.messages.isEmpty && !$0.isAway && !$0.isPictureStudio }).max(by: { $0.updatedAt < $1.updatedAt }),
           now.timeIntervalSince(c.updatedAt) < 12 * 3600 {
            return Line(text: c.title, note: Inbox.when(c.updatedAt), opens: .chat(c.id), symbol: Inbox.symbol(for: c.title))
        }
        return nil
    }

    /// What a job is about, in a few words.
    static func name(_ j: NightJob?) -> String {
        switch j?.work {
        case .research(let q)?: return q
        case .read(let a)?: return a.displayName
        case .learn?: return SettingsDesk.name("style")
        case .exam(let id)?: return ExamStore.shared.round(id).map { "Test \($0.newName)" } ?? "Test a new model"
        case nil: return "tonight’s list"
        }
    }

    private static func rank(_ w: NightJob.Work) -> Int {
        switch w {
        case .research: return 0
        case .read: return 1
        case .learn: return 2
        case .exam: return 3
        }
    }
}
