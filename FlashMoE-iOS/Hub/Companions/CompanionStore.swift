/*
 * CompanionStore.swift — the companions, kept on the phone: one JSON file each, with their
 * portrait beside it. Their chats are in ConversationStore, which keeps them out of every list.
 */

import Foundation
import Observation
import HubKit
import SwiftUI

@MainActor
@Observable
final class CompanionStore {
    static let shared = CompanionStore()

    private(set) var all: [Companion] = []
    /// Goes up when a portrait changes, so pictures of it are read again.
    private(set) var portraits = 0

    private static let folder = HubPaths.dir("companions")
    private static func file(_ id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).json") }
    static func file(face: String) -> URL { folder.appendingPathComponent(face) }

    /// The ones that are finished, oldest first.
    var shown: [Companion] { all.filter { !$0.isDraft } }
    /// The one being made: the last one left halfway, or a new one.
    func draft() -> UUID {
        if let d = all.first(where: \.isDraft) { return d.id }
        var c = Companion(name: "", age: 28, voice: "en_gb_Maeve")
        c.isDraft = true
        c.portrait.seed = Int.random(in: 1...999_999)
        save(c)
        return c.id
    }
    func binding(_ id: UUID) -> Binding<Companion> {
        Binding(get: { self.companion(id) ?? Companion(name: "", age: 28) }, set: { if self.companion(id) != nil { self.save($0) } })
    }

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
        CompanionPictures.shared.drop(id)
        for f in companion(id)?.faces ?? [] { try? FileManager.default.removeItem(at: Self.file(face: f)) }
        all.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: Self.file(id))
    }

    // MARK: portrait

    func portrait(_ id: UUID) -> URL? { companion(id)?.face.map(Self.file(face:)) }

    /// A new picture of them becomes their portrait. The last eight stay to go back to; while
    /// they're being made it's only ever the last one.
    /// `instead`: the quick ones it takes the place of.
    func add(face png: Data, look: Portrait, to id: UUID, instead: Set<String> = []) {
        let name = "\(id.uuidString)-\(UUID().uuidString.prefix(8)).png"
        guard companion(id) != nil, (try? png.write(to: Self.file(face: name), options: .atomic)) != nil else { return }
        update(id) { c in
            for old in c.faces where instead.contains(old) { c.looks[old] = nil; try? FileManager.default.removeItem(at: Self.file(face: old)) }
            c.faces.removeAll(where: instead.contains)
            c.faces.append(name); c.face = name; c.looks[name] = look
            while c.faces.count > (c.isDraft ? 1 : 8) { let old = c.faces.removeFirst(); c.looks[old] = nil; try? FileManager.default.removeItem(at: Self.file(face: old)) }
        }
        portraits += 1
    }

    // MARK: chat

    /// Their chat, made the first time it's needed.
    func chat(with id: UUID) -> UUID? {
        guard let c = companion(id) else { return nil }
        let store = HubServices.shared.store
        if let there = store.chat(with: id) { return there.id }
        var chat = Conversation(title: c.name, model: PCLink.shared.ref ?? HubServices.shared.providers.resolvedDefault())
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
