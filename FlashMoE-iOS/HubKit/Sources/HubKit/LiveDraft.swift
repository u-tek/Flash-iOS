import Foundation

/// What a model is putting out this moment, whole: its thinking, its words, or a tool call on
/// its way. The chat only shows it when asked to (its window under "Thinking" and "Writing").
public struct LiveDraft: Sendable, Equatable {
    public enum Kind: Sendable { case words, thinking, call }
    public private(set) var kind = Kind.words
    /// The words, or the call as the model writes it.
    public private(set) var text = ""
    /// The file a call writes.
    public private(set) var file: String?
    /// The call is finished: its tool is at work.
    public private(set) var isDone = false

    public init() {}

    public var isBlank: Bool { text.allSatisfy(\.isWhitespace) }

    public mutating func add(_ ev: ChatEvent) {
        switch ev {
        case .reasoning(let t): begin(.thinking); text += t
        case .text(let t): begin(.words); text += t
        case .startOver: self = LiveDraft()
        case .toolDraft(_, let raw):
            if isDone || raw.utf8.count < text.utf8.count { file = nil }   // the next call
            begin(.call)
            isDone = false
            text = raw
            if file == nil { file = Self.call(raw).file }
        case .toolCall(let c):
            begin(.call)
            isDone = true
            text = c.argumentsJSON
            file = Self.call(text).file
        default: break
        }
    }

    private mutating func begin(_ k: Kind) {
        guard kind != k else { return }
        self = LiveDraft()
        kind = k
    }

    /// What there is to read, and whether it's code.
    public var shown: (text: String, isCode: Bool) {
        switch kind {
        case .thinking: return (text.trimmingCharacters(in: .whitespacesAndNewlines), false)
        case .words: return (text.trimmingCharacters(in: .newlines), true)
        case .call: return (Self.call(text).text ?? text, true)
        }
    }

    /// The file a call is about and what goes into it, however much of the call has come
    /// through: its arguments as JSON, or the call as models on the phone write it
    /// ("<function=write_file><parameter=path>…", or JSON with its name).
    public static func call(_ raw: String) -> (file: String?, text: String?) {
        var args: [(key: String, value: String)] = []
        if let f = raw.range(of: "<function=") {
            var rest = raw[f.upperBound...]
            while let p = rest.range(of: "<parameter="), let gt = rest[p.upperBound...].firstIndex(of: ">") {
                let after = rest[rest.index(after: gt)...]
                let end = after.range(of: "</parameter>")?.lowerBound
                var value = String(after[..<(end ?? after.endIndex)])
                if end == nil, let open = value.lastIndex(of: "<"), "</parameter>".hasPrefix(value[open...]) { value = String(value[..<open]) }
                if value.hasPrefix("\n") { value.removeFirst() }
                if end != nil, value.hasSuffix("\n") { value.removeLast() }
                args.append((String(rest[p.upperBound..<gt]), value))
                guard let end else { break }
                rest = after[end...]
            }
        } else if let start = raw.firstIndex(of: "{"), let j = PartialJSON.value(String(raw[start...])) {
            var o = j.objectValue ?? [:]
            if o["name"]?.stringValue != nil, let inner = (o["arguments"] ?? o["parameters"])?.objectValue { o = inner }
            args = o.compactMap { k, v in v.stringValue.map { (k, $0) } }.sorted { $0.0 < $1.0 }
        }
        func value(_ keys: [String]) -> String? { keys.lazy.compactMap { k in args.first { $0.key == k }?.value }.first { !$0.isEmpty } }
        let file = value(["path", "file", "filename"])
        let text = value(["content", "new_text", "new_string", "code", "script", "command", "text"])
            ?? args.filter { !["path", "file", "filename"].contains($0.key) }.map(\.value).max { $0.utf8.count < $1.utf8.count }
        return (file, text.flatMap { $0.isEmpty ? nil : $0 })
    }
}
