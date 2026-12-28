/*
 * ExpertShelf.swift — the pictures of the chats, drawn from which of the model's experts wrote
 * them (HubKit's ExpertPicture). A model on this phone hands over its counts after a reply; they
 * add up in a file for each chat, beside the chats and deleted with them. Only counts are kept,
 * and only on this phone. Chats with companions have no picture.
 *
 * Application Support/Hub/experts: <chat>.plist its counts, index.plist what the list draws,
 * table-<model>.plist what's usual for a model and where its experts stand.
 */

import Foundation
import Observation
import UIKit
import HubKit

@MainActor
@Observable
final class ExpertShelf {
    static let shared = ExpertShelf()

    /// The chats that have a picture.
    private(set) var chats: [UUID: ExpertIndex.Entry]
    /// Counts up when one is opened from the list, for the page that's there already.
    private(set) var opened = 0
    @ObservationIgnored private let desk: ExpertDesk
    /// What's done to the files, one after the other.
    @ObservationIgnored private var line: Task<Void, Never>?
    @ObservationIgnored private var isTidy = false
    @ObservationIgnored private var images: [UUID: Small] = [:]
    /// Counts of chats that were deleted, for Undo.
    @ObservationIgnored private var gone: [UUID: ExpertTally] = [:]

    private struct Small { let of: ExpertPicture; let image: UIImage }

    private init() {
        let index = UIDemo.isOn ? ExpertIndex() : ExpertDesk.kept()
        desk = ExpertDesk(index)
        chats = index.chats
    }

    private var store: ConversationStore { HubServices.shared.store }
    private func isKept(_ chat: UUID) -> Bool { store.conversation(chat).map { $0.companionId == nil } ?? false }

    private func next(_ work: @escaping @MainActor () async -> Void) {
        let before = line
        line = Task(priority: .utility) {
            await before?.value
            await work()
        }
    }

    // MARK: after a reply

    /// A model wrote a reply (or a step of one) in this chat, using these experts.
    func wrote(_ use: ExpertUse, in chat: UUID, by family: String) {
        guard !UIDemo.isOn, isKept(chat) else { return }
        let model = "\(family)-\(use.layers)x\(use.experts)"
        next { [self] in
            if !isTidy {
                isTidy = true
                let found = await desk.tidy(Set(store.conversations.map(\.id)))
                chats.merge(found) { old, _ in old }
            }
            let new = await desk.add(use, to: chat, by: model)
            // deleted meanwhile
            guard isKept(chat) else { _ = await desk.take([chat]); return }
            for (id, e) in new where id == chat || chats[id] != nil { chats[id] = e }
        }
    }

    // MARK: with the chats

    /// These chats are deleted. `undo`: one of them can still come back.
    func deleted(_ ids: [UUID], undo: Bool = false) {
        let ids = ids.filter { chats[$0] != nil }
        guard !ids.isEmpty else { return }
        for id in ids { chats[id] = nil; images[id] = nil }
        next { [self] in
            let had = await desk.take(ids)
            if undo { gone.merge(had) { _, new in new } }
        }
    }

    /// A deleted chat is back.
    func back(_ id: UUID) {
        next { [self] in
            guard let was = gone.removeValue(forKey: id), isKept(id), let e = await desk.put(was, for: id) else { return }
            chats[id] = e
        }
    }

    // MARK: drawn

    /// The small one, as a template to tint. It's drawn when it's first shown, and kept.
    func image(_ chat: UUID) -> UIImage? {
        guard let p = chats[chat]?.small else { return nil }
        if let i = images[chat], i.of == p { return i.image }
        let image = RingArt.image(p, side: Theme.Size.tile)
        if images.count > 200 { images = [:] }
        images[chat] = Small(of: p, image: image)
        return image
    }

    /// Opens its page. Beside the list that can be the page there is, gone on to another picture.
    func open(_ chat: UUID) {
        opened += 1
        HubServices.shared.router.open(.chatPicture(chat))
    }

    /// The large one.
    func large(_ chat: UUID) async -> ExpertPicture? { await desk.large(chat) }
}

/// The files, away from the main thread.
private actor ExpertDesk {
    private static let folder = HubPaths.dir("experts")
    private static let list = folder.appendingPathComponent("index.plist")
    private var index: ExpertIndex
    private var tables: [String: ExpertSpread] = [:]

    init(_ index: ExpertIndex) { self.index = index }

    static func kept() -> ExpertIndex { read(ExpertIndex.self, list) ?? ExpertIndex() }

    private static func read<T: Decodable>(_ type: T.Type, _ url: URL) -> T? {
        (try? Data(contentsOf: url)).flatMap { try? PropertyListDecoder().decode(type, from: $0) }
    }

    private static func write<T: Encodable>(_ value: T, _ url: URL) {
        let coder = PropertyListEncoder()
        coder.outputFormat = .binary
        do { try coder.encode(value).write(to: url, options: .atomic) } catch { NSLog("[experts] save failed: \(error)") }
    }

    private static func file(_ chat: UUID) -> URL { folder.appendingPathComponent("\(chat.uuidString).plist") }
    private static func file(table model: String) -> URL { folder.appendingPathComponent("table-\(model).plist") }

    private func counts(_ chat: UUID) -> ExpertTally? { Self.read(ExpertTally.self, Self.file(chat)) }

    private func table(_ model: String, _ use: ExpertUse) -> ExpertSpread {
        if let t = tables[model] { return t }
        let kept = Self.read(ExpertSpread.self, Self.file(table: model)).flatMap { $0.layers == use.layers && $0.experts == use.experts ? $0 : nil }
        let t = kept ?? ExpertSpread(layers: use.layers, experts: use.experts)
        tables[model] = t
        return t
    }

    private func entry(_ tally: ExpertTally, _ changed: Date) -> ExpertIndex.Entry? {
        guard let main = tally.main, let p = ExpertPicture.draw(main.use, on: table(main.model, main.use)) else { return nil }
        return ExpertIndex.Entry(model: main.model, words: main.use.words, changed: changed, small: p.small)
    }

    /// Adds a reply's counts to its chat's. What there is to draw anew: that chat, and all of
    /// them when the table was made anew.
    func add(_ use: ExpertUse, to chat: UUID, by model: String) -> [UUID: ExpertIndex.Entry] {
        var sum = counts(chat) ?? ExpertTally()
        sum.add(use, by: model)
        guard let e = entry(sum, Date()) else { return [:] }
        Self.write(sum, Self.file(chat))
        index.chats[chat] = e
        var new = [chat: e]
        let all = index.teaching(model), was = table(model, use)
        if ExpertSpread.isDue(chats: all.count, learnedFrom: was.learnedFrom) {
            let began = Date()
            let made = was.learned(from: all.prefix(ExpertSpread.mostChats).compactMap { counts($0)?.uses[model] }, among: all.count)
            tables[model] = made
            Self.write(made, Self.file(table: model))
            for (id, old) in index.chats where old.model == model {
                guard let c = counts(id), let e = entry(c, old.changed) else { continue }
                index.chats[id] = e
                new[id] = e
            }
            let took = String(format: "%.1f", Date().timeIntervalSince(began))
            DiagnosticsCenter.shared.log("chat pictures: table from \(all.count) chats in \(took) s")
        }
        Self.write(index, Self.list)
        return new
    }

    func large(_ chat: UUID) -> ExpertPicture? {
        guard let main = counts(chat)?.main else { return nil }
        return ExpertPicture.draw(main.use, on: table(main.model, main.use))?.large
    }

    /// Takes the counts of deleted chats away, and gives them back.
    func take(_ chats: [UUID]) -> [UUID: ExpertTally] {
        var had: [UUID: ExpertTally] = [:]
        for id in chats {
            had[id] = counts(id)
            try? FileManager.default.removeItem(at: Self.file(id))
            index.chats[id] = nil
        }
        Self.write(index, Self.list)
        return had
    }

    func put(_ tally: ExpertTally, for chat: UUID) -> ExpertIndex.Entry? {
        guard let e = entry(tally, Date()) else { return nil }
        Self.write(tally, Self.file(chat))
        index.chats[chat] = e
        Self.write(index, Self.list)
        return e
    }

    /// Counts whose chat is gone go too (the app was closed in the middle of it), and chats the
    /// list doesn't know of are found again.
    func tidy(_ there: Set<UUID>) -> [UUID: ExpertIndex.Entry] {
        guard !there.isEmpty else { return [:] }
        var found: [UUID: ExpertIndex.Entry] = [:]
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for f in files {
            guard let id = UUID(uuidString: f.deletingPathExtension().lastPathComponent) else { continue }
            if !there.contains(id) {
                // a chat that couldn't be read is still there
                if FileManager.default.fileExists(atPath: HubPaths.conversations.appendingPathComponent("\(id.uuidString).json").path) { continue }
                try? FileManager.default.removeItem(at: f)
            } else if index.chats[id] == nil, let c = counts(id) {
                found[id] = entry(c, (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date())
            }
        }
        index.chats = index.chats.filter { there.contains($0.key) }.merging(found) { old, _ in old }
        return found
    }
}
