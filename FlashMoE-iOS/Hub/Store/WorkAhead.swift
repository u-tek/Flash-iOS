// WorkAhead — work the phone's model does before it's asked for: reading a message while
// it's still being typed, and answering the suggested follow-ups before one is tapped.
// Only on models that run on this phone: nothing typed leaves it before it's sent. Anything
// the user really asks for goes first; what's going on here stops for it.

import SwiftUI
import HubKit
import LocalEngines

@MainActor
final class WorkAhead {
    static let shared = WorkAhead()
    /// Set inside the work done here, so the engines can tell it from the user's own.
    @TaskLocal static var isAhead = false

    static let readKey = "ahead.read", answerKey = "ahead.answer"
    static var readsWhileTyping: Bool { UserDefaults.standard.object(forKey: readKey) as? Bool ?? true }
    static var answersFollowUps: Bool { UserDefaults.standard.object(forKey: answerKey) as? Bool ?? true }

    private var task: Task<Void, Never>?
    private var debounce: Task<Void, Never>?
    private var round = 0
    /// The chat whose message is being read (nil: a new one), while that's what is running.
    private var reading: UUID??
    /// Asks the reading to stop after the few words it's on.
    private(set) var shouldStop = false

    var isBusy: Bool { task != nil }

    func start(_ work: @escaping @MainActor () async -> Void) {
        guard task == nil else { return }
        shouldStop = false
        round += 1
        let mine = round
        task = Task {
            await WorkAhead.$isAhead.withValue(true) { await work() }
            guard self.round == mine else { return }   // handed over, and something newer runs
            self.task = nil
            self.reading = nil
        }
    }

    /// Called by the engines before the user's own work: whatever is going on here ends
    /// first. Does nothing when called from that work itself.
    func giveWay() async {
        guard !Self.isAhead else { return }
        await FindKeeper.shared.giveWay()
        await Tonight.shared.giveWay()
        await TrialDesk.shared.giveWay()
        debounce?.cancel()
        guard let t = task else { return }
        t.cancel()
        await t.value
    }

    /// A message is being sent. When it's the one being read, the few words in hand are
    /// finished, so nothing read so far is lost.
    func sending(in chat: UUID?) async {
        debounce?.cancel()
        guard let t = task, let r = reading, r == chat || r == nil else { return }
        shouldStop = true
        await t.value
    }

    /// The running work became what the user asked for: let it finish as theirs.
    func handOver() { task = nil; round += 1 }

    // MARK: Reading while typing

    /// The text in the ask box changed. `request` builds what would be sent if it were
    /// sent now (nil: nothing to read, or the model isn't on the phone). `cursor`: the cursor
    /// only just went in; the model loads, and reads what comes before the words.
    func typed(_ text: String, in chat: UUID?, cursor: Bool = false,
               request: @escaping @MainActor () -> (provider: ChatProvider, request: ChatRequest)?) {
        debounce?.cancel()
        guard Self.readsWhileTyping, cursor || text.count >= 8, text.count < 6000 else { return }
        debounce = Task {
            try? await Task.sleep(for: .milliseconds(cursor ? 350 : 600))   // the keyboard slides in first
            if !Task.isCancelled, self.reading != nil { await self.task?.value }   // the words before these
            guard !Task.isCancelled, self.task == nil, self.mayRead, let r = request() else { return }
            self.reading = .some(chat)
            self.start {
                if let p = r.provider as? LocalEngineProvider { await p.readAhead(r.request) }
                else if let p = r.provider as? LocalModelProvider { await p.readAhead(r.request) }
                else if let p = r.provider as? ForgeProvider { await p.readAhead(r.request) }
            }
        }
    }

    /// The phone has time for it.
    var mayRead: Bool {
        let s = PhoneState.now
        return s.heat < .hot && !s.lowPower && !HubServices.shared.runner.isRunning && !PhoneWork.isMaking && !Tonight.shared.isRunning && TalkMaker.shared.making == nil
    }
}
