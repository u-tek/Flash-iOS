import Foundation

/// Splits a streamed "<think>…</think>reply" text into reasoning and reply events,
/// coping with tags cut across chunks. Used for local models that write their
/// reasoning inline (Qwen).
public struct ThinkSplitter: Sendable {
    public private(set) var inThink: Bool
    private var pending = ""
    private static let open = "<think>"
    private static let close = "</think>"

    /// `startInside`: the prompt already opened a think block.
    public init(startInside: Bool = false) { inThink = startInside }

    public mutating func feed(_ s: String) -> [ChatEvent] {
        var buf = pending + s
        pending = ""
        var out: [ChatEvent] = []
        while !buf.isEmpty {
            let tag = inThink ? Self.close : Self.open
            // a closing tag with no opening one (the prompt opened it, unknown to us):
            // drop the tag instead of showing it
            if !inThink, let c = buf.range(of: Self.close), buf.range(of: tag).map({ c.lowerBound < $0.lowerBound }) ?? true {
                emit(String(buf[..<c.lowerBound]), &out)
                buf = String(buf[c.upperBound...])
                continue
            }
            if let r = buf.range(of: tag) {
                emit(String(buf[..<r.lowerBound]), &out)
                inThink.toggle()
                buf = String(buf[r.upperBound...])
                continue
            }
            // keep a possible partial tag at the end for the next chunk
            var keep = 0
            for t in inThink ? [Self.close] : [Self.open, Self.close] {
                for n in stride(from: min(t.count - 1, buf.count), to: 0, by: -1) where buf.hasSuffix(String(t.prefix(n))) {
                    keep = max(keep, n); break
                }
            }
            emit(String(buf.dropLast(keep)), &out)
            pending = String(buf.suffix(keep))
            break
        }
        return out
    }

    /// End of stream: release anything held back.
    public mutating func finish() -> [ChatEvent] {
        var out: [ChatEvent] = []
        emit(pending, &out)
        pending = ""
        return out
    }

    private func emit(_ s: String, _ out: inout [ChatEvent]) {
        guard !s.isEmpty else { return }
        out.append(inThink ? .reasoning(s) : .text(s))
    }
}
