/*
 * MoodPanel.swift — a chat's mood sliders, over the ask box: Blunt to Kind, Calm to Lively,
 * Serious to Playful. The ticks are the end stops. The three share one limit, so pushing one
 * brings the others' stops in; one that's at its stop turns its tick amber. Put away, they
 * leave a chip with what's set.
 */

import SwiftUI
import HubKit

struct MoodPanel: View {
    let chat: UUID
    let model: LocalModel
    @State private var levels: MoodLevels
    @State private var desk = MoodDesk.shared

    init(chat: UUID, model: LocalModel, levels: MoodLevels) {
        self.chat = chat; self.model = model
        _levels = State(initialValue: levels)
    }

    var body: some View {
        let name = MoodFiles.name(model), known = desk.isKnown(model), trouble = desk.failed.flatMap { $0.name == name ? $0.text : nil }
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: 0) {
                Text("Mood").font(Theme.Typography.rowTitle.weight(.semibold)).foregroundStyle(Theme.Palette.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Theme.Space.m)
                if known {
                    Button {
                        Feel.tick()
                        withAnimation(Theme.Motion.quick) { levels = MoodLevels() }
                        keep()
                    } label: {
                        Text("Reset").font(Theme.Typography.line)
                            .foregroundStyle(levels.isResting ? Theme.Palette.textTertiary : Theme.Palette.text)
                            .padding(.horizontal, Theme.Space.l).frame(height: Theme.Size.iconButton).contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .disabled(levels.isResting)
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
            } else if !known {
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
            if trouble == nil {
                ForEach(MoodAxis.allCases) { MoodSlider(axis: $0, levels: $levels, onEnd: keep) }
                    .disabled(!known).allowsHitTesting(known).opacity(known ? 1 : 0.35)
                    .accessibilityHidden(!known)
            }
        }
        .padding(.horizontal, Theme.Space.xl + Theme.Space.xs)
        .padding(.top, Theme.Space.s).padding(.bottom, trouble == nil ? Theme.Space.l : Theme.Space.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPane(Theme.Radius.askBox)
        .slidesItself()
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { desk.height = $0 }
        .onChange(of: name, initial: true) { desk.find(model) }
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
    @State private var width: CGFloat = 1
    /// where the finger holds the knob, from its middle
    @State private var hold: CGFloat?
    private static let knob: CGFloat = 28, line: CGFloat = 4

    /// From one end of the track to the other, for the knob's middle.
    private var way: CGFloat { max(1, width - Self.knob) }
    private func x(_ v: Double) -> CGFloat { Self.knob / 2 + way * CGFloat(v + 1) / 2 }

    var body: some View {
        let v = levels[axis], stop = levels.stop(axis), hit = levels.isAtStop(axis)
        VStack(spacing: 0) {
            HStack {
                word(axis.low, isOn: v < 0)
                Spacer(minLength: Theme.Space.m)
                word(axis.high, isOn: v > 0)
            }
            ZStack(alignment: .leading) {
                Pill().fill(Theme.Palette.surfaceStrong).frame(height: Self.line)
                Pill().fill(Theme.Palette.bar).frame(width: way * CGFloat(stop) + 40, height: Self.line).offset(x: x(-stop) - 20)
                Rectangle().fill(Theme.Palette.prominent).frame(width: way * CGFloat(abs(v)) / 2, height: Self.line).offset(x: x(min(0, v)))
                tick(isLit: hit && v < 0).offset(x: x(-stop) - 24)
                tick(isLit: hit && v > 0).offset(x: x(stop) + 20)
                Circle().fill(.black).frame(width: Self.knob + 6, height: Self.knob + 6).offset(x: x(v) - Self.knob / 2 - 3)
                    .blendMode(.destinationOut)   // the line ends just before the knob
                Circle().fill(Theme.Palette.prominent).frame(width: Self.knob, height: Self.knob).offset(x: x(v) - Self.knob / 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .compositingGroup()
            .frame(height: Theme.Size.iconButton)
            .contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(1, $0) }
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                if hold == nil {
                    Feel.ready()
                    let off = g.startLocation.x - x(v)
                    hold = abs(off) <= Theme.Size.iconButton / 2 ? off : 0   // beside the knob: it comes to the finger
                }
                move(to: Double((g.location.x - (hold ?? 0) - Self.knob / 2) / way) * 2 - 1)
            }.onEnded { _ in
                hold = nil
                onEnd()
            })
        }
        .accessibilityElement()
        .accessibilityLabel("\(axis.low) to \(axis.high)")
        .accessibilityValue(levels.spoken(axis))
        .accessibilityAdjustableAction { d in
            move(to: v + (d == .increment ? 1 : -1) * MoodLevels.end / 10)
            onEnd()
        }
    }

    private func word(_ s: String, isOn: Bool) -> some View {
        Text(s).font(Theme.Typography.line)
            .foregroundStyle(isOn && levels.isHeard(axis) ? Theme.Palette.text : Theme.Palette.textSecondary)
    }

    private func tick(isLit: Bool) -> some View {
        Pill().fill(isLit ? Theme.Palette.needsYou : Theme.Palette.textTertiary).frame(width: Self.line, height: 20)
    }

    private func move(to v: Double) {
        var next = levels
        next.move(axis, to: v)
        guard next != levels else { return }
        if next.isAtStop(axis), !levels.isAtStop(axis) { Feel.notch() } else if next[axis] == 0 { Feel.tick() }
        levels = next
    }
}

extension MoodDesk {
    /// The sliders over the ask box, while they're out.
    func panel(_ c: Conversation?) -> AnyView? {
        guard let c, isOut(c), let m = Self.model(c) else { return nil }
        return AnyView(MoodPanel(chat: c.id, model: m, levels: c.mood ?? MoodLevels()).id(c.id))
    }

    /// What's set, while they're put away.
    func chip(_ c: Conversation?) -> [AskChip] {
        guard let c, !isOut(c), let l = Self.levels(c), let m = Self.model(c) else { return [] }
        return [AskChip(title: isKnown(m) ? l.name ?? "Mood" : "Mood", symbol: "slider.horizontal.3") { self.show(c.id) }]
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
