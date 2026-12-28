/*
 * SongStand.swift — a song on the half open Duo. Standing like a laptop: its wave and the line
 * that's being sung on the upper half, and what's pressed on the lower one. Like a book: the wave
 * on the left and all its lines on the right. A line that's tapped is where it goes on.
 */

import HubKit
import SwiftUI

/// The upper half.
struct SongStandTop: View {
    let face: SongFace
    let words: SongWords
    let showsLyrics: Bool

    var body: some View {
        if showsLyrics, !words.lines.isEmpty {
            SongLyrics(face: face, words: words) { EmptyView() }
        } else {
            let rise: CGFloat = words.lines.isEmpty ? 190 : 110
            VStack(spacing: 0) {
                SongWaveView(face: face, rise: rise)
                    .padding(.horizontal, Theme.Space.xxl + Theme.Space.xs)
                    .frame(maxWidth: .infinity)
                    .frame(height: rise + 50)
                    .background(Theme.Palette.card, in: RoundedRectangle(cornerRadius: Theme.Radius.canvas, style: .continuous))
                Spacer(minLength: Theme.Space.m)
                if !words.lines.isEmpty { SongLineNow(face: face, words: words) }
                Spacer(minLength: Theme.Space.m)
            }
            .padding(.horizontal, Theme.Space.page)
        }
    }
}

/// The line that's being sung, between the one before and the one after.
private struct SongLineNow: View {
    let face: SongFace
    let words: SongWords
    private let player = SongPlayer.shared

    var body: some View {
        let now = words.index(at: player.time(face.id), of: face.long) ?? -1
        VStack(spacing: Theme.Space.s) {
            Text(line(now - 1)).font(Theme.Typography.entry).foregroundStyle(Theme.Palette.textTertiary)
            Text(line(now)).font(Theme.Typography.statement(32)).foregroundStyle(Theme.Palette.text)
            Text(line(now + 1)).font(Theme.Typography.entry).foregroundStyle(Theme.Palette.textTertiary)
        }
        .lineLimit(1).minimumScaleFactor(0.5)
        .frame(maxWidth: .infinity)
        .contentTransition(.opacity)
        .animation(Theme.Motion.quick, value: now)
        .accessibilityElement(children: .combine)
    }

    private func line(_ i: Int) -> String { words.lines.indices.contains(i) ? words.lines[i] : " " }
}

/// All the lines, the one that's being sung bright.
struct SongLyrics<Foot: View>: View {
    let face: SongFace
    let words: SongWords
    @ViewBuilder let foot: () -> Foot
    private let player = SongPlayer.shared

    var body: some View {
        let now = words.index(at: player.time(face.id), of: face.long)
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(words.lines.indices, id: \.self) { i in
                        Button {
                            Feel.tick()
                            player.seek(face.id, to: words.time(of: i, in: face.long))
                        } label: {
                            Text(words.lines[i]).font(Theme.Typography.title.weight(i == now ? .bold : .medium))
                                .foregroundStyle(i == now ? Theme.Palette.text : Theme.Palette.textTertiary)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.press)
                        .accessibilityAddTraits(i == now ? .isSelected : [])
                        .id(i)
                    }
                    foot()
                }
                .padding(.horizontal, Theme.Space.page)
                .padding(.bottom, Theme.Space.l)
            }
            .scrollIndicators(.hidden)
            .onChange(of: now) { _, i in
                guard let i, player.plays(face.id) else { return }
                withAnimation(Theme.Motion.page) { reader.scrollTo(i, anchor: .center) }
            }
        }
    }
}

/// The lower half: where in the song it is, playing it, and what else can be done with it.
struct SongStandKeys: View {
    let face: SongFace
    /// it's sung
    let hasWords: Bool
    @Binding var showsLyrics: Bool
    /// nil while another one is being made
    let again: (() -> Void)?
    let all: () -> Void
    private let player = SongPlayer.shared

    var body: some View {
        VStack(spacing: 0) {
            SongSlider(face: face)
            Spacer(minLength: Theme.Space.m)
            HStack(spacing: 44) {
                jump("gobackward.10", "Back 10 seconds", by: -10)
                SongPlayButton(face: face, side: 112)
                jump("goforward.10", "On 10 seconds", by: 10)
            }
            Spacer(minLength: Theme.Space.m)
            HStack(spacing: Theme.Space.l) {
                Button("Use again") { again?() }.disabled(again == nil)
                Button("Lyrics") { withAnimation(Theme.Motion.page) { showsLyrics.toggle() } }.disabled(!hasWords)
                    .accessibilityAddTraits(showsLyrics ? .isSelected : [])
                Button("All songs", action: all)
            }
            .buttonStyle(.wideQuiet)
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.bottom, Theme.Space.s)
    }

    private func jump(_ symbol: String, _ label: String, by: Double) -> some View {
        Button {
            Feel.tick()
            player.seek(face.id, to: player.time(face.id) + by)
        } label: {
            Image(systemName: symbol).font(.system(size: 28)).foregroundStyle(Theme.Palette.text)
                .frame(width: 76, height: 76)
                .background(Theme.Palette.surfaceStrong, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.press)
        .disabled(face.made <= 0)
        .accessibilityLabel(label)
    }
}

/// Its own view: it moves all the time.
private struct SongSlider: View {
    let face: SongFace
    private let player = SongPlayer.shared

    var body: some View {
        let now = player.time(face.id)
        VStack(spacing: Theme.Space.xs) {
            Slider(value: Binding(get: { player.time(face.id) }, set: { player.hold(face.id, at: $0) }), in: 0...max(1, face.long)) { if !$0 { player.letGo() } }
                .tint(Theme.Palette.text)
                .frame(minHeight: Theme.Size.iconButton)
                .slidesItself()
                .disabled(face.made <= 0)
                .accessibilityLabel("Position")
                .accessibilityValue("\(Songs.clock(now)) of \(Songs.clock(face.long))")
            Text(face.isMaking ? SongMaker.shared.status : Songs.clock(now) + " / " + Songs.clock(face.long))
                .font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
        }
    }
}
