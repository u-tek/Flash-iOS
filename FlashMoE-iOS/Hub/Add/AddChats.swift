/*
 * AddChats.swift — bringing chats over from ChatGPT or Claude: choose the file you exported,
 * and a number counts them in. They can all be taken out again.
 */

import SwiftUI
import UniformTypeIdentifiers

struct AddChats: View {
    let done: (Added) -> Void
    @Environment(ConversationStore.self) private var store
    @State private var isChoosing = false
    @State private var wrong: String?
    @State private var work: Task<Void, Never>?
    @State private var at = (done: 0, of: 0)
    @State private var came: ChatImport.Outcome?

    private static let places = [("ChatGPT", URL(string: "https://chatgpt.com/#settings/DataControls")!), ("Claude", URL(string: "https://claude.ai/settings/data-privacy-controls")!)]

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if work != nil || came != nil {
                VStack(spacing: Theme.Space.xs) {
                    Text("\(at.done)").font(Theme.Typography.statement(64)).foregroundStyle(Theme.Palette.text).rolling(at.done)
                    Text(at.done == 1 ? "chat" : "chats").font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, Theme.Space.m)
                .accessibilityElement(children: .combine)
                ProgressLine(value: at.of == 0 ? 0 : Double(at.done) / Double(at.of)).frame(height: 5)
                if let came { Button("Done") { finish(came) }.buttonStyle(.wideMain) } else { Button("Stop") { work?.cancel() }.buttonStyle(.wideQuiet) }
            } else {
                AddCard {
                    ForEach(Self.places, id: \.0) { p in
                        Button { isChoosing = true } label: {
                            HStack(spacing: Theme.Space.m) {
                                Text(p.0.prefix(1)).font(.body.weight(.semibold)).foregroundStyle(Theme.Palette.text)
                                    .frame(width: 36, height: 36).background(Theme.Palette.surfaceStrong, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                Text(p.0).foregroundStyle(Theme.Palette.text)
                                Spacer(minLength: Theme.Space.m)
                                Text("Choose a file").foregroundStyle(Theme.Palette.textSecondary)
                            }
                            .font(Theme.Typography.body)
                            .padding(.horizontal, RowSpace.side).frame(minHeight: 60).contentShape(Rectangle())
                        }
                        .buttonStyle(RowStyle())
                    }
                }
                if let wrong { ErrorNotice(text: wrong).padding(.horizontal, Theme.Space.s).transition(TroubleLine.comes) }
                HStack(spacing: Theme.Space.xl) {
                    ForEach(Self.places, id: \.0) { p in
                        Link(destination: p.1) { Label("Export from \(p.0)", systemImage: "arrow.up.right") }
                    }
                }
                .font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.textSecondary).padding(.leading, Theme.Space.s)
            }
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.zip, .json]) { r in
            switch r {
            case .success(let url): bring(url)
            case .failure(let e): withAnimation(Theme.Motion.page) { wrong = e.localizedDescription }
            }
        }
        .interactiveDismissDisabled(work != nil)
        .onDisappear { work?.cancel() }
    }

    private func bring(_ url: URL) {
        wrong = nil
        at = (0, 0)
        withAnimation(Theme.Motion.page) {
            work = Task {
                do {
                    let o = try await ChatImport.run(url, into: store) { n, all in at = (n, all) }
                    if Task.isCancelled, o.added == 0 { withAnimation(Theme.Motion.page) { work = nil }; return }
                    guard o.added > 0 else { throw CantAdd(o.skipped > 0 ? "These chats are all here already" : "No chats in that file") }
                    at = (o.added, max(o.added, 1))
                    Feel.done()
                    withAnimation(Theme.Motion.page) { came = o; work = nil }
                } catch {
                    withAnimation(Theme.Motion.page) { wrong = error.localizedDescription; work = nil }
                }
            }
        }
    }

    private func finish(_ o: ChatImport.Outcome) {
        let store = store, many = o.added == 1 ? "1 chat" : "\(o.added.formatted()) chats"
        done(Added(name: o.source, words: many) { ChatImport.undo(o, in: store) })
    }
}
