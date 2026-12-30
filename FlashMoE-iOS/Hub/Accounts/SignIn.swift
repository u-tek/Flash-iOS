/*
 * SignIn.swift — signing in to ChatGPT or OpenRouter: their page opens over the app, and comes
 * back to an address on this phone that's only open for that moment. What's sent is SigningIn's.
 *
 * ChatGPT's key lasts an hour, so PassKeeper has it renewed when a reply needs one, and signs out
 * at OpenAI too once an account has been removed for good.
 */

import AuthenticationServices
import CryptoKit
import Foundation
import HubKit
import Network
import UIKit

@MainActor
final class SignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    static let shared = SignIn()
    /// the page that's open
    private var session: ASWebAuthenticationSession?

    /// where the page sends the phone when it's done: this closes it
    private static let done = "flashmoe-signin"
    private static let clientAccount = "signin.chatgpt.client"

    /// A name for this phone at OpenAI. It says nothing about it, and stays the same.
    private static var host: String {
        if let h = UserDefaults.standard.string(forKey: "signin.host") { return h }
        let h = UUID().uuidString.lowercased()
        UserDefaults.standard.set(h, forKey: "signin.host")
        return h
    }

    /// Signs in and finds the models: an account ready to be added, and its pass.
    func chatGPT() async throws -> (account: ProviderConfig, pass: SigningIn.Pass) {
        let client = Keychain.get(Self.clientAccount)
        let (t, parts) = try await show { SigningIn.ChatGPT.page($0, client: client, host: Self.host, app: "Flash-MoE") }
        let (code, mine) = try SigningIn.ChatGPT.code(in: parts, of: t, client: client)
        Keychain.set(mine, for: Self.clientAccount)
        let pass = try SigningIn.Pass.read(try await PassKeeper.send(SigningIn.ChatGPT.trade(code, client: mine, t)), client: mine)
        var account = ProviderPreset.chatGPT.makeConfig()
        try await ModelLister.refresh(&account, apiKey: pass.access)
        guard !account.models.isEmpty else { throw SigningIn.Wrong("ChatGPT listed no models for this account") }
        account.favoriteModels = Array(AddingThings.suggested(account.models).prefix(3))
        return (account, pass)
    }

    /// OpenRouter makes a key for the app, with a limit you set on its page.
    func openRouter() async throws -> String {
        let (t, parts) = try await show { SigningIn.OpenRouter.page($0) }
        return try SigningIn.OpenRouter.key(try await PassKeeper.send(SigningIn.OpenRouter.trade(SigningIn.OpenRouter.code(in: parts), t)))
    }

    /// Opens the page, and waits for what it comes back with.
    private func show(_ page: (SigningIn.Try) -> URL) async throws -> (SigningIn.Try, [String: String]) {
        let door = try await Doorway.open(then: "\(Self.done)://back")
        defer { door.close() }
        let t = SigningIn.Try(port: door.port, random: { n in Data((0..<n).map { _ in UInt8.random(in: .min ... .max) }) }, sha256: { Data(SHA256.hash(data: $0)) })
        let s = ASWebAuthenticationSession(url: page(t), callback: .customScheme(Self.done)) { [weak door] _, _ in
            // closed by the page, which has been at the door by then, or by hand
            Task { try? await Task.sleep(for: .milliseconds(600)); door?.giveUp() }
        }
        s.presentationContextProvider = self
        session = s
        defer { s.cancel(); session = nil }
        guard s.start() else { throw SigningIn.Wrong("The sign-in page can’t be opened now") }
        return (t, try await door.visit())
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.keyWindow ?? scene?.windows.first ?? ASPresentationAnchor()
    }
}

/// An address on this phone, open to this phone alone, for one visit.
private final class Doorway: @unchecked Sendable {
    let port: Int
    private let listener: NWListener
    private let queue = DispatchQueue(label: "signin.door")
    /// sent to the page, so that it closes
    private let then: String
    // on the queue
    private var visitor: Result<[String: String], Error>?
    private var waiting: CheckedContinuation<[String: String], Error>?
    private var isTold = false

    private init(_ listener: NWListener, _ port: Int, _ then: String) { self.listener = listener; self.port = port; self.then = then }

    /// The first of the ports that's free.
    static func open(then: String) async throws -> Doorway {
        for port in SigningIn.ports {
            let how = NWParameters.tcp
            how.allowLocalEndpointReuse = true
            how.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: UInt16(port))!)
            guard let l = try? NWListener(using: how) else { continue }
            let door = Doorway(l, port, then)
            if await door.start() { return door }
        }
        throw SigningIn.Wrong("No port is free for the sign-in")
    }

    private func start() async -> Bool {
        listener.newConnectionHandler = { [weak self] c in self?.welcome(c) }
        return await withCheckedContinuation { (go: CheckedContinuation<Bool, Never>) in
            listener.stateUpdateHandler = { [self] state in
                guard !isTold else { return }
                switch state {
                case .ready: isTold = true; go.resume(returning: true)
                case .failed, .cancelled: isTold = true; go.resume(returning: false)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    private func welcome(_ c: NWConnection) {
        c.start(queue: queue)
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ had: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] more, _, ended, wrong in
            guard let self else { return c.cancel() }
            let all = had + (more ?? Data())
            guard all.range(of: Data("\r\n\r\n".utf8)) != nil else {
                if ended || wrong != nil || all.count > 65_536 { c.cancel() } else { read(c, all) }
                return
            }
            let parts = SigningIn.target(ofRequest: String(decoding: all, as: UTF8.self)).flatMap(SigningIn.parts)
            let answer = parts == nil ? "HTTP/1.1 404 Not Found\r\n" : "HTTP/1.1 302 Found\r\nLocation: \(then)\r\nCache-Control: no-store\r\n"
            c.send(content: Data((answer + "Content-Length: 0\r\nConnection: close\r\n\r\n").utf8), completion: .contentProcessed { _ in c.cancel() })
            if let parts { arrive(.success(parts)) }
        }
    }

    private func arrive(_ r: Result<[String: String], Error>) {
        guard visitor == nil else { return }
        visitor = r
        waiting?.resume(with: r)
        waiting = nil
    }

    func visit() async throws -> [String: String] {
        try await withCheckedThrowingContinuation { go in
            queue.async { if let v = self.visitor { go.resume(with: v) } else { self.waiting = go } }
        }
    }

    /// The page was closed and nobody came.
    func giveUp() { queue.async { self.arrive(.failure(CancellationError())) } }

    func close() { giveUp(); listener.cancel(); queue.async { self.listener.stateUpdateHandler = nil } }
}

// MARK: - the passes

/// Keeps the keys of accounts that are signed in to, and has them renewed: one at a time, because
/// a refresh token works once.
actor PassKeeper {
    static let shared = PassKeeper()
    private var renewing: [UUID: Task<String, Error>] = [:]
    private static let endingKey = "signin.ending"

    private static func account(_ id: UUID) -> String { "\(id.uuidString).pass" }

    static func pass(_ id: UUID) -> SigningIn.Pass? {
        Keychain.get(account(id)).flatMap { try? JSONDecoder().decode(SigningIn.Pass.self, from: Data($0.utf8)) }
    }

    static func keep(_ p: SigningIn.Pass?, for id: UUID) {
        Keychain.set(p.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }, for: account(id))
    }

    static func send(_ r: URLRequest) async throws -> Data {
        let (data, answer) = try await URLSession.shared.data(for: r)
        let status = (answer as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw ProviderError(status: status, Wire.errorMessage(from: data)) }
        return data
    }

    /// The key for a reply that's about to be asked for.
    func key(_ id: UUID) async throws -> String {
        if let t = renewing[id] { return try await t.value }
        guard let p = Self.pass(id) else { throw ProviderError("Sign in to ChatGPT again, in Settings → Models → Accounts") }
        if p.isGood() { return p.access }
        let t = Task { () throws -> String in
            do {
                let new = try SigningIn.Pass.read(try await Self.send(SigningIn.ChatGPT.renew(p.refresh, client: p.client)), client: p.client, before: p)
                Self.keep(new, for: id)
                return new.access
            } catch let e as ProviderError where [400, 401, 403].contains(e.status) {
                throw ProviderError("ChatGPT signed this phone out. Sign in again, in Settings → Models → Accounts")
            }
        }
        renewing[id] = t
        defer { renewing[id] = nil }
        return try await t.value
    }

    /// The account was removed. It can come back for a few seconds; then it's signed out at OpenAI too.
    nonisolated static func ends(_ id: UUID) {
        let d = UserDefaults.standard
        d.set((d.stringArray(forKey: endingKey) ?? []) + [id.uuidString], forKey: endingKey)
        Task { try? await Task.sleep(for: .seconds(15)); await shared.sweep() }
    }

    /// Signs out what was removed. What can't be reached now is tried again when the app opens.
    func sweep() async {
        let ending = UserDefaults.standard.stringArray(forKey: Self.endingKey) ?? []
        guard !ending.isEmpty else { return }
        let here = await MainActor.run { Set(HubServices.shared.providers.providers.map(\.id)) }
        var left: [String] = []
        for s in ending {
            guard let id = UUID(uuidString: s), !here.contains(id), let p = Self.pass(id) else { continue }
            do {
                let about = JSONValue.parse(try await Self.send(URLRequest(url: URL(string: SigningIn.ChatGPT.about)!)))
                if let r = about?["revocation_endpoint"]?.stringValue.flatMap({ SigningIn.ChatGPT.end(p.refresh, client: p.client, at: $0) }) { _ = try await Self.send(r) }
                Self.keep(nil, for: id)
            } catch { left.append(s) }
        }
        UserDefaults.standard.set(left, forKey: Self.endingKey)
    }
}
