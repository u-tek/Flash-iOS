/*
 * LearnAbout.swift — behind the small menu of the Learn page: the language, the voice and the model, what the teacher keeps
 * in mind, the progress to share or to delete, and who made the word data.
 */

import AVFoundation
import HubKit
import SwiftUI

struct LearnAboutView: View {
    @State private var desk = LearnDesk.shared
    @State private var store = LearnStore.shared
    @State private var pc = PCLink.shared
    @State private var asking = false
    @State private var authors = ""
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(ProviderStore.self) private var providers

    var body: some View {
        SettingsPage(title: NavItem.learn.title) {
            RowGroup {
                UnfoldRow(id: "learn.language", title: "Language", value: desk.pack?.name) { languages }
                if let p = desk.pack { UnfoldRow(id: "learn.voice", title: "Voice", value: LearnVoice.chosen(p).map(Self.name)) { voices(p) } }
                UnfoldRow(id: "learn.model", title: "Model", value: model.map { ModelTitle.short(providers.label($0)) } ?? "None") { models }
            }
            if desk.pack?.short == "zh" {
                RowGroup(title: "Hearing tones") {
                    PackRow(pack: MandarinEar.pack) {
                        ActRow(title: "Delete, \(MandarinEar.size)", symbol: "trash", danger: true) { MandarinEar.delete() }
                    }
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        link("Paraformer-large, Core ML", MandarinEar.page).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                        Text("FunASR, Alibaba DAMO Academy; converted by FluidInference").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                    }
                    .padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if let notes = desk.study?.learner.notes, !notes.isEmpty {
                RowGroup(title: "Notes") {
                    ForEach(notes) { n in
                        RowLine(title: n.text) {
                            Button { Feel.tick(); desk.forget(n) } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.Palette.textSecondary).frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle()) }
                                .buttonStyle(.press).accessibilityLabel("Delete")
                        }
                    }
                }
            }
            if let p = desk.pack, store.begun.contains(p.id) {
                RowGroup(title: "Progress") {
                    ShareLink(item: store.files.file(p.id), preview: SharePreview("\(NavItem.learn.title), \(p.name)")) { RowLine(title: "Export") { Image(systemName: "square.and.arrow.up").font(.system(size: 15)).foregroundStyle(Theme.Palette.textSecondary) } }
                        .buttonStyle(RowStyle())
                    ActRow(title: "Delete", danger: true) { asking = true }
                }
            }
            if let p = desk.pack, !p.data.isEmpty {
                RowGroup(title: "Word data") {
                    ForEach(Array(p.data.enumerated()), id: \.offset) { _, d in made(d) }
                    if let b = desk.shelf.drills?.sentences?.book {
                        UnfoldRow(id: "learn.authors", title: "Who wrote the sentences") {
                            Text(authors).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary).padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.m)
                                .task { if authors.isEmpty { authors = await Self.authors(b) } }
                        }
                    }
                    // whoever passes the strokes on has to pass on the whole licence
                    if let a = desk.shelf.strokes?.about, !a.licence.isEmpty {
                        UnfoldRow(id: "learn.licence", title: a.licenceName) { Text(a.licence).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary).padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.m) }
                    }
                }
            }
        }
        .confirmationDialog("Delete everything learned in \(desk.pack?.name ?? "this language")?", isPresented: $asking, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { desk.startOver() }
        }
        .task { await LearnMind.look() }
    }

    // MARK: what's chosen

    @ViewBuilder private var languages: some View {
        let all = LanguagePacks.all, more = store.begun.filter { id in !all.contains { $0.id == id } }.compactMap { LanguagePacks.pack($0) }
        ForEach(all + more) { p in PickRow(title: p.name, isOn: p.id == desk.pack?.id) { if p.id != desk.pack?.id { desk.pick(p) } } }
        ActRow(title: "Another language") { desk.change(); dismiss() }
    }

    @ViewBuilder private func voices(_ p: LanguagePack) -> some View {
        let now = LearnVoice.chosen(p)
        ForEach(LearnVoice.all(p), id: \.identifier) { v in
            PickRow(title: Self.name(v), detail: v.quality == .premium ? "Premium" : v.quality == .enhanced ? "Enhanced" : nil, isOn: v.identifier == now?.identifier) {
                store.choose(voice: v.identifier)
                LearnVoice.say(p.always.first ?? v.name, p)
            }
        }
    }
    private static func name(_ v: AVSpeechSynthesisVoice) -> String { v.name.replacingOccurrences(of: " (Premium)", with: "").replacingOccurrences(of: " (Enhanced)", with: "") }

    private var model: ModelRef? { LearnMind.model(for: .teacher)?.ref }

    @ViewBuilder private var models: some View {
        let picked = store.choices.model
        PickRow(title: "Automatic", isOn: picked == nil) { choose(nil) }
        ForEach(LearnMind.choices, id: \.self) { m in
            let leaves = !JournalMind.isPrivate(m)
            PickRow(title: ModelTitle.short(providers.label(m)), detail: pc.isPC(m.providerId) ? pc.pc?.name ?? "PC" : leaves ? providers.provider(m.providerId)?.name : nil, dot: leaves ? Theme.Glows.thinking.a : Theme.Palette.good, isOn: m == picked) { choose(m) }
        }
    }
    private func choose(_ m: ModelRef?) { store.choose(model: m); desk.newModel() }

    // MARK: who made it

    nonisolated private static func authors(_ b: ReadingSentences) async -> String {
        await Task.detached(priority: .userInitiated) {
            var all = Set<String>()
            for i in 0..<b.count { if let x = b[i] { all.insert(x.by); all.insert(x.meaningBy) } }
            all.remove("")
            return all.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.joined(separator: ", ")
        }.value
    }

    private func made(_ d: LanguageData) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            HStack(alignment: .firstTextBaseline) {
                link(d.name + (d.version.isEmpty ? "" : " \(d.version)"), d.link).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
                Spacer(minLength: Theme.Space.m)
                link(d.licence, d.licenceLink).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
            }
            ForEach([d.credit, d.changed].filter { !$0.isEmpty }, id: \.self) { Text($0).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.horizontal, Theme.Space.l).padding(.vertical, Theme.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func link(_ title: String, _ to: String) -> some View {
        if let u = URL(string: to), u.scheme == "https" {
            Button { openURL(u) } label: { Text(title).underline(true, color: Theme.Palette.textTertiary).multilineTextAlignment(.leading) }.buttonStyle(.press)
        } else { Text(title) }
    }
}
