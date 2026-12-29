/*
 * SongPieces.swift — the parts songs are shown with, on their page (SongsPage) and in a chat: the
 * wave that's also where in the song you are, the lid on it, the round play button, a song's card in
 * a reply, and the music model with its download and what deletes it.
 */

import SwiftUI
import HubKit

/// A song as it's drawn: a finished one, or the one that's being made.
struct SongFace: Identifiable, Equatable {
    let id: UUID
    let title: String
    let bars: [Float]
    /// how many bars there are once it's done
    let whole: Int
    /// seconds: all of it, and what there is of it
    let long: Double
    let made: Double
    let isMaking: Bool

    @MainActor static func of(_ id: UUID) -> SongFace? {
        let m = SongMaker.shared
        if m.id == id { return SongFace(id: id, title: m.title, bars: m.bars, whole: SongBars.count, long: m.seconds, made: m.done, isMaking: true) }
        guard let s = SongShelf.shared.song(id) else { return nil }
        return SongFace(id: id, title: s.title, bars: s.bars, whole: s.bars.count, long: s.seconds, made: s.seconds, isMaking: false)
    }
}

extension SongMaker {
    /// What it's doing, for the light behind the ask box; nil when nothing is being made.
    var light: LightState? {
        switch phase {
        case nil: return nil
        case .unpacking(let done): return .loading(done)
        case .loading: return .loading(nil)
        case .making(let stage, let part): return .image(Songs.whole(stage, part))
        }
    }
}

// MARK: - the wave

/// A song as bars: what has been played is bright, what isn't made yet is a low line. A tap goes
/// there, and so does a finger slid along it.
struct SongWaveView: View {
    let face: SongFace
    /// how wide a bar is at least, and what's between two
    var bar: CGFloat = 2.4
    var gap: CGFloat = 3
    /// the lowest one, and how far the loudest goes over it
    var low: CGFloat = 6
    let rise: CGFloat
    private let player = SongPlayer.shared
    @State private var width: CGFloat = 0
    @GestureState private var isHeld = false

    var body: some View {
        let n = SongWave.fits(Double(width), bar: Double(bar), gap: Double(gap))
        let now = player.time(face.id), lid = (player.lid * 12).rounded() / 12   // no new bars for every tremble
        SongBarsView(levels: SongWave.muffled(SongWave.spread(face.bars, of: face.whole, to: n), by: lid), lit: SongWave.lit(now, of: face.long, n), gap: gap, low: low, rise: rise)
            .equatable()
            .frame(minWidth: 0, maxWidth: .infinity)
            .frame(height: low + rise)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { g in
                Feel.tick()
                player.seek(face.id, to: time(g.location.x))
            })
            .simultaneousGesture(slide)
            .onChange(of: isHeld) { _, held in if !held { player.letGo() } }
            .slidesItself()
            .accessibilityElement()
            .accessibilityLabel("Position")
            .accessibilityValue("\(Songs.clock(now)) of \(Songs.clock(face.long))")
            .accessibilityAdjustableAction { d in player.seek(face.id, to: now + (d == .increment ? 10 : -10)) }
    }

    /// Up and down belongs to the page.
    private var slide: some Gesture {
        DragGesture(minimumDistance: 8)
            .updating($isHeld) { _, held, _ in held = true }
            .onChanged { g in
                guard player.held != nil || abs(g.translation.width) > abs(g.translation.height) else { return }
                player.hold(face.id, at: time(g.location.x))
            }
    }

    private func time(_ x: CGFloat) -> Double { SongWave.time(at: Double(x), of: Double(width), long: face.long, made: face.made) }
}

/// Only drawn anew when a bar changes.
private struct SongBarsView: View, Equatable {
    let levels: [Float?]
    let lit: Int
    let gap: CGFloat
    let low: CGFloat
    let rise: CGFloat

    var body: some View {
        HStack(alignment: .center, spacing: gap) {
            ForEach(levels.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(color(i))
                    .frame(maxWidth: .infinity)
                    .frame(height: levels[i].map { low + rise * CGFloat(min(1, max(0, $0))) } ?? 3)
            }
        }
        .frame(maxHeight: .infinity)
        .animation(Theme.Motion.page, value: levels)
    }

    private func color(_ i: Int) -> Color {
        if levels[i] == nil { return Theme.Palette.surfaceStrong }
        return i < lit ? Theme.Palette.text : Theme.Palette.bar
    }
}

// MARK: - the lid

/// On the page with the player: the phone closing over it muffles the song (HingeLid).
struct SongLid: ViewModifier {
    private let player = SongPlayer.shared
    @State private var isHere = false

    func body(content: Content) -> some View {
        content
            .onHinge(isHere && player.current != nil, always: true) { player.folds($0) }
            .onAppear { isHere = true }
            .onDisappear { isHere = false; player.folds(.flat) }
    }
}

/// The same with a finger: shut at the left, open at the right.
struct SongLidButton: View {
    private let player = SongPlayer.shared
    @State private var isOpen = false

    var body: some View {
        ActionIcon(symbol: player.lid > 0 ? "speaker.wave.1" : "speaker.wave.2", label: "Muffle") { isOpen = true }
            .popover(isPresented: $isOpen) {
                HStack(spacing: Theme.Space.m) {
                    Image(systemName: "speaker.wave.1").accessibilityHidden(true)
                    Slider(value: Binding(get: { 1 - player.lid }, set: { player.muffle(1 - $0) }), in: 0...1)
                        .tint(Theme.Palette.text).accessibilityLabel("How clear it is")
                    Image(systemName: "speaker.wave.2").accessibilityHidden(true)
                }
                .foregroundStyle(Theme.Palette.textSecondary)
                .padding(.horizontal, Theme.Space.xl)
                .frame(width: 280, height: 64)
                .presentationCompactAdaptation(.popover)
            }
    }
}

struct SongPlayButton: View {
    let face: SongFace
    let side: CGFloat
    private let player = SongPlayer.shared

    var body: some View {
        let on = player.plays(face.id), empty = face.made <= 0
        Button { Feel.tick(); player.toggle(face.id) } label: {
            Image(systemName: on ? "pause.fill" : "play.fill").font(.system(size: side * 0.4))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(Theme.Palette.onProminent)
                .frame(width: side, height: side)
                .background(Theme.Palette.prominent, in: Circle())
        }
        .buttonStyle(.press)
        .disabled(empty)
        .opacity(empty ? 0.4 : 1)
        .accessibilityLabel(on ? "Pause" : "Play")
    }
}

// MARK: - in a chat

/// A song in the reply that made it, and on its way there.
struct SongCard: View {
    let id: UUID
    private let maker = SongMaker.shared

    var body: some View {
        if let face = SongFace.of(id) {
            VStack(alignment: .leading, spacing: Theme.Space.m + 2) {
                HStack(spacing: Theme.Space.l) {
                    SongPlayButton(face: face, side: 48)
                    SongWaveView(face: face, bar: 3, gap: 2, low: 4, rise: 42)
                }
                HStack(spacing: Theme.Space.m) {
                    Text(face.title).font(Theme.Typography.body.weight(.semibold)).foregroundStyle(Theme.Palette.text)
                    Spacer(minLength: 0)
                    Text(face.isMaking ? maker.status : Songs.clock(face.long)).font(Theme.Typography.line).monospacedDigit()
                        .foregroundStyle(Theme.Palette.textSecondary)
                }
                .lineLimit(1)
            }
            .card(Theme.Palette.card, radius: Theme.Radius.bubble, padding: Theme.Space.l)
            .frame(maxWidth: 460, alignment: .leading)
        } else {
            StatusLine(text: "Song deleted", color: Theme.Palette.textTertiary)
        }
    }
}

// MARK: - the model

/// Before the first song: how big the model is, whose it is, and its download.
struct SongModelCard: View {
    @Binding var problem: String?
    @State private var finding = false
    private let maker = SongMaker.shared
    private let downloads = DownloadManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxl) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(SongModel.name).font(Theme.Typography.title).foregroundStyle(Theme.Palette.text)
                Link(destination: SongModel.site) { Text("acemusic.ai").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary) }
            }
            VStack(spacing: 0) {
                fact("Download", SongModel.download)
                fact("Free space needed", SongModel.room)
                fact("Kept on the phone", SongModel.kept)
            }
            action
        }
        .padding(.horizontal, Theme.Space.xxl).padding(.vertical, Theme.Space.xxl + Theme.Space.xs)
        .frame(maxWidth: 560)
        .background(Theme.Palette.card, in: RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous))
        .animation(Theme.Motion.pane, value: downloads.activeDownload?.status)
        .animation(Theme.Motion.pane, value: maker.isPreparing)
    }

    private func fact(_ name: String, _ bytes: UInt64) -> some View {
        VStack(spacing: 0) {
            Hairline()
            HStack {
                Text(name).foregroundStyle(Theme.Palette.textSecondary)
                Spacer(minLength: Theme.Space.m)
                Text(Bytes.text(bytes)).monospacedDigit().foregroundStyle(Theme.Palette.text)
            }
            .font(Theme.Typography.body)
            .lineLimit(1)
            .frame(minHeight: Theme.Size.paneRow)
        }
        .accessibilityElement(children: .combine)
    }

    /// The button turns into how far the download is, and that into how far the unpacking is.
    @ViewBuilder private var action: some View {
        if case .unpacking(let done)? = maker.phase {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                ProgressLine(value: done)
                Text(maker.status).font(Theme.Typography.meta).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
            }
        } else if downloads.isQueued(SongModel.id) {
            HStack(spacing: Theme.Space.m) {
                Text("Waiting").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                Spacer(minLength: 0)
                Button("Cancel", role: .destructive) { downloads.unqueue(SongModel.id) }.font(Theme.Typography.line).buttonStyle(.borderless)
            }
        } else if let d = downloads.activeDownload, d.catalogId == SongModel.id, d.status != .complete {
            DownloadLine(id: SongModel.id, problem: $problem)
        } else {
            Button(action: get) {
                ZStack {
                    Text("Download").opacity(finding ? 0 : 1)
                    if finding { ProgressView().tint(Theme.Palette.onProminent) }
                }
            }
            .buttonStyle(.wideMain)
            .disabled(finding)
        }
    }

    private func get() {
        finding = true
        problem = nil
        Task {
            do { try await SongModel.startDownload() } catch { problem = error.localizedDescription }
            finding = false
        }
    }
}

/// The music model in the lists of models: its size, its download, and what deletes it.
struct SongModelRow: View {
    @Binding var problem: String?
    @State private var deleting = false
    private let maker = SongMaker.shared
    private let downloads = DownloadManager.shared

    private var isComing: Bool { downloads.activeDownload?.catalogId == SongModel.id && downloads.activeDownload?.status != .complete }

    var body: some View {
        let here = maker.hasModel && !isComing
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.m) {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text(SongModel.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                    Text(Bytes.text(here ? SongModel.kept : SongModel.download)).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                }
                Spacer(minLength: 0)
                if here {
                    Button { deleting = true } label: {
                        Image(systemName: "trash").font(.system(size: 17)).foregroundStyle(Theme.Palette.danger)
                            .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Delete \(SongModel.name)")
                } else {
                    DownloadBadge(id: SongModel.id, name: SongModel.name, isHere: false, problem: $problem) { try await SongModel.startDownload() }
                }
            }
            DownloadLine(id: SongModel.id, problem: $problem)
        }
        .padding(.vertical, Theme.Space.xxs)
        .onAppear { maker.refresh() }
        .onChange(of: downloads.activeDownload?.status) { maker.refresh() }
        .deletesSongModel($deleting)
    }
}

extension View {
    /// Asks before the music model goes. The songs stay.
    func deletesSongModel(_ asked: Binding<Bool>) -> some View {
        alert("Delete \(SongModel.name)?", isPresented: asked) {
            Button("Delete", role: .destructive) { Task { await SongModel.delete() } }
            Button("Cancel", role: .cancel) {}
        }
    }
}
