/*
 * CompanionPictures.swift — portraits and photos of a companion, drawn on the phone.
 */

import Foundation
import HubKit

@MainActor
final class CompanionPictures {
    static let shared = CompanionPictures()

    /// The models for it are on this phone.
    static var canDraw: Bool { false }

    /// Asked for while a reply is being written. It's drawn when that's done, since a phone holds one big model at a time.
    func ask(_ id: UUID, scene: String) async -> ToolOutput {
        guard Self.canDraw, let c = CompanionStore.shared.companion(id) else { return .error("You can't send photos right now.") }
        guard CompanionPhoto.prompt(c, scene: scene) != nil else { return .error("Not a photo you'd send: photos are of you, dressed. Say so lightly.") }
        return ToolOutput("It's on its way.")
    }
}
