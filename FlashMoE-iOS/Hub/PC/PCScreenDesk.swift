/*
 * PCScreenDesk.swift — the PC's screen, seen and steered from here: the pictures as they come, the
 * user's own finger, and a model that does a task one step at a time.
 *
 * Which steps wait for a yes is decided by PCRisk here and by the PC again before it does them; the
 * model has no say in it. A model in the cloud is asked about every time before it sees the screen.
 */

import Foundation
import HubKit
import Observation
import SwiftUI
import UIKit

@MainActor @Observable
final class PCScreenDesk {
    static let shared = PCScreenDesk()

    /// What waits for a yes.
    struct Card: Identifiable {
        let id = UUID()
        let title: String
        let note: String
        let yes: String
        fileprivate let answer: (Bool) -> Void
    }
    /// A line under the picture.
    struct Row: Identifiable, Equatable {
        enum Kind { case task, going, done, said, failed }
        let id = UUID()
        var kind: Kind
        var text: String
    }

    private(set) var picture: UIImage?
    private(set) var displays: [PCScreen.Opened.Display] = []
    /// How wide the screen is for its height.
    var shape: CGFloat {
        if displays.indices.contains(display), displays[display].h > 0 { return CGFloat(displays[display].w) / CGFloat(displays[display].h) }
        return 16 / 9
    }
    private(set) var display = 0
    private(set) var isOpening = false
    /// Why it isn't there: it was stopped at the PC, or never opened.
    private(set) var over: String?
    /// Why there's no picture for now: the PC is locked.
    private(set) var note: String?

    private(set) var rows: [Row] = []
    private(set) var card: Card?
    /// The model waits for words from the user.
    private(set) var asks = false
    private(set) var isWorking = false
    /// What's typed goes to the PC, not to the model.
    var types = false
    /// The next tap on the screen is the right button.
    var clicksRight = false
    /// Where the arrow is that the trackpad moves (PCDeck). The PC hears of it when it's clicked there.
    private(set) var pointer = PCPointer()

    private var session: String?
    var isOpen: Bool { session != nil }
    var light: LightState { isWorking && card == nil && !asks ? .thinking : .rest }

    @ObservationIgnored private var frames: Task<Void, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var hands: Task<Void, Never>?
    @ObservationIgnored private var rolled: PCAct?
    @ObservationIgnored private var answered: CheckedContinuation<String?, Never>?
    /// Programs that had a yes since the screen was opened.
    @ObservationIgnored private var known: Set<String> = []
    @ObservationIgnored private var isNear = false
    /// Its page is there.
    @ObservationIgnored private var isWanted = false

    private var link: PCLink { PCLink.shared }

    // MARK: the screen

    func open() {
        isWanted = true
        guard session == nil, !isOpening else { return }
        guard link.pc != nil else { over = "Pair your PC in Settings first."; return }
        isOpening = true; over = nil; note = nil; types = false
        Task {
            defer { isOpening = false }
            do {
                let r = try await link.call("POST", "pc/screen")
                switch r.code {
                case 200:
                    let o = try JSONDecoder().decode(PCScreen.Opened.self, from: r.data)
                    guard isWanted else {   // left meanwhile
                        Task { _ = try? await link.call("DELETE", "pc/screen/\(o.id)", within: 6) }
                        return
                    }
                    session = o.id
                    displays = o.displays
                    if display >= o.displays.count { display = 0 }
                    known = []
                    watch()
                case 404: over = "The app on your PC is too old for this. Get the new one there."
                case 409: over = PCScreen.ended("off")
                case 401: over = "Your PC has a new pairing code. Pair again."
                default: over = "Your PC answered with an error."
                }
            } catch is CancellationError {} catch { over = error.localizedDescription }
        }
    }

    /// The page is left, or the app.
    func close() {
        isWanted = false
        guard let id = session else { return }
        stop()
        session = nil
        frames?.cancel(); frames = nil
        hands?.cancel(); hands = nil
        rolled = nil
        picture = nil
        let time = BackgroundRun.moreTime("pc screen")
        Task {
            _ = try? await link.call("DELETE", "pc/screen/\(id)", within: 6)
            time()
        }
    }

    /// The PC ended it, or it's gone.
    private func ended(_ why: String) {
        guard session != nil else { return }
        session = nil
        stop()
        frames?.cancel(); frames = nil
        hands?.cancel(); hands = nil
        rolled = nil
        withAnimation(Theme.Motion.quick) { picture = nil; note = nil; over = why }
        Feel.stop()
    }

    func turn(to n: Int) {
        guard n != display, displays.indices.contains(n) else { return }
        display = n
        watch()
    }

    /// Looked at from close by: the picture comes with more dots.
    func near(_ on: Bool) {
        guard on != isNear else { return }
        isNear = on
        if session != nil { watch() }
    }

    /// The picture, as often as it changes. The PC holds each request until there's something new.
    private func watch() {
        guard let id = session else { return }
        frames?.cancel()
        let n = display, width = isNear ? 2400 : 1400
        frames = Task {
            var after = "0", misses = 0
            while !Task.isCancelled, session == id {
                do {
                    let r = try await link.call("GET", "pc/screen/\(id)", query: ["display": "\(n)", "after": after, "width": "\(width)"], within: 30)
                    guard !Task.isCancelled, session == id else { return }
                    misses = 0
                    switch r.code {
                    case 200:
                        after = r.said?.value(forHTTPHeaderField: "X-Frame") ?? "0"
                        let d = r.data
                        let new = await Task.detached(priority: .userInitiated) { UIImage(data: d)?.preparingForDisplay() }.value
                        guard !Task.isCancelled, session == id else { return }
                        if let new { picture = new; note = nil }
                    case 204: note = nil
                    case 410: ended(PCScreen.ended(Self.words(r.data))); return
                    default:
                        note = Self.words(r.data)
                        try await Task.sleep(for: .seconds(2))
                    }
                } catch is CancellationError { return } catch {
                    misses += 1
                    guard misses < 4 else { ended(error.localizedDescription); return }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
    }

    private static func words(_ d: Data) -> String { String(String(decoding: d, as: UTF8.self).prefix(200)).trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: a yes

    private func allow(_ title: String, _ note: String, _ yes: String) async -> Bool {
        answer(false)   // one at a time
        guard !Task.isCancelled else { return false }   // stopped meanwhile: nothing is asked any more
        return await withCheckedContinuation { c in
            withAnimation(Theme.Motion.pop) { card = Card(title: title, note: note, yes: yes) { c.resume(returning: $0) } }
        }
    }

    func answer(_ yes: Bool) {
        guard let c = card else { return }
        withAnimation(Theme.Motion.pop) { card = nil }
        c.answer(yes)
    }

    // MARK: doing something there

    /// It can't be done like that; the model is told so and goes on.
    private struct Refused: Error { let why: String }

    private func ask(_ q: PCScreen.Asked, in id: String) async throws -> PCScreen.Answered {
        let r = try await link.call("POST", "pc/screen/\(id)/do", try JSONEncoder().encode(q), within: 60)
        switch r.code {
        case 200:
            let a = try JSONDecoder().decode(PCScreen.Answered.self, from: r.data)
            // what's typed there is all of the user's that goes along; for a password only that it did
            if q.act.do == .type, q.ticket == nil, let pc = link.pc {
                let words = a.spot.known && !a.spot.password ? q.act.text : "•••"
                try SentLog.shared.leaves(.computer, to: pc.base.host() ?? "", name: pc.name) { [SentPart(.you, words)] }
            }
            return a
        case 400: throw Refused(why: Self.words(r.data))
        case 409: throw ProviderError(PCScreen.ended("steps"))
        case 410:
            if session == id { ended(PCScreen.ended(Self.words(r.data))) }
            throw CancellationError()
        default: throw ProviderError(Self.words(r.data))
        }
    }

    /// A finger on the trackpad.
    func move(_ dx: Double, _ dy: Double, across width: Double, speed: Double) {
        pointer.move(dx, dy, across: width, shape: Double(shape), speed: speed)
    }

    /// The user's own finger, or words typed here for the PC. One after the other, as they came.
    func hand(_ it: PCAct) {
        guard let id = session, card == nil else { return }
        var a = it
        a.screen = display
        // the PC's own arrow goes there, so the trackpad's does too
        switch a.do {
        case .click, .double, .right: pointer = PCPointer(x: a.x, y: a.y)
        case .drag: pointer = PCPointer(x: a.x2, y: a.y2)
        case .scroll, .type, .key: break
        }
        if isWorking { stop() }
        if a.do == .scroll {
            if rolled != nil { rolled?.by += a.by; return }   // the last one hasn't gone yet
            rolled = a
        }
        let before = hands, first = a
        hands = Task {
            await before?.value
            var a = first
            if a.do == .scroll, let all = rolled { a = all; rolled = nil }
            guard session == id, !Task.isCancelled else { return }
            do {
                let r = try await ask(.init(a, model: false), in: id)
                guard !r.done else { return }
                let needs = PCRisk.both(PCRisk.byHand(a, PCRisk.needs(a, at: r.spot, to: r.to ?? PCSpot(), known: true)), r.needs)
                guard await allow(PCScreen.line(a, r.spot, to: r.to), PCScreen.reasons(needs, r.spot), Self.verb(a)), session == id else { return }
                if try await !ask(.init(a, model: false, ticket: r.ticket, yes: true), in: id).done { AskStage.shared.say("The screen changed. Try again.") }
            } catch is CancellationError {} catch let e as Refused { AskStage.shared.say(e.why) } catch { AskStage.shared.say(error.localizedDescription) }
        }
    }

    private static func verb(_ a: PCAct) -> String {
        switch a.do {
        case .click, .double, .right: "Click"
        case .drag: "Drag"
        case .scroll: "Scroll"
        case .type: "Type"
        case .key: "Press"
        }
    }

    // MARK: a task for a model

    /// The model that looks: the one picked here, or one on this phone. Never one in the cloud that
    /// wasn't picked here.
    var model: ModelRef? {
        get {
            let p = HubServices.shared.providers
            if let picked, p.takesImages(picked) { return picked }
            return p.localModels.first { $0.takesImages && $0.fit.runs }.map { ModelRef(providerId: ProviderStore.onDeviceId, model: $0.name) }
        }
        set {
            picked = newValue
            UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "pc.screen.model")
        }
    }
    private var picked = UserDefaults.standard.data(forKey: "pc.screen.model").flatMap { try? JSONDecoder().decode(ModelRef.self, from: $0) }

    /// The models that can look: the ones on this phone, then the cloud's that are in use or starred.
    var models: [ModelRef] {
        let p = HubServices.shared.providers
        let here = p.localModels.filter { $0.takesImages && $0.fit.runs }.map { ModelRef(providerId: ProviderStore.onDeviceId, model: $0.name) }
        return here + WhereItGoes.models(model, p).filter { !JournalMind.isPrivate($0) && p.takesImages($0) }
    }

    /// Whether what's typed can go anywhere; says why when it can't.
    var canTake: Bool {
        guard session != nil else { return false }
        if types || answered != nil { return card == nil }   // while something is asked, what's written stays in the box
        guard !isWorking else { return false }
        if model == nil { AskStage.shared.say("That needs a model that takes images"); return false }
        return true
    }

    /// What was typed in the box: words for the PC, an answer the model waits for, or a new task.
    func take(_ words: String) {
        if types { hand(PCAct(.type, text: words)); return }
        if let c = answered {
            answered = nil
            asks = false
            add(.task, words)
            c.resume(returning: words)
            return
        }
        guard let id = session, let ref = model, !isWorking else { return }
        withAnimation(Theme.Motion.page) { rows = [Row(kind: .task, text: words)] }
        isWorking = true
        work = Task {
            do { try await run(words, with: ref, in: id) } catch is CancellationError {} catch let e as Refused { add(.failed, e.why) } catch { add(.failed, error.localizedDescription) }
            guard !Task.isCancelled else { return }   // a stop has said so, and something else may be going on by now
            isWorking = false
            work = nil
        }
    }

    /// The model stops; the screen stays open.
    func stop() {
        guard isWorking else { answer(false); return }
        work?.cancel(); work = nil
        isWorking = false
        asks = false
        answer(false)
        answered?.resume(returning: nil); answered = nil
        if rows.last?.kind == .going { rows.removeLast() }
        add(.said, "Stopped")
    }

    private func add(_ kind: Row.Kind, _ text: String) { withAnimation(Theme.Motion.page) { rows.append(Row(kind: kind, text: text)) } }

    /// The last line, while it's being done and after.
    private func now(_ kind: Row.Kind, _ text: String) {
        if rows.last?.kind == .going { rows[rows.count - 1].text = text; rows[rows.count - 1].kind = kind } else { add(kind, text) }
    }

    private func run(_ task: String, with ref: ModelRef, in id: String) async throws {
        let hub = HubServices.shared
        if ref.providerId == ProviderStore.onDeviceId, hub.runner.isRunning { throw ProviderError("The model is busy with a chat. Ask again when it's done.") }
        let made = try ProviderFactory.make(ref, providers: hub.providers, engine: hub.engine)
        if !JournalMind.isPrivate(ref) {
            let each = WhereItGoes.answer(ref, images: 1, mode: .chat, focus: .offline, tools: false, hub.providers).price
            let note = "Up to \(PCScreen.stepsMost) pictures" + (each.map { ", \($0.prefix(1).lowercased() + $0.dropFirst()) each" } ?? "")
            guard await allow("Show this screen to \(WhereItGoes.account(ref, hub.providers))?", note, "Show") else {
                try Task.checkCancellation()
                add(.said, "Stopped")
                return
            }
        }
        let began = try await link.call("POST", "pc/screen/\(id)/task")
        if began.code == 410 { ended(PCScreen.ended(Self.words(began.data))); throw CancellationError() }
        guard began.code == 200 else { throw ProviderError("Your PC answered with an error.") }

        var past: [String] = [], acts: [PCAct] = [], unread = 0
        for _ in 0..<(PCScreen.stepsMost + 20) {
            try Task.checkCancellation()
            let n = display, shot = try await look(id, n)
            let points = PCScreen.Points.of(ref.model, width: Int(shot.size.width), height: Int(shot.size.height))
            let said = try await think(made.provider, ref.model, PCScreen.system(points), PCScreen.prompt(task: task, steps: past), shot.data)
            try Task.checkCancellation()
            guard let move = PCScreen.move(said, points: points, screen: n) else {
                unread += 1
                guard unread < 3 else { throw ProviderError("\(ModelTitle.short(made.label)) didn't say a step that can be done.") }
                continue
            }
            unread = 0
            switch move {
            case .done(let what):
                add(.said, what.isEmpty ? "Done" : what)
                return
            case .wait(let why):
                past.append("Waited" + (why.isEmpty ? "" : ": \(why)"))
                try await Task.sleep(for: .seconds(2))
            case .ask(let question):
                add(.said, question)
                Feel.notch()
                guard let words = await reply() else { throw CancellationError() }
                past.append("You asked the owner: \(question) They said: \(words)")
            case .act(let a, let what):
                acts.append(a)
                guard !PCScreen.isStuck(acts) else { add(.failed, "Stopped: the same step did nothing."); return }
                do {
                    guard let line = try await step(a, what, in: id) else {
                        add(.said, "Stopped")
                        return
                    }
                    past.append(what.isEmpty || what == line ? line : "\(what) (\(line))")
                } catch let e as Refused {
                    now(.failed, "\(what): \(e.why)")
                    past.append("\(what): this couldn't be done. \(e.why)")
                }
                try await Task.sleep(for: .milliseconds(900))   // what it opened comes up
            }
        }
        throw ProviderError(PCScreen.ended("steps"))
    }

    /// One step: the PC says what's there, both say whether it needs a yes, and then it's done.
    /// Nil when the user said no.
    private func step(_ a: PCAct, _ what: String, in id: String) async throws -> String? {
        add(.going, what)
        var r = try await ask(.init(a, model: true), in: id)
        for _ in 0..<4 {
            let app = r.spot.app.lowercased(), line = PCScreen.line(a, r.spot, to: r.to)
            if r.done { now(.done, line); return line }
            let needs = PCRisk.both(PCRisk.needs(a, at: r.spot, to: r.to ?? PCSpot(), known: known.contains(app)), r.needs)
            if !needs.isEmpty {
                now(.going, line)
                guard await allow(line, PCScreen.reasons(needs, r.spot), Self.verb(a)) else {
                    try Task.checkCancellation()
                    if rows.last?.kind == .going { rows.removeLast() }
                    return nil
                }
                if !app.isEmpty { known.insert(app) }
            }
            try Task.checkCancellation()
            // what's there may have changed since: then it comes back once more, with what's there now
            r = try await ask(.init(a, model: true, ticket: r.ticket, yes: !needs.isEmpty), in: id)
        }
        throw ProviderError("The screen keeps changing.")
    }

    private func reply() async -> String? {
        await withCheckedContinuation { c in
            answered = c
            asks = true
        }
    }

    /// The screen as it is now. A locked PC or a question from Windows itself is waited for a moment.
    private func look(_ id: String, _ n: Int) async throws -> (data: Data, size: CGSize) {
        for round in 0..<5 {
            let r = try await link.call("GET", "pc/screen/\(id)", query: ["display": "\(n)", "width": "\(PCScreen.width)"], within: 20)
            switch r.code {
            case 200:
                guard let size = UIImage(data: r.data)?.size, size.width > 1 else { throw ProviderError("Your PC answered with an error.") }
                return (r.data, size)
            case 410:
                if session == id { ended(PCScreen.ended(Self.words(r.data))) }
                throw CancellationError()
            default:
                guard round < 4 else { throw ProviderError(Self.words(r.data)) }
                try await Task.sleep(for: .seconds(2))
            }
        }
        throw ProviderError("Your PC answered with an error.")
    }

    private func think(_ provider: ChatProvider, _ model: String, _ system: String, _ prompt: String, _ jpeg: Data) async throws -> String {
        guard let a = AttachmentStore.save(jpeg, mimeType: "image/jpeg", displayName: "Screen.jpg") else { throw ProviderError("There's no room left on this phone.") }
        defer { AttachmentStore.remove(a) }
        func words(_ r: ChatRequest) async throws -> String {
            var out = ""
            for try await ev in provider.stream(r) { out.collect(ev) }
            return out
        }
        do {
            return try await words(ChatRequest(model: model, system: system, messages: [.user(prompt, attachments: [a])], maxTokens: 700, temperature: 0, reasoning: .off))
        } catch let e as ProviderError where e.status == 400 {   // it always thinks, or takes no temperature
            return try await words(ChatRequest(model: model, system: system, messages: [.user(prompt, attachments: [a])], maxTokens: 4000))
        }
    }
}
