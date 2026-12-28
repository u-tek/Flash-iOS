/*
 * ChangeDesk.swift — wishes for this app itself, on their way to a build: Claude Code on the user's
 * computer works on a copy of the code (pc/wish.go), the phone shows what it changed, and only the
 * user's yes has the computer push and build it.
 *
 * Nothing here is sent by itself, and no model can send it: a wish that was said or saved only goes
 * into the ask box of its page (ChangesPage). The yes names what was looked at by its checksum, so
 * the computer refuses one for anything else.
 */

import Foundation
import HubKit
import Observation
import UIKit

@MainActor @Observable
final class ChangeDesk {
    static let shared = ChangeDesk()

    /// Every change on the computer, the newest first.
    private(set) var changes: [PCChange] = []
    /// What it has for this, once it has answered.
    private(set) var tools: PCChanges.Tools?
    /// Why it hasn't.
    private(set) var trouble: String?
    /// What went wrong with the last thing that was sent.
    var problem: String?
    private(set) var isSending = false
    /// What isn't on the computer any more.
    private(set) var gone: Set<String> = []
    /// The computer is at one: iOS waits for word of it while the app is closed.
    private(set) var waits = UserDefaults.standard.bool(forKey: "changes.waits") {
        didSet { if waits != oldValue { UserDefaults.standard.set(waits, forKey: "changes.waits") } }
    }

    /// What was changed, and which state of it that is.
    private struct Diff { let tree: String; let files: [DiffFile] }
    private var diffs: [String: Diff] = [:]
    @ObservationIgnored private var fetching: Set<String> = []

    private init() {}

    private var isThere: Bool { PCLink.shared.pc != nil && PCLink.shared.use && !UIDemo.isOn }
    var canSend: Bool { isThere && !isSending && tools != nil && tools?.problem == nil }
    /// Claude Code is signed in there with a key that's billed by use.
    var costs: Bool { tools?.paid == true }

    func change(_ id: String) -> PCChange? { changes.first { $0.id == id } }
    /// What it changed, as it is now. Nil until it's here.
    func files(of c: PCChange) -> [DiffFile]? { diffs[c.id].flatMap { $0.tree == c.tree ? $0.files : nil } }

    // MARK: how it's going

    /// Everything that's there. The computer looks first whether it has the programs, which can take a moment.
    func look() async {
        guard isThere else { return }
        do {
            let r = try await PCLink.shared.call("GET", "pc/changes", within: 45)
            guard r.code == 200, let all = try? JSONDecoder().decode(PCChanges.self, from: r.data) else { trouble = PCSaid.problem(r.code, r.data); return }
            let new = all.changes.sorted { $0.at > $1.at }
            if changes != new { changes = new }
            if tools != all.tools { tools = all.tools }
            trouble = nil
            waits = new.contains(where: \.isBusy)
        } catch is CancellationError {} catch { trouble = error.localizedDescription }
    }

    /// One of them, with what it changed.
    func look(at id: String) async {
        guard isThere else { return }
        do {
            let r = try await PCLink.shared.call("GET", "pc/changes/\(id)")
            if r.code == 404 {
                gone.insert(id)
                changes.removeAll { $0.id == id }
                waits = changes.contains(where: \.isBusy)
                return
            }
            guard r.code == 200, let c = try? JSONDecoder().decode(PCChange.self, from: r.data) else { trouble = PCSaid.problem(r.code, r.data); return }
            trouble = nil
            put(c)
            await fetch(c)
        } catch is CancellationError {} catch { trouble = error.localizedDescription }
    }

    private func put(_ c: PCChange) {
        if let i = changes.firstIndex(where: { $0.id == c.id }) { if changes[i] != c { changes[i] = c } } else { changes.insert(c, at: 0) }
        waits = changes.contains(where: \.isBusy)
    }

    private func fetch(_ c: PCChange) async {
        guard c.state != .working, !c.files.isEmpty, diffs[c.id]?.tree != c.tree, fetching.insert(c.id).inserted else { return }
        defer { fetching.remove(c.id) }
        guard let r = try? await PCLink.shared.call("GET", "pc/changes/\(c.id)/diff", within: 60), r.code == 200 else { return }
        let text = String(decoding: r.data, as: UTF8.self)
        let files = await Task.detached(priority: .userInitiated) { DiffFile.read(text) }.value
        diffs[c.id] = Diff(tree: c.tree, files: files)
    }

    /// The computer's outbox named it.
    func arrived(_ id: String, _ text: String) {
        let away = UIApplication.shared.applicationState != .active
        waits = false   // it's only ever at one of them
        if away { PCSaid.notify(change(id).map { String($0.name.prefix(80)) } ?? AppPlace.changes.name, text, opens: id) }
        Task {
            await look(at: id)
            guard !away, HubServices.shared.router.path.last != .change(id), let c = change(id) else { return }
            Feel.done()
            AskStage.shared.say("\(c.name.prefix(60)): \(text)")
        }
    }

    // MARK: what the user does

    /// Its page, with the words in the ask box: sending them is the user's own tap.
    func write(_ wish: String) {
        let router = HubServices.shared.router
        if let c = changes.first(where: { $0.wish == wish }) { router.push(.change(c.id)); return }
        AskStage.shared.model(for: .changes).text = wish
        if router.path.last != .changes { router.push(.changes) }
    }

    /// A new one. Nil when it wasn't taken: `problem` says why. `paid`: the user said yes to what it costs.
    func send(_ wish: String, paid: Bool = false) async -> String? {
        let id = UUID().uuidString.lowercased()
        return await post("pc/changes", ["id": id, "wish": wish, "paid": paid ? "yes" : ""], words: wish) ? id : nil
    }

    /// Something to change about it.
    func correct(_ id: String, _ words: String, paid: Bool = false) async -> Bool {
        await post("pc/changes/\(id)/ask", ["words": words, "paid": paid ? "yes" : ""], words: words)
    }

    /// The user's yes, to exactly this one.
    func build(_ c: PCChange) async {
        guard c.canBuild else { return }
        _ = await post("pc/changes/\(c.id)/build", ["tree": c.tree], words: nil)
    }

    private func post(_ path: String, _ body: [String: String], words: String?) async -> Bool {
        guard isThere, !isSending else { return false }
        problem = nil
        guard (words ?? "").unicodeScalars.count <= 6000 else { problem = "That's too long."; return false }
        isSending = true
        defer { isSending = false }
        BackgroundRun.requestNotifications()
        do {
            let r = try await PCLink.shared.call("POST", path, JSONEncoder().encode(body), within: 60, noted: words == nil ? nil : .model, name: "Claude Code")
            guard r.code == 200, let c = try? JSONDecoder().decode(PCChange.self, from: r.data) else {
                problem = PCSaid.problem(r.code, r.data)
                await look()   // what the computer has, and what it costs, isn't what was known here
                return false
            }
            put(c)
            return true
        } catch is CancellationError { return false } catch { problem = error.localizedDescription; return false }
    }

    func stop(_ id: String) {
        Task {
            _ = try? await PCLink.shared.call("POST", "pc/changes/\(id)/stop", JSONEncoder().encode([String: String]()))
            await look(at: id)
        }
    }

    /// The user's no: the copy on the computer goes. What's on GitHub already stays there.
    func throwAway(_ c: PCChange) {
        Task {
            do {
                let r = try await PCLink.shared.call("DELETE", "pc/changes/\(c.id)", within: 130)
                guard r.code == 200 else { AskStage.shared.say(PCSaid.problem(r.code, r.data)); return }
                changes.removeAll { $0.id == c.id }
                diffs[c.id] = nil
                waits = changes.contains(where: \.isBusy)
            } catch { AskStage.shared.say(error.localizedDescription) }
        }
    }

    /// The PC isn't paired any more. What's on it stays there.
    func left() { changes = []; diffs = [:]; gone = []; tools = nil; trouble = nil; problem = nil; waits = false }
}
