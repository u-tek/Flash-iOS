/*
 * MoodPanel.swift — a chat's mood sliders, over the ask box: Blunt to Kind, Calm to Lively,
 * Serious to Playful. The ticks are the end stops. The three share one limit, so pushing one
 * brings the others' stops in; one that's at its stop turns its tick amber. Put away, they
 * leave a chip with what's set. With After dark on (DarkDesk) there's Reserved to Flirty under
 * them, or alone where a model has no moods; off Reserved the chat is sealed, which it asks first.
 */

import SwiftUI
import HubKit

struct MoodPanel: View {
    let chat: UUID
    /// Nil: it has no moods to move.
    let model: LocalModel?
    let isFlirty: Bool
    @State private var levels: MoodLevels
    @State private var flirt: Double
    @State private var sealing = false
    @State private var desk = MoodDesk.shared

    init(chat: UUID, model: LocalModel?, levels: MoodLevels, flirt: Double?) {
        self.chat = chat; self.model = model; isFlirty = flirt != nil
        _levels = State(initialValue: levels)
        _flirt = State(initialValue: flirt ?? 0)
    }

    private var isResting: Bool { levels.isResting && flirt == 0 }

    var body: some View {
        let name = model.map { MoodFiles.name($0) }, known = model.map { desk.isKnown($0) } ?? false
        let trouble = desk.failed.flatMap { $0.name == name ? $0.text : nil }
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: 0) {
                Text("Mood").font(Theme.Typography.rowTitle.weight(.semibold)).foregroundStyle(Theme.Palette.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Theme.Space.m)
                if known || isFlirty {
                    Button {
                        Feel.tick()
                        withAnimation(Theme.Motion.quick) { levels = MoodLevels(); flirt = 0 }
                        keep(); DarkDesk.shared.move(chat, to: 0)
                    } label: {
                        Text("Reset").font(Theme.Typography.line)
                            .foregroundStyle(isResting ? Theme.Palette.textTertiary : Theme.Palette.text)
                            .padding(.horizontal, Theme.Space.l).frame(height: Theme.Size.iconButton).contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .disabled(isResting)
                }
                Button { Feel.tick(); desk.hide() } label: {
                    Image(systemName: "chevron.down").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.Palette.text)
                        .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .padding(.trailing, -Theme.Space.l)
                .accessibilityLabel("Close")
            }
            if let trouble {
                TroubleLine(text: trouble, trouble: nil, fix: nil)
            } else if model != nil, !known {
                let part = desk.finding?.name == name ? desk.finding?.part ?? 0 : 0
                HStack(spacing: Theme.Space.m) {
                    Text("Finding its moods")
                    Spacer(minLength: 0)
                    Text("\(Int(part * 100))%").monospacedDigit()
                }
                .font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                .accessibilityElement(children: .combine)
                ProgressLine(value: part).padding(.bottom, Theme.Space.s).accessibilityHidden(true)
            }
            if model != nil, trouble == nil {
                ForEach(MoodAxis.allCases) { MoodSlider(axis: $0, levels: $levels, onEnd: keep) }
                    .disabled(!known).allowsHitTesting(known).opacity(known ? 1 : 0.35)
                    .accessibilityHidden(!known)
            }
            if isFlirty { FlirtSlider(chat: chat, level: $flirt, onEnd: move) }
        }
        .padding(.horizontal, Theme.Space.xl + Theme.Space.xs)
        .padding(.top, Theme.Space.s).padding(.bottom, trouble == nil || isFlirty ? Theme.Space.l : Theme.Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPane(Theme.Radius.askBox)
        .slidesItself()
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { desk.height = $0 }
        .onChange(of: name, initial: true) { if let model { desk.find(model) } }
        .alert("Seal this chat?", isPresented: $sealing) {
            Button("Seal") { go() }
            Button("Cancel", role: .cancel) { withAnimation(Theme.Motion.quick) { flirt = 0 } }
        } message: { if let m = newModel { Text(Seal.word(m)) } }
    }

    private var conversation: Conversation? { HubServices.shared.store.conversation(chat) }

    /// The one that takes over when it's sealed.
    private var newModel: ModelRef? {
        guard let c = conversation, let to = DarkDesk.model(for: c) else { return nil }
        return to == Seal.model(of: c) ? nil : to
    }

    private func move() {
        if flirt > 0, conversation?.sealed != true { sealing = true } else { go() }
    }
    private func go() {
        DarkDesk.shared.move(chat, to: flirt)
        flirt = conversation?.flirt ?? 0
    }

    private func keep() {
        HubServices.shared.store.update(chat, touch: false) { $0.mood = levels.isResting ? nil : levels }
    }
}

/// One mood, with its two words over it.
private struct MoodSlider: View {
    let axis: MoodAxis
    @Binding var levels: MoodLevels
    let onEnd: () -> Void

    var body: some View {
        let v = levels[axis], stop = levels.stop(axis), hit = levels.isAtStop(axis), isHeard = levels.isHeard(axis)
        MoodTrack(low: axis.low, high: axis.high, lit: !isHeard ? 0 : v < 0 ? -1 : 1, value: v, rest: 0, stops: -stop...stop,
                  hit: !hit ? 0 : v < 0 ? -1 : 1, spoken: levels.spoken(axis), step: MoodLevels.end / 10, move: move, onEnd: onEnd)
    }

    private func move(to v: Double) {
        var next = levels
        next.move(axis, to: v)
        guard next != levels else { return }
        if next.isAtStop(axis), !levels.isAtStop(axis) { Feel.notch() } else if next[axis] == 0 { Feel.tick() }
        levels = next
    }
}

/// Reserved to Flirty: it starts at the left end, where nothing is changed.
private struct FlirtSlider: View {
    let chat: UUID
    @Binding var level: Double
    let onEnd: () -> Void

    var body: some View {
        let messages = HubServices.shared.store.conversation(chat)?.messages ?? []
        VStack(alignment: .leading, spacing: 0) {
            MoodTrack(low: AfterDark.low, high: AfterDark.high, lit: level > 0 ? 1 : 0, value: level * 2 - 1, rest: -1, stops: -1...1,
                      hit: level == 1 ? 1 : 0, spoken: AfterDark.spoken(level), step: 0.2, move: move, onEnd: onEnd)
            // somebody in it is under 18: it doesn't count here
            if level > 0, AfterDark.isHeld(messages) {
                Text("18 and over only").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.needsYou)
            }
        }
    }

    private func move(to v: Double) {
        let next = AfterDark.level((v + 1) / 2)
        guard next != level else { return }
        if next == 1 { Feel.notch() } else if next == 0 || AfterDark.manner(next) != AfterDark.manner(level) { Feel.tick() }
        level = next
    }
}

/// A slider's words, line and knob. -1 is the line's left end, 1 its right.
private struct MoodTrack: View {
    let low: String
    let high: String
    /// the word that's said: -1 the left one, 1 the right one
    let lit: Int
    let value: Double
    /// where it changes nothing
    let rest: Double
    let stops: ClosedRange<Double>
    /// the stop it stands at: -1 the left one, 1 the right one
    let hit: Int
    let spoken: String
    /// one swipe with VoiceOver
    let step: Double
    let move: (Double) -> Void
    let onEnd: () -> Void
    @State private var width: CGFloat = 1
    /// where the finger holds the knob, from its middle
    @State private var hold: CGFloat?
    private static let knob: CGFloat = 28, line: CGFloat = 4

    /// From one end of the track to the other, for the knob's middle.
    private var way: CGFloat { max(1, width - Self.knob) }
    private func x(_ v: Double) -> CGFloat { Self.knob / 2 + way * CGFloat(v + 1) / 2 }

    var body: some View {
        let from = x(stops.lowerBound), to = x(stops.upperBound), at = x(value), start = x(rest)
        VStack(spacing: 0) {
            HStack {
                word(low, isOn: lit < 0)
                Spacer(minLength: Theme.Space.m)
                word(high, isOn: lit > 0)
            }
            ZStack(alignment: .leading) {
                Pill().fill(Theme.Palette.surfaceStrong).frame(height: Self.line)
                Pill().fill(Theme.Palette.bar).frame(width: to - from + 40, height: Self.line).offset(x: from - 20)
                Rectangle().fill(Theme.Palette.prominent).frame(width: abs(at - start), height: Self.line).offset(x: min(at, start))
                tick(isLit: hit < 0).offset(x: from - 24)
                tick(isLit: hit > 0).offset(x: to + 20)
                Circle().fill(.black).frame(width: Self.knob + 6, height: Self.knob + 6).offset(x: at - Self.knob / 2 - 3)
                    .blendMode(.destinationOut)   // the line ends just before the knob
                Circle().fill(Theme.Palette.prominent).frame(width: Self.knob, height: Self.knob).offset(x: at - Self.knob / 2)
            }
            // never wider than its place: the line reaches past the stops, and at the very ends that's more than `width`
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .compositingGroup()
            .frame(height: Theme.Size.iconButton)
            .contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(1, $0) }
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                if hold == nil {
                    Feel.ready()
                    let off = g.startLocation.x - at
                    hold = abs(off) <= Theme.Size.iconButton / 2 ? off : 0   // beside the knob: it comes to the finger
                }
                move(Double((g.location.x - (hold ?? 0) - Self.knob / 2) / way) * 2 - 1)
            }.onEnded { _ in
                hold = nil
                onEnd()
            })
        }
        .accessibilityElement()
        .accessibilityLabel("\(low) to \(high)")
        .accessibilityValue(spoken)
        .accessibilityAdjustableAction { d in
            move(value + (d == .increment ? step : -step))
            onEnd()
        }
    }

    private func word(_ s: String, isOn: Bool) -> some View {
        Text(s).font(Theme.Typography.line).foregroundStyle(isOn ? Theme.Palette.text : Theme.Palette.textSecondary)
    }

    private func tick(isLit: Bool) -> some View {
        Pill().fill(isLit ? Theme.Palette.needsYou : Theme.Palette.textTertiary).frame(width: Self.line, height: 20)
    }
}

extension MoodDesk {
    /// The sliders over the ask box, while they're out.
    func panel(_ c: Conversation?) -> AnyView? {
        guard let c, isOut(c) else { return nil }
        return AnyView(MoodPanel(chat: c.id, model: Self.model(c), levels: c.mood ?? MoodLevels(), flirt: DarkDesk.shared.offers(c) ? c.flirt : nil).id(c.id))
    }

    /// What's set, while they're put away.
    func chip(_ c: Conversation?) -> [AskChip] {
        guard let c, !isOut(c) else { return [] }
        var set: [String] = []
        if let l = Self.levels(c), let m = Self.model(c) { set.append(isKnown(m) ? l.name ?? "Mood" : "Mood") }
        if c.flirt > 0, DarkDesk.shared.offers(c) { set.append(AfterDark.high) }
        return set.isEmpty ? [] : [AskChip(title: set.joined(separator: ", ")) { self.show(c.id) }]
    }
}

/// Keeps the end of a chat above its sliders.
struct RoomForMood: ViewModifier {
    let chat: Conversation?
    @State private var desk = MoodDesk.shared
    func body(content: Content) -> some View {
        content.safeAreaPadding(.bottom, desk.isOut(chat) ? desk.height + Theme.Space.m : 0)
    }
}
