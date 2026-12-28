// SourceWatcher — looks again at the pages behind a report, about once a week, for the
// reports whose owner asked for it. HubKit's SourceWatch decides what counts as a change;
// it's read a second time, a different way, before anyone is told.

import Foundation
import HubKit

@MainActor
enum SourceWatcher {
    private static let every: TimeInterval = 7 * 24 * 3600
    private static var task: Task<Void, Never>?

    static func set(_ id: UUID, watching: Bool) {
        guard var r = ResearchFiles.load(id) else { return }
        r.watch = watching ? (r.watch ?? .init()) : nil
        ResearchFiles.save(r)
        if watching { BackgroundRun.requestNotifications() }
    }

    /// Checks the reports that are due. Only fetches pages; no model is used.
    static func checkDue() {
        guard task == nil, !UIDemo.isOn, !HubServices.shared.runner.isRunning else { return }
        task = Task {
            for r in await ResearchFiles.watched() where Date().timeIntervalSince(r.watch?.checked ?? r.job.created) > every {
                if Task.isCancelled { break }
                await check(r.id)
            }
            task = nil
        }
    }

    static func check(_ id: UUID) async {
        guard let r = ResearchFiles.load(id), r.watch != nil else { return }
        if let c = HubServices.shared.store.conversation(r.chat), !Seal.may(c, use: "web_search") { return }
        await Seal.work(r.chat) { await look(id) }.value
    }

    private static func look(_ id: UUID) async {
        guard let r = ResearchFiles.load(id), r.watch != nil else { return }
        var found: [SourceWatch.Change] = [], readAny = false
        for p in SourceWatch.pages(r.job) {
            guard let url = URL(string: p.url), let first = await AnswerSession.fetchText(url),
                  let a = SourceWatch.compare(r.job, page: p.id, with: first) else { continue }
            readAny = true
            guard !a.isEmpty else { continue }
            // the quick way of reading misses what a page fills in later: look at it in a browser
            guard let second = try? await AnswerSession.withTimeout(25, { try await HeadlessWeb.readPage(url).text }),
                  let b = SourceWatch.compare(r.job, page: p.id, with: second) else { continue }
            found += SourceWatch.agreed(b, a)
        }
        // no connection: try again next time rather than in a week
        guard readAny, !Task.isCancelled, var now = ResearchFiles.load(id), var watch = now.watch else { return }
        let told = Set(watch.changes.map(\.claim))
        let new = found.filter { !told.contains($0.claim) }
        watch.checked = Date()
        watch.changes = found
        now.watch = watch
        ResearchFiles.save(now)
        if !new.isEmpty { tell(now, new) }
    }

    private static func tell(_ r: ResearchRun, _ new: [SourceWatch.Change]) {
        let title = HubServices.shared.store.conversation(r.chat)?.title ?? r.job.question
        var body = title
        if let one = new.first, let claim = r.job.claim(one.claim), let p = r.job.page(one.page) {
            body = "\(title): \(p.site) no longer says “\(claim.text.prefix(120))”"
        }
        RoutineRunner.post(title: new.count == 1 ? "A source changed" : "\(new.count) sources changed", body: body, conversation: r.chat)
    }
}
