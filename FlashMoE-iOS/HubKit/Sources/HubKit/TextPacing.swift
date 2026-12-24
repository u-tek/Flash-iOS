/*
 * TextPacing.swift — text that arrives in bursts, shown as it's being written.
 *
 * A fast computer writes a short reply in less time than it takes to look at it, and what a
 * broken connection held back arrives all at once. This lets it out a little at a time, quicker
 * the more is waiting, so it's never far behind.
 */

import Foundation

public struct TextPacer: Sendable {
    /// Characters a second when little is waiting.
    static let calm = 90.0
    /// What's waiting is out in about this many seconds.
    static let behind = 0.45
    private(set) var held = ""

    public init() {}
    public var isEmpty: Bool { held.isEmpty }
    public mutating func add(_ s: String) { held += s }

    /// What to show for the `seconds` that went by.
    public mutating func take(_ seconds: Double) -> String {
        let count = held.count
        guard count > 0 else { return "" }
        let n = min(count, max(1, Int((max(Self.calm, Double(count) / Self.behind) * seconds).rounded())))
        defer { held.removeFirst(n) }
        return String(held.prefix(n))
    }
}

public enum TextPacing {
    private final class Line: @unchecked Sendable {
        private let lock = NSLock()
        private var events: [ChatEvent] = []
        private var end: Result<Void, Error>?

        func add(_ e: ChatEvent) { lock.lock(); events.append(e); lock.unlock() }
        func finish(_ r: Result<Void, Error>) { lock.lock(); end = r; lock.unlock() }
        func take() -> (events: [ChatEvent], end: Result<Void, Error>?) {
            lock.lock(); defer { lock.unlock() }
            defer { events = [] }
            return (events, end)
        }
    }

    /// The same events in the same order (but for the speed, which is shown at once), with the
    /// text let out evenly.
    public static func smooth(_ stream: AsyncThrowingStream<ChatEvent, Error>, tick: Double = 0.033) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { out in
            let line = Line()
            let reads = Task {
                do {
                    for try await e in stream { line.add(e) }
                    line.finish(.success(()))
                } catch { line.finish(.failure(error)) }
            }
            let shows = Task {
                var pacer = TextPacer(), queue: [ChatEvent] = [], last = Date()
                while !Task.isCancelled {
                    let got = line.take()
                    queue += got.events
                    let now = Date()
                    let passed = min(0.25, now.timeIntervalSince(last))
                    last = now
                    // text joins what's waiting; anything else goes once the text before it is out
                    var k = 0
                    queue.removeAll { if case .speed = $0 { out.yield($0); return true }; return false }
                    while k < queue.count {
                        if case .text(let t) = queue[k] { pacer.add(t); k += 1; continue }
                        guard pacer.isEmpty else { break }
                        out.yield(queue[k]); k += 1
                    }
                    queue.removeFirst(k)
                    let t = pacer.take(max(tick, passed))
                    if !t.isEmpty { out.yield(.text(t)) }
                    if let end = got.end, queue.isEmpty, pacer.isEmpty {
                        switch end { case .success: out.finish(); case .failure(let e): out.finish(throwing: e) }
                        return
                    }
                    try? await Task.sleep(for: .seconds(tick))
                }
                out.finish()
            }
            out.onTermination = { _ in reads.cancel(); shows.cancel() }
        }
    }
}
