/*
 * LiveWork.swift — what the model answering a chat is putting out this moment (HubKit's
 * LiveDraft), for the window that opens under "Thinking" and "Writing" (LiveWindow). Views
 * hear when it turns to something else; the window itself looks a few times a second, so a
 * closed one costs nothing.
 */

import SwiftUI
import Observation
import os
import HubKit

@MainActor
@Observable
final class LiveWork {
    static let shared = LiveWork()

    enum Doing: Equatable, Sendable { case thinking, words, call(file: String?) }

    private(set) var doing: Doing?
    /// The window is open. It stays the way it was left.
    private(set) var isOpen = UserDefaults.standard.bool(forKey: LiveWork.openKey)
    private nonisolated static let openKey = "hub.liveOpen"

    func toggle() {
        Feel.tick()
        withAnimation(Theme.Motion.quick) { isOpen.toggle() }
        UserDefaults.standard.set(isOpen, forKey: Self.openKey)
    }

    private nonisolated static let draft = OSAllocatedUnfairLock(initialState: LiveDraft())
    nonisolated static var now: LiveDraft { draft.withLock { $0 } }

    /// From any thread, in order. Nil: the model starts on something new, or is done.
    nonisolated static func take(_ ev: ChatEvent?) {
        let (before, after) = draft.withLock { d -> (Doing?, Doing?) in
            let before = what(d)
            if let ev { d.add(ev) } else { d = LiveDraft() }
            return (before, what(d))
        }
        guard before != after else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { shared.doing = after } }
    }

    private nonisolated static func what(_ d: LiveDraft) -> Doing? {
        switch d.kind {
        case .thinking: return d.isBlank ? nil : .thinking
        case .words: return d.isBlank ? nil : .words
        case .call:
            // a search or a reminder is over before it could be read
            guard !d.isDone, d.file != nil || d.text.utf8.count > 300 else { return nil }
            return .call(file: d.file)
        }
    }
}
