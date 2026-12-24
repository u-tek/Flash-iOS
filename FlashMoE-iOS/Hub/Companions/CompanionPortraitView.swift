/*
 * CompanionPortraitView.swift — what they look like: the picture, the ones drawn before, and
 * everything that decides it. A pick is drawn when the brush in the ask box is tapped; the face
 * stays unless "New face" is asked for.
 */

import SwiftUI
import HubKit

/// The picks, by what they're about. Also step 2 of making someone.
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

/// The picture with "New face", its progress while it's drawn, and the earlier ones under it.
struct PortraitPicture: View {
    let id: UUID
    let height: CGFloat
    @State private var pictures = CompanionPictures.shared

    var body: some View {
        if let c = CompanionStore.shared.companion(id) {
            let job = pictures.portrait(of: id)
            VStack(spacing: Theme.Space.m) {
                CompanionFace(companion: c, side: height)
                    .blur(radius: job == nil ? 0 : 14)
                    .frame(height: height).frame(maxWidth: .infinity)
                    .overlay(alignment: .bottom) {
                        if let job { ProgressLine(value: pictures.progress(job) ?? 0).padding(Theme.Space.xl) }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        if CompanionPictures.painter != nil || UIDemo.isOn {
                            Button { if let job { pictures.cancel(job) } else { pictures.portrait(id, newFace: true) } } label: {
                                Label(job == nil ? c.face == nil ? "Draw" : "New face" : "Stop", systemImage: job == nil ? "arrow.clockwise" : "stop.fill").overPicture()
                            }
                            .buttonStyle(.press)
                            .padding(Theme.Space.l)
                        }
                    }
                if c.faces.count > 1 {
                    ScrollView(.horizontal) {
                        HStack(spacing: Theme.Space.m) {
                            ForEach(c.faces, id: \.self) { f in
                                Button { pick(f) } label: {
                                    CompanionFace(companion: c, file: f, side: 48).frame(width: 48, height: 48)
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .overlay { if f == c.face { RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(Theme.Palette.text, lineWidth: 2).padding(-3) } }
                                }
                                .buttonStyle(.press)
                                .accessibilityLabel("Portrait \((c.faces.firstIndex(of: f) ?? 0) + 1)")
                                .accessibilityAddTraits(f == c.face ? .isSelected : [])
                            }
                        }
                        .padding(3)
                    }
                    .scrollIndicators(.hidden)
                }
                if let p = pictures.problems[id] { ErrorNotice(text: p) }
            }
        }
    }

    private func pick(_ f: String) {
        CompanionStore.shared.update(id) { c in
            c.face = f
            if let look = c.looks[f] { c.portrait = look }
        }
    }
}

struct CompanionPortraitView: View {
    let id: UUID
    @Environment(\.isCover) private var cover
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var stage = AskStage.shared
    @State private var pictures = CompanionPictures.shared

    private var ask: AskModel { stage.model(for: .companionPortrait(id)) }
    private var companion: Companion? { CompanionStore.shared.companion(id) }
    /// Something was picked that isn't in the picture yet.
    private var isNew: Bool {
        guard let c = companion else { return false }
        return c.face.flatMap { c.looks[$0] } != c.portrait
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Space.xl) {
                PortraitPicture(id: id, height: cover ? 262 : sizeClass == .regular ? 254 : 392)
                if CompanionPictures.painter == nil, !UIDemo.isOn { GetPainter() }
                if CompanionPictures.painter != nil { PainterPick(id: id, photos: false) }
                PortraitPicks(portrait: CompanionStore.shared.binding(id).portrait)
            }
            .padding(.horizontal, sizeClass == .regular ? Theme.Space.xxxl : Theme.Space.page).padding(.vertical, Theme.Space.m)
            .readableWidth()
        }
        .softTop()
        .scrollDismissesKeyboard(.interactively)
        .roomForAskBox()
        .screenBackground()
        .navigationTitle(companion?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: fillAskBox)
    }

    private func fillAskBox() {
        ask.configure { a in
            a.modes = [.chat]; a.mode = .chat
            a.placeholder = "Change anything else"
            a.allowsAttachments = false
            a.sendSymbol = "paintbrush.pointed"
            a.sendsEmpty = true
            a.light = { pictures.progress(pictures.portrait(of: id)).map(LightState.image) ?? .rest }
            a.isRunning = { pictures.portrait(of: id) != nil }
            a.canSend = { CompanionPictures.painter != nil && (isNew || !ask.isEmpty) }
            a.onStop = { if let j = pictures.portrait(of: id) { pictures.cancel(j) } }
            a.onSend = {
                let words = ask.text.trimmingCharacters(in: .whitespacesAndNewlines)
                ask.text = ""
                stage.takeCursorOut()
                if !words.isEmpty {
                    CompanionStore.shared.update(id) { c in
                        if let own = c.portrait.own, !own.isEmpty { c.portrait.own = own + ". " + words }
                        else { c.portrait.words = c.portrait.words.isEmpty ? words : c.portrait.words + ", " + words }
                    }
                }
                pictures.portrait(id, newFace: false)
            }
        }
    }
}
