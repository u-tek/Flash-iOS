/*
 * PCProvider.swift — the model on the user's computer. A chat's reply is a job there: when the
 * phone sleeps or loses its connection, the reply goes on, and this picks it up where it was.
 * When iOS closed the app meanwhile, the next start picks it up from the beginning.
 */

import Foundation
import HubKit

struct PCProvider: ChatProvider {
    struct Job: Sendable {
        var chat: UUID
        var companion: UUID?
        var asked: UUID
        var label: String
        var photo: PCMail.Photo?
        var then: PCMail.Ahead?
        /// Written there already, or being written: followed instead of asked for again.
        var again: Again?
    }

    /// A job to pick up. Only the first question of a run is that one.
    final class Again: @unchecked Sendable {
        private let lock = NSLock()
        private var id: String?
        init(_ id: String) { self.id = id }
        func take() -> String? { lock.lock(); defer { id = nil; lock.unlock() }; return id }
    }

    /// The PC app was started again since, and has forgotten it.
    private struct Forgotten: Error {}

    /// What the PC app gives a model it runs itself.
    static let contextTokens = 16_384

    let plain: HTTPChatProvider
    let base: URL
    /// Without one it's a question asked on the side, answered as usual.
    var job: Job?

    func stream(_ asked: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> { TextPacing.smooth(written(asked)) }

    private func written(_ asked: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
        var read = asked   // it reads text: files go in as theirs
        for i in read.messages.indices {
            read.messages[i].parts = read.messages[i].parts.map { if case .attachment(let a) = $0 { .text("\n\n" + AttachmentText.inline(a)) } else { $0 } }
        }
        read.reasoning = .off   // as its jobs do: thinking could take all the room there is for the answer
        let request = read
        guard let job else { return plain.stream(request) }
        return AsyncThrowingStream { out in
            let task = Task {
                var id = UUID().uuidString
                do {
                    if let old = job.again?.take() {
                        do {
                            try await follow(old, out)
                            await PCLink.shared.ended(old)
                            out.finish()
                            return
                        } catch is Forgotten { await PCLink.shared.ended(old, stopped: true) } catch { id = old; throw error }
                    }
                    try await send(request, job, id)
                    try await follow(id, out)
                    await PCLink.shared.ended(id)
                    out.finish()
                } catch {
                    let stopped = Task.isCancelled || error is CancellationError
                    let error: Error = error is Forgotten ? ProviderError("Your PC doesn't have this reply any more. Send it again.") : error
                    await PCLink.shared.ended(id, stopped: true)
                    if stopped {
                        Task.detached { await stop(id) }
                        out.yield(.done(.cancelled))
                        out.finish()
                    } else {
                        out.finish(throwing: error)
                    }
                }
            }
            out.onTermination = { _ in task.cancel() }
        }
    }

    private func send(_ request: ChatRequest, _ job: Job, _ id: String) async throws {
        var photo = job.photo, then = job.then
        if let c = job.companion, photo != nil || then?.slots.contains(where: { $0.photo != nil }) == true {
            let face = await CompanionPictures.head(of: c)
            photo?.face = face
            if var t = then { for i in t.slots.indices { t.slots[i].photo?.face = face }; then = t }
        }
        let body = try plain.wire.makeRequest(request, endpoint: plain.endpoint, loader: plain.loader).httpBody ?? Data()
        let ask = try PCMail.job(id: id, chat: job.chat.uuidString, companion: job.companion?.uuidString, request: body, lively: request.lively, photo: photo, then: then)
        await PCLink.shared.started(id, job)
        try await PCLink.shared.post("pc/jobs", ask)
    }

    private func follow(_ id: String, _ out: AsyncThrowingStream<ChatEvent, Error>.Continuation) async throws {
        var had = 0, tries = 0, gone = 0, called = false
        var last = 0.0, said = Date.distantPast
        let asked = Date()
        var first: Date?
        defer {
            if last > 0 { ModelActivity.post(nil) }
            let f = first.map { String(format: "first after %.1f s", $0.timeIntervalSince(asked)) } ?? "none"
            DiagnosticsCenter.shared.log("pc: reply in \(had) pieces, \(f), \(String(format: "%.1f", Date().timeIntervalSince(asked))) s in all")
        }
        while true {
            do {
                let (bytes, response) = try await plain.session.bytes(for: call("GET", "pc/jobs/\(id)", query: "from=\(had)"))
                let code = (response as? HTTPURLResponse)?.statusCode
                if code == 404, had == 0 { throw Forgotten() }
                guard code == 200 else { throw ProviderError("Your PC doesn't have this reply any more. Send it again.") }
                for try await line in bytes.lines {
                    guard let e = PCMail.event(line) else { continue }
                    had += 1; tries = 0; gone = 0
                    if first == nil { first = Date() }
                    if let s = PCMail.speed(line), e == .end || Date().timeIntervalSince(said) > 0.4 {
                        last = s; said = Date()
                        out.yield(.speed(s))
                        ModelActivity.generating(thinking: false, tokens: had, tokensPerSecond: s)
                    }
                    switch e {
                    case .text(let t): out.yield(.text(t))
                    case .call(let c): called = true; out.yield(.toolCall(c))
                    case .end: out.yield(.done(called ? .toolUse : .endTurn)); return
                    case .failed(let why): throw ProviderError(why)
                    }
                }
                throw URLError(.networkConnectionLost)
            } catch let e as URLError where e.code != .cancelled {
                tries += 1
                // back from the background, Tailscale needs a moment
                if await PCLink.shared.isGone(), await LeftOff.shared.isSettled { gone += 1 }
                // with nothing said yet the phone takes over sooner
                guard tries < 15, gone < (had == 0 ? 2 : 4) else { throw ProviderError(PCLink.away) }
                try await Task.sleep(for: .seconds(min(tries, 5)))
            }
        }
    }

    private func stop(_ id: String) async { _ = try? await plain.session.data(for: call("DELETE", "pc/jobs/\(id)")) }

    private func call(_ method: String, _ path: String, query: String? = nil) -> URLRequest {
        var u = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        u.query = query
        var r = URLRequest(url: u.url!, timeoutInterval: 25)   // it sends something every 15 s
        r.httpMethod = method
        r.setValue("Bearer \(plain.endpoint.apiKey ?? "")", forHTTPHeaderField: "Authorization")
        return r
    }
}
