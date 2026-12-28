/*
 * JournalLock.swift — Face ID in front of the journal, when that's switched on. The phone's
 * passcode works too. It locks again when the app is left.
 */

import HubKit
import LocalAuthentication
import SwiftUI

@MainActor
@Observable
final class JournalLock {
    static let shared = JournalLock()
    private(set) var isUnlocked = false
    @ObservationIgnored private var asking = false
    /// It came up by itself already: after a cancel, only the button asks again.
    @ObservationIgnored private var offered = false

    var isShut: Bool { JournalStore.shared.settings.locked && !isUnlocked && !UIDemo.isOn }

    static var name: String {
        let c = LAContext()
        _ = c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return switch c.biometryType { case .faceID: "Face ID"; case .touchID: "Touch ID"; default: "Passcode" }
    }

    func unlock(_ why: String = "Open your journal") async -> Bool {
        guard !asking else { return false }
        asking = true
        defer { asking = false }
        let c = LAContext()
        // without a passcode on the phone there's nothing to check, and nobody should be locked out of their own journal
        guard c.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { isUnlocked = true; ProfileShelf.shared.journalTurned(); return true }
        let ok = (try? await c.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: why)) ?? false
        if ok { isUnlocked = true; ProfileShelf.shared.journalTurned() }
        return ok
    }

    func shut() {
        if isUnlocked { ProfileShelf.shared.journalTurned() }
        isUnlocked = false; offered = false
    }

    /// When a page of the journal is opened, or the app comes back to one.
    func offer() {
        guard isShut, !offered else { return }
        offered = true
        Task { _ = await unlock() }
    }
}

/// Around every page of the journal.
struct JournalDoor: ViewModifier {
    @State private var lock = JournalLock.shared
    @State private var store = JournalStore.shared
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        Group {
            if lock.isShut || !store.isOpen { shut } else { content }
        }
        // what the app switcher shows
        .overlay { if store.settings.locked, phase != .active, !UIDemo.isOn { Theme.Palette.background.ignoresSafeArea() } }
        .onChange(of: phase, initial: true) { _, p in
            if p == .background { lock.shut() }
            if p == .active { store.open(); lock.offer() }
            if p == .active, !lock.isShut { HealthDays.shared.read() }
        }
        .onChange(of: lock.isShut) { _, shut in if !shut { HealthDays.shared.read() } }
    }

    private var shut: some View {
        VStack(spacing: Theme.Space.xxl) {
            Image(systemName: "lock").font(.system(size: 34, weight: .light)).foregroundStyle(Theme.Palette.textSecondary)
            if lock.isShut { Button("Unlock") { Task { _ = await lock.unlock() } }.buttonStyle(.pillMain) }
        }
        .clearOfFold(at: .center)
        .screenBackground()
        .navigationTitle(NavItem.journal.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
