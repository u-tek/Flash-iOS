// HTTPServer — a small HTTP/1.1 + WebSocket server on swift-nio, enough for the
// ComfyUI frontend: requests are read whole (uploads up to a limit), handled off
// the event loop, and answered in order; /ws upgrades to a WebSocket.

import Foundation
import NIOCore
import NIOPosix
import NIOHTTP1
import NIOWebSocket

public struct HTTPRequest {
    public var method: String
    public var path: String            // percent-decoded, no query
    public var rawPath: String         // as sent
    public var query: [String: String]
    public var headers: [(String, String)]
    public var body: Data

    public func header(_ name: String) -> String? {
        headers.first { $0.0.caseInsensitiveCompare(name) == .orderedSame }?.1
    }

    static func parse(uri: String) -> (raw: String, path: String, query: [String: String]) {
        let parts = uri.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let raw = String(parts.first ?? "/")
        var q: [String: String] = [:]
        if parts.count > 1 {
            for pair in parts[1].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let k = decode(String(kv[0]))
                q[k] = kv.count > 1 ? decode(String(kv[1])) : ""
            }
        }
        return (raw, decode(raw, plus: false), q)
    }

    static func decode(_ s: String, plus: Bool = true) -> String {
        let t = plus ? s.replacingOccurrences(of: "+", with: " ") : s
        return t.removingPercentEncoding ?? t
    }
}

public struct HTTPResponse {
    public var status: Int
    public var headers: [(String, String)]
    public var body: Data

    public init(status: Int = 200, headers: [(String, String)] = [], body: Data = Data()) {
        self.status = status; self.headers = headers; self.body = body
    }

    public static func json(_ value: Any, status: Int = 200) -> HTTPResponse {
        HTTPResponse(status: status, headers: [("Content-Type", "application/json; charset=utf-8")], body: JSONText.data(value))
    }

    public static func text(_ s: String, status: Int = 200, type: String = "text/plain; charset=utf-8") -> HTTPResponse {
        HTTPResponse(status: status, headers: [("Content-Type", type)], body: Data(s.utf8))
    }

    public static func status(_ code: Int) -> HTTPResponse { HTTPResponse(status: code) }
}

/// What the server does with requests and sockets.
protocol HTTPApp: AnyObject, Sendable {
    func handle(_ request: HTTPRequest) async -> HTTPResponse
    func socketOpened(_ socket: WebSocketClient, clientId: String?)
    func socketMessage(_ socket: WebSocketClient, text: String)
    func socketClosed(_ socket: WebSocketClient)
    var maxBodyBytes: Int { get }
}

/// One WebSocket connection; send from any thread.
public final class WebSocketClient: @unchecked Sendable {
    public internal(set) var id: String
    let channel: Channel

    init(id: String, channel: Channel) { self.id = id; self.channel = channel }

    public func send(text: String) {
        var buf = channel.allocator.buffer(capacity: text.utf8.count)
        buf.writeString(text)
        channel.writeAndFlush(WebSocketFrame(fin: true, opcode: .text, data: buf), promise: nil)
    }

    public func send(binary: Data) {
        var buf = channel.allocator.buffer(capacity: binary.count)
        buf.writeBytes(binary)
        channel.writeAndFlush(WebSocketFrame(fin: true, opcode: .binary, data: buf), promise: nil)
    }

    public func close() { channel.close(promise: nil) }
}

final class HTTPServer: @unchecked Sendable {
    private let app: HTTPApp
    private var group: MultiThreadedEventLoopGroup?
    private var channel: Channel?

    init(app: HTTPApp) { self.app = app }

    /// Starts listening; returns the port (useful with port 0).
    func start(host: String, port: Int) throws -> Int {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 2)
        let app = self.app
        let upgrader = NIOWebSocketServerUpgrader(
            maxFrameSize: 1 << 22,
            shouldUpgrade: { channel, head in
                let path = HTTPRequest.parse(uri: head.uri).path
                let ok = path == "/ws" || path == "/api/ws"
                return channel.eventLoop.makeSucceededFuture(ok ? HTTPHeaders() : nil)
            },
            upgradePipelineHandler: { channel, head in
                let q = HTTPRequest.parse(uri: head.uri).query
                let cid = q["clientId"].flatMap { $0.isEmpty ? nil : $0 }
                return channel.pipeline.addHandler(WebSocketHandler(app: app, clientId: cid))
            })

        let bootstrap = ServerBootstrap(group: group)
            .serverChannelOption(ChannelOptions.backlog, value: 64)
            .serverChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelInitializer { channel in
                let http = HTTPHandler(app: app)
                let config: NIOHTTPServerUpgradeSendableConfiguration = (
                    upgraders: [upgrader],
                    completionHandler: { ctx in ctx.pipeline.removeHandler(http, promise: nil) })
                return channel.pipeline.configureHTTPServerPipeline(withServerUpgrade: config).flatMap {
                    channel.pipeline.addHandler(http)
                }
            }
            .childChannelOption(ChannelOptions.socketOption(.so_reuseaddr), value: 1)
            .childChannelOption(ChannelOptions.maxMessagesPerRead, value: 16)

        do {
            let ch = try bootstrap.bind(host: host, port: port).wait()
            self.group = group
            self.channel = ch
            return ch.localAddress?.port ?? port
        } catch {
            try? group.syncShutdownGracefully()
            throw error
        }
    }

    func stop() {
        try? channel?.close().wait()
        try? group?.syncShutdownGracefully()
        channel = nil; group = nil
    }
}

private final class HTTPHandler: ChannelInboundHandler, RemovableChannelHandler, @unchecked Sendable {
    typealias InboundIn = HTTPServerRequestPart
    typealias OutboundOut = HTTPServerResponsePart

    private let app: HTTPApp
    private var head: HTTPRequestHead?
    private var body: ByteBuffer?
    private var tooLarge = false

    init(app: HTTPApp) { self.app = app }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        switch unwrapInboundIn(data) {
        case .head(let h):
            head = h
            body = context.channel.allocator.buffer(capacity: 0)
            tooLarge = false
        case .body(var part):
            guard !tooLarge else { return }
            if (body?.readableBytes ?? 0) + part.readableBytes > app.maxBodyBytes {
                tooLarge = true
                body = nil
                return
            }
            body?.writeBuffer(&part)
        case .end:
            guard let head else { return }
            self.head = nil
            let keepAlive = head.isKeepAlive
            if tooLarge {
                write(context: context, HTTPResponse.text("Request too large", status: 413), keepAlive: false, head: head)
                return
            }
            var buf = body ?? context.channel.allocator.buffer(capacity: 0)
            body = nil
            let bytes = buf.readBytes(length: buf.readableBytes) ?? []
            let (raw, path, query) = HTTPRequest.parse(uri: head.uri)
            let req = HTTPRequest(method: head.method.rawValue, path: path, rawPath: raw, query: query,
                                  headers: head.headers.map { ($0.name, $0.value) }, body: Data(bytes))
            let loop = context.eventLoop
            let bound = NIOLoopBound(context, eventLoop: loop)
            let app = self.app
            Task.detached {
                let resp = await app.handle(req)
                loop.execute { self.write(context: bound.value, resp, keepAlive: keepAlive, head: head) }
            }
        }
    }

    private func write(context: ChannelHandlerContext, _ r: HTTPResponse, keepAlive: Bool, head: HTTPRequestHead) {
        var headers = HTTPHeaders()
        for (k, v) in r.headers { headers.add(name: k, value: v) }
        headers.replaceOrAdd(name: "Content-Length", value: String(r.body.count))
        headers.replaceOrAdd(name: "Connection", value: keepAlive ? "keep-alive" : "close")
        let status = HTTPResponseStatus(statusCode: r.status)
        context.write(wrapOutboundOut(.head(HTTPResponseHead(version: head.version, status: status, headers: headers))),
                      promise: nil)
        if head.method != .HEAD, !r.body.isEmpty {
            var buf = context.channel.allocator.buffer(capacity: r.body.count)
            buf.writeBytes(r.body)
            context.write(wrapOutboundOut(.body(.byteBuffer(buf))), promise: nil)
        }
        let promise: EventLoopPromise<Void>? = keepAlive ? nil : context.eventLoop.makePromise()
        context.writeAndFlush(wrapOutboundOut(.end(nil)), promise: promise)
        if let promise {
            let ch = context.channel
            promise.futureResult.whenComplete { _ in ch.close(promise: nil) }
        }
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        context.close(promise: nil)
    }
}

private final class WebSocketHandler: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = WebSocketFrame
    typealias OutboundOut = WebSocketFrame

    private let app: HTTPApp
    private let clientId: String?
    private var socket: WebSocketClient?
    private var fragments: ByteBuffer?
    private var closing = false

    init(app: HTTPApp, clientId: String?) { self.app = app; self.clientId = clientId }

    func handlerAdded(context: ChannelHandlerContext) {
        let s = WebSocketClient(id: clientId ?? UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
                                channel: context.channel)
        socket = s
        let app = self.app, cid = clientId
        DispatchQueue.global().async { app.socketOpened(s, clientId: cid) }
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let frame = unwrapInboundIn(data)
        switch frame.opcode {
        case .text, .continuation:
            var d = frame.unmaskedData
            if frame.opcode == .text { fragments = context.channel.allocator.buffer(capacity: d.readableBytes) }
            fragments?.writeBuffer(&d)
            if frame.fin, var all = fragments {
                fragments = nil
                let text = all.readString(length: all.readableBytes) ?? ""
                if let s = socket {
                    let app = self.app
                    DispatchQueue.global().async { app.socketMessage(s, text: text) }
                }
            }
        case .ping:
            var d = frame.unmaskedData
            var buf = context.channel.allocator.buffer(capacity: d.readableBytes)
            buf.writeBuffer(&d)
            context.writeAndFlush(wrapOutboundOut(WebSocketFrame(fin: true, opcode: .pong, data: buf)), promise: nil)
        case .connectionClose:
            if !closing {
                closing = true
                var d = frame.unmaskedData
                let code = d.readSlice(length: min(2, d.readableBytes)) ?? context.channel.allocator.buffer(capacity: 0)
                let ch = context.channel
                context.writeAndFlush(wrapOutboundOut(WebSocketFrame(fin: true, opcode: .connectionClose, data: code)))
                    .whenComplete { _ in ch.close(promise: nil) }
            }
        default:
            break
        }
    }

    func channelInactive(context: ChannelHandlerContext) {
        if let s = socket {
            socket = nil
            let app = self.app
            DispatchQueue.global().async { app.socketClosed(s) }
        }
        context.fireChannelInactive()
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        context.close(promise: nil)
    }
}
