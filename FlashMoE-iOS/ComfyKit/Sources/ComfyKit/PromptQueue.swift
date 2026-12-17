// PromptQueue — ComfyUI's queue, history and jobs, in the shapes its frontend reads.
//
// A queue item is ComfyUI's tuple [number, prompt_id, prompt, extra_data, outputs].
// Lower numbers run first ("Queue front" uses a negative number).

import Foundation

struct QueueItem {
    var number: Double
    var id: String
    var prompt: ComfyPrompt
    var extra: [String: Any]
    var outputs: [String]

    var tuple: [Any] {
        let n: Any = number == number.rounded() && abs(number) < 1e15 ? Int(number) : number
        return [n, id, prompt, extra, outputs]
    }
    var clientId: String? { extra["client_id"] as? String }
}

final class PromptQueue: @unchecked Sendable {
    static let maxHistory = 10_000

    private let lock = NSLock()
    private var pending: [QueueItem] = []
    private(set) var running: QueueItem?
    private var history: [String: [String: Any]] = [:]
    private var historyOrder: [String] = []
    private var counter = 0
    private var interruptRequested = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    /// Set by /free: drop cached node results (and so the models) after the current job.
    var freeRequested = false

    /// Called whenever the queue changes (the server broadcasts a status event).
    var onChange: () -> Void = {}

    func nextNumber(front: Bool) -> Double {
        lock.lock(); defer { lock.unlock() }
        let n = counter
        counter += 1
        return Double(front ? -n : n)
    }

    func put(_ item: QueueItem) {
        lock.lock()
        pending.append(item)
        pending.sort { $0.number < $1.number }
        let w = waiters
        waiters.removeAll()
        lock.unlock()
        w.forEach { $0.resume() }
        onChange()
    }

    /// Waits for the next item and marks it running.
    func take() async -> QueueItem {
        while true {
            lock.lock()
            if !pending.isEmpty {
                let item = pending.removeFirst()
                running = item
                interruptRequested = false
                lock.unlock()
                onChange()
                return item
            }
            lock.unlock()
            await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                lock.lock()
                if pending.isEmpty { waiters.append(c); lock.unlock() } else { lock.unlock(); c.resume() }
            }
        }
    }

    func done(_ item: QueueItem, outcome: Executor.Outcome) {
        lock.lock()
        running = nil
        if history.count >= Self.maxHistory, let first = historyOrder.first {
            history.removeValue(forKey: first)
            historyOrder.removeFirst()
        }
        history[item.id] = [
            "prompt": item.tuple,
            "outputs": outcome.outputs,
            "status": ["status_str": outcome.success ? "success" : "error",
                       "completed": outcome.success,
                       "messages": outcome.messages] as [String: Any],
            "meta": outcome.meta,
        ]
        historyOrder.removeAll { $0 == item.id }
        historyOrder.append(item.id)
        lock.unlock()
        onChange()
    }

    // MARK: - Interrupts

    var isInterrupted: Bool {
        lock.lock(); defer { lock.unlock() }
        return interruptRequested
    }

    /// Interrupts the running job (only if it is `id`, when given). Returns whether one was interrupted.
    @discardableResult
    func interrupt(_ id: String? = nil) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let r = running, id == nil || r.id == id else { return false }
        interruptRequested = true
        return true
    }

    // MARK: - Reading

    var remaining: Int {
        lock.lock(); defer { lock.unlock() }
        return pending.count + (running == nil ? 0 : 1)
    }

    func snapshot() -> (running: [QueueItem], pending: [QueueItem]) {
        lock.lock(); defer { lock.unlock() }
        return (running.map { [$0] } ?? [], pending)
    }

    func historyItems(maxItems: Int? = nil, offset: Int = -1) -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        var start = offset
        if start < 0, let maxItems { start = max(0, historyOrder.count - maxItems) }
        start = max(0, start)
        var out: [String: Any] = [:]
        for id in historyOrder.dropFirst(start) {
            out[id] = history[id]
            if let maxItems, out.count >= maxItems { break }
        }
        return out
    }

    /// History in order, oldest first.
    func orderedHistory() -> [(String, [String: Any])] {
        lock.lock(); defer { lock.unlock() }
        return historyOrder.compactMap { id in history[id].map { (id, $0) } }
    }

    func historyItem(_ id: String) -> [String: Any]? {
        lock.lock(); defer { lock.unlock() }
        return history[id]
    }

    // MARK: - Changing

    func clearPending() {
        lock.lock(); pending.removeAll(); lock.unlock()
        onChange()
    }

    @discardableResult
    func deletePending(_ id: String) -> Bool {
        lock.lock()
        let before = pending.count
        pending.removeAll { $0.id == id }
        let removed = pending.count != before
        lock.unlock()
        if removed { onChange() }
        return removed
    }

    func clearHistory() {
        lock.lock(); history.removeAll(); historyOrder.removeAll(); lock.unlock()
    }

    func deleteHistory(_ id: String) {
        lock.lock(); history.removeValue(forKey: id); historyOrder.removeAll { $0 == id }; lock.unlock()
    }
}

// MARK: - Jobs (/api/jobs), as comfy_execution/jobs.py builds them

enum Jobs {
    static let statuses = ["pending", "in_progress", "completed", "failed", "cancelled"]
    static let previewable: Set<String> = ["images", "video", "audio", "3d", "text"]

    static func fromQueue(_ item: QueueItem, status: String) -> [String: Any] {
        var j: [String: Any] = ["id": item.id, "status": status, "priority": item.tuple[0],
                                "outputs_count": 0, "previewable_outputs_count": 0]
        if let t = item.extra["create_time"] { j["create_time"] = t }
        if let w = workflowId(item.extra) { j["workflow_id"] = w }
        return j
    }

    static func workflowId(_ extra: [String: Any]) -> String? {
        ((extra["extra_pnginfo"] as? [String: Any])?["workflow"] as? [String: Any])?["id"] as? String
    }

    static func fromHistory(_ id: String, _ h: [String: Any], full: Bool) -> [String: Any] {
        let tuple = h["prompt"] as? [Any] ?? []
        let extra = tuple.count > 3 ? tuple[3] as? [String: Any] ?? [:] : [:]
        let status = h["status"] as? [String: Any] ?? [:]
        let outputs = h["outputs"] as? [String: Any] ?? [:]
        var start: Any?, end: Any?, error: Any?
        var interrupted = false
        for entry in status["messages"] as? [[Any]] ?? [] where entry.count >= 2 {
            guard let name = entry[0] as? String, let data = entry[1] as? [String: Any] else { continue }
            switch name {
            case "execution_start": start = data["timestamp"]
            case "execution_success", "execution_error", "execution_interrupted":
                end = data["timestamp"]
                if name == "execution_error" { error = data }
                if name == "execution_interrupted" { interrupted = true }
            default: break
            }
        }
        let state: String
        switch status["status_str"] as? String {
        case "error": state = interrupted ? "cancelled" : "failed"
        default: state = "completed"
        }
        var count = 0, previewCount = 0
        var preview: [String: Any]?, fallback: [String: Any]?
        for (node, v) in outputs.sorted(by: { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) }) {
            guard let byType = v as? [String: Any] else { continue }
            for (media, items) in byType where media != "animated" {
                guard let list = items as? [Any] else { continue }
                for case let item as [String: Any] in list {
                    count += 1
                    guard previewable.contains(media) else { continue }
                    previewCount += 1
                    var e = item
                    e["nodeId"] = node
                    if e["mediaType"] == nil { e["mediaType"] = media }
                    if item["type"] as? String == "output" { if preview == nil { preview = e } }
                    else if fallback == nil { fallback = e }
                }
            }
        }
        var j: [String: Any] = ["id": id, "status": state, "outputs_count": count,
                                "previewable_outputs_count": previewCount]
        if !tuple.isEmpty { j["priority"] = tuple[0] }
        if let t = extra["create_time"] { j["create_time"] = t }
        if let start { j["execution_start_time"] = start }
        if let end { j["execution_end_time"] = end }
        if let error { j["execution_error"] = error }
        if let p = preview ?? fallback { j["preview_output"] = p }
        if let w = workflowId(extra) { j["workflow_id"] = w }
        if full {
            j["outputs"] = outputs
            j["execution_status"] = status
            j["execution_meta"] = h["meta"] ?? [String: Any]()
            j["workflow"] = ["prompt": tuple.count > 2 ? tuple[2] : [String: Any](), "extra_data": extra]
        }
        return j
    }
}
