import Foundation

/// A tool offered by an MCP server.
public struct MCPToolInfo: Sendable, Equatable {
    public var name: String
    public var description: String
    public var inputSchema: JSONValue
    /// It does more than look something up.
    public var changes = false
}

public struct MCPCallResult: Sendable {
    public var text: String
    public var isError: Bool
    public var images: [(data: Data, mimeType: String)]
}

/// Minimal Model Context Protocol client over Streamable HTTP
/// (https://modelcontextprotocol.io/specification/2025-06-18/basic/transports):
/// JSON-RPC requests POSTed to one URL; replies come as JSON or as an SSE stream.
public actor MCPClient {
    public static let protocolVersion = "2025-06-18"
    public let url: URL
    private let headers: [String: String]
    private let session: URLSession
    private var sessionId: String?
    private var nextId = 1
    private var initialized = false
    public private(set) var serverName: String?

    public init(url: URL, headers: [String: String] = [:], session: URLSession = .shared) {
        self.url = url; self.headers = headers; self.session = session
    }

    public func connect() async throws {
        if initialized { return }
        let result = try await request("initialize", params: [
            "protocolVersion": .string(Self.protocolVersion),
            "capabilities": .object([:]),
            "clientInfo": ["name": "flashmoe-ios", "version": "1.0"],
        ])
        serverName = result["serverInfo"]?["name"]?.stringValue
        try await notify("notifications/initialized")
        initialized = true
    }

    public func listTools() async throws -> [MCPToolInfo] {
        try await connect()
        var tools: [MCPToolInfo] = []
        var cursor: String?
        repeat {
            let result = try await request("tools/list", params: cursor.map { ["cursor": .string($0)] } ?? [:])
            for t in result["tools"]?.arrayValue ?? [] {
                guard let name = t["name"]?.stringValue else { continue }
                tools.append(MCPToolInfo(name: name, description: t["description"]?.stringValue ?? "",
                                         inputSchema: t["inputSchema"] ?? ["type": "object", "properties": .object([:])],
                                         changes: AddingThings.changes(name, readOnly: t["annotations"]?["readOnlyHint"]?.boolValue,
                                                                       destructive: t["annotations"]?["destructiveHint"]?.boolValue)))
            }
            cursor = result["nextCursor"]?.stringValue
        } while cursor != nil && tools.count < 500
        return tools
    }

    public func callTool(_ name: String, arguments: JSONValue) async throws -> MCPCallResult {
        try await connect()
        let result = try await request("tools/call", params: ["name": .string(name), "arguments": arguments.objectValue.map { .object($0) } ?? .object([:])])
        return Self.parseCallResult(result)
    }

    public static func parseCallResult(_ result: JSONValue) -> MCPCallResult {
        var texts: [String] = []
        var images: [(Data, String)] = []
        for c in result["content"]?.arrayValue ?? [] {
            switch c["type"]?.stringValue {
            case "text": texts.append(c["text"]?.stringValue ?? "")
            case "image":
                if let d = c["data"]?.stringValue.flatMap({ Data(base64Encoded: $0) }) {
                    images.append((d, c["mimeType"]?.stringValue ?? "image/png"))
                }
            case "resource":
                if let t = c["resource"]?["text"]?.stringValue { texts.append(t) }
            case "resource_link":
                texts.append("[\(c["name"]?.stringValue ?? "resource")](\(c["uri"]?.stringValue ?? ""))")
            default: break
            }
        }
        if texts.isEmpty, let structured = result["structuredContent"] { texts.append(structured.jsonString) }
        return MCPCallResult(text: texts.joined(separator: "\n"), isError: result["isError"]?.boolValue ?? false,
                             images: images.map { (data: $0.0, mimeType: $0.1) })
    }

    // MARK: transport

    private func makeRequest(_ body: JSONValue) throws -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.timeoutInterval = 120
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        r.setValue(Self.protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        if let s = sessionId { r.setValue(s, forHTTPHeaderField: "Mcp-Session-Id") }
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        r.httpBody = try JSONSerialization.data(withJSONObject: body.anyValue, options: [.withoutEscapingSlashes])
        return r
    }

    private func notify(_ method: String) async throws {
        let (_, resp) = try await session.data(for: makeRequest(["jsonrpc": "2.0", "method": .string(method)]).leaving(.server))
        if let s = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Mcp-Session-Id") { sessionId = s }
    }

    private func request(_ method: String, params: [String: JSONValue]) async throws -> JSONValue {
        let id = nextId
        nextId += 1
        let body: JSONValue = ["jsonrpc": "2.0", "id": .number(Double(id)), "method": .string(method), "params": .object(params)]
        let (data, resp) = try await session.data(for: makeRequest(body).leaving(.server))
        let http = resp as? HTTPURLResponse
        if let s = http?.value(forHTTPHeaderField: "Mcp-Session-Id") { sessionId = s }
        let status = http?.statusCode ?? 0
        if status == 401 || status == 403 {
            throw ProviderError(status: status, "The MCP server refused access. Check the token in its settings.")
        }
        guard (200..<300).contains(status) else { throw ProviderError(status: status, Wire.errorMessage(from: data)) }
        let contentType = http?.value(forHTTPHeaderField: "Content-Type") ?? ""
        return try Self.extractResult(data, contentType: contentType, id: id)
    }

    /// Find the JSON-RPC response for `id` in a JSON or SSE body.
    public static func extractResult(_ data: Data, contentType: String, id: Int) throws -> JSONValue {
        var messages: [JSONValue] = []
        if contentType.contains("text/event-stream") {
            var p = SSEParser()
            for e in p.feed(Array(data)) + p.finish() { if let j = JSONValue.parse(e.data) { messages.append(j) } }
        } else if let j = JSONValue.parse(data) {
            messages = j.arrayValue ?? [j]
        }
        for m in messages where m["id"]?.intValue == id {
            if let err = m["error"] {
                throw ProviderError(err["message"]?.stringValue ?? err.jsonString)
            }
            return m["result"] ?? .object([:])
        }
        throw ProviderError("The MCP server sent no reply to \(id).")
    }
}

/// Tool names must fit OpenAI/Anthropic rules (^[a-zA-Z0-9_-]{1,64}$).
public func mcpToolName(server: String, tool: String) -> String {
    func clean(_ s: String) -> String {
        String(s.map { $0.isLetter && $0.isASCII || $0.isNumber && $0.isASCII || $0 == "_" || $0 == "-" ? $0 : "_" })
    }
    let s = clean(server).prefix(20)
    return String("\(s)__\(clean(tool))".prefix(64))
}
