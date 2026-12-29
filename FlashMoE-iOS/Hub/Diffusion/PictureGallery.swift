/*
 * PictureGallery.swift — every picture Create made, three or five across (six unfolded). Two
 * fingers bring them closer until there's only one, on the canvas again, or push them away for
 * more at once; a tap puts a picture on the canvas. Which one is under the fingers and when the
 * number across changes is PictureGrid's to say (HubKit).
 */

import SwiftUI
import HubKit

struct PictureGallery<Actions: View>: View {
    let pictures: [ImageStudioView.Recent]
    /// how many there are across; 0: one, on the canvas
    @Binding var across: Int
    let levels: [Int]
    @Binding var shown: UUID?
    /// the canvas and the small ones are the same pictures
    let space: Namespace.ID
    @ViewBuilder let actions: (ImageStudioView.Recent) -> Actions
    /// how much larger it's drawn while the fingers are down, from where, and since how far apart they were
    @State private var scale: CGFloat = 1
    @State private var anchor: UnitPoint = .center
    @State private var base: CGFloat?
    @State private var under: UUID?
    /// the picture that stays in the middle
    @State private var middle: UUID?
    @State private var scrolled: CGFloat = 0
    @State private var width: CGFloat = 1
    /// the Duo partly folded: as many on each side
    @State private var split: Fold.Columns?

    private static var gap: CGFloat { 3 }

    var body: some View {
        ScrollView {
            FoldGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Self.gap), count: max(1, across)), count: max(1, across), gap: Self.gap,
                     spacing: Self.gap, parted: { split = $0 }) {
                ForEach(pictures) { p in
                    Button { open(p.id) } label: {
                        FilePicture(file: AttachmentStore.url(p.attachment), side: 120)
                            .background(Theme.Palette.surface)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .matchedGeometryEffect(id: p.id, in: space)
                            .aspectRatio(1, contentMode: .fit)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .contextMenu { actions(p) }
                    .accessibilityLabel(p.title)
                }
            }
            .scrollTargetLayout()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max(1, $0) }
            .padding(.horizontal, Theme.Space.m)
            .padding(.bottom, Theme.Space.l)
        }
        .scrollPosition(id: $middle, anchor: .center)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in scrolled = y }
        .scrollDisabled(base != nil)
        .scrollIndicators(.hidden)
        .softTop()
        .scaleEffect(scale, anchor: anchor)
        .simultaneousGesture(pinch)
        .onAppear { middle = shown }
        .accessibilityAction(.magicTap) { open(shown) }
    }

    private var pinch: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.02)
            .onChanged { g in
                if base == nil {
                    base = 1
                    anchor = g.startAnchor
                    let grid = PictureGrid(across: across, width: width, gap: Self.gap)
                    let x = g.startLocation.x - Theme.Space.m, y = g.startLocation.y + scrolled
                    let i = split == nil ? grid.index(x: x, y: y, count: pictures.count) : split?.index(x: x, y: y, count: pictures.count, gap: Self.gap)
                    under = i.map { pictures[$0].id }
                    Feel.ready()
                }
                switch PictureGrid.pinch(g.magnification / (base ?? 1), across: across, levels: levels) {
                case .scale(let k): scale = k
                case .one: open(under)
                case .across(let n):
                    base = g.magnification
                    Feel.notch()
                    middle = under
                    withAnimation(Theme.Motion.page) { across = n; scale = 1 }
                }
            }
            .onEnded { _ in
                base = nil
                withAnimation(Theme.Motion.page) { scale = 1 }
            }
    }

    private func open(_ id: UUID?) {
        guard across > 0 else { return }
        Feel.tick()
        withAnimation(Theme.Motion.page) {
            if let id { shown = id }
            across = 0
        }
    }
}

// MARK: - The shape, by its corner

/// The corner of the canvas: pull it, and the shape of the next picture follows.
struct ShapeCorner: View {
    let size: CGSize
    let shape: PictureShape
    @Binding var pulling: Bool
    let pick: (PictureShape) -> Void
    @State private var from: CGSize?

    var body: some View {
        Path { p in
            p.move(to: CGPoint(x: 18, y: 2)); p.addLine(to: CGPoint(x: 18, y: 8))
            p.addArc(center: CGPoint(x: 8, y: 8), radius: 10, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
            p.addLine(to: CGPoint(x: 2, y: 18))
        }
        .stroke(.white, style: StrokeStyle(lineWidth: 3.4, lineCap: .round))
        .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
        .frame(width: 20, height: 20)
        .scaleEffect(pulling ? 1.25 : 1)
        .padding(Theme.Space.m)
        .frame(width: 56, height: 56, alignment: .bottomTrailing)
        .contentShape(Rectangle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    if from == nil { from = size; Feel.ready(); withAnimation(Theme.Motion.quick) { pulling = true } }
                    guard let from else { return }
                    // it grows on both sides: it's in the middle
                    let w = max(20, from.width + g.translation.width * 2), h = max(20, from.height + g.translation.height * 2)
                    let s = PictureShape.nearest(width: Double(w), height: Double(h))
                    if s != shape { Feel.tick(); pick(s) }
                }
                .onEnded { _ in from = nil; withAnimation(Theme.Motion.quick) { pulling = false } }
        )
        .animation(Theme.Motion.pop, value: pulling)
        .accessibilityElement()
        .accessibilityLabel("Shape")
        .accessibilityValue(shape.rawValue)
        .accessibilityAdjustableAction { d in
            let all = PictureShape.allCases, i = all.firstIndex(of: shape) ?? 0
            pick(all[min(all.count - 1, max(0, i + (d == .increment ? 1 : -1)))])
        }
    }
}
