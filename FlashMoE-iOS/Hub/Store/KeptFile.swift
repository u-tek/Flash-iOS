/*
 * KeptFile.swift — what a store keeps in one file. Before the phone was unlocked for the first time
 * it can't be opened: it's tried again whenever it's wanted, and nothing is written over it until
 * then (SafeFile in HubKit).
 */

import Foundation
import HubKit
import Observation

@MainActor
@Observable
final class KeptFile<T: Codable> {
    private var held: T
    @ObservationIgnored private var file: SafeFile<T>
    @ObservationIgnored private var writing: Task<Void, Never>?
    /// What Diagnostics calls it.
    private let name: String

    init(_ url: URL, _ name: String, _ empty: T, decode: ((Data) throws -> T)? = nil) {
        self.name = name
        held = empty
        file = SafeFile(url, decode: decode)
        read()
    }

    private func read() {
        if let v = file.read() { held = v }
        if file.isAside { DiagnosticsCenter.shared.recordError(name, "couldn't be read and was put aside") }
    }

    var value: T {
        get {
            if file.isShut { read() }
            return held
        }
        set { held = newValue }
    }
    /// It couldn't be opened yet.
    var isShut: Bool {
        if file.isShut { read() }
        return file.isShut
    }

    func change(_ how: (inout T) -> Void) {
        how(&value)
        save()
    }

    func save() {
        do { try file.write(held) } catch { failed(error) }
    }
    /// Away from the screen, one after another: for what's long.
    func saveLater() {
        let now = held, file = file, before = writing
        writing = Task.detached(priority: .utility) {
            await before?.value
            do { try file.write(now) } catch { await self.failed(error) }
        }
    }
    private func failed(_ e: Error) { DiagnosticsCenter.shared.recordError(name, "saving failed (\((e as NSError).code))") }
}
