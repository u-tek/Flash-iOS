/*
 * ConsolePage.swift — one of your computers: what was run there and what came back. The ask
 * box takes a command, or a question; a question becomes a command that stands there until
 * you tap Run. Nothing runs by itself.
 */

import Observation
import SwiftUI
import HubKit

/// What was run on one computer. It's kept while the app is open.
@MainActor @Observable
final class ConsoleDesk {
    struct Block: Identifiable {
        enum State { case thinking, waiting, running, done, failed }
        let id = UUID()
        /// what was asked, when it wasn't a command
        var question: String?
        var command = ""
        var output = ""
        var state = State.running
    }

    private static var desks: [UUID: ConsoleDesk] = [:]
    static func on(_ id: UUID) -> ConsoleDesk {
        if let d = desks[id] { return d }
        let d = ConsoleDesk(id)
        desks[id] = d
        return d
    }

    let computer: UUID
    private(set) var blocks: [Block] = []
    /// It let us in the last time; nil until something was run.
    private(set) var answers: Bool?
    @ObservationIgnored private var work: [UUID: Task<Void, Never>] = [:]

    private init(_ id: UUID) { computer = id }

    static let questions = ["How full is the disk?", "How hot is the GPU?", "Which models are there?"]

    var host: SSHHost? { SSHHosts.all.first { $0.id == computer } }
    var isBusy: Bool { blocks.contains { $0.state == .running || $0.state == .thinking } }
    var light: LightState {
        if blocks.contains(where: { $0.state == .thinking }) { return .thinking }
        return isBusy ? .loading(nil) : blocks.last?.state == .failed ? .error : .rest
    }

    func take(_ said: String) {
        let t = said.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if AddingThings.isQuestion(t) { ask(t) } else {
            let b = Block(command: t)
            add(b)
            run(b.id)
        }
    }

    private func add(_ b: Block) { withAnimation(Theme.Motion.page) { blocks.append(b) } }

    private func change(_ id: UUID, _ how: (inout Block) -> Void) {
        guard let i = blocks.firstIndex(where: { $0.id == id }) else { return }
        how(&blocks[i])
    }

    // MARK: a question becomes a command

    private func ask(_ q: String) {
        let b = Block(question: q, state: .thinking), system = host?.system
        add(b)
        work[b.id] = Task {
            let hub = HubServices.shared
            do {
                guard let ref = hub.providers.resolvedDefault() else { throw ProviderError("Pick a model first.") }
                if ref.providerId == ProviderStore.onDeviceId, hub.runner.isRunning { throw ProviderError("The model is busy with a chat. Ask again when it's done.") }
                let r = try ProviderFactory.make(ref, providers: hub.providers, engine: hub.engine)
                let said = try await OneShot(provider: r.provider, model: ref.model).ask(q, system: AddingThings.commandSystem(system), maxTokens: 300)
                guard !Task.isCancelled else { return }
                guard let c = AddingThings.command(in: said) else { throw ProviderError("No command came back for that.") }
                withAnimation(Theme.Motion.page) { change(b.id) { $0.command = c; $0.state = .waiting } }
                Feel.tick()
            } catch {
                guard !Task.isCancelled else { return }
                withAnimation(Theme.Motion.quick) { change(b.id) { $0.output = error.localizedDescription; $0.state = .failed } }
            }
        }
    }

    // MARK: running one

    func run(_ id: UUID) {
        guard let b = blocks.first(where: { $0.id == id }), !b.command.isEmpty, work[id] == nil || b.state != .running else { return }
        guard let known = host else {
            withAnimation(Theme.Motion.quick) { change(id) { $0.output = "This computer was removed from Settings."; $0.state = .failed } }
            return
        }
        withAnimation(Theme.Motion.quick) { change(id) { $0.state = .running; $0.output = "" } }
        work[id] = Task {
            do {
                let o = try await SSH.run(known, b.command, timeout: 600)
                if known.hostKey == nil, let k = o.hostKey, var h = host { h.hostKey = k; SSHHosts.update(h) }
                guard !Task.isCancelled else { return }
                answers = true
                var text = [o.text, o.errorText].filter { !$0.isEmpty }.joined(separator: "\n").trimmingCharacters(in: .newlines)
                if o.timedOut { text += "\n[stopped after 10 minutes]" }
                let bad = o.exitStatus.map { $0 != 0 } ?? false
                if bad, text.isEmpty { text = "Exit status \(o.exitStatus ?? 1)" }
                let shown = SSHRunTool.clip(text, head: 40_000, tail: 20_000)
                withAnimation(Theme.Motion.page) { change(id) { $0.output = shown; $0.state = bad ? .failed : .done } }
                Feel.tick()
            } catch {
                guard !Task.isCancelled else { return }
                answers = false
                withAnimation(Theme.Motion.page) { change(id) { $0.output = error.localizedDescription; $0.state = .failed } }
            }
        }
    }

    func stop() {
        for t in work.values { t.cancel() }
        work = [:]
        withAnimation(Theme.Motion.quick) {
            blocks.removeAll { $0.state == .thinking }
            for i in blocks.indices where blocks[i].state == .running { blocks[i].state = .failed; blocks[i].output = "Stopped" }
        }
    }

    func drop(_ id: UUID) {
        work[id]?.cancel(); work[id] = nil
        withAnimation(Theme.Motion.page) { blocks.removeAll { $0.id == id } }
    }

    func clear() { stop(); withAnimation(Theme.Motion.page) { blocks = [] } }
}

struct ConsolePage: View {
    let id: UUID
    @State private var desk: ConsoleDesk
    @State private var stage = AskStage.shared
    @State private var name = ""

    init(id: UUID) {
        self.id = id
        _desk = State(initialValue: ConsoleDesk.on(id))
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Theme.Space.xxl) {
                    ForEach(desk.blocks) { b in
                        ConsoleBlock(block: b, desk: desk) { edit(b) }.id(b.id)
                            .transition(.opacity.combined(with: .offset(y: 26)))
                    }
                }
                .padding(.horizontal, Theme.Space.page).padding(.top, Theme.Space.l).padding(.bottom, Theme.Space.xxl)
                .readableWidth()
            }
            .scrollDismissesKeyboard(.immediately)
            .roomForAskBox()
            .softTop()
            .onChange(of: desk.blocks.last?.id) { down(reader) }
            .onChange(of: desk.blocks.last?.output) { down(reader) }
            .onAppear { if let last = desk.blocks.last { reader.scrollTo(last.id, anchor: .bottom) } }
        }
        .screenBackground()
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: Theme.Space.s) {
                    if desk.answers == true { GlowDot(color: Theme.Palette.good) }
                    Text(name).font(Theme.Typography.heading).foregroundStyle(Theme.Palette.text).lineLimit(1)
                    if let on = desk.answers { Text(on ? "On" : "Off").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
                }
                .padding(.horizontal, Theme.Space.l).frame(height: Theme.Size.iconButton)
                .glassEffect(.regular.tint(Theme.Palette.paneTint), in: Pill())
                .accessibilityElement(children: .combine)
            }
            .sharedBackgroundVisibility(.hidden)   // the pill has its own glass
            if !desk.blocks.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { desk.clear() } label: { Image(systemName: "trash") }.accessibilityLabel("Clear")
                }
            }
        }
        .onAppear { name = desk.host?.name ?? "Computer"; fillAskBox() }
    }

    private func down(_ reader: ScrollViewProxy) {
        guard let last = desk.blocks.last else { return }
        withAnimation(Theme.Motion.page) { reader.scrollTo(last.id, anchor: .bottom) }
    }

    /// The command goes back into the ask box.
    private func edit(_ b: ConsoleDesk.Block) {
        stage.model(for: .console(id)).text = b.command
        stage.putCursorIn()
    }

    private func fillAskBox() {
        let desk = desk
        stage.model(for: .console(id)).configure { a in
            a.mode = .chat
            a.modes = [.chat]
            a.placeholder = "Command or question"
            a.allowsAttachments = false
            a.isRunning = { desk.isBusy }
            a.light = { desk.light }
            a.onStop = { desk.stop() }
            a.onSend = { [weak a] in
                guard let a else { return }
                let said = a.text
                guard !said.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                a.text = ""
                AskStage.shared.takeCursorOut(); AskStage.shared.sent()
                desk.take(said)
            }
            a.chips = { [weak a] typing in
                guard typing, a?.text.isEmpty == true, !desk.isBusy else { return [] }
                return ConsoleDesk.questions.map { q in AskChip(title: q) { AskStage.shared.takeCursorOut(); AskStage.shared.sent(); desk.take(q) } }
            }
        }
    }
}

/// "$ df -h", and what it said.
private struct ConsoleBlock: View {
    let block: ConsoleDesk.Block
    let desk: ConsoleDesk
    let edit: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.s) {
            words
            if block.state != .thinking, block.state != .waiting, !block.command.isEmpty { MoreMenu(of: block.command) { items } }
        }
        .contextMenu { if block.state != .thinking, !block.command.isEmpty { items } }
    }

    @ViewBuilder private var items: some View {
        if !block.output.isEmpty { Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = block.output } }
        Button("Copy the command", systemImage: "terminal") { UIPasteboard.general.string = block.command }
        Button("Change", systemImage: "pencil", action: edit)
        if block.state != .running { Button("Run again", systemImage: "arrow.clockwise") { desk.run(block.id) } }
        Button("Remove", systemImage: "trash", role: .destructive) { desk.drop(block.id) }
    }

    private var words: some View {
        let waits = block.state == .waiting
        return VStack(alignment: .leading, spacing: Theme.Space.s) {
            if let q = block.question { Text(q).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
            if block.state == .thinking {
                ProgressView().frame(height: 24)
            } else if !block.command.isEmpty {
                Text(verbatim: "$ \(block.command)").font(Theme.Typography.code.weight(.bold)).foregroundStyle(Theme.Palette.text).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !block.output.isEmpty {
                Text(verbatim: block.output).font(Theme.Typography.code).foregroundStyle(block.state == .failed ? Theme.Palette.danger : Theme.Palette.textSecondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
            if block.state == .running { ProgressView().frame(height: 24) }
            if waits {
                HStack(spacing: Theme.Space.s) {
                    Button("Run") { desk.run(block.id) }.buttonStyle(.pillMain)
                    Button("Change", action: edit).buttonStyle(.pillQuiet)
                    Button { desk.drop(block.id) } label: { Image(systemName: "xmark") }.buttonStyle(.pillQuiet).accessibilityLabel("Remove")
                }
                .padding(.top, Theme.Space.s)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(waits ? Theme.Space.xl : 0)
        .background { if waits { RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous).fill(Theme.Palette.surface) } }
        .contentShape(Rectangle())
    }
}
