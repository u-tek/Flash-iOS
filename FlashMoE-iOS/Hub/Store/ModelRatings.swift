/*
 * ModelRatings.swift — how often an answer of a model was asked for again: it counts
 * against the model in the Models page's "Smartest" order.
 */

import Foundation
import Observation
import HubKit

@MainActor
@Observable
final class ModelRatings {
    static let shared = ModelRatings()

    private struct Saved: Codable { var redos: [String: Int] = [:] }

    /// Times an answer from this model was thrown away with Regenerate.
    private(set) var redos: [String: Int] = [:]

    private let file = HubPaths.root.appendingPathComponent("ratings.json")

    private init() {
        if let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            redos = s.redos
        }
    }

    func noteRedo(model: String?) {
        guard let model, !model.isEmpty else { return }
        redos[model, default: 0] += 1
        save()
    }

    private func save() {
        if let d = try? JSONEncoder().encode(Saved(redos: redos)) { try? d.write(to: file, options: .atomic) }
    }
}
