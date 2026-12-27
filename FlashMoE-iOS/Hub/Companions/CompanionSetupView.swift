/*
 * CompanionSetupView.swift — making someone, one question at a time, answered with a tap or in
 * the ask box. Each answer adds to the sentence under their picture, and any part of it can be
 * tapped to change it. The picture is drawn meanwhile.
 */

import SwiftUI
import HubKit

struct CompanionSetupView: View {
    let id: UUID
    @Environment(AppRouter.self) private var router
    @Environment(\.isCover) private var cover
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var stage = AskStage.shared
    @State private var pictures = CompanionPictures.shared
    /// What's being asked. Nil: they're done, and can be met.
    @State private var at: CompanionQuestion? = .kind
    /// The next question comes from below, an earlier one from above.
    @State private var goesOn = true
    @State private var problem: String?

    private var companion: Companion? { CompanionStore.shared.companion(id) }
    private var ask: AskModel { stage.model(for: .companionSetup(id)) }
    private var wide: Bool { sizeClass == .regular }

    var body: some View {
        ScrollView {
            if let c = companion {
                Group {
                    if wide {
                        HStack(alignment: .top, spacing: Theme.Space.xxxl) {
                            portrait(c, height: 400).frame(maxWidth: 320)
                            asked(c).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: Theme.Space.xl) {
                            portrait(c, height: cover ? 200 : 280)
                            asked(c)
                        }
                    }
                }
                .padding(.horizontal, wide ? Theme.Space.xxxl : Theme.Space.page).padding(.vertical, Theme.Space.m)
                .readableWidth(wide ? 900 : Theme.Size.readableWidth)
            }
        }
        .softTop()
        .scrollDismissesKeyboard(.interactively)
        .roomForAskBox()
        .screenBackground()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(at != .kind)
        .toolbar {
            if at != .kind {
                ToolbarItem(placement: .topBarLeading) {
                    Button { go(to: at.map { CompanionMaking.before($0) ?? .kind } ?? .voice, on: false) } label: { Image(systemName: "chevron.backward") }
                        .accessibilityLabel("Question before")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { router.open(.companions) } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
            }
        }
        .onAppear {
            guard let c = companion else { return }
            let q = CompanionMaking.open(c)
            at = q
            fillAskBox(q)
            if q == nil { pictures.redraw(id) }
        }
    }

    // MARK: the picture and the sentence

    private func portrait(_ c: Companion, height: CGFloat) -> some View {
        Group {
            if c.answered.contains(.kind) { GrowingPortrait(companion: c, side: height) }
            else { Theme.Palette.surface.overlay { Image(systemName: "person").font(.system(size: 72, weight: .ultraLight)).foregroundStyle(Theme.Palette.textTertiary) } }
        }
        .frame(height: height).frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { CompanionFlight.shared.from = $0 }
    }

    private func asked(_ c: Companion) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xl) {
            let said = CompanionMaking.sentence(c, voice: CompanionVoices.name(c.voice))
            if !said.isEmpty {
                Wrap(gap: Theme.Space.s) {
                    ForEach(said) { p in
                        Button { go(to: p.from, on: false) } label: {
                            Text(p.text).font(Theme.Typography.title).foregroundStyle(p.from == at ? Theme.Palette.textSecondary : Theme.Palette.text)
                                .contentTransition(.opacity)
                                .frame(minHeight: 30).contentShape(Rectangle())
                        }
                        .buttonStyle(.press)
                        .accessibilityHint("Changes it")
                        .transition(.opacity.combined(with: .scale(scale: 0.86, anchor: .leading)).combined(with: .offset(y: Theme.Space.m)))
                    }
                }
            }
            ZStack(alignment: .topLeading) {
                question(c).id(at)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: goesOn ? 26 : -26)), removal: .opacity.combined(with: .offset(y: goesOn ? -18 : 18))))
            }
            if let problem { ErrorNotice(text: problem).transition(.opacity) }
            else if let p = pictures.problems[id] { ErrorNotice(text: p) }
        }
        .animation(Theme.Motion.pop, value: CompanionMaking.sentence(c, voice: CompanionVoices.name(c.voice)))
        .animation(Theme.Motion.quick, value: problem)
    }

    // MARK: the question

    @ViewBuilder private func question(_ c: Companion) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if let q = at {
                Text(CompanionMaking.title(q, c)).font(Theme.Typography.pageTitle).foregroundStyle(Theme.Palette.text)
                    .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                switch q {
                case .age: AgeRuler(age: c.age) { n in CompanionStore.shared.update(id) { $0.setAge(n) } }
                case .look:
                    let look = CompanionStore.shared.binding(id).portrait
                    Swatches(all: CompanionChoices.hairColours, pick: seen(look.hairColour))
                    Pills(CompanionChoices.hairLengths, one: seen(look.hairLength.small))
                    if c.portrait.hairLength != "shaved" { Pills(CompanionChoices.curls, one: seen(look.hairCurl.small)) }
                    if CompanionPictures.painter == nil, !UIDemo.isOn { GetPainter() }
                case .voice: VoiceTiles(id: id) { CompanionStore.shared.update(id) { $0.answered.insert(.voice) } }
                default:
                    let own = q == .traits ? c.traits.filter { t in !CompanionChoices.traits.contains(t) } : []
                    Pills(title: nil, all: CompanionMaking.options(q) + own, isOn: { isOn($0, q, c) }, tap: { tap($0, q) })
                }
            } else {
                Button("Say hi to \(c.name)", action: hi).buttonStyle(.wideMain).disabled(c.problem != nil)
                if let p = c.problem { ErrorNotice(text: p) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A pick on the look shows in the sentence at once, and they're drawn with it.
    private func seen(_ v: Binding<String>) -> Binding<String> {
        Binding(get: { v.wrappedValue }, set: { n in
            v.wrappedValue = n
            CompanionStore.shared.update(id) { $0.answered.insert(.look) }
            pictures.changed(id, draft: true, after: 1.1)
        })
    }

    private func isOn(_ o: String, _ q: CompanionQuestion, _ c: Companion) -> Bool {
        if q == .traits { return c.traits.contains(o) }
        guard c.answered.contains(q) else { return false }
        switch q {
        case .kind: return c.portrait.kind == o.lowercased()
        case .name: return c.name == o
        case .work: return c.work == o
        case .bond: return c.bond == o
        case .writes: return CompanionChoices.often.first { $0.value == c.writes }?.name == o
        case .age, .look, .traits, .voice: return false
        }
    }

    // MARK: answering

    private func tap(_ option: String, _ q: CompanionQuestion) {
        Feel.tick()
        if option == CompanionMaking.surprise { return surprise() }
        CompanionStore.shared.update(id) { c in
            CompanionMaking.pick(option, for: q, in: &c)
            if q == .kind { c.voice = CompanionVoices.all(for: c.portrait.kind).first?.id }
        }
        guard !q.isOpen else { return }
        // what was tapped is seen before the next one comes
        Task { try? await Task.sleep(for: .milliseconds(170)); if at == q { next() } }
    }

    private func surprise() {
        CompanionStore.shared.update(id) { c in
            var g = SystemRandomNumberGenerator()
            c = CompanionChoices.surprise(c, using: &g)
            c.voice = CompanionVoices.all(for: c.portrait.kind).prefix(12).randomElement()?.id
        }
        go(to: nil, on: true)
    }

    /// The box: what was typed answers the question; the button alone goes on from one with several picks.
    private func send() {
        let t = ask.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var c = companion else { return }
        let q = at ?? .look
        if t.isEmpty {
            guard at != nil else { return }
            c.answered.insert(q)
        } else if q == .voice {
            guard let v = CompanionVoices.match(t, not: c.voice) else { problem = "There’s no voice like that."; return }
            c.voice = v
            c.answered.insert(.voice)
            CompanionVoices.sample(c)
        } else if let p = CompanionMaking.take(t, for: q, in: &c) { problem = p; return }
        else if q == .kind { c.voice = CompanionVoices.all(for: c.portrait.kind).first?.id }
        ask.text = ""
        CompanionStore.shared.save(c)
        Feel.tick()
        next()
    }

    private func next() {
        guard let c = companion else { return }
        go(to: CompanionMaking.open(c), on: true)
    }

    private func go(to q: CompanionQuestion?, on: Bool) {
        goesOn = on
        withAnimation(Theme.Motion.page) { at = q; problem = nil }
        fillAskBox(q)
        guard let c = companion, c.answered.contains(.look) else { return }
        // their real portrait once everything's answered, a quick one until then
        if q == nil { pictures.redraw(id) } else { pictures.changed(id, draft: true, after: 1.1) }
    }

    private func hi() {
        guard let c = companion else { return }
        Feel.send()
        stage.takeCursorOut()
        CompanionStore.shared.update(id) { $0.isDraft = false; $0.created = Date(); $0.owesPhoto = true }
        CompanionFlight.shared.start(c)
        router.path = [.companions, .companion(id)]
    }

    private func fillAskBox(_ q: CompanionQuestion?) {
        ask.configure { a in
            a.modes = [.chat]; a.mode = .chat
            a.placeholder = q.map(CompanionMaking.hint) ?? "Change anything else"
            a.allowsAttachments = false
            a.sendSymbol = q?.isOpen == true ? "arrow.forward" : "arrow.up"
            a.sendsEmpty = q?.isOpen == true
            a.light = { pictures.progress(pictures.portrait(of: id)).map(LightState.image) ?? .rest }
            a.canSend = { !ask.isEmpty || q != .traits || companion?.traits.isEmpty == false }
            a.onSend = send
        }
    }
}
