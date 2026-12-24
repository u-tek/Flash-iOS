/*
 * CompanionStore.swift — the companions, kept on the phone: one JSON file each, with their
 * portrait beside it. Their chats are in ConversationStore, which keeps them out of every list.
 */

import Foundation
import Observation
import HubKit

@MainActor
@Observable
final class CompanionStore {
    static let shared = CompanionStore()

    private(set) var all: [Companion] = []
    /// Goes up when a portrait changes, so pictures of it are read again.
    private(set) var portraits = 0

    private static let folder = HubPaths.dir("companions")
    private static func file(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).json") }
    private static func picture(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).png") }

    private init() {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.pathExtension == "json" && UUID(uuidString: f.deletingPathExtension().lastPathComponent) != nil {
            do { all.append(try d.decode(Companion.self, from: Data(contentsOf: f))) }
            catch { NSLog("[companions] could not read one: \(error)") }
        }
        all.sort { $0.created < $1.created }
    }

    func companion(_ id: UUID?) -> Companion? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }

    func save(_ c: Companion) {
        if let i = all.firstIndex(where: { $0.id == c.id }) { all[i] = c } else { all.append(c) }
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        do { try e.encode(c).write(to: Self.file(c.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
        catch { NSLog("[companions] save failed: \(error)") }
    }

    func update(_ id: UUID, _ change: (inout Companion) -> Void) {
        guard var c = companion(id) else { return }
        change(&c)
        save(c)
    }

    /// Takes everything of theirs with them: what they know, their chat and its files, what they were going to write.
    func remove(_ id: UUID) {
        CompanionLife.shared.forget(id)
        let store = HubServices.shared.store
        if let chat = store.chat(with: id) {
            if HubServices.shared.runner.activeConversation == chat.id { HubServices.shared.runner.stop() }
            chat.messages.flatMap(\.attachments).forEach(AttachmentStore.remove)
            store.delete(chat.id)
        }
        all.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: Self.file(id))
        try? FileManager.default.removeItem(at: Self.picture(id))
    }

    // MARK: portrait

    func portrait(_ id: UUID) -> URL? {
        let u = Self.picture(id)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }

    func setPortrait(_ png: Data, for id: UUID) {
        try? png.write(to: Self.picture(id), options: .atomic)
        portraits += 1
    }

    // MARK: chat

    /// Their chat, made the first time it's needed.
    func chat(with id: UUID) -> UUID? {
        guard let c = companion(id) else { return nil }
        let store = HubServices.shared.store
        if let there = store.chat(with: id) { return there.id }
        var chat = Conversation(title: c.name, model: HubServices.shared.providers.resolvedDefault())
        chat.companionId = id
        return store.add(chat)
    }

    // MARK: 18 or older

    private static let ageKey = "companions.age"

    /// The user gave a date of birth that makes them 18. Only that answer is kept, not the date.
    private(set) var isAdult = Keychain.get(CompanionStore.ageKey) == "adult"

    /// After a date that doesn't, it can't be asked again for a day.
    var mayAskAge: Bool {
        guard let s = Keychain.get(Self.ageKey), let t = Double(s) else { return true }
        return Date().timeIntervalSince1970 > t
    }

    func confirm(born: DateComponents) -> Bool {
        guard mayAskAge else { return false }
        let ok = AgeCheck.isAdult(born: born)
        Keychain.set(ok ? "adult" : String(Date().addingTimeInterval(24 * 3600).timeIntervalSince1970), for: Self.ageKey)
        isAdult = ok
        return ok
    }
}
