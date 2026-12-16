/*
 * ModelRatings.swift — your thumbs up/down on answers, and how often you asked
 * a model again. Feeds the leaderboard (Settings → Your model leaderboard),
 * which also uses speed and token counts already kept with each message.
 */

import Foundation
import Observation
import HubKit

@MainActor
@Observable
final class ModelRatings {
    static let shared = ModelRatings()

    struct Vote: Codable, Hashable {
        var model: String
        var up: Bool
        var date: Date
    }

    private struct Saved: Codable {
        var votes: [UUID: Vote] = [:]
        var redos: [String: Int] = [:]
    }

    private(set) var votes: [UUID: Vote] = [:]
    /// Times an answer from this model was thrown away with Regenerate.
    private(set) var redos: [String: Int] = [:]

    private let file = HubPaths.root.appendingPathComponent("ratings.json")

    private init() {
        if let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            votes = s.votes; redos = s.redos
        }
    }

    func vote(for message: UUID) -> Bool? { votes[message]?.up }

    /// Tapping the same thumb again takes the vote back.
    func setVote(_ up: Bool, message: Message) {
        guard let model = message.modelLabel else { return }
        if votes[message.id]?.up == up { votes[message.id] = nil }
        else { votes[message.id] = Vote(model: model, up: up, date: Date()) }
        save()
    }

    func noteRedo(model: String?) {
        guard let model, !model.isEmpty else { return }
        redos[model, default: 0] += 1
        save()
    }

    func reset() { votes = [:]; redos = [:]; save() }

    private func save() {
        if let d = try? JSONEncoder().encode(Saved(votes: votes, redos: redos)) { try? d.write(to: file, options: .atomic) }
    }

    // MARK: leaderboard

    struct Row: Identifiable, Hashable {
        var id: String { model }
        var model: String
        var answers = 0
        var up = 0
        var down = 0
        var redos = 0
        var speedSum = 0.0
        var speedCount = 0
        var outputTokens = 0
        var usd: Double?
        var lastUsed = Date.distantPast

        var speed: Double? { speedCount > 0 ? speedSum / Double(speedCount) : nil }
        /// Share of rated answers you liked, nil with no votes.
        var liked: Double? { up + down > 0 ? Double(up) / Double(up + down) : nil }
        /// Ranking score: thumbs count fully, redos count half against;
        /// shrunk toward neutral until there are a few signals (Bayesian average).
        var score: Double {
            let good = Double(up), bad = Double(down) + 0.5 * Double(redos)
            return (good + 1) / (good + bad + 2)
        }
    }

    func leaderboard(conversations: [Conversation], spend: [SpendEntry]) -> [Row] {
        var rows: [String: Row] = [:]
        for c in conversations {
            for m in c.messages where m.role == .assistant {
                guard let label = m.modelLabel, label != "Image", m.error == nil else { continue }
                var r = rows[label] ?? Row(model: label)
                r.answers += 1
                if let t = m.tokensPerSecond, t > 0 { r.speedSum += t; r.speedCount += 1 }
                if let u = m.usage { r.outputTokens += u.outputTokens }
                if m.createdAt > r.lastUsed { r.lastUsed = m.createdAt }
                rows[label] = r
            }
        }
        for v in votes.values {
            var r = rows[v.model] ?? Row(model: v.model)
            if v.up { r.up += 1 } else { r.down += 1 }
            rows[v.model] = r
        }
        for (model, n) in redos {
            var r = rows[model] ?? Row(model: model)
            r.redos += n
            rows[model] = r
        }
        for e in spend {
            guard let usd = e.usd, var r = rows[e.model] else { continue }
            r.usd = (r.usd ?? 0) + usd
            rows[e.model] = r
        }
        return Array(rows.values)
    }
}
