import Foundation

public struct SSEEvent: Equatable, Sendable {
    public var event: String?
    public var data: String
    public init(event: String? = nil, data: String) { self.event = event; self.data = data }
}

/// Incremental Server-Sent Events parser (https://html.spec.whatwg.org/multipage/server-sent-events.html).
/// Feed it bytes as they arrive; it returns complete events. Handles \n, \r\n and \r
/// line endings, multi-line data, comments and a missing final blank line (`finish`).
public struct SSEParser: Sendable {
    private var line: [UInt8] = []
    private var lastWasCR = false
    private var eventName: String?
    private var dataLines: [String] = []
    private var hasData = false

    public init() {}

    public mutating func feed(_ bytes: some Sequence<UInt8>) -> [SSEEvent] {
        var out: [SSEEvent] = []
        for b in bytes {
            if b == 0x0A, lastWasCR { lastWasCR = false; continue }  // \n of \r\n
            lastWasCR = (b == 0x0D)
            if b == 0x0A || b == 0x0D {
                if let e = endLine() { out.append(e) }
            } else {
                line.append(b)
            }
        }
        return out
    }

    public mutating func feed(_ text: String) -> [SSEEvent] { feed(Array(text.utf8)) }

    /// Flush at end of stream (servers sometimes omit the final blank line).
    public mutating func finish() -> [SSEEvent] {
        var out: [SSEEvent] = []
        if !line.isEmpty, let e = endLine() { out.append(e) }
        if let e = dispatch() { out.append(e) }
        return out
    }

    private mutating func endLine() -> SSEEvent? {
        defer { line.removeAll(keepingCapacity: true) }
        if line.isEmpty { return dispatch() }
        let s = String(decoding: line, as: UTF8.self)
        if s.hasPrefix(":") { return nil }
        let field: Substring, value: Substring
        if let colon = s.firstIndex(of: ":") {
            field = s[..<colon]
            var v = s[s.index(after: colon)...]
            if v.hasPrefix(" ") { v = v.dropFirst() }
            value = v
        } else {
            field = Substring(s); value = ""
        }
        switch field {
        case "data": dataLines.append(String(value)); hasData = true
        case "event": eventName = String(value)
        default: break
        }
        return nil
    }

    private mutating func dispatch() -> SSEEvent? {
        defer { eventName = nil; dataLines.removeAll(); hasData = false }
        guard hasData else { return nil }
        return SSEEvent(event: eventName, data: dataLines.joined(separator: "\n"))
    }
}
