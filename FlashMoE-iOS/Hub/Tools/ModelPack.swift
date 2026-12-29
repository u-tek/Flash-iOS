/*
 * ModelPack.swift — a small model the app fetches once and loads when it's needed (the voice,
 * dictation): where it is (to download, on its way, loading, ready), downloads on Wi-Fi by
 * itself or on any network when asked, and lets go of it when the phone is short of memory.
 */

import Foundation
import Network
import Observation
import UIKit

@MainActor
@Observable
final class ModelPack {
    enum State: Equatable {
        case missing, downloading(Double), stored, loading, ready
        case failed(String)
    }

    let name: String
    let size: String
    private(set) var state: State
    /// The setting asks for it.
    @ObservationIgnored private let wanted: @MainActor () -> Bool
    /// It's in use right now.
    @ObservationIgnored private let busy: @MainActor () -> Bool
    @ObservationIgnored private let onPhone: () -> Bool
    @ObservationIgnored private let load: @Sendable (@escaping @Sendable (Double) -> Void) async throws -> Void
    @ObservationIgnored private let unload: @MainActor () -> Void
    @ObservationIgnored private var work: Task<Void, Never>?

    init(_ name: String, size: String, wanted: @escaping @MainActor () -> Bool, busy: @escaping @MainActor () -> Bool, onPhone: @escaping () -> Bool,
         load: @escaping @Sendable (@escaping @Sendable (Double) -> Void) async throws -> Void, unload: @escaping @MainActor () -> Void) {
        self.name = name; self.size = size; self.wanted = wanted; self.busy = busy; self.onPhone = onPhone; self.load = load; self.unload = unload
        state = onPhone() ? .stored : .missing
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.letGo() }
        }
    }

    var isOnPhone: Bool {
        switch state {
        case .stored, .loading, .ready: return true
        case .missing, .downloading, .failed: return false
        }
    }

    /// It's about to be used: loads it, and downloads it first on Wi-Fi. On mobile data that
    /// waits for `get()`.
    func warmUp() {
        guard !UIDemo.isOn, wanted(), work == nil, state != .ready else { return }
        if onPhone() { start(); return }
        work = Task {
            let free = await Self.onFreeNetwork()
            work = nil
            if free { start(watching: true) }
        }
    }

    /// The user asked for it, on whatever network.
    func get() {
        guard work == nil, state != .ready else { return }
        start()
    }

    /// True once it's loaded. Waits a moment for one that's on the phone, not for a download.
    func readySoon() async -> Bool {
        if state == .ready { return true }
        warmUp()
        guard onPhone() else { return false }
        for _ in 0..<30 where state == .stored || state == .loading { try? await Task.sleep(for: .milliseconds(100)) }
        return state == .ready
    }

    /// True once it's loaded, however long its download takes. `asked`: on any network; else only on Wi-Fi.
    func ready(asked: Bool) async -> Bool {
        for _ in 0..<3 where state != .ready {
            if asked { get() } else { warmUp() }
            try? await Task.sleep(for: .milliseconds(400))   // it looks which network this is first
            while isComing, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
            if Task.isCancelled { return false }
        }
        return state == .ready
    }

    private var isComing: Bool {
        switch state {
        case .downloading, .loading: return true
        case .missing, .stored, .ready, .failed: return false
        }
    }

    /// `watching`: the download stops if the phone leaves Wi-Fi.
    private func start(watching: Bool = false) {
        state = onPhone() ? .loading : .downloading(0)
        work = Task {
            var guardian: Task<Void, Never>?
            if watching {
                guardian = Task {
                    for await p in NWPathMonitor() where p.status == .satisfied && (p.isExpensive || p.isConstrained) {
                        if case .downloading = state { work?.cancel() }
                    }
                }
            }
            do {
                try await load { f in Task { @MainActor [weak self] in self?.progress(f) } }
                state = .ready
            } catch {
                // left Wi-Fi: what's there stays, and the rest waits for a tap
                state = Task.isCancelled ? .missing : .failed(error.localizedDescription)
                DiagnosticsCenter.shared.log("[\(name)] \(error.localizedDescription)")
            }
            guardian?.cancel()
            work = nil
        }
    }

    private func progress(_ f: Double) {
        guard case .downloading(let old) = state else { return }
        if f >= 1 { state = .loading } else if f - old >= 0.01 { state = .downloading(f) }
    }

    /// Out of memory until it's needed again, unless it's in use.
    func letGo() {
        guard state == .ready, !busy() else { return }
        state = .stored
        unload()
    }

    /// Its files were deleted.
    func gone() {
        if state == .ready { unload() }
        state = onPhone() ? .stored : .missing
    }

    /// Wi-Fi or a cable, without Low Data Mode.
    static func onFreeNetwork() async -> Bool {
        for await p in NWPathMonitor() { return p.status == .satisfied && !p.isExpensive && !p.isConstrained }
        return false
    }

    /// Screenshot mode.
    func demo(_ s: State) { state = s }
}
