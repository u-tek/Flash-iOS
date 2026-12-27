/*
 * PictureStyles.swift — the styles a picture can be drawn in again, slid under the middle:
 * the app's own, said in words, and the LoRAs on the phone, where up and down is how strong.
 * The small picture of one of the app's own is the picture itself with a quick filter over it;
 * a LoRA shows its own example. The large one only changes once it's really drawn.
 */

import SwiftUI
import CoreImage
import HubKit

struct PictureStyle: Identifiable, Equatable {
    enum How: Equatable {
        /// as it is
        case plain
        /// what klein is asked for
        case words(String)
        case lora(PictureLora)
        /// more of them
        case more
    }
    var name: String
    var how: How
    var id: String { if case .lora(let l) = how { return l.id } else { return name } }

    var lora: PictureLora? { if case .lora(let l) = how { return l } else { return nil } }
    var draws: Bool { how != .plain && how != .more }

    /// What klein is told.
    var prompt: String {
        switch how {
        case .words(let w): return "\(w) Keep everything that is in the picture where it is: the same subject, the same pose and the same composition."
        case .lora(let l): return PictureLoras.prompt("Draw this picture again in this style. Keep the same subject, pose and composition.", with: [l])
        case .plain, .more: return ""
        }
    }

    private static let own: [PictureStyle] = [
        ("Film", "Turn this into a photograph on 35mm film, with soft natural light, gentle colours and fine grain."),
        ("Cinematic", "Turn this into a still from a film, with dramatic light, deep shadows and rich, graded colours."),
        ("Watercolour", "Turn this into a watercolour painting with soft washes of colour, wet edges and visible paper."),
        ("Ink", "Turn this into a black and white ink drawing with confident lines and a few solid blacks on white paper."),
        ("Pencil", "Turn this into a pencil drawing with fine shading on white paper, without colour."),
        ("Anime", "Turn this into a frame from an anime film, with clean lines, flat shading and vivid colours."),
        ("Clay", "Turn this into a scene made of modelling clay, with soft shapes, fingerprints and studio light."),
        ("Poster", "Turn this into a screen-printed poster with a few flat, bold colours and simple shapes."),
        ("Pixel art", "Turn this into 16-bit pixel art with crisp square pixels and a small palette."),
    ].map { PictureStyle(name: $0.0, how: .words($0.1)) }

    @MainActor static func all(for pack: String) -> [PictureStyle] {
        [PictureStyle(name: "As it is", how: .plain)]
            + PictureLoras.shared.here(for: pack).filter { $0.fits != false }.map { PictureStyle(name: $0.name, how: .lora($0)) }
            + own + [PictureStyle(name: "More", how: .more)]
    }

    /// Roughly what it will look like, on a small copy.
    nonisolated static func filtered(_ image: UIImage, as name: String) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let i = CIImage(cgImage: cg), all = i.extent
        func colours(_ x: CIImage, _ saturation: Double, _ contrast: Double, _ brightness: Double = 0) -> CIImage {
            x.applyingFilter("CIColorControls", parameters: ["inputSaturation": saturation, "inputContrast": contrast, "inputBrightness": brightness])
        }
        let out: CIImage
        switch name {
        case "Film": out = i.applyingFilter("CIPhotoEffectTransfer")
        case "Cinematic": out = colours(i, 0.85, 1.16, -0.05).applyingFilter("CIVignette", parameters: ["inputIntensity": 1.6, "inputRadius": 1.8])
        case "Watercolour": out = colours(i.applyingFilter("CIMedianFilter").applyingFilter("CIMedianFilter"), 1.4, 0.85, 0.09)
        case "Ink": out = i.applyingFilter("CILineOverlay").composited(over: CIImage(color: .white).cropped(to: all))
        case "Pencil": out = colours(i, 0, 1.25, 0.12)
        case "Anime": out = colours(i.applyingFilter("CIMedianFilter"), 1.6, 1.1).applyingFilter("CIColorPosterize", parameters: ["inputLevels": 7])
        case "Clay": out = colours(i.clampedToExtent().applyingFilter("CIBoxBlur", parameters: ["inputRadius": 2.5]), 0.8, 0.95, 0.04)
        case "Poster": out = colours(i, 1.7, 1.25).applyingFilter("CIColorPosterize", parameters: ["inputLevels": 4])
        case "Pixel art": out = i.clampedToExtent().applyingFilter("CIPixellate", parameters: ["inputScale": max(2, all.width / 20)])
        default: return image
        }
        return CIContext().createCGImage(out, from: all).map { UIImage(cgImage: $0) }
    }
}

/// The styles in a row; the one in the middle is chosen.
struct PictureStyleSlider: View {
    let styles: [PictureStyle]
    /// the picture they're shown on
    let file: URL
    @Binding var chosen: Int
    /// a LoRA's, 0.05…1.5
    @Binding var strength: Double
    let onMore: () -> Void
    @State private var at: Double
    @State private var start: (at: Double, strength: Double, across: Bool)?
    @State private var small: [String: UIImage] = [:]

    private static let step: CGFloat = 74
    private static let side: CGFloat = 60

    init(styles: [PictureStyle], file: URL, chosen: Binding<Int>, strength: Binding<Double>, onMore: @escaping () -> Void) {
        self.styles = styles; self.file = file; self.onMore = onMore
        _chosen = chosen; _strength = strength
        _at = State(initialValue: Double(chosen.wrappedValue))
    }

    var body: some View {
        ZStack {
            ForEach(Array(styles.enumerated()), id: \.element.id) { i, s in
                swatch(s, isChosen: i == chosen)
                    .modifier(UnderTheMiddle(place: Double(i), at: at, step: Self.step))
                    .zIndex(i == chosen ? 1 : 0)
                    .onTapGesture {
                        if s.how == .more { onMore() } else { slide(to: i) }
                    }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 84)
        .contentShape(Rectangle())
        .gesture(drag)
        .slidesItself()
        .task(id: file) { await fill() }
        .accessibilityElement()
        .accessibilityLabel("Style")
        .accessibilityValue(styles.indices.contains(chosen) ? styles[chosen].name : "")
        .accessibilityAdjustableAction { d in slide(to: chosen + (d == .increment ? 1 : -1)) }
    }

    private func swatch(_ s: PictureStyle, isChosen: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.tileSmall, style: .continuous)
        return Theme.Palette.surfaceStrong
            .overlay {
                if s.how == .more { Image(systemName: "plus").font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.Palette.text) }
                else if let i = small[s.id] { Image(uiImage: i).resizable().scaledToFill().transition(.opacity) }
            }
            // what's left out of a LoRA that isn't at its full strength
            .overlay(alignment: .top) {
                if isChosen, s.lora != nil { Color.black.opacity(0.55).frame(height: Self.side * max(0, 1 - strength)) }
            }
            .frame(width: Self.side, height: Self.side)
            .clipShape(shape)
            .overlay { shape.strokeBorder(isChosen ? Theme.Palette.text : .clear, lineWidth: 1.6) }
            .contentShape(shape)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { d in
                if start == nil { start = (at, strength, abs(d.translation.width) >= abs(d.translation.height)); Feel.ready() }
                guard let start else { return }
                if start.across {
                    let to = start.at - d.translation.width / Self.step, end = Double(styles.count - 1)
                    at = to < 0 ? to * 0.3 : to > end ? end + (to - end) * 0.3 : to
                    choose(Int(at.rounded()))
                } else if styles.indices.contains(chosen), styles[chosen].lora != nil {
                    let s = min(1.5, max(0.05, ((start.strength - d.translation.height / 130) * 20).rounded() / 20))
                    if s != strength { Feel.tick(); strength = s }
                }
            }
            .onEnded { d in
                if let start, start.across { slide(to: Int((start.at - d.predictedEndTranslation.width / Self.step).rounded())) }
                start = nil
            }
    }

    private func slide(to i: Int) {
        // it stops before "More": that one is only for tapping
        let i = min(max(0, styles.count - 2), max(0, i))
        choose(i)
        withAnimation(Theme.Motion.page) { at = Double(i) }
    }

    private func choose(_ i: Int) {
        let i = min(max(0, styles.count - 2), max(0, i))
        guard i != chosen else { return }
        Feel.tick()
        chosen = i
        if let l = styles[i].lora { strength = l.strength }
    }

    private func fill() async {
        let key = PictureFiles.key(file, 66, "style")
        var plain = PictureFiles.kept(key)
        if plain == nil { plain = await PictureFiles.small(file, side: 66, key: key) }
        guard let image = plain else { return }
        for s in styles {
            if Task.isCancelled { return }
            var i: UIImage?
            switch s.how {
            case .plain: i = image
            case .words:
                let name = s.name
                i = await Task.detached(priority: .userInitiated) { PictureStyle.filtered(image, as: name) }.value
            case .lora(let l): i = await WebThumbs.sample(l)
            case .more: continue
            }
            if let i { withAnimation(Theme.Motion.plain) { small[s.id] = i } }
        }
    }
}

/// A place in the row: larger under the middle, with some room on both sides of it.
private struct UnderTheMiddle: ViewModifier, Animatable {
    let place: Double
    var at: Double
    let step: CGFloat
    var animatableData: Double { get { at } set { at = newValue } }

    func body(content: Content) -> some View {
        let d = place - at, a = abs(d)
        content
            .scaleEffect(1 + 0.3 * max(0, 1 - a))
            .offset(x: d * step + (d < 0 ? -12 : 12) * min(1, a))
            .opacity(a > 7 ? 0 : 1)
    }
}

extension WebThumbs {
    /// A LoRA's own example, kept small beside it from the first time it's needed.
    static func sample(_ l: PictureLora) async -> UIImage? {
        let kept = DiffusionCatalog.folder(l.id).appendingPathComponent("sample.jpg")
        if let i = UIImage(contentsOfFile: kept.path) { return i }
        guard let address = l.picture, let i = await load(address, px: 200) else { return nil }
        if !UIDemo.isOn { try? i.jpegData(compressionQuality: 0.85)?.write(to: kept, options: .atomic) }
        return i
    }
}
