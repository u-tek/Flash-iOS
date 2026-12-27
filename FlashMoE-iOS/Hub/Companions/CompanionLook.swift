/*
 * CompanionLook.swift — what they look like: their picture while it's being drawn, the ones
 * drawn before, and everything that decides it. A pick is drawn once no more come for a moment;
 * the face stays unless "New face" is asked for. Also the face that flies into their chat.
 */

import SwiftUI
import HubKit

/// The picks, by what they're about.
struct PortraitPicks: View {
    @Binding var portrait: Portrait
    @State private var tab = Tab.hair

    enum Tab: String, CaseIterable { case hair = "Hair", face = "Face", eyes = "Eyes", skin = "Skin", extras = "Extras", clothes = "Clothes", place = "Place", style = "Style" }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            ScrollView(.horizontal) {
                HStack(spacing: Theme.Space.xl) {
                    ForEach(Tab.allCases, id: \.self) { t in
                        Button { tab = t } label: {
                            Text(t.rawValue).font(Theme.Typography.body.weight(.medium))
                                .foregroundStyle(tab == t ? Theme.Palette.text : Theme.Palette.textSecondary)
                                .frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle())
                        }
                        .buttonStyle(.press)
                        .accessibilityAddTraits(tab == t ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            switch tab {
            case .hair:
                Swatches(all: CompanionChoices.hairColours, pick: $portrait.hairColour)
                Pills(CompanionChoices.hairLengths, one: $portrait.hairLength.small)
                if portrait.hairLength != "shaved" { Pills(CompanionChoices.curls, one: $portrait.hairCurl.small) }
            case .face:
                Pills(CompanionChoices.kinds, one: $portrait.kind.small)
                Pills(CompanionChoices.builds, one: $portrait.build.small)
            case .eyes: Swatches(all: CompanionChoices.eyes, pick: $portrait.eyes)
            case .skin: Swatches(all: CompanionChoices.skins, pick: $portrait.skin)
            case .extras: Pills(CompanionChoices.extras, many: $portrait.extras.small)
            case .clothes:
                Pills(CompanionChoices.clothes, one: $portrait.clothes.small)
                CustomPick(picks: $portrait.clothes.alone, all: CompanionChoices.clothes).id(tab)
            case .place:
                Pills(CompanionChoices.places, one: $portrait.place.small)
                CustomPick(picks: $portrait.place.alone, all: CompanionChoices.places).id(tab)
            case .style:
                Pills(CompanionChoices.styles, one: $portrait.style.small)
                CustomPick(picks: $portrait.style.alone, all: CompanionChoices.styles).id(tab)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension Pills {
    init(_ all: [String], one: Binding<String>) { self.init(nil, all, one: one) }
    init(_ all: [String], many: Binding<[String]>) { self.init(nil, all, many: many) }
}

/// Their portrait, and the next one forming over it while it's drawn.
struct GrowingPortrait: View {
    let companion: Companion
    /// About how large it's shown.
    let side: CGFloat
    @State private var pictures = CompanionPictures.shared

    var body: some View {
        let job = pictures.portrait(of: companion.id), done = pictures.progress(job)
        CompanionFace(companion: companion, side: side)
            .overlay {
                if let done, let p = LocalDiffusion.shared.preview { FormingPicture(image: p, done: done).transition(.opacity) }
            }
            .overlay(alignment: .bottom) {
                if job != nil { ProgressLine(value: done ?? 0).padding(Theme.Space.xl).transition(.opacity) }
            }
            .clipped()
            .animation(.easeInOut(duration: 0.6), value: companion.face)
            .animation(.easeInOut(duration: 0.4), value: job?.id)
    }
}

/// Everything about how they look, under their portrait.
struct LookPicks: View {
    let id: UUID
    @State private var pictures = CompanionPictures.shared

    var body: some View {
        if let c = CompanionStore.shared.companion(id) {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                HStack(spacing: Theme.Space.m) {
                    ScrollView(.horizontal) {
                        HStack(spacing: Theme.Space.m) {
                            if c.faces.count > 1 { ForEach(c.faces, id: \.self) { f in earlier(f, c) } }
                        }
                        .padding(3)
                    }
                    .scrollIndicators(.hidden)
                    .slidesItself()
                    if CompanionPictures.painter != nil || UIDemo.isOn { drawButton(c) }
                }
                if let p = pictures.problems[id] { ErrorNotice(text: p) }
                if CompanionPictures.painter == nil, !UIDemo.isOn { GetPainter() }
                PortraitPicks(portrait: CompanionStore.shared.binding(id).portrait)
                if CompanionPictures.painter != nil { PainterPick(id: id, photos: false) }
                UnfoldText(id: "companion.look.prompt", title: "Prompt") {
                    OwnWords(usual: { var p = c.portrait; p.own = nil; return p.prompt(age: c.age) }(), own: CompanionStore.shared.binding(id).portrait.own)
                }
            }
            .onChange(of: c.portrait) { was, now in
                // going back to an earlier picture brings its picks along: nothing to draw
                if was != now { pictures.changed(id, after: was.own != now.own ? 5 : 1.8) }
            }
        }
    }

    private func drawButton(_ c: Companion) -> some View {
        let job = pictures.portrait(of: id)
        return Button { if let job { pictures.cancel(job) } else { pictures.portrait(id, newFace: true) } } label: {
            Label(job != nil ? "Stop" : c.face == nil ? "Draw" : "New face", systemImage: job != nil ? "stop.fill" : "arrow.clockwise")
                .font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.text)
                .contentTransition(.symbolEffect(.replace))
                .padding(.horizontal, Theme.Space.xl).frame(height: Theme.Size.iconButton)
                .background(Theme.Palette.surface, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.press)
        .fixedSize()
    }

    private func earlier(_ f: String, _ c: Companion) -> some View {
        Button {
            CompanionStore.shared.update(id) { c in
                c.face = f
                if let look = c.looks[f] { c.portrait = look }
            }
        } label: {
            CompanionFace(companion: c, file: f, side: 48).frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay { if f == c.face { RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(Theme.Palette.text, lineWidth: 2).padding(-3) } }
        }
        .buttonStyle(.press)
        .accessibilityLabel("Portrait \((c.faces.firstIndex(of: f) ?? 0) + 1)")
        .accessibilityAddTraits(f == c.face ? .isSelected : [])
    }
}

// MARK: - Into their chat

/// The portrait leaves the page where they were made and lands in the name at the top of their
/// chat. Then they say something.
@MainActor @Observable
final class CompanionFlight {
    static let shared = CompanionFlight()
    /// Whose face is on its way.
    private(set) var going: UUID?
    /// Who is about to say their first words.
    private(set) var greeting: UUID?
    /// Where the portrait was, and where the face in the name is.
    @ObservationIgnored var from = CGRect.null
    @ObservationIgnored var to = CGRect.null

    func start(_ c: Companion) {
        to = .null
        if c.face != nil, !from.isNull, !UIAccessibility.isReduceMotionEnabled { going = c.id }
        greeting = c.id
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            if HubServices.shared.store.chat(with: c.id)?.messages.isEmpty != false { CompanionChat.send([.text(c.hello(at: Date()))], from: c.id) }
            greeting = nil
            try? await Task.sleep(for: .seconds(1.6))
            CompanionPictures.shared.first(c.id)
        }
    }

    func landed() { going = nil }
}

struct FlyingFace: View {
    @State private var flight = CompanionFlight.shared
    @State private var target: CGRect?
    @State private var fades = false

    var body: some View {
        GeometryReader { g in
            if let id = flight.going, let c = CompanionStore.shared.companion(id) {
                let o = g.frame(in: .global).origin, r = target ?? flight.from
                CompanionFace(companion: c, side: 360)
                    .frame(width: r.width, height: r.height)
                    .clipShape(RoundedRectangle(cornerRadius: target == nil ? 28 : r.width / 2, style: .continuous))
                    .opacity(fades ? 0 : 1)
                    .position(x: r.midX - o.x, y: r.midY - o.y)
                    .task(id: id) { await fly(g) }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func fly(_ g: GeometryProxy) async {
        target = nil; fades = false
        // the chat is there and its name has a place
        for _ in 0..<12 where flight.to.isNull { try? await Task.sleep(for: .milliseconds(40)) }
        let there = flight.to, all = g.frame(in: .global)
        // a bar can count from its own corner: then it goes where it stands
        let fine = !there.isNull && (20...80).contains(there.width) && there.minY > 8 && all.contains(there)
        withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) {
            target = fine ? there : flight.from.insetBy(dx: flight.from.width * 0.3, dy: flight.from.height * 0.3)
            fades = !fine
        } completion: {
            flight.landed()
            target = nil; fades = false
        }
    }
}
