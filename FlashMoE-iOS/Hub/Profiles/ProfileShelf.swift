/*
 * ProfileShelf.swift — your versions of the app: kept, put on, changed and taken back.
 *
 * Each has a folder: what it changes (profile.json), its own pages, what they keep (data.json),
 * the picture behind the pages, and how it was before each change (earlier/). The app as it came
 * is always there too, and is what it starts with when a profile was on and the app didn't
 * last: something in it may be why.
 */

import SwiftUI
import UIKit
import Observation
import HubKit

@MainActor
@Observable
final class ProfileShelf {
    static let shared = ProfileShelf()

    private(set) var all: [AppProfile] = []
    /// The one that's on; none: the app as it came.
    private(set) var active: UUID?
    /// goes up when a page is written, or what pages keep changes, so what's open loads again
    private(set) var turns: [String: Int] = [:]
    private(set) var dataTurn = 0
    /// profiles whose picture is being made
    private(set) var painting: Set<UUID> = []
    /// It was taken off at the start, because the app hadn't lasted with it on.
    private(set) var leftOff: UUID?

    /// Something a profile's page or tool wants to use, waiting for a yes.
    /// `key`: what's allowed from then on; nil: it's this once, for `who`.
    struct Ask: Identifiable { let id = UUID(); let key: String?, who: String, title: String, detail: String; var answers: [(Bool) -> Void] }
    private(set) var asks: [Ask] = []
    /// The last one is on its way off the screen: the next waits for that, or it wouldn't be shown.
    private var isBetween = false
    var asking: Ask? { isBetween ? nil : asks.first }
    /// "Not now" to one of the user's own things. It isn't asked again until the app is opened
    /// anew; the profile's page has the switch.
    @ObservationIgnored private var refused: Set<String> = []
    /// When something else was last refused: a page that keeps trying doesn't keep asking.
    @ObservationIgnored private var refusedAt: [String: Date] = [:]
    /// What a button of its own came up with.
    /// `staysHere`: something private may be in it.
    struct Shown: Identifiable { let id = UUID(); let title: String, text: String, staysHere: Bool }
    var shown: Shown?

    private struct Saved: Codable {
        var order: [UUID] = []
        var active: UUID?
        /// what a profile may use, by its id; what one page, tool or button of it may see of the
        /// user's own (PageUser), by "id/page"
        var allowed: [String: [String]] = [:]
        /// how the settings it holds were before it was put on, and what it set them to
        var before: [String: JSONValue] = [:]
        var held: [String: JSONValue] = [:]
    }
    private var saved: Saved = Saved()
    @ObservationIgnored private var settle: Task<Void, Never>?
    @ObservationIgnored private var knows: AppProfile.Known?

    private static let root = HubPaths.dir("profiles")
    private static let list = root.appendingPathComponent("shelf.json")
    private static let trying = "hub.profile.trying"

    var current: AppProfile? { all.first { $0.id == active } }
    func profile(_ id: UUID?) -> AppProfile? { id.flatMap { i in all.first { $0.id == i } } }
    func folder(_ id: UUID) -> URL { Self.root.appendingPathComponent(id.uuidString, isDirectory: true) }
    func pageFile(_ page: String, _ id: UUID) -> URL { folder(id).appendingPathComponent("pages/\(page).html") }
    func html(_ page: String, _ id: UUID) -> String? { try? String(contentsOf: pageFile(page, id), encoding: .utf8) }

    private init() {
        guard !UIDemo.isOn else { return }   // screenshot mode brings its own
        if let d = try? Data(contentsOf: Self.list), let s = try? JSONDecoder().decode(Saved.self, from: d) { saved = s }
        all = saved.order.compactMap { id in
            guard let d = try? Data(contentsOf: folder(id).appendingPathComponent("profile.json")), let doc = JSONValue.parse(String(decoding: d, as: UTF8.self)) else { return nil }
            return AppProfile.read(doc, id: id).profile
        }
        active = saved.active.flatMap { id in all.contains { $0.id == id } ? id : nil }
        // pages could be let on the internet once, and have any of the app's tools
        let before = saved.allowed
        for (k, had) in before {
            let still = had.filter { $0 == "ai" || PageData.tools.contains($0) || PageData.Kind(rawValue: $0) != nil }
            saved.allowed[k] = still.isEmpty ? nil : still
            // what its pages kept then may be out of the calendar
            if let id = UUID(uuidString: k), had.contains(where: { PageData.kind(ofTool: $0) != nil }) { try? JSONEncoder().encode(Array(kept(id).keys)).write(to: markFile(id), options: .atomic) }
        }
        if saved.allowed != before { try? JSONEncoder().encode(saved).write(to: Self.list, options: .atomic) }
        // it was on the last time and the app closed within seconds: without it, this time
        if active != nil, UserDefaults.standard.bool(forKey: Self.trying) {
            leftOff = active
            DiagnosticsCenter.shared.log("profile: the app hadn't lasted with it on, starting without")
            putBack()
            active = nil
            save()
        }
    }

    /// Screenshot mode: these, read the way a model's are.
    func demo(_ some: [(id: UUID, doc: JSONValue, pages: [String: String])]) {
        for s in some {
            let r = AppProfile.read(s.doc, id: s.id, known: known)
            for p in r.problems { UIDemo.note("profile: \(p)") }
            all.append(r.profile)
            write(r.profile)
            for (k, h) in s.pages {
                let f = pageFile(k, s.id)
                try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? h.write(to: f, atomically: true, encoding: .utf8)
            }
        }
    }

    /// At launch, before the first screen.
    func wake() {
        Skin.shared.wear(current, picture: picture(active))
        if active != nil { tryOut() }
    }

    /// Once the first screen is there: to the page it starts with, unless something else was opened.
    func greet() {
        let r = HubServices.shared.router
        if let s = current?.home.start, s != "home", r.path.isEmpty, r.pending == nil, !UIDemo.isOn { ProfileDeeds.open(s) }
        if let id = leftOff, let p = profile(id) {
            leftOff = nil
            AskStage.shared.say("\(p.name) is off: the app closed with it") { [weak self] in self?.wear(id) }
        }
    }

    /// The app has to last a few seconds with it on.
    private func tryOut() {
        UserDefaults.standard.set(true, forKey: Self.trying)
        settle?.cancel()
        settle = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { UserDefaults.standard.set(false, forKey: Self.trying) }
        }
    }
    /// Left while it's being tried: that isn't its fault.
    func leaving() { settle?.cancel(); UserDefaults.standard.set(false, forKey: Self.trying) }

    // MARK: putting one on

    func wear(_ id: UUID?) {
        guard id != active, id == nil || profile(id) != nil else { return }
        DiagnosticsCenter.shared.log(id == nil ? "profile: off" : "profile: on")
        withAnimation(Theme.Motion.page) {
            putBack()
            active = id
            hold()
            Skin.shared.wear(current, picture: picture(id))
        }
        save()
        if id != nil { tryOut() } else { leaving() }
        ProfileRules.shared.plan()
        Feel.send()
        if AskStage.shared.model(for: nil).isEmpty, let m = current?.home.mode.flatMap(AskMode.init(rawValue:)) { AskStage.shared.model(for: nil).mode = m }
    }

    /// The settings it wants, with how they were kept.
    private func hold() {
        guard let p = current else { return }
        var want = p.settings
        if let m = p.chat.model, let ref = AppDesk.shared.models.first(where: { $0.names.contains(m) })?.ref { want["chat.model"] = .string(AppDesk.key(ref)) }
        for (id, v) in want {
            guard let now = Self.value(id), now != v else { continue }
            saved.before[id] = now
            saved.held[id] = v
            Self.set(id, v)
        }
    }

    /// Back to how they were, except what was changed by hand since.
    private func putBack() {
        for (id, v) in saved.before where Self.value(id) == saved.held[id] { Self.set(id, v) }
        saved.before = [:]; saved.held = [:]
    }

    private static func value(_ id: String) -> JSONValue? {
        if id == "chat.model" { return HubServices.shared.providers.defaultModel.map { .string(AppDesk.key($0)) } }
        if AppDesk.choices[id] != nil { return AppDesk.value(id).map { .string($0) } }
        return SettingsDesk.shared.entries.contains { $0.id == id } ? .bool(SettingsDesk.shared.isOn(id)) : nil
    }
    private static func set(_ id: String, _ v: JSONValue) {
        if id == "chat.model" { HubServices.shared.providers.defaultModel = AppDesk.shared.models.first { AppDesk.key($0.ref) == v.stringValue }?.ref ?? HubServices.shared.providers.defaultModel }
        else if let s = v.stringValue { AppDesk.setValue(id, s) }
        else if let on = v.boolValue, !AppGuard.needsTap(.flip(id, on)) { SettingsDesk.shared.set(id, on) }
    }

    // MARK: changing one

    /// What a profile can name.
    var known: AppProfile.Known {
        if let knows { return knows }
        var settings: [String: [String]?] = [:]
        for (id, c) in AppDesk.choices { settings.updateValue(c.map(\.id), forKey: id) }
        for e in SettingsDesk.shared.entries where e.control.flips && settings[e.id] == nil && e.id != "app.itself" && !AppGuard.needsTap(.flip(e.id, false)) { settings.updateValue(nil, forKey: e.id) }
        let fonts = Set(UIFont.familyNames)
        return AppProfile.Known(isSymbol: { UIImage(systemName: $0) != nil }, isFont: { fonts.contains($0) }, settings: settings,
                                models: AppDesk.shared.models.compactMap(\.names.last))
    }

    @discardableResult
    func create(_ name: String? = nil, wears: Bool = true) -> UUID {
        var p = AppProfile()
        if let name { p = AppProfile.read(["name": .string(name)], id: p.id).profile }
        all.append(p)
        write(p)
        save()
        if wears { wear(p.id) }
        return p.id
    }

    /// Makes a change: what's different, and pages as whole files or with a part of one replaced.
    /// Returns what couldn't be done. `paints`: the picture it wants is made too.
    func change(_ id: UUID, _ patch: JSONValue, pages: [String: String] = [:], note: String = "", paints: Bool = true) -> [String] {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return ["That profile was deleted."] }
        let old = all[i]
        var patch = patch
        // a page that's sent without being named in the change
        let has = Set(old.pages.map(\.id)), told = Set((patch["pages"]?.objectValue ?? [:]).keys.map(AppProfile.slug))
        for k in pages.keys.map(AppProfile.slug) where !has.contains(k) && !told.contains(k) {
            patch = AppProfile.merged(patch, with: ["pages": .object([k: ["title": .string(k.replacingOccurrences(of: "-", with: " ").capitalized)]])])
        }
        let r = old.changed(by: patch, known: known)
        var problems = r.problems
        let files = pages.reduce(into: [String: String]()) { $0[AppProfile.slug($1.key)] = $1.value }
        for p in r.profile.pages where files[p.id] == nil && html(p.id, id) == nil { problems.append("The page “\(p.id)” has no HTML yet: send it too.") }
        for (k, code) in files { let w = PageWall.wants(code); if !w.isEmpty { problems.append("The page “\(k)” has no internet, so this in it won’t work: \(w.joined(separator: ", ")). Put what it needs in the page itself, or take it from hub.data.") } }
        let scripts = ["tools", "buttons", "rules"].compactMap { patch[$0]?.jsonString }.joined(separator: "\n")
        if PageWall.wants(scripts).contains(PageWall.scripts) { problems.append("Scripts have no internet: they can’t load or send anything.") }
        guard r.profile != old || !files.isEmpty else { return problems }
        keepEarlier(old, note)
        for (k, code) in files where r.profile.pages.contains(where: { $0.id == k }) {
            let f = pageFile(k, id)
            try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? code.write(to: f, atomically: true, encoding: .utf8)
            turns["\(id)/\(k)", default: 0] += 1
        }
        put(r.profile, at: i, paints: paints)
        return problems
    }

    private func put(_ p: AppProfile, at i: Int, paints: Bool = true) {
        let isOn = p.id == active
        withAnimation(Theme.Motion.page) {
            if isOn { putBack() }
            all[i] = p
            if isOn { hold(); Skin.shared.wear(p, picture: picture(p.id)) }
        }
        write(p)
        // what was allowed to a page that's gone goes with it
        let ids = p.userIds, own = "\(p.id)/"
        for k in saved.allowed.keys where k.hasPrefix(own) && !ids.contains(String(k.dropFirst(own.count))) { saved.allowed[k] = nil }
        save()
        if isOn { tryOut(); ProfileRules.shared.plan() }
        if paints { paint(p) }
    }

    func rename(_ id: UUID, _ name: String) {
        guard let i = all.firstIndex(where: { $0.id == id }), !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        put(all[i].changed(by: ["name": .string(name)]).profile, at: i)
    }

    func delete(_ id: UUID) {
        if active == id { wear(nil) }
        all.removeAll { $0.id == id }
        for k in saved.allowed.keys where k.hasPrefix(id.uuidString) { saved.allowed[k] = nil }
        try? FileManager.default.removeItem(at: folder(id))
        let store = HubServices.shared.store
        for c in store.conversations where c.profileId == id { store.delete(c.id) }
        save()
    }

    @discardableResult
    func copy(_ id: UUID) -> UUID? {
        guard let p = profile(id) else { return nil }
        let new = UUID()
        try? FileManager.default.copyItem(at: folder(id), to: folder(new))
        try? FileManager.default.removeItem(at: folder(new).appendingPathComponent("earlier"))
        let c = AppProfile.read(AppProfile.merged(p.doc, with: ["name": .string("\(p.name) 2")]), id: new).profile
        all.append(c)
        write(c); save()
        return new
    }

    private func write(_ p: AppProfile) {
        try? FileManager.default.createDirectory(at: folder(p.id), withIntermediateDirectories: true)
        try? p.doc.jsonString.write(to: folder(p.id).appendingPathComponent("profile.json"), atomically: true, encoding: .utf8)
    }
    private func save() {
        guard !UIDemo.isOn else { return }
        saved.order = all.map(\.id); saved.active = active
        try? JSONEncoder().encode(saved).write(to: Self.list, options: .atomic)
    }

    // MARK: how it was

    struct Earlier: Identifiable { let id: String, at: Date, note: String }

    private func earlierFolder(_ id: UUID) -> URL { folder(id).appendingPathComponent("earlier", isDirectory: true) }

    func earlier(_ id: UUID) -> [Earlier] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: earlierFolder(id).path)) ?? []
        return names.compactMap { n in
            Double(n).map { Earlier(id: n, at: Date(timeIntervalSince1970: $0 / 1000), note: (try? String(contentsOf: earlierFolder(id).appendingPathComponent("\(n)/note.txt"), encoding: .utf8)) ?? "") }
        }.sorted { $0.at > $1.at }
    }

    private func keepEarlier(_ p: AppProfile, _ note: String) {
        let fm = FileManager.default, to = earlierFolder(p.id).appendingPathComponent("\(Int(Date().timeIntervalSince1970 * 1000))", isDirectory: true)
        try? fm.createDirectory(at: to, withIntermediateDirectories: true)
        try? p.doc.jsonString.write(to: to.appendingPathComponent("profile.json"), atomically: true, encoding: .utf8)
        try? note.write(to: to.appendingPathComponent("note.txt"), atomically: true, encoding: .utf8)
        try? fm.copyItem(at: folder(p.id).appendingPathComponent("pages"), to: to.appendingPathComponent("pages"))
        for old in earlier(p.id).dropFirst(30) { try? fm.removeItem(at: earlierFolder(p.id).appendingPathComponent(old.id)) }
    }

    /// Back to before a change (the last one, or the one that's named); what its pages keep stays.
    @discardableResult
    func goBack(_ id: UUID, to version: String? = nil) -> Bool {
        let had = earlier(id)
        guard let v = version ?? had.first?.id, let i = all.firstIndex(where: { $0.id == id }) else { return false }
        let from = earlierFolder(id).appendingPathComponent(v), fm = FileManager.default
        guard let text = try? String(contentsOf: from.appendingPathComponent("profile.json"), encoding: .utf8), let doc = JSONValue.parse(text) else { return false }
        if version != nil { keepEarlier(all[i], "Before going back") }
        let pages = folder(id).appendingPathComponent("pages")
        try? fm.removeItem(at: pages)
        try? fm.copyItem(at: from.appendingPathComponent("pages"), to: pages)
        if version == nil { try? fm.removeItem(at: from) }
        let p = AppProfile.read(doc, id: id).profile
        for x in p.pages { turns["\(id)/\(x.id)", default: 0] += 1 }
        put(p, at: i)
        return true
    }

    // MARK: the picture behind

    func picture(_ id: UUID?) -> UIImage? {
        guard let id, profile(id)?.look.backdrop?.kind == .picture else { return nil }
        return UIImage(contentsOfFile: folder(id).appendingPathComponent("picture.jpg").path)
    }

    func setPicture(_ id: UUID, _ data: Data, about: String) {
        guard let full = UIImage(data: data) else { return }
        let side = max(full.size.width, full.size.height) * full.scale, k = min(1, 2000 / max(1, side))
        let size = CGSize(width: full.size.width * full.scale * k, height: full.size.height * full.scale * k)
        let small = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }()).jpegData(withCompressionQuality: 0.85) { _ in full.draw(in: CGRect(origin: .zero, size: size)) }
        try? FileManager.default.createDirectory(at: folder(id), withIntermediateDirectories: true)
        try? small.write(to: folder(id).appendingPathComponent("picture.jpg"), options: .atomic)
        try? about.write(to: folder(id).appendingPathComponent("picture.txt"), atomically: true, encoding: .utf8)
        if id == active { withAnimation(Theme.Motion.page) { Skin.shared.wear(current, picture: picture(id)) } }
    }

    /// Has the picture made that it says is behind the pages.
    private func paint(_ p: AppProfile) {
        guard let b = p.look.backdrop, b.kind == .picture, let about = b.picture, !painting.contains(p.id), !UIDemo.isOn else { return }
        guard (try? String(contentsOf: folder(p.id).appendingPathComponent("picture.txt"), encoding: .utf8)) != about, about != Self.theirs else { return }
        painting.insert(p.id)
        Task {
            defer { painting.remove(p.id) }
            do {
                let (data, _) = try await ImageGen.generate(prompt: "\(about). A calm background picture for a phone screen, portrait, no text, nothing important in the middle.", size: "1024x1536", providers: HubServices.shared.providers)
                setPicture(p.id, data, about: about)
            } catch {
                DiagnosticsCenter.shared.recordError("profile picture", error.localizedDescription)
                AskStage.shared.say("The picture couldn’t be made")
            }
        }
    }
    /// what `picture` says when it's one of the user's own
    static let theirs = "attached"

    // MARK: what its pages keep

    private func dataFile(_ id: UUID) -> URL { folder(id).appendingPathComponent("data.json") }

    func kept(_ id: UUID) -> [String: String] {
        (try? Data(contentsOf: dataFile(id))).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
    }
    /// `isPrivate`: by one that was given something private, so it may be in it.
    func keep(_ id: UUID, _ key: String, _ value: String?, isPrivate: Bool = false) {
        guard profile(id) != nil else { return }
        var d = kept(id), marked = keptPrivate(id)
        let isNew = d[key] != value
        d[key] = value
        guard isNew || isPrivate, d.values.reduce(0, { $0 + $1.utf8.count }) < 8_000_000 else { return }
        let had = marked
        if value != nil, isPrivate { marked.insert(key) } else { marked.remove(key) }
        if marked != had { try? JSONEncoder().encode(marked.sorted()).write(to: markFile(id), options: .atomic) }
        guard isNew else { return }
        try? JSONEncoder().encode(d).write(to: dataFile(id), options: .atomic)
        dataTurn += 1
    }

    /// What of it something private may be in: whoever reads that has been given it too.
    func keptPrivate(_ id: UUID) -> Set<String> {
        (try? Data(contentsOf: markFile(id))).flatMap { try? JSONDecoder().decode(Set<String>.self, from: $0) } ?? []
    }
    private func markFile(_ id: UUID) -> URL { folder(id).appendingPathComponent("data-private.json") }

    // MARK: what it may use

    private static func key(_ id: UUID, _ who: String?) -> String { who.map { "\(id)/\($0)" } ?? id.uuidString }

    /// `who`: one page, tool or button, for what it may see of the user's own; nil: all of it.
    func isAllowed(_ what: String, _ id: UUID, who: String? = nil) -> Bool { saved.allowed[Self.key(id, who)]?.contains(what) == true }
    func setAllowed(_ what: String, _ id: UUID, who: String? = nil, _ on: Bool) {
        guard profile(id) != nil else { return }
        let k = Self.key(id, who)
        var a = Set(saved.allowed[k] ?? [])
        if on { a.insert(what) } else { a.remove(what) }
        saved.allowed[k] = a.isEmpty ? nil : a.sorted()
        save()
    }

    /// By hand, on the profile's page: the page it's for loads again, with or without it.
    func flip(_ k: PageData.Kind, _ id: UUID, who: String, _ on: Bool) {
        setAllowed(k.rawValue, id, who: who, on)
        refused.remove("\(Self.key(id, who)) \(k.rawValue)")
        turns[Self.key(id, who), default: 0] += 1
    }

    /// The pages, tools and buttons that ask for something of the user's own, or were allowed it.
    func users(_ p: AppProfile) -> [PageUser] {
        p.users({ html($0, p.id) }, allowed: { who in PageData.Kind.allCases.filter { isAllowed($0.rawValue, p.id, who: who) } })
    }

    /// Something private may be on this page of it: only for a model on the phone or the PC.
    func isPrivate(_ page: String, of id: UUID? = nil) -> Bool {
        guard let id = id ?? active else { return false }
        // titles, pictures and songs can be from a chat that stays here
        return PageData.Kind.allCases.contains { ($0.isPrivate || [.chats, .pictures, .songs].contains($0)) && isAllowed($0.rawValue, id, who: page) } || !keptPrivate(id).isEmpty
    }
    /// The same for Home, by the pages that are on it as cards.
    var isHomePrivate: Bool { current?.home.show?.contains { if case .page(let x) = $0 { return isPrivate(x) }; return false } ?? false }

    /// The journal was locked or unlocked: pages that show something of it load again.
    func journalTurned() {
        for (k, a) in saved.allowed where k.contains("/") && a.contains(PageData.Kind.journal.rawValue) { turns[k, default: 0] += 1 }
    }

    /// Asks once for each thing a profile uses.
    func permit(_ what: String, _ id: UUID) async -> Bool {
        guard let p = profile(id) else { return false }
        if isAllowed(what, id) { return true }
        let key = "\(id) \(what)"
        guard !isTooSoon(key) else { return false }
        let yes = await ask("Let “\(p.name)” use \(Self.named(what))?", Self.why(what), who: key, key: key)
        if yes { setAllowed(what, id, true) }
        return yes
    }
    /// Asks once for each kind of the user's own things, for one page, tool or button.
    func permit(_ k: PageData.Kind, _ id: UUID, who: String) async -> Bool {
        guard let p = profile(id) else { return false }
        if isAllowed(k.rawValue, id, who: who) { return true }
        let key = "\(Self.key(id, who)) \(k.rawValue)"
        guard !refused.contains(key) else { return false }
        let yes = await ask("Let “\(p.title(ofUser: who))” see \(k.asked)?", k.what, who: key, key: key)
        if yes { setAllowed(k.rawValue, id, who: who, true) }
        return yes
    }
    /// Asks every time, with what it's about to do.
    func permit(_ id: UUID, who: String, to what: String, _ detail: String) async -> Bool {
        let key = Self.key(id, who)
        guard let p = profile(id), !isTooSoon(key) else { return false }
        return await ask("Let “\(p.title(ofUser: who))” \(what)?", detail, who: key)
    }
    private func isTooSoon(_ who: String) -> Bool { refusedAt[who].map { Date().timeIntervalSince($0) < 20 } ?? false }

    /// `key`: the same question that's already waiting is asked once.
    private func ask(_ title: String, _ detail: String, who: String, key: String? = nil) async -> Bool {
        let there = key.flatMap { k in asks.firstIndex { $0.key == k } }
        guard there != nil || asks.count < 8 else { return false }
        return await withCheckedContinuation { c in
            if let there { asks[there].answers.append({ c.resume(returning: $0) }) }
            else { asks.append(Ask(key: key, who: who, title: title, detail: detail, answers: [{ c.resume(returning: $0) }])) }
        }
    }
    func answer(_ yes: Bool) {
        guard !isBetween, !asks.isEmpty else { return }
        let a = asks.removeFirst()
        isBetween = true
        if !yes {
            refusedAt[a.who] = Date()
            if let k = a.key { refused.insert(k) }
            // no to one thing it wants to do is no to the ones it has lined up behind it
            for x in asks where x.key == nil && x.who == a.who { for f in x.answers { f(false) } }
            asks.removeAll { $0.key == nil && $0.who == a.who }
        }
        for f in a.answers { f(yes) }
        Task { try? await Task.sleep(for: .milliseconds(400)); isBetween = false }
    }

    static func named(_ what: String) -> String {
        what == "ai" ? "the AI" : HubServices.shared.tools.entry(what).map { "\($0.title)" } ?? what
    }
    private static func why(_ what: String) -> String {
        what == "ai" ? "Its pages can then ask your default model. With a cloud model that can cost money." : HubServices.shared.tools.entry(what)?.detail ?? ""
    }

    // MARK: passing one on

    /// One file with all of it, except what its pages keep.
    func file(_ id: UUID) -> URL? {
        guard let p = profile(id) else { return nil }
        var out: [String: JSONValue] = ["flashProfile": 1, "profile": p.doc]
        out["html"] = .object(p.pages.reduce(into: [:]) { $0[$1.id] = html($1.id, id).map { .string($0) } })
        if p.look.backdrop?.kind == .picture, let d = try? Data(contentsOf: folder(id).appendingPathComponent("picture.jpg")) { out["picture"] = .string(d.base64EncodedString()) }
        let name = AppProfile.slug(p.name)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name.isEmpty ? "profile" : name).flashprofile")
        return (try? JSONValue.object(out).jsonString.write(to: url, atomically: true, encoding: .utf8)).map { url }
    }

    /// A profile file was opened from Files, Mail or AirDrop.
    func arrived(_ url: URL) {
        let open = url.startAccessingSecurityScopedResource()
        defer { if open { url.stopAccessingSecurityScopedResource() } }
        guard let id = take(url) else { AskStage.shared.say("That isn’t a profile"); return }
        let r = HubServices.shared.router
        r.open(.profiles); r.push(.profile(id))
    }

    /// One that was passed on: it's there, not on, and may use nothing until you say so.
    func take(_ url: URL) -> UUID? {
        guard let text = try? String(contentsOf: url, encoding: .utf8), text.utf8.count < 30_000_000, let v = JSONValue.parse(text), v["flashProfile"] != nil, let doc = v["profile"] else { return nil }
        let id = create(wears: false)
        var pages: [String: String] = [:]
        for (k, h) in v["html"]?.objectValue ?? [:] { pages[k] = h.stringValue }
        if let d = v["picture"]?.stringValue.flatMap({ Data(base64Encoded: $0) }) { setPicture(id, d, about: doc["look"]?["backdrop"]?["picture"]?.stringValue ?? Self.theirs) }
        // a picture that didn't come with it isn't made here: that can cost money nobody agreed to
        _ = change(id, doc, pages: pages, note: "As it came", paints: false)
        return id
    }
}
