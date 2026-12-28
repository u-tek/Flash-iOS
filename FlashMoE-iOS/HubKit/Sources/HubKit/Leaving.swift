/*
 * Leaving.swift — the one way out: every request that has something of the user's in it is sent
 * as `session.data(for: try request.leaving(.search))`. It's put in the outbox (SentLog), and it's
 * turned back when it comes from a sealed chat. tools/check/leaves.py names a request that isn't.
 */

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public extension URLRequest {
    /// `to`: the name people know, where the address alone doesn't say it. `files`: see `SentWords.parts`.
    func leaving(_ kind: SentKind, to name: String? = nil, files: [Int: String] = [:], log: SentLog = .shared) throws -> URLRequest {
        let secrets = SentWords.secrets(in: allHTTPHeaderFields ?? [:])
        let address = url?.absoluteString ?? "", method = httpMethod ?? "GET", body = httpBody ?? Data(), type = value(forHTTPHeaderField: "Content-Type")
        try log.leaves(kind, to: url?.host ?? "", name: name) {
            [SentPart(.address, "\(method) \(SentWords.address(address, secrets: secrets))")] + SentWords.parts(of: body, type: type, secrets: secrets, files: files)
        }
        return self
    }
}

public extension ChatRequest {
    /// What goes along, by size, so the outbox can call a picture by its name.
    var filesBySize: [Int: String] {
        var out: [Int: String] = [:]
        for m in messages { for p in m.parts { if case .attachment(let a) = p { out[a.byteCount] = a.displayName } } }
        return out
    }
}
