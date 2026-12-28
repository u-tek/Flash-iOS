/*
 * VoiceStage.swift — voice mode, one for the whole app. It fills the screen, or shrinks to a
 * bar over the ask box while the page behind it is used: that's how the app can be run by
 * voice. Dragged down it shrinks; the stop button ends it.
 */

import SwiftUI
import Observation
import HubKit

@MainActor
@Observable
final class VoiceStage {
    static let shared = VoiceStage()

    /// The chat that's being talked in.
    private(set) var chat: UUID?
    private(set) var session: VoiceSession?
    /// It has the whole screen.
    var isFull = false
    @ObservationIgnored private var onEnd: (() -> Void)?

    var isOn: Bool { chat != nil }

    /// `onEnd`: once it's over (an answer that was talked about opens as a chat).
    func start(_ chat: UUID, onEnd: (() -> Void)? = nil) {
        if self.chat == chat, session != nil { isFull = true; return }
        end()
        let hub = HubServices.shared, store = hub.store, accounts = hub.providers
        self.onEnd = onEnd
        self.chat = chat
        PhoneLock.began(chat)
        store.opened(chat)
        let s = VoiceSession(runner: hub.runner, store: store, convId: chat, takesImages: {
            accounts.takesImages(Seal.model(of: store.conversation(chat)))
        })
        session = s
        isFull = true
        if UIDemo.isOn { s.demo(); return }
        // it listens at once; the models are there by the time something was said
        if accounts.localModels.isEmpty { Task { await accounts.refreshLocalModels() } }
        Task { await s.start() }
    }

    /// Asked for while it's on: full again, and listening if it had stopped.
    func resume() {
        enlarge()
        if session?.phase == .stopped { session?.tap() }
    }

    /// Makes room for the page; the talk goes on.
    func shrink() { if isOn, isFull { isFull = false } }
    func enlarge() { if isOn { isFull = true } }

    func end() {
        guard let chat else { return }
        session?.end()
        session = nil
        self.chat = nil
        isFull = false
        HubServices.shared.store.closed(chat)
        let then = onEnd
        onEnd = nil
        then?()
    }
}

/// Voice mode over the pages, as a bar: what it hears or does, a tap to have it full again, stop.
/// And while the app is being shown something ("watch this"), how much it has seen.
struct FloatingBar: View {
    @Environment(ChatRunner.self) private var runner
    @Environment(ConversationStore.self) private var store
    @Environment(AppRouter.self) private var router
    @State private var voice = VoiceStage.shared
    @State private var desk = AppDesk.shared
    @State private var touch = TouchSay.shared
    @State private var stage = AskStage.shared
    @State private var naming = ""

    var body: some View {
        VStack(spacing: Theme.Space.s) {
            if let chat = touch.working { changing(chat).transition(.move(edge: .bottom).combined(with: .opacity)) }
            if desk.isWatching { watching.transition(.move(edge: .bottom).combined(with: .opacity)) }
            if let s = voice.session, !voice.isFull {
                if let call = asking { ApprovalCard(call: call, runner: runner).transition(.scale(scale: 0.92, anchor: .bottom).combined(with: .opacity)) }
                talking(s).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.horizontal, Theme.Space.askBox)
        .frame(maxWidth: 680 + Theme.Space.askBox * 2)
        .padding(.bottom, router.path.last?.hasAskBox ?? true ? stage.height + Theme.Space.xs : Theme.Space.s)
        .animation(Theme.Motion.pane, value: voice.isOn && !voice.isFull)
        .animation(Theme.Motion.pane, value: desk.isWatching)
        .animation(Theme.Motion.pop, value: asking?.id)
        .animation(Theme.Motion.pane, value: touch.working)
        .onChange(of: runner.isRunning) { _, on in if !on { touch.done() } }
        .alert("What should I call it?", isPresented: Binding(get: { desk.naming != nil }, set: { if !$0 { desk.naming = nil } })) {
            TextField("Bedtime", text: $naming)
            Button("Save") { if let s = desk.naming { desk.keep(s, as: naming) }; naming = "" }
            Button("Cancel", role: .cancel) { naming = "" }
        } message: { Text((desk.naming ?? []).map(desk.line).filter { !$0.isEmpty }.joined(separator: ", ")) }
        // on the ask box's side: left of what's beside it
        .clearOfFold(margin: Theme.Space.askBox, near: stage.model(for: router.path.last).column > 0 ? CGPoint.zero : nil)
    }

    /// The chat's own page has the card over its box already.
    private var asking: ToolCall? {
        guard let c = voice.chat, runner.activeConversation == c, router.openChat != c else { return nil }
        return runner.approvalRequest
    }

    private func talking(_ s: VoiceSession) -> some View {
        HStack(spacing: Theme.Space.m) {
            Button { voice.enlarge() } label: {
                HStack(spacing: Theme.Space.m) {
                    Levels(level: CGFloat(min(1, max(0, s.level))), isOn: s.phase == .listening, color: color(s))
                    Text(words(s)).font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.text)
                        .lineLimit(2).multilineTextAlignment(.leading).contentTransition(.opacity)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: Theme.Size.iconButton)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityHint("Shows voice mode")
            Button { voice.end() } label: {
                Image(systemName: "stop.fill").font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.Palette.onProminent)
                    .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                    .background(Theme.Palette.prominent, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("End voice mode")
        }
        .padding(.leading, Theme.Space.l).padding([.vertical, .trailing], 5)
        .glassPane(Theme.Radius.askBox)
    }

    private func color(_ s: VoiceSession) -> Color {
        if s.error != nil { return Theme.Glows.error.a }
        switch s.phase {
        case .thinking: return Theme.Glows.thinking.a
        case .speaking: return Theme.Glows.writing.a
        default: return Theme.Glows.voice.a
        }
    }

    private func words(_ s: VoiceSession) -> String {
        if let e = s.error { return e }
        switch s.phase {
        case .starting: return "Starting"
        case .listening: return s.heard.isEmpty ? "Listening" : s.heard
        case .thinking: return runner.status ?? (s.heard.isEmpty ? "Thinking" : s.heard)
        case .speaking: return String(InReply.plain(store.conversation(voice.chat)?.messages.last { $0.role == .assistant }?.text ?? "Speaking").suffix(90))
        case .stopped: return "Voice is off"
        }
    }

    /// The app is being changed by its profile's chat, while you go on.
    private func changing(_ chat: UUID) -> some View {
        Button { router.push(.chat(chat)) } label: {
            HStack(spacing: Theme.Space.m) {
                ProgressView().controlSize(.small)
                Text(runner.status ?? "Changing \(store.conversation(chat)?.title ?? "the app")…")
                    .font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.text).lineLimit(1).contentTransition(.opacity)
            }
            .padding(.horizontal, Theme.Space.xl).frame(height: Theme.Size.iconButton)
            .contentShape(Pill())
        }
        .buttonStyle(.press)
        .glassPane(Theme.Size.iconButton / 2)
    }

    private var watching: some View {
        HStack(spacing: Theme.Space.m) {
            GlowDot(color: Theme.Palette.danger)
            Text(desk.seen.last.map { "\(desk.line($0))" } ?? "Show me: I’m watching")
                .font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.text).lineLimit(1)
                .contentTransition(.opacity)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("That’s it") { desk.stopWatching() }.buttonStyle(PillButtonStyle(main: true))
        }
        .padding(.leading, Theme.Space.l).padding([.vertical, .trailing], 7)
        .glassPane(Theme.Radius.askBox)
    }

    /// Five bars that move with the voice.
    private struct Levels: View {
        let level: CGFloat, isOn: Bool, color: Color
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            HStack(spacing: 3) {
                ForEach(0..<5, id: \.self) { i in
                    Pill().fill(color).frame(width: 3, height: 5 + (isOn && !reduceMotion ? level * [10, 17, 22, 15, 9][i] : [2, 5, 8, 4, 2][i]))
                }
            }
            .frame(width: 27, height: 28)
            .animation(.easeOut(duration: 0.12), value: level)
            .accessibilityHidden(true)
        }
    }
}
