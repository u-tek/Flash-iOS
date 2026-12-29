/*
 * CreatePieces.swift — the parts of Create around the picture: how a page of it is laid out, the
 * menu that opens out of the model's name, the shape, look and LoRAs over the ask box, and a picture on its way.
 */

import SwiftUI
import HubKit

/// The room a page of Create has.
struct CanvasRoom {
    var size = CGSize.zero
    /// the Duo partly folded: the canvas has the left side
    var fold = Fold.none

    /// As big as fits: a tall picture leaves room for the ones under it, a wide one for the ones beside it.
    func fits(_ ratio: CGFloat, wide: Bool) -> CGSize {
        let across = max(1, size.width - 2 * Theme.Space.page)
        let side = fold.way == .book ? fold.sides(of: CGRect(origin: .zero, size: size)).map { $0.first.width - Theme.Space.page } : nil
        let most = wide ? CGSize(width: side ?? (across - Theme.Space.xxl) * 0.62, height: max(1, size.height - Theme.Space.xxl))
                        : CGSize(width: across, height: min(max(across, size.height * 0.62), max(220, size.height - 156)))   // what's under it shows too
        let w = min(most.width, most.height * ratio)
        return CGSize(width: w, height: w / ratio)
    }
}

/// Pictures and Videos: one on the canvas with its words, and the others under it, or beside it on the unfolded Duo.
struct CreateFrame<Item: Identifiable, Canvas: View, Words: View, Thumb: View>: View {
    let items: [Item]
    /// a finger is on the canvas's corner: the page stays where it is
    var isHeld = false
    @ViewBuilder let canvas: () -> Canvas
    @ViewBuilder let words: () -> Words
    @ViewBuilder let thumb: (Item) -> Thumb
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        if sizeClass == .regular {
            TwoSides(AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Space.xxl)), at: .top) { _ in
                canvas()
            } second: { _ in
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    words()
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: Theme.Space.m)], spacing: Theme.Space.m) {
                            ForEach(items) { thumb($0) }
                        }
                        .padding(3)   // the ring around the chosen one
                    }
                    .scrollIndicators(.hidden)
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, Theme.Space.page)
            .padding(.top, Theme.Space.m)
            .frame(maxHeight: .infinity, alignment: .top)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.l) {
                    canvas().frame(maxWidth: .infinity)
                    words()
                    if items.count > 1 { strip }
                }
                .padding(.horizontal, Theme.Space.page)
                .padding(.top, Theme.Space.s)
                .padding(.bottom, Theme.Space.l)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDisabled(isHeld)
            .softTop()
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: Theme.Space.s + 2) {
                ForEach(items) { thumb($0).frame(width: 80, height: 80) }
            }
            .padding(.vertical, 3)
        }
        .contentMargins(.horizontal, Theme.Space.page, for: .scrollContent)
        .frame(height: 86)
        .clipped()   // not under the clock on the Duo's cover
        .slidesItself()
        .padding(.horizontal, -Theme.Space.page)
    }
}

/// One of the others. The one on the canvas has a ring.
struct CreateThumb<Picture: View>: View {
    let title: String
    let isOn: Bool
    let space: Namespace.ID
    let pick: () -> Void
    @ViewBuilder let picture: () -> Picture

    var body: some View {
        let form = RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous)
        Button { withAnimation(Theme.Motion.quick) { pick() } } label: {
            picture()
                .aspectRatio(1, contentMode: .fit)
                .clipShape(form)
                .overlay { if isOn { form.inset(by: -2).stroke(Theme.Palette.text, lineWidth: 2).matchedGeometryEffect(id: "ring", in: space) } }
                .contentShape(form)
        }
        .buttonStyle(.press)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Everything that can be set for the next picture. Kept between launches, but for the seed.
struct PictureKnobs {
    var steps: Binding<Int>
    var guidance: Binding<Double>
    var count: Binding<Int>
    var side: Binding<Int>
    var scheduler: Binding<String>
    var negative: Binding<String>
    var strength: Binding<Double>
    var fixedSeed: Binding<Bool>
    var seed: Binding<String>
    var previews: Binding<Bool>
}

/// Opens out of the model's name: the models here with how long a picture took, how many at
/// once, how big, and the rest folded away. Only what the model uses is there.
struct PictureMenu: View {
    let installed: [DiffusionModel]
    let model: DiffusionModel?
    /// seconds for a picture, by the model's name
    let took: [String: Double]
    let knobs: PictureKnobs
    /// it starts from a photo, and can keep more or less of it
    let fromPhoto: Bool
    let onModel: (DiffusionModel) -> Void
    let onMore: () -> Void
    let onComfy: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var details = false
    @State private var height: CGFloat = 340

    private var steps: Int { knobs.steps.wrappedValue > 0 ? knobs.steps.wrappedValue : (model?.steps ?? 20) }
    private var guidance: Double { knobs.guidance.wrappedValue >= 0 ? knobs.guidance.wrappedValue : Double(model?.guidance ?? 7) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(installed.enumerated()), id: \.element.id) { i, m in
                    PaneRow(title: m.name, dot: Theme.Palette.phoneDot, value: took[m.name].map(Self.time), selected: m.id == model?.id) {
                        Feel.tick()
                        onModel(m)
                    }
                    .modifier(Arrives(after: i))
                }
                PaneRow(title: installed.isEmpty ? "Get a model" : "More models", symbol: "square.grid.2x2", more: true) { leave(onMore) }
                    .modifier(Arrives(after: installed.count))
                if let m = model {
                    set(m).padding(.horizontal, Theme.Space.m + 2).modifier(Arrives(after: installed.count + 1))
                }
                Hairline().padding(.horizontal, Theme.Space.m).padding(.vertical, Theme.Space.xs)
                PaneRow(title: "ComfyUI", symbol: "point.3.connected.trianglepath.dotted", more: true) { leave(onComfy) }
                    .modifier(Arrives(after: installed.count + 2))
            }
            .padding(Theme.Space.s + 2)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .frame(width: 330)
        .frame(idealHeight: height, maxHeight: height)
    }

    private func set(_ m: DiffusionModel) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Space.m) {
                name("Pictures")
                Seg(all: (1...4).map { (value: $0, name: "\($0)") }, picked: knobs.count.wrappedValue) { knobs.count.wrappedValue = $0 }
            }
            .frame(minHeight: Theme.Size.choiceRow)
            if m.sides.count > 1 {
                HStack(spacing: Theme.Space.m) {
                    name("Size")
                    Seg(all: m.sides.map { (value: $0, name: "\($0)") }, picked: m.sides.contains(knobs.side.wrappedValue) ? knobs.side.wrappedValue : m.side) { knobs.side.wrappedValue = $0 }
                }
                .frame(minHeight: Theme.Size.choiceRow)
            }
            Toggle(isOn: knobs.previews) { name("Show it forming") }.toggleStyle(InkSwitch()).frame(minHeight: Theme.Size.paneRow)
            Button { withAnimation(Theme.Motion.grow) { details.toggle() } } label: {
                HStack {
                    name("Details")
                    Spacer()
                    if !details { Text("\(steps) steps").font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary) }
                    RowArrow(down: details)
                }
                .frame(minHeight: Theme.Size.paneRow)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityValue(details ? "Open" : "Closed")
            if details { rest(m).transition(.opacity) }
        }
    }

    @ViewBuilder private func rest(_ m: DiffusionModel) -> some View {
        slider("Steps", "\(steps)", Binding(get: { Double(steps) }, set: { knobs.steps.wrappedValue = Int($0.rounded()) }), 1...50, 1)
        if m.takesGuidance {
            slider("Guidance", String(format: "%.1f", guidance), Binding(get: { guidance }, set: { knobs.guidance.wrappedValue = $0 }), 0...15, 0.5)
        }
        if fromPhoto, m.takesStrength {
            slider("Change", "\(Int((knobs.strength.wrappedValue * 100).rounded()))%", knobs.strength, 0.1...1, 0.05)
        }
        if m.takesSampler {
            HStack {
                name("Sampler")
                Spacer()
                Picker("Sampler", selection: knobs.scheduler) {
                    ForEach(DiffusionRequest.Scheduler.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                .labelsHidden()
                .tint(Theme.Palette.text)
            }
            .frame(minHeight: Theme.Size.paneRow)
        }
        if m.takesGuidance {
            TextField("Leave out", text: knobs.negative, axis: .vertical).lineLimit(1...4).font(Theme.Typography.line)
                .padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.m)
                .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                .padding(.vertical, Theme.Space.xs)
        }
        Toggle(isOn: knobs.fixedSeed) { name("Same seed") }.toggleStyle(InkSwitch()).frame(minHeight: Theme.Size.paneRow)
        if knobs.fixedSeed.wrappedValue {
            TextField("Seed", text: knobs.seed).keyboardType(.numberPad).font(Theme.Typography.line).monospacedDigit()
                .padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.m)
                .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                .padding(.vertical, Theme.Space.xs)
        }
        if knobs.steps.wrappedValue > 0 || knobs.guidance.wrappedValue >= 0 {
            Button("Reset") { withAnimation(Theme.Motion.quick) { knobs.steps.wrappedValue = 0; knobs.guidance.wrappedValue = -1 } }
                .buttonStyle(.pillQuiet).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, Theme.Space.s)
        }
    }

    private func name(_ t: String) -> some View {
        Text(t).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).fixedSize()
    }

    private func slider(_ title: String, _ value: String, _ v: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double) -> some View {
        VStack(spacing: 0) {
            HStack {
                name(title)
                Spacer()
                Text(value).font(Theme.Typography.line).foregroundStyle(Theme.Palette.text).monospacedDigit()
            }
            Slider(value: v, in: range, step: step).tint(Theme.Palette.text).accessibilityLabel(title).accessibilityValue(value)
        }
        .padding(.vertical, Theme.Space.xs)
    }

    static func time(_ s: Double) -> String { s < 90 ? "\(Int(s.rounded())) s" : "\(Int((s / 60).rounded())) min" }

    /// Closed first: what comes next opens a sheet or a page of its own.
    private func leave(_ then: @escaping () -> Void) {
        dismiss()
        Task { try? await Task.sleep(for: .milliseconds(420)); then() }
    }
}

// MARK: - Shape, look, LoRAs

/// Over the ask box: a tap on the shape or the look opens out all of them in its place.
struct PictureChips: View {
    /// nil: the shape of the photo it starts from
    @Binding var shape: PictureShape?
    /// the model draws in more than its own square
    let shaped: Bool
    let fromPhoto: Bool
    @Binding var look: String
    /// the ones that are on; nil when the model takes none
    let loras: [String]?
    let onLoras: () -> Void
    /// asks what it should be, and writes the prompt
    let onHelp: () -> Void
    @State private var unfolded: Part?
    @Namespace private var space

    private enum Part { case shape, look }

    var body: some View {
        HStack(spacing: 0) {
            switch unfolded {
            case nil:
                ViewThatFits(in: .horizontal) {
                    now
                    ScrollView(.horizontal) { now }.scrollIndicators(.hidden).slidesItself()
                }
            case .shape:
                choices(at: shape?.id ?? "photo") {
                    if fromPhoto { choice("Photo’s", id: "photo", on: shape == nil) { shape = nil } }
                    ForEach(PictureShape.allCases) { s in
                        choice(s.rawValue, id: s.id, mark: s, on: s == shape) { shape = s }
                    }
                }
            case .look:
                choices(at: look) {
                    choice("None", id: "", on: look.isEmpty) { look = "" }
                    ForEach(StylePreset.all) { l in choice(l.name, id: l.name, on: l.name == look) { look = l.name } }
                }
            }
        }
        .createChips()
        .sensoryFeedback(.selection, trigger: "\(shape?.rawValue ?? "")\(look)")
    }

    /// What the next one has.
    private var now: some View {
        HStack(spacing: 0) {
            if shaped { chip(shape?.rawValue ?? "Photo’s", mark: shape) { unfold(.shape) }.accessibilityLabel("Shape, \(shape?.rawValue ?? "as the photo")") }
            chip(look.isEmpty ? "Look" : look, on: !look.isEmpty) { unfold(.look) }.accessibilityLabel("Look, \(look.isEmpty ? "none" : look)")
            if let loras {
                chip(loras.isEmpty ? "LoRAs" : loras.count == 1 ? loras[0] : "\(loras.count) LoRAs", on: !loras.isEmpty, action: onLoras)
            }
            chip("Write the prompt", action: onHelp)
        }
    }

    private func unfold(_ p: Part?) { withAnimation(Theme.Motion.pop) { unfolded = p } }

    private func choices(at id: String, @ViewBuilder _ all: () -> some View) -> some View {
        let row = all()
        return ScrollViewReader { to in
            ScrollView(.horizontal) { HStack(spacing: 0) { row } }
                .scrollIndicators(.hidden)
                .slidesItself()
                .onAppear { to.scrollTo(id, anchor: .center) }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .leading)))
    }

    private func choice(_ title: String, id: String, mark: PictureShape? = nil, on: Bool, pick: @escaping () -> Void) -> some View {
        chip(title, mark: mark, on: on) {
            withAnimation(Theme.Motion.quick) { pick() }
            Task { try? await Task.sleep(for: .milliseconds(220)); unfold(nil) }
        }
        .background { if on { Pill().fill(Theme.Palette.selected).matchedGeometryEffect(id: "on", in: space) } }
        .id(id)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func chip(_ title: String, mark: PictureShape? = nil, on: Bool = true, action: @escaping () -> Void) -> some View {
        CreateChip(title: title, ratio: mark?.ratio, isOn: on, action: action)
    }
}

/// One of the choices over the ask box.
struct CreateChip: View {
    static let height: CGFloat = 38
    let title: String
    /// a shape's: drawn in front of its name
    var ratio: Double?
    var isOn = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.Space.s) {
                if let ratio { ShapeMark(ratio: ratio) }
                Text(title).font(Theme.Typography.line.weight(.medium)).monospacedDigit().lineLimit(1)
            }
            .foregroundStyle(isOn ? Theme.Palette.text : Theme.Palette.textSecondary)
            .padding(.horizontal, Theme.Space.l)
            .frame(maxWidth: 190)
            .frame(height: Self.height)
            .contentShape(Rectangle().inset(by: -3))   // as tall as the pill they're in
        }
        .buttonStyle(.press)
        .fixedSize()
    }
}

extension View {
    /// The pill over the ask box that chips are in.
    func createChips() -> some View {
        padding(3)
            .fixedSize(horizontal: false, vertical: true)
            .clipShape(Pill())
            .glassPane((CreateChip.height + 6) / 2)
            .frame(maxWidth: 680, alignment: .leading)
            .readableOffFold(.infinity)
            .padding(.horizontal, Theme.Space.askBox)
            .padding(.bottom, Theme.Space.s)
    }
}

/// A picture's shape, drawn small.
struct ShapeMark: View {
    let ratio: Double
    var body: some View {
        let most: CGFloat = 17, r = CGFloat(ratio)
        RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(lineWidth: 1.6)
            .frame(width: r >= 1 ? most : max(8, most * r), height: r >= 1 ? max(8, most / r) : most)
            .frame(width: 18, height: 18)
    }
}

// MARK: - On its way

/// A picture that's being made: a small copy of how it looks so far, larger with every step,
/// stretched over its place. No filter: the graphics chip is busy with the picture itself.
struct FormingPicture: View {
    let image: UIImage?
    /// 0…1
    let done: Double
    @State private var shown: UIImage?

    var body: some View {
        ZStack {
            if let shown {
                Image(uiImage: shown).resizable().interpolation(.high).scaledToFill()
                    .id(ObjectIdentifier(shown))
                    .transition(.opacity)
            }
        }
        .scaleEffect(1 + 0.08 * (1 - done))
        .animation(.easeOut(duration: 0.5), value: done)
        .onChange(of: image, initial: true) { _, i in
            withAnimation(.easeOut(duration: 0.36)) { shown = i.map { Self.small($0, done) } }
        }
        .accessibilityHidden(true)
    }

    private static func small(_ i: UIImage, _ done: Double) -> UIImage {
        let most = max(i.size.width, i.size.height), side = 12 + 500 * done * done * done
        guard most > side, most > 0 else { return i }
        let k = side / most
        return i.preparingThumbnail(of: CGSize(width: max(4, i.size.width * k), height: max(4, i.size.height * k))) ?? i
    }
}
