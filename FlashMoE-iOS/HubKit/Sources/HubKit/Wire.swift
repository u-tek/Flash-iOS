import Foundation

/// Where and how to reach a cloud API.
public struct Endpoint: Sendable {
    public var baseURL: URL
    public var apiKey: String?
    public var extraHeaders: [String: String]
    public init(baseURL: URL, apiKey: String?, extraHeaders: [String: String] = [:]) {
        self.baseURL = baseURL; self.apiKey = apiKey; self.extraHeaders = extraHeaders
    }
}

/// Turns SSE events from one API into ChatEvents. One instance per response.
public protocol StreamDecoder: AnyObject {
    func decode(_ event: SSEEvent) throws -> [ChatEvent]
    /// End of the byte stream: emit anything pending, ending with `.done` if not sent yet.
    func finish() -> [ChatEvent]
}

/// A request on its way, with what reads its answer.
public struct Exchange {
    public var request: URLRequest
    public var decoder: StreamDecoder
    /// The service refused it: what to ask instead, once.
    public var instead: ((ProviderError) -> Exchange?)?
    /// The answer ended without being over: what gets the rest of it.
    public var rest: (() -> Exchange?)?

    public init(request: URLRequest, decoder: StreamDecoder) { self.request = request; self.decoder = decoder }
}

/// One cloud API's request format and stream format.
public protocol WireFormat: Sendable {
    func makeRequest(_ req: ChatRequest, endpoint: Endpoint, loader: AttachmentLoader) throws -> URLRequest
    func makeDecoder() -> StreamDecoder
    /// Both together, for a service whose answer can only be read knowing what was asked.
    func exchange(_ req: ChatRequest, endpoint: Endpoint, loader: @escaping AttachmentLoader) throws -> Exchange
}

public extension WireFormat {
    func exchange(_ req: ChatRequest, endpoint: Endpoint, loader: @escaping AttachmentLoader) throws -> Exchange {
        Exchange(request: try makeRequest(req, endpoint: endpoint, loader: loader), decoder: makeDecoder())
    }
}

// MARK: - Shared helpers

public enum Wire {
    static func jsonRequest(url: URL, body: JSONValue, headers: [String: String]) throws -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.timeoutInterval = 600
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        // in one order: what a service has read before counts only when it's the same letter for letter
        r.httpBody = try JSONSerialization.data(withJSONObject: body.anyValue, options: [.withoutEscapingSlashes, .sortedKeys])
        return r
    }

    /// Text attachments are sent inline as text.
    static func inlineText(_ a: Attachment, _ data: Data) -> String {
        guard let body = String(data: data.prefix(400_000), encoding: .utf8)
                ?? (data.count > 400_000 ? String(decoding: data.prefix(400_000), as: UTF8.self) : nil) else {
            return "[Attached file \(a.displayName): binary, \(data.count) bytes, contents not shown]"
        }
        return "Attached file \(a.displayName):\n```\n\(body)\n```"
    }

    static func missing(_ a: Attachment) -> String { "[attachment \(a.displayName) is missing]" }

    /// Tools come first in what a service reads: one in another place, and all of it is new.
    static func ordered(_ tools: [ToolSpec]) -> [ToolSpec] { tools.sorted { ($0.name, $0.description) < ($1.name, $1.description) } }

    /// Drop messages that would be empty and merge neighbours with the same wire role.
    static func mergeSameRole<T>(_ items: [(role: String, blocks: [T])]) -> [(role: String, blocks: [T])] {
        var out: [(role: String, blocks: [T])] = []
        for it in items where !it.blocks.isEmpty {
            if let last = out.last, last.role == it.role {
                out[out.count - 1].blocks += it.blocks
            } else {
                out.append(it)
            }
        }
        return out
    }

    /// Best-effort error message from an API error body.
    public static func errorMessage(from data: Data) -> String {
        if let j = JSONValue.parse(data) {
            if let m = j["error"]?["message"]?.stringValue { return m }
            if let m = j["error"]?.stringValue { return m }
            if let m = j["message"]?.stringValue { return m }
            if let m = j[0]?["error"]?["message"]?.stringValue { return m }
        }
        let s = String(decoding: data.prefix(2000), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? "empty response" : s
    }
}

// MARK: - HTTP streaming provider

/// Streams a chat completion from a cloud API over SSE.
public struct HTTPChatProvider: ChatProvider {
    public let wire: WireFormat
    public let endpoint: Endpoint
    public let loader: AttachmentLoader
    public let session: URLSession
    /// For an account that's signed in to: its key runs out every hour, so it's asked for with each reply.
    public let freshKey: (@Sendable () async throws -> String)?

    public init(wire: WireFormat, endpoint: Endpoint, loader: @escaping AttachmentLoader, session: URLSession = .shared,
                freshKey: (@Sendable () async throws -> String)? = nil) {
        self.wire = wire; self.endpoint = endpoint; self.loader = loader; self.session = session; self.freshKey = freshKey
    }

    public func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var endpoint = endpoint
                    if let freshKey { endpoint.apiKey = try await freshKey() }
                    var next: Exchange? = try wire.exchange(request, endpoint: endpoint, loader: loader)
                    while let now = next {
                        next = nil
                        let (bytes, response) = try await session.bytes(for: now.request.leaving(.model, files: request.filesBySize))
                        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                        if !(200..<300).contains(status) {
                            var body = Data()
                            for try await b in bytes { body.append(b); if body.count > 65_536 { break } }
                            let error = ProviderError(status: status, Wire.errorMessage(from: body))
                            guard let other = now.instead?(error) else { throw error }
                            next = other
                            continue
                        }
                        let decoder = now.decoder
                        var parser = SSEParser()
                        var chunk: [UInt8] = []
                        chunk.reserveCapacity(4096)
                        for try await b in bytes {
                            chunk.append(b)
                            if b == 0x0A || chunk.count >= 4096 {
                                for e in parser.feed(chunk) {
                                    for ev in try decoder.decode(e) { continuation.yield(ev) }
                                }
                                chunk.removeAll(keepingCapacity: true)
                            }
                        }
                        for e in parser.feed(chunk) + parser.finish() {
                            for ev in try decoder.decode(e) { continuation.yield(ev) }
                        }
                        next = now.rest?()
                        if next == nil { for ev in decoder.finish() { continuation.yield(ev) } }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.yield(.done(.cancelled))
                    continuation.finish()
                } catch let e as URLError where e.code == .cancelled {
                    continuation.yield(.done(.cancelled))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Run a decoder over a complete SSE body (tests, non-streaming fallbacks).
public func decodeSSE(_ body: String, with decoder: StreamDecoder) throws -> [ChatEvent] {
    var p = SSEParser()
    var out: [ChatEvent] = []
    for e in p.feed(body) + p.finish() { out += try decoder.decode(e) }
    return out + decoder.finish()
}
