/*
 * CompanionPieces.swift — what the companion pages share: their face, pills and swatches to
 * pick from, voices, the ruler for their age, their hours, prompts to change in place, and the
 * line that gets the picture model.
 */

import AVFoundation
import SwiftUI
import UserNotifications
import HubKit

/// Their portrait, filling whatever it's given; a letter until there is one.
struct CompanionFace: View {
    let companion: Companion
    var file: String? = nil
    /// About how large it's shown.
    let side: CGFloat

    private var name: String? { file ?? companion.face }

    var body: some View {
        Theme.Palette.surface
            .overlay {
                if let name { FilePicture(file: CompanionStore.file(face: name), side: side) }
                else if let l = companion.name.first {
                    Text(String(l)).font(.system(size: side * 0.36, weight: .light)).foregroundStyle(Theme.Palette.textSecondary)
                }
            }
            .accessibilityHidden(true)
    }
}

/// Puts its views side by side and starts a new line when one is full.
struct Wrap: Layout {
    var gap: CGFloat = Theme.Space.s + 2

    private func places(_ width: CGFloat, _ views: Subviews) -> (CGSize, [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, at: [CGPoint] = []
        for v in views {
            let s = v.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + s.width > width { x = 0; y += line + gap; line = 0 }
            at.append(CGPoint(x: x, y: y))
            x += s.width + gap
            line = max(line, s.height)
        }
        return (CGSize(width: width, height: y + line), at)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { places(proposal.width ?? 320, subviews).0 }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, p) in zip(subviews, places(bounds.width, subviews).1) {
            v.place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}

/// Words to pick from. `ticks`: with a round tick each (the photo checklist).
struct Pills: View {
    var title: String? = nil
    let all: [String]
    var ticks = false
    let isOn: (String) -> Bool
    let tap: (String) -> Void
    /// The ones the user added, which can be taken out again.
    var own: [String] = []
    var remove: (String) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if let title { Text(title).font(Theme.Typography.heading).foregroundStyle(Theme.Palette.textSecondary).accessibilityAddTraits(.isHeader) }
            Wrap {
                ForEach(all, id: \.self) { p in
                    let on = isOn(p)
                    Button { withAnimation(Theme.Motion.quick) { tap(p) } } label: {
                        HStack(spacing: Theme.Space.s + 2) {
                            if ticks {
                                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 21, weight: on ? .semibold : .light))
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(on ? Theme.Palette.onProminent : Theme.Palette.textTertiary, on ? Theme.Palette.prominent : Theme.Palette.textTertiary)
                            }
                            Text(p).font(Theme.Typography.line.weight(.medium)).lineLimit(1)
                        }
                        .foregroundStyle(on && !ticks ? Theme.Palette.onProminent : Theme.Palette.text)
                        .padding(.leading, ticks ? Theme.Space.m : Theme.Space.xl).padding(.trailing, Theme.Space.xl)
                        .frame(height: Theme.Size.iconButton)
                        .background(!on ? Theme.Palette.surface : ticks ? Theme.Palette.selected : Theme.Palette.prominent, in: Pill())
                        .contentShape(Pill())
                    }
                    .buttonStyle(.press)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .contextMenu { if own.contains(p) { Button("Remove", systemImage: "trash", role: .destructive) { remove(p) } } }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A box for something that isn't among the pills. It counts while it's typed; Return makes it a pill.
struct CustomPick: View {
    @Binding var picks: [String]
    var many = false
    /// Nil: there's no list to add it to, and it stays in the box.
    var keep: ((String) -> Void)? = nil
    var all: [String] = []
    @State private var text = ""
    /// What the box put among the picks.
    @State private var mine: String?
    @State private var before: [String] = []

    private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isFine: Bool { CompanionPhoto.allows(words) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            TextField("Custom", text: $text)
                .font(Theme.Typography.line)
                .textInputAutocapitalization(.never)
                .submitLabel(.done)
                .onSubmit(commit)
                .frame(minHeight: 26)
                .fieldStyle()
            if !isFine { ErrorNotice(text: CompanionPhoto.refusal) }
        }
        .onChange(of: text) { typed() }
        .onChange(of: picks) { if let m = mine, !picks.contains(m) { mine = nil; text = "" } }
        .onAppear {
            if keep == nil, !many, text.isEmpty, let v = picks.first, !v.isEmpty, !all.contains(where: { $0.lowercased() == v.lowercased() }) {
                before = all.first.map { [$0.lowercased()] } ?? []; mine = v; text = v
            }
        }
        .onDisappear { if mine != nil, isFine { keep?(words) } }
    }

    private func typed() {
        let w = words
        guard w != mine else { return }
        if w.isEmpty || !isFine {
            guard let m = mine else { return }
            mine = nil
            picks = many ? picks.filter { $0 != m } : before
        } else if many {
            let others = picks.filter { $0 != mine }
            mine = others.contains(w) ? nil : w
            picks = others.contains(w) ? others : others + [w]
        } else {
            if mine == nil { before = picks }
            mine = w
            picks = [w]
        }
    }

    private func commit() {
        guard let keep, mine != nil, isFine else { return }
        keep(words)
        mine = nil
        text = ""
    }
}

/// One group of a photo: the pills, the user's own among them, and the box for another.
struct PhotoPicks: View {
    let id: UUID
    let title: String
    let group: PhotoStyle.Group
    let all: [String]
    @Binding var picks: [String]
    var many = false
    var ticks = false

    var body: some View {
        let own = CompanionStore.shared.companion(id)?.photos.added(group) ?? []
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Pills(title: title, all: all + own, ticks: ticks, isOn: isOn, tap: { p in
                let v = own.contains(p) ? p : p.lowercased()
                if !many { picks = [v] }
                else if isOn(p) { picks.removeAll { $0.lowercased() == p.lowercased() } }
                else { picks.append(v) }
            }, own: own, remove: { p in CompanionStore.shared.update(id) { $0.photos.remove(p, from: group) } })
            CustomPick(picks: $picks, many: many, keep: { w in CompanionStore.shared.update(id) { $0.photos.add(w, to: group) } })
        }
    }

    private func isOn(_ p: String) -> Bool { picks.contains { $0.lowercased() == p.lowercased() } }
}

extension Binding where Value == String {
    /// As a list of one, for `PhotoPicks` and `CustomPick`.
    var alone: Binding<[String]> { Binding<[String]>(get: { [wrappedValue] }, set: { wrappedValue = $0.first ?? wrappedValue }) }
}

extension Pills {
    /// Exactly one of them.
    init(_ title: String? = nil, _ all: [String], one: Binding<String>, ticks: Bool = false) {
        self.init(title: title, all: all, ticks: ticks, isOn: { one.wrappedValue.lowercased() == $0.lowercased() }, tap: { one.wrappedValue = $0 })
    }

    /// Any number of them, kept in the order they're shown.
    init(_ title: String? = nil, _ all: [String], many: Binding<[String]>, ticks: Bool = false) {
        self.init(title: title, all: all, ticks: ticks, isOn: { p in many.wrappedValue.contains { $0.lowercased() == p.lowercased() } }, tap: { p in
            var on = many.wrappedValue
            if let i = on.firstIndex(where: { $0.lowercased() == p.lowercased() }) { on.remove(at: i) } else { on.append(p) }
            many.wrappedValue = all.filter { a in on.contains { $0.lowercased() == a.lowercased() } }
        })
    }
}

extension Binding where Value == String {
    /// Picks are kept in small letters.
    var small: Binding<String> { Binding(get: { wrappedValue }, set: { wrappedValue = $0.lowercased() }) }
}

extension Binding where Value == [String] {
    var small: Binding<[String]> { Binding(get: { wrappedValue }, set: { wrappedValue = $0.map { $0.lowercased() } }) }
}

/// Colours to pick from.
struct Swatches: View {
    let all: [CompanionChoices.Colour]
    @Binding var pick: String

    var body: some View {
        Wrap(gap: 0) {
            ForEach(all, id: \.self) { c in
                let on = pick.lowercased() == c.name.lowercased()
                Button { withAnimation(Theme.Motion.quick) { pick = c.name.lowercased() } } label: {
                    Circle().fill(Color(hex: c.hex)).overlay(Circle().strokeBorder(Theme.Palette.hairlineStrong, lineWidth: 1))
                        .frame(width: 32, height: 32)
                        .overlay(Circle().strokeBorder(Theme.Palette.text, lineWidth: on ? 2 : 0).padding(-4))
                        .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityLabel(c.name)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.leading, -Theme.Space.s)   // the first circle lines up with the text
    }
}

/// A name on the left and what it's set to on the right, on the page.
struct FieldRow<Value: View>: View {
    let title: String
    var last = false
    @ViewBuilder let value: Value

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Space.l) {
                Text(title).foregroundStyle(Theme.Palette.text).layoutPriority(1)
                Spacer(minLength: 0)
                value.foregroundStyle(Theme.Palette.textSecondary)
            }
            .font(Theme.Typography.body)
            .frame(minHeight: 54)
            if !last { Hairline() }
        }
    }
}

/// The voices they can have.
enum CompanionVoices {
    /// The lower ones.
    private static let low: Set<String> = ["Easton", "Micah", "Trevor", "Russell", "Preston", "Miles", "Alfie", "Hugh", "Edwin", "Spencer", "Toby", "Teddy"]
    private static func short(_ v: NaturalVoice.Voice) -> String { v.name.components(separatedBy: " (")[0] }

    static func name(_ id: String?) -> String {
        if let v = LivelyVoices.known(id) { return v.name }
        return (PhononVoice.voices + KokoroVoice.voices).first { $0.id == id }.map(short) ?? short(PhononVoice.voices[0])
    }

    /// All of them, the likely ones for who it is first. The lively ones lead once they're on the phone.
    static func all(for kind: String) -> [(id: String, name: String)] {
        let man = kind.lowercased() == "man"
        let v = PhononVoice.voices.map { (id: $0.id, name: short($0)) }
        let lively = LivelyModel.isHere ? LivelyVoices.all.filter { $0.isWoman != man }.map { (id: $0.id, name: $0.title) } : []
        return lively + v.filter { low.contains($0.name) == man } + v.filter { low.contains($0.name) != man }
    }

    /// The one whose name was typed, or one that speaks like that: "British", "lower".
    static func match(_ words: String, not now: String?) -> String? {
        let t = words.lowercased()
        if LivelyModel.isHere, let v = LivelyVoices.all.first(where: { t.contains($0.name.lowercased()) }) { return v.id }
        if let v = PhononVoice.voices.first(where: { t.contains(short($0).lowercased()) }) { return v.id }
        let british = t.contains("british") || t.contains("english"), american = t.contains("american"), deep = t.contains("low") || t.contains("deep"), high = t.contains("high") || t.contains("light")
        guard british || american || deep || high else { return nil }
        let mine = PhononVoice.voices.first { $0.id == now }
        let accent = british ? "en_gb" : american ? "en_us" : String((mine?.id ?? "en_gb").prefix(5))
        let wantsLow = deep || (!high && mine.map { low.contains(short($0)) } == true)
        var fit: [String] = []
        for v in PhononVoice.voices where v.id != now && v.id.hasPrefix(accent) && low.contains(short(v)) == wantsLow { fit.append(v.id) }
        return fit.randomElement()
    }

    @MainActor static func sample(_ c: Companion) {
        Speech.shared.stop()
        Task {
            guard let v = await NaturalVoice.voice(of: c) else { Speech.shared.speak(c.hello(at: Date())); return }
            await VoiceSample.shared.play(c.hello(at: Date()), v)
        }
    }
}

/// Every voice, in two rows to slide along. Tapping one plays it.
struct VoiceTiles: View {
    let id: UUID
    var picked: () -> Void = {}

    var body: some View {
        if let c = CompanionStore.shared.companion(id) {
            ScrollViewReader { page in
                ScrollView(.horizontal) {
                    LazyHGrid(rows: [GridItem(.fixed(46), spacing: Theme.Space.s + 2), GridItem(.fixed(46))], spacing: Theme.Space.s + 2) {
                        ForEach(CompanionVoices.all(for: c.portrait.kind), id: \.id) { v in tile(v, on: v.id == c.voice) }
                    }
                    .frame(height: 46 * 2 + Theme.Space.s + 2)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .slidesItself()
                .onAppear { if let v = c.voice { page.scrollTo(v, anchor: .center) } }
            }
        }
    }

    private func tile(_ v: (id: String, name: String), on: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        return Button {
            Feel.tick()
            withAnimation(Theme.Motion.pop) { CompanionStore.shared.update(id) { $0.voice = v.id } }
            picked()
            if let c = CompanionStore.shared.companion(id) { CompanionVoices.sample(c) }
        } label: {
            HStack(spacing: Theme.Space.s) {
                Image(systemName: "waveform").font(.system(size: 13, weight: .semibold))
                    .symbolEffect(.variableColor.iterative, options: .repeat(3), value: on)
                    .foregroundStyle(on ? Theme.Palette.onProminent : Theme.Palette.textTertiary)
                Text(v.name).font(Theme.Typography.line.weight(.medium)).lineLimit(1)
            }
            .foregroundStyle(on ? Theme.Palette.onProminent : Theme.Palette.text)
            .padding(.horizontal, Theme.Space.l).frame(minWidth: 96, alignment: .leading).frame(height: 46)
            .background(on ? Theme.Palette.prominent : Theme.Palette.surface, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(.press)
        .id(v.id)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Plays a few words in some voice.
@MainActor
final class VoiceSample {
    static let shared = VoiceSample()
    private var player: AVAudioPlayer?

    func play(_ words: String, _ voice: NaturalVoice.Config) async {
        var samples: [Float] = []
        do { for try await s in NaturalVoice.samples(words, voice) { samples += s } }
        catch { DiagnosticsCenter.shared.log("voice sample: \(error.localizedDescription)"); return }
        guard let wav = SendVoiceNote.wav(samples) else { return }
        SongPlayer.makeWay()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        player = try? AVAudioPlayer(data: wav)
        player?.play()
    }
}

/// How old they are, on a ruler that's slid along.
struct AgeRuler: View {
    let age: Int
    let set: (Int) -> Void
    @State private var at: Int?
    /// It was slid by hand: until then it only shows the age that's there.
    @State private var moved = false
    @State private var slides = false
    @State private var width: CGFloat = 320
    private static let step: CGFloat = 12
    private var shown: Int { moved ? at ?? age : age }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text("\(shown)").font(Theme.Typography.hero).monospacedDigit().foregroundStyle(Theme.Palette.text)
                .contentTransition(.numericText(value: Double(shown)))
                .animation(Theme.Motion.quick, value: shown)
            ScrollView(.horizontal) {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(Companion.youngest...99, id: \.self) { n in
                        Pill().fill(n == shown ? Theme.Palette.text : Theme.Palette.tick)
                            .frame(width: 2, height: n % 5 == 0 ? 30 : 18)
                            .frame(width: Self.step, height: 48, alignment: .bottom)
                            .id(n)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, max(0, width / 2 - Self.step / 2), for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $at, anchor: .center)
            .onScrollPhaseChange { _, now in
                slides = now == .interacting || now == .decelerating
                if slides { moved = true }
            }
            .frame(height: 48)
            .mask { LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2), .init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing) }
            .overlay(alignment: .bottom) { Pill().fill(Theme.Palette.text).frame(width: 3, height: 44).allowsHitTesting(false) }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .slidesItself()
        }
        .onAppear { at = age }
        .onChange(of: at) { _, now in if moved, let now, now != age { Feel.tick(); set(now) } }
        .onChange(of: age) { _, now in if !slides, at != now { at = now } }   // it was typed
        .accessibilityElement()
        .accessibilityLabel("Age")
        .accessibilityValue("\(shown)")
        .accessibilityAdjustableAction { d in moved = true; at = min(99, max(Companion.youngest, shown + (d == .increment ? 1 : -1))) }
    }
}

/// The hours of a day they may write in, between two handles.
struct DayLine: View {
    @Binding var hours: ClosedRange<Int>
    @State private var width: CGFloat = 1
    @State private var start: ClosedRange<Int>?
    private static let knob: CGFloat = 26

    private func x(_ h: Int) -> CGFloat { Self.knob / 2 + (width - Self.knob) * CGFloat(h) / 24 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            label(hours.lowerBound); label(hours.upperBound)
            Pill().fill(Theme.Palette.surfaceStrong).frame(height: 6).offset(y: 39)
            Pill().fill(Theme.Palette.prominent).frame(width: max(0, x(hours.upperBound) - x(hours.lowerBound)), height: 6).offset(x: x(hours.lowerBound), y: 39)
            knob(first: true); knob(first: false)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .frame(height: 60)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(1, $0) }
        .slidesItself()
        .animation(Theme.Motion.quick, value: hours)
    }

    private func label(_ h: Int) -> some View {
        Text("\(h):00").font(Theme.Typography.meta).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
            .contentTransition(.numericText(value: Double(h)))
            .frame(width: 60).offset(x: min(width - 60, max(0, x(h) - 30)))
    }

    private func knob(first: Bool) -> some View {
        let h = first ? hours.lowerBound : hours.upperBound
        return Circle().fill(Theme.Palette.slider).overlay(Circle().strokeBorder(Theme.Palette.hairlineStrong)).shadow(color: .black.opacity(0.16), radius: 4, y: 1)
            .frame(width: Self.knob, height: Self.knob)
            .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
            .contentShape(Rectangle())
            .offset(x: x(h) - Theme.Size.iconButton / 2, y: 42 - Theme.Size.iconButton / 2)
            .highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { g in
                let from = start ?? hours
                if start == nil { start = hours; Feel.ready() }
                move(first, to: (first ? from.lowerBound : from.upperBound) + Int((g.translation.width / max(1, width - Self.knob) * 24).rounded()))
            }.onEnded { _ in start = nil })
            .accessibilityElement()
            .accessibilityLabel(first ? "From" : "To")
            .accessibilityValue("\(h):00")
            .accessibilityAdjustableAction { d in move(first, to: h + (d == .increment ? 1 : -1)) }
    }

    private func move(_ first: Bool, to h: Int) {
        let new = first ? min(hours.upperBound - 1, max(0, h))...hours.upperBound : hours.lowerBound...max(hours.lowerBound + 1, min(23, h))
        if new != hours { Feel.tick(); hours = new }
    }
}

/// Something less used, behind its name.
struct UnfoldText<Inside: View>: View {
    let id: String
    let title: String
    @ViewBuilder let inside: Inside
    private var desk: SettingsDesk { .shared }

    var body: some View {
        let isOpen = desk.open.contains(id)
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Button { withAnimation(Theme.Motion.grow) { if isOpen { desk.open.remove(id) } else { desk.open.insert(id) } } } label: {
                HStack(spacing: Theme.Space.s) {
                    Text(title).font(Theme.Typography.heading).foregroundStyle(Theme.Palette.textSecondary)
                    RowArrow(down: isOpen)
                }
                .frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen { inside.transition(.opacity.combined(with: .offset(y: -Theme.Space.m))) }
        }
    }
}

/// A prompt as it's sent. The words that come from an answer are underlined and change with it,
/// until something is typed: then it stays as it was written, and "Reset" brings the others back.
struct OwnWords: View {
    let parts: [PromptPart]
    let usual: String
    @Binding var own: String?
    @State private var isEditing = false
    @State private var lit: Set<CompanionQuestion> = []
    @FocusState private var typing: Bool

    init(parts: [PromptPart], own: Binding<String?>) { self.parts = parts; usual = parts.map(\.text).joined(); _own = own }
    init(usual: String, own: Binding<String?>) { parts = []; self.usual = usual; _own = own }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Group {
                if isEditing || own != nil || parts.isEmpty {
                    TextField("Prompt", text: Binding(get: { own ?? usual }, set: { own = $0 == usual ? nil : $0 }), axis: .vertical)
                        .lineLimit(3...24)
                        .focused($typing)
                        .onAppear { if isEditing { typing = true } }
                } else {
                    Button { isEditing = true } label: {
                        Text(marked).frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Changes it")
                }
            }
            .font(Theme.Typography.line).lineSpacing(3).foregroundStyle(Theme.Palette.text)
            .padding(Theme.Space.xl)
            .background(Theme.Palette.card, in: RoundedRectangle(cornerRadius: Theme.Radius.group, style: .continuous))
            if own != nil {
                Button("Reset") { withAnimation(Theme.Motion.quick) { own = nil; isEditing = false }; typing = false }
                    .font(Theme.Typography.line.weight(.semibold)).foregroundStyle(Theme.Palette.text)
                    .frame(minHeight: Theme.Size.iconButton).buttonStyle(.press)
                    .transition(.opacity)
            }
        }
        .onChange(of: typing) { _, on in if !on { isEditing = false } }
        .onChange(of: parts) { was, now in
            let changed = CompanionQuestion.allCases.filter { q in was.filter { $0.from == q } != now.filter { $0.from == q } }
            guard !changed.isEmpty else { return }
            lit = Set(changed)
        }
        .task(id: lit) {
            guard !lit.isEmpty else { return }
            try? await Task.sleep(for: .seconds(1.1))
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.5)) { lit = [] } }
        }
    }

    private var marked: AttributedString {
        parts.reduce(into: AttributedString()) { all, p in
            var s = AttributedString(p.text)
            if let q = p.from {
                s.swiftUI.underlineStyle = Text.LineStyle(pattern: .solid, color: Theme.Palette.textTertiary)
                if lit.contains(q) { s.swiftUI.backgroundColor = Theme.Palette.selected }
            }
            all += s
        }
    }
}

/// Gets MOSS-Image, which draws the portraits and the photos.
struct GetPainter: View {
    @State private var problem: String?

    var body: some View {
        if let p = ComfyPacks.moss {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                HStack(spacing: Theme.Space.m) {
                    Text(p.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                    Spacer(minLength: 0)
                    Text(p.sizeText).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                    if ComfyPacks.isInstalled(p) {
                        ProgressView().frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)   // its add-on is on the way
                    } else {
                        DownloadBadge(id: p.id, name: p.name, isHere: false, problem: $problem) { try await DiffusionCatalog.download(p.model) }
                    }
                }
                DownloadLine(id: p.id, problem: $problem)
                if let problem { ErrorNotice(text: problem) }
            }
            .padding(.leading, Theme.Space.l).padding(.trailing, Theme.Space.s).padding(.vertical, Theme.Space.xs)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .onAppear { if ComfyPacks.isInstalled(p) { DownloadManager.shared.fetchAdditions() } }
        }
    }
}

/// The image model their pictures are made with. One that isn't here yet can be downloaded.
struct PainterPick: View {
    let id: UUID
    let photos: Bool
    @State private var getting: String?
    @State private var problem: String?

    var body: some View {
        if let c = CompanionStore.shared.companion(id) {
            let all = CompanionPictures.painters(photos: photos), now = CompanionPictures.painter(for: c, photos: photos)
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                Pills(title: "Image model", all: all.map(\.name), ticks: photos, isOn: { n in all.first { $0.name == n }?.id == now }, tap: { n in
                    guard let p = all.first(where: { $0.name == n }) else { return }
                    CompanionStore.shared.update(id) { $0.photos.by = p.id }
                    getting = p.isHere ? nil : p.id
                })
                if let p = getting.flatMap(ComfyPacks.pack), !ComfyPacks.isInstalled(p) {
                    HStack(spacing: Theme.Space.m) {
                        Text(p.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                        Spacer(minLength: 0)
                        Text(p.sizeText).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                        DownloadBadge(id: p.id, name: p.name, isHere: false, problem: $problem) { try await DiffusionCatalog.download(p.model) }
                    }
                    .padding(.leading, Theme.Space.l).padding(.trailing, Theme.Space.s).padding(.vertical, Theme.Space.xs)
                    .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                    DownloadLine(id: p.id, problem: $problem)
                }
                if let problem { ErrorNotice(text: problem) }
            }
        }
    }
}

extension View {
    /// Words over a picture: a dark fade under them.
    func pictureFade(_ part: CGFloat = 0.5) -> some View {
        overlay(alignment: .bottom) {
            GeometryReader { g in
                LinearGradient(colors: [Color(hex: 0x0B0B0C).opacity(0), Color(hex: 0x0B0B0C).opacity(0.84)], startPoint: .top, endPoint: .bottom)
                    .frame(height: g.size.height * part).frame(maxHeight: .infinity, alignment: .bottom)
            }
            .allowsHitTesting(false)
        }
    }

    /// A small glass button over a picture.
    func overPicture() -> some View {
        font(Theme.Typography.line.weight(.medium)).foregroundStyle(.white)
            .padding(.horizontal, Theme.Space.xl).frame(height: Theme.Size.iconButton)
            .glassEffect(.regular.tint(.black.opacity(0.35)).interactive(), in: Pill())
            .contentShape(Pill())
    }
}

/// Shown only when iOS won't let them write.
struct NotificationsOff: View {
    @Environment(\.scenePhase) private var phase
    @State private var off = false
    var body: some View {
        ZStack {   // a Group with nothing in it would never start the task
            if off {
                Button { if let u = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(u) } } label: { PageRow(title: "Notifications are off", value: "Settings", more: true) }
                    .buttonStyle(.press)
            }
        }
        .task(id: phase) { off = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied }
    }
}
