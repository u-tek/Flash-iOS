/*
 * ChatPicture.swift — a chat's picture: small before its name in the list, and large on a page
 * of its own, with the others to go on to. A ring is a layer of the model, a step round it an
 * expert, and how bright it is says how much it was used. The counts are in ExpertShelf, the
 * drawing is worked out in HubKit's ExpertPicture.
 */

import SwiftUI
import UIKit
import HubKit

/// The rings, as a template: a quiet step is nearly see-through.
enum RingArt {
    private static let quiet: [CGFloat] = [0.1, 0.34, 0.66, 1]

    static func image(_ p: ExpertPicture, side: CGFloat, scale: CGFloat = 3) -> UIImage {
        // from the middle to the first ring and the last, as they were drawn
        let few = p.rings <= 8, unit = side / (few ? 44 : 350)
        let first = (few ? 6 : 54) * unit, last = (few ? 20.6 : 172) * unit
        let apart = p.rings > 1 ? (last - first) / CGFloat(p.rings - 1) : 0
        let turn = 2 * CGFloat.pi / CGFloat(p.steps), middle = CGPoint(x: side / 2, y: side / 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { c in
            let g = c.cgContext
            g.setLineWidth(apart > 0 ? apart * (few ? 0.77 : 0.69) : 2 * unit)
            for ring in 0..<p.rings {
                let r = first + CGFloat(ring) * apart
                for level in 0..<quiet.count {
                    for step in 0..<p.steps where Int(p[ring, step]) == level {
                        let from = CGFloat(step) * turn - CGFloat.pi / 2
                        g.move(to: CGPoint(x: middle.x + r * cos(from), y: middle.y + r * sin(from)))
                        g.addArc(center: middle, radius: r, startAngle: from, endAngle: from + turn * 0.84, clockwise: false)
                    }
                    g.setStrokeColor(UIColor(white: 0, alpha: quiet[level]).cgColor)
                    g.strokePath()
                }
            }
        }.withRenderingMode(.alwaysTemplate)
    }

    /// On the page's own colour, to send on. Nothing of the chat goes with it.
    static func onPage(_ art: UIImage, ink: UIColor, page: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = art.scale
        format.opaque = true
        let all = CGRect(origin: .zero, size: art.size)
        return UIGraphicsImageRenderer(size: art.size, format: format).image { c in
            page.setFill()
            c.fill(all)
            art.withTintColor(ink, renderingMode: .alwaysOriginal).draw(in: all.insetBy(dx: all.width * 0.06, dy: all.height * 0.06))
        }
    }
}

/// The small one, as big as the tile that stands there otherwise.
struct ChatPictureTile: View {
    let image: UIImage

    var body: some View {
        Image(uiImage: image).renderingMode(.template).resizable()
            .foregroundStyle(Theme.Palette.text)
            .frame(width: Theme.Size.tile, height: Theme.Size.tile)
            .accessibilityHidden(true)
    }
}

/// The large one. Nil: the newest chat that has one.
struct ChatPicturePage: View {
    let first: UUID?
    @Environment(AppRouter.self) private var router
    @Environment(ConversationStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    @State private var shelf = ExpertShelf.shared
    @State private var picked: UUID?
    @State private var art: Art?
    @State private var width: CGFloat = 0

    private static let side: CGFloat = 350

    private struct Art: @unchecked Sendable { let chat: UUID; let image: UIImage; let shared: UIImage }
    private struct Shown: Hashable { let chat: UUID?; let changed: Date?; let dark: Bool }

    /// The chats with a picture, the newest first.
    private var drawn: [Conversation] {
        let all = store.conversations.filter { shelf.chats[$0.id] != nil && (!$0.isAway || $0.id == first) }.sorted { $0.updatedAt > $1.updatedAt }
        return Array(all.prefix(40)) + all.dropFirst(40).filter { $0.id == first }
    }

    var body: some View {
        let all = drawn
        let chat = all.first { $0.id == picked ?? first } ?? all.first
        ZStack {
            if let chat { content(chat, all) } else { NothingYet("No chat has a picture yet") }
        }
        .screenBackground()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let art, art.chat == chat?.id {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: Image(uiImage: art.shared), preview: SharePreview("Picture", image: Image(uiImage: art.shared))) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share")
                }
            }
        }
        .onChange(of: shelf.opened) { picked = nil }
        .task(id: Shown(chat: chat?.id, changed: chat.flatMap { shelf.chats[$0.id]?.changed }, dark: scheme == .dark)) { await draw(chat?.id) }
    }

    private func content(_ c: Conversation, _ drawn: [Conversation]) -> some View {
        VStack(spacing: Theme.Space.xxxl) {
            ZStack {
                Color.clear
                if let art {
                    Image(uiImage: art.image).renderingMode(.template).resizable().scaledToFit()
                        .foregroundStyle(Theme.Palette.text)
                        .id(art.chat)
                        .transition(.opacity)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: Self.side, maxHeight: Self.side)
            .accessibilityElement()
            .accessibilityLabel("Picture of \(c.shownTitle)")
            .accessibilityAddTraits(.isImage)
            VStack(spacing: Theme.Space.xs) {
                Text(c.shownTitle).font(Theme.Typography.answerTitle).foregroundStyle(Theme.Palette.text)
                    .multilineTextAlignment(.center).lineLimit(2)
                Text(Self.when(c.updatedAt)).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Theme.Space.page)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .pageFoot { foot(c.id, drawn) }
    }

    private static func when(_ d: Date) -> String {
        let time = d.formatted(date: .omitted, time: .shortened), cal = Calendar.current
        if cal.isDateInToday(d) { return "Today, \(time)" }
        if cal.isDateInYesterday(d) { return "Yesterday, \(time)" }
        return "\(d.formatted(.dateTime.day().month(.wide))), \(time)"
    }

    // MARK: the others, and the chat itself

    private func foot(_ now: UUID, _ drawn: [Conversation]) -> some View {
        VStack(spacing: Theme.Space.xl) {
            if drawn.count > 1 { strip(now, drawn) }
            Button("Open chat") { open(now) }.buttonStyle(.wideMain)
                .padding(.horizontal, Theme.Space.askBox)
                .readableWidth()
        }
        .padding(.top, Theme.Space.l)
    }

    private func strip(_ now: UUID, _ drawn: [Conversation]) -> some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: Theme.Space.m) {
                    ForEach(drawn) { c in one(c, isShown: c.id == now) }
                }
                .padding(.horizontal, Theme.Space.page)
                .frame(minWidth: width)
            }
            .scrollIndicators(.hidden)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onAppear { reader.scrollTo(now, anchor: .center) }
        }
    }

    private func one(_ c: Conversation, isShown: Bool) -> some View {
        Button { picked = c.id } label: {
            ZStack { if let image = shelf.image(c.id) { ChatPictureTile(image: image) } }
                .frame(width: 60, height: 60)
                .background(isShown ? Theme.Palette.selected : Color.clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.press)
        .accessibilityLabel("Picture of \(c.shownTitle)")
        .accessibilityAddTraits(isShown ? .isSelected : [])
        .id(c.id)
    }

    /// Back to it when it's what this page came out of.
    private func open(_ chat: UUID) {
        if router.path.dropLast().last == .chat(chat) { router.path.removeLast() } else { router.open(.chat(chat)) }
    }

    private func draw(_ chat: UUID?) async {
        guard let chat else { return }
        let found = await shelf.large(chat)
        guard !Task.isCancelled else { return }
        guard let picture = found else { art = nil; return }
        let looks = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light), side = Self.side
        let ink = UIColor(Theme.Palette.text).resolvedColor(with: looks), page = UIColor(Theme.Palette.background).resolvedColor(with: looks)
        let made = await Task.detached(priority: .userInitiated) { () -> Art in
            let image = RingArt.image(picture, side: side)
            return Art(chat: chat, image: image, shared: RingArt.onPage(image, ink: ink, page: page))
        }.value
        guard !Task.isCancelled else { return }
        withAnimation(Theme.Motion.quick) { art = made }
    }
}
