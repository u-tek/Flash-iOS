/*
 * PhoneLock.swift — what may be done while the phone is locked. A talk or a question begun then
 * (the Action button, Siri) gets an answer, but nothing that's kept in the app: no chats, no
 * pages, and not what it knows about its owner. That comes back once the phone is unlocked.
 */

import HubKit
import UIKit

@MainActor
enum PhoneLock {
    static let unlockFirst = "Unlock the phone first."

    static var isLocked: Bool { !UIDemo.isOn && !UIApplication.shared.isProtectedDataAvailable }

    /// Chats begun with the phone locked.
    private static var begun: Set<UUID> = []

    static func began(_ chat: UUID) { if isLocked { begun.insert(chat) } }

    /// Whoever talks in this chat may not be the phone's owner.
    static func isShut(_ chat: UUID) -> Bool { begun.contains(chat) && isLocked }
}
