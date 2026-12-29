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
    private let kept = KeptFile(HubPaths.root.appendingPathComponent("ratings.json"), "ratings", Saved())

    /// Times an answer from this model was thrown away with Regenerate.
    var redos: [String: Int] { kept.value.redos }

    private init() {}

    func noteRedo(model: String?) {
        guard let model, !model.isEmpty else { return }
        kept.change { $0.redos[model, default: 0] += 1 }
    }
}
