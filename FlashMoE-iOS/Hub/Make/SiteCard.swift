/*
 * SiteCard.swift — a site in the chat it's made in: its window, small. While it's written the
 * page draws itself in there, file by file; done, it's a picture (a chat you scroll through
 * holds no live pages). A tap opens it, out of the card or beside the chat (SiteWindow).
 */

import SwiftUI
import WebKit
import HubKit

struct SiteCard: View {
    let id: UUID
    let title: String
    /// The newest one of its site in the chat. The ones before are only a line.
    var isBig = true
    let open: () -> Void
    @State private var shelf = SiteShelf.shared
    @State private var stage = AskStage.shared
    @State private var work = LiveWork.shared
    @State private var files: [String] = []
    @Environment(\.pageSpace) private var pages

    var body: some View {
        let site = shelf.site(id), step = shelf.stages[id], draft = shelf.drafts[id]
        let beside = site.map { stage.model(for: .chat($0.chat)).site == id } ?? false
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            VStack(spacing: 0) {
                bar(site, step)
                if isBig, step != nil, work.isOpen {
                    LiveWindow()
                        .padding(.horizontal, Theme.Space.s).padding(.bottom, Theme.Space.s)
                        .transition(.opacity)
                }
                if isBig, !beside {
                    Button(action: open) {
                        ZStack {
                            Theme.Palette.surfaceStrong
                            if let site { SiteFace(site: site, isMaking: step != nil, draft: draft) }
                        }
                        .aspectRatio(39 / 30, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                        .padding(.horizontal, Theme.Space.s).padding(.bottom, Theme.Space.s)
                    }
                    .buttonStyle(.press)
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .top)))
                }
            }
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            .modifier(GrowsFrom(id: AppPage.site(id).card, space: isBig && !beside ? pages : nil, radius: Theme.Radius.tile))
            if isBig, !files.isEmpty { chips(writing: step) }
        }
        .frame(maxWidth: 440, alignment: .leading)
        .animation(Theme.Motion.page, value: beside)
        .animation(Theme.Motion.pop, value: files)
        .task(id: Look(at: site?.at, turn: draft?.turn, step: step.map { $0.word })) {
            guard isBig else { return }
            let there = site.map { $0.url }
            let now = await Task.detached(priority: .utility) { there.map { SiteDesk.names($0) } ?? [] }.value
            let all = Set(now).union((draft?.files ?? [:]).keys).subtracting(["images/credits.txt"])
            files = all.sorted { SiteFilesList.rank($0) < SiteFilesList.rank($1) }
        }
    }

    private struct Look: Equatable { var at: Date?; var turn: Int?; var step: String? }

    /// Its name, which opens it, and what's being done to it, which opens the code.
    private func bar(_ site: Site?, _ step: SiteDesk.Stage?) -> some View {
        HStack(spacing: Theme.Space.m) {
            Button(action: open) {
                HStack(spacing: Theme.Space.m) {
                    Text(site.map { $0.title.isEmpty ? title : $0.title } ?? title).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                        .lineLimit(1).layoutPriority(1)
                    if step == nil { result(site) }
                }
                .frame(height: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .layoutPriority(1)
            if let step {
                Button { work.toggle() } label: {
                    HStack(spacing: Theme.Space.xs + 2) {
                        Text(step.words).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                            .lineLimit(1).monospacedDigit().contentTransition(.numericText())
                        if isBig { OpensMark(isOpen: work.isOpen) }
                    }
                    .frame(height: 50)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .allowsHitTesting(isBig)
                .accessibilityHint(work.isOpen ? "Hides the code" : "Shows the code")
            }
            Button(action: open) {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    if step != nil { ProgressView().controlSize(.small) }
                    else { Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.Palette.textSecondary) }
                }
                .frame(height: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("Open")
        }
        .padding(.leading, Theme.Space.xl).padding(.trailing, Theme.Space.l)
    }

    /// How the last round went, or how many there were.
    @ViewBuilder
    private func result(_ site: Site?) -> some View {
        if let n = site?.problems.count, n > 0 {
            Text(n == 1 ? "1 thing doesn’t work" : "\(n) things don’t work").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.danger).lineLimit(1)
        } else if isBig, let n = site?.versions.count, n > 1 {
            Text("\(n) versions").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1).rolling(n)
        }
    }

    /// Its files, each coming in when it's there.
    private func chips(writing step: SiteDesk.Stage?) -> some View {
        let now: String? = if case .writing(let f, _)? = step { f } else { nil }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Space.s) {
                ForEach(files, id: \.self) { f in
                    let short = f.split(separator: "/").last.map(String.init) ?? f
                    HStack(spacing: Theme.Space.xs + 2) {
                        Image(systemName: SiteFilesList.symbol(f)).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.Palette.textSecondary)
                            .symbolEffect(.pulse, isActive: short == now)
                        Text(short).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.text).lineLimit(1)
                    }
                    .padding(.horizontal, Theme.Space.m).frame(height: 32)
                    .background(Theme.Palette.surface, in: Capsule())
                    .transition(.scale(scale: 0.6, anchor: .leading).combined(with: .opacity))
                }
            }
        }
        .scrollClipDisabled()
        .accessibilityHidden(true)
    }
}

extension SiteDesk.Stage {
    /// Which step it is, without its numbers.
    fileprivate var word: String {
        switch self {
        case .writing(let f, _): return f
        case .pictures: return "pictures"
        case .trying: return "trying"
        case .fixing: return "fixing"
        case .done: return "done"
        }
    }
}

/// The page itself in the card: live while it's made, a picture after that.
private struct SiteFace: View {
    let site: Site
    let isMaking: Bool
    let draft: SiteShelf.Draft?
    /// a phone's width, drawn at the card's
    private static let width: CGFloat = 390
    /// how it looked before the file that has just come in, wiped off from the top
    @State private var before: UIImage?
    @State private var wiped: CGFloat = 0
    @State private var hasPage = false

    var body: some View {
        GeometryReader { g in
            let k = max(0.01, g.size.width / Self.width)
            ZStack(alignment: .topLeading) {
                FilePicture(file: site.url.appendingPathComponent(Site.picture), side: g.size.width, alignment: .top, version: "\(site.at.timeIntervalSince1970)")
                    .frame(width: g.size.width, height: g.size.height)
                if isMaking, hasPage {
                    SiteWeb(site: site, draft: draft, onBefore: { before = $0; wiped = 0 }, onThere: wipe)
                        .frame(width: Self.width, height: g.size.height / k)
                        .scaleEffect(k, anchor: .topLeading)
                        .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
                        .transition(.opacity)
                }
                if let before {
                    Image(uiImage: before).resizable().scaledToFill()
                        .frame(width: g.size.width, height: g.size.height, alignment: .top)
                        .mask(alignment: .bottom) {
                            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12)], startPoint: .top, endPoint: .bottom)
                                .frame(height: g.size.height * 1.14 * (1 - wiped))
                        }
                }
                if !hasPage, isMaking {
                    Image(systemName: "macwindow").font(.system(size: 30, weight: .light)).foregroundStyle(Theme.Palette.textTertiary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                }
            }
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(Theme.Motion.page, value: hasPage)
        .onChange(of: draft?.turn, initial: true) { _, _ in
            hasPage = draft.map { !$0.files.isEmpty } ?? false || SiteDesk.page(SiteDesk.names(site.url)) != nil
        }
    }

    private func wipe() {
        guard before != nil else { return }
        withAnimation(.easeInOut(duration: 0.9)) { wiped = 1 } completion: { before = nil }
    }
}
