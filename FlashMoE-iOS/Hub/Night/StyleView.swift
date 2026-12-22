/*
 * StyleView.swift — a model that writes like you: a message in its words with a slider from
 * the standard way to yours, what it learns from, and a button that adds the learning to
 * tonight. LikeMeSheet says any reply your way. The work is in MyStyle.swift.
 */

import SwiftUI
import UniformTypeIdentifiers
import HubKit

struct StyleView: View {
    @Environment(AppRouter.self) private var router
    @State private var style = MyStyle.shared
    @State private var tonight = Tonight.shared
    @State private var importing = false
    @State private var forgetting = false
    @State private var gettingModel = false
    @State private var messages: Int?
    @State private var why: String?
    @State private var seconds: Double?

    /// How the page looks before it has learned anything: made up, and marked as an example.
    private static let samples = ["Hi Sam, I wanted to let you know that I’m running a little behind schedule. I should be there soon!",
                                  "Hi Sam, sorry, I’m running a bit late. I’ll be there in about ten minutes.",
                                  "hey sam sorry running late, be there in 10", "sam im late lol. 10 mins"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("“\(MyStyle.example)”").font(Theme.Typography.question).foregroundStyle(Theme.Palette.textSecondary)
                    Spacer(minLength: Theme.Space.m)
                    if style.trained?.examples == nil { Text("Example").quietLabel() }
                }
                StyleSample(texts: style.trained?.examples ?? Self.samples, strength: $style.strength)
                    .padding(.top, Theme.Space.m)
                Text("Learn from").font(Theme.Typography.groupTitle).foregroundStyle(Theme.Palette.text)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, Theme.Space.xxxl).padding(.bottom, Theme.Space.s)
                Toggle(isOn: $style.usesChats) { words("Your messages in this app", messages.map { "\($0) message\($0 == 1 ? "" : "s")" } ?? " ") }
                    .padding(.vertical, Theme.Space.m)
                Hairline()
                Toggle(isOn: Binding(get: { style.usesFiles }, set: { on in
                    if on, style.files.isEmpty { importing = true } else { style.usesFiles = on }
                })) { words("Files you choose", style.files.isEmpty ? "Notes, letters, posts" : "\(style.files.count) file\(style.files.count == 1 ? "" : "s")") }
                    .padding(.vertical, Theme.Space.m)
                if style.usesFiles { files }
            }
            .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.m)
            .readableWidth()
        }
        .softTop()
        .safeAreaInset(edge: .bottom) { footer }
        .screenBackground()
        .navigationTitle("Your model")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if style.trained != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { forgetting = true } label: { Image(systemName: "trash") }.accessibilityLabel("Forget what it learned")
                }
            }
        }
        .confirmationDialog("Forget how you write?", isPresented: $forgetting, titleVisibility: .visible) {
            Button("Forget", role: .destructive) { withAnimation(Theme.Motion.quick) { style.forget() } }
        } message: { Text("What it learned is deleted from this phone.") }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .text, .pdf], allowsMultipleSelection: true) { r in
            guard case .success(let urls) = r else { return }
            for u in urls { if let a = AttachmentStore.importFile(at: u) { style.add(a) } }
        }
        .sheet(isPresented: $gettingModel) { NavigationStack { ModelListView() } }
        .animation(Theme.Motion.quick, value: style.usesFiles)
        .task(id: Sources(chats: style.usesChats, files: style.usesFiles ? style.files.map(\.id) : [], models: HubServices.shared.providers.localModels.count)) {
            if UIDemo.isOn { messages = 412; seconds = 3700; return }
            messages = style.messageCount()
            why = style.cannot
            seconds = style.seconds()
        }
    }

    private struct Sources: Hashable { var chats: Bool; var files: [UUID]; var models: Int }

    private func words(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            Text(title).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text)
            Text(detail).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
        }
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(style.files) { f in
                HStack {
                    Text(f.displayName).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
                    Spacer(minLength: Theme.Space.m)
                    Button { style.remove(f) } label: {
                        Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(Theme.Palette.textSecondary)
                            .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Remove \(f.displayName)")
                }
            }
            Button { importing = true } label: {
                Text("Add files").font(Theme.Typography.line.weight(.medium)).foregroundStyle(Theme.Palette.text)
                    .frame(minHeight: Theme.Size.iconButton).contentShape(Rectangle())
            }
            .buttonStyle(.press)
        }
    }

    // MARK: the button

    private var job: NightJob? { tonight.jobs.first { $0.work == .learn && $0.state != .done } }

    private var note: String {
        if let why { return why }
        if let t = style.trained { return "Learned from \(t.messages) messages on \(t.date.formatted(.dateTime.day().month(.wide))). Hold a reply to say it your way." }
        return "It learns how you write, not facts. Nothing leaves this phone."
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m + 2) {
            Text(note).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                .padding(.horizontal, Theme.Space.m + 2)
            if job != nil {
                Button("Added to tonight") { router.push(.tonight) }.buttonStyle(.wideQuiet)
            } else if why != nil, style.model() == nil {
                Button("Get a small model") { gettingModel = true }.buttonStyle(.wideMain)
            } else {
                Button(title) { withAnimation(Theme.Motion.quick) { tonight.add(.learn) } }
                    .buttonStyle(.wideMain)
                    .disabled(why != nil)
            }
        }
        .padding(.horizontal, Theme.Space.askBox).padding(.top, Theme.Space.xxl)
        .readableWidth()
        .background(alignment: .bottom) {
            LinearGradient(colors: [Theme.Palette.background.opacity(0), Theme.Palette.background, Theme.Palette.background], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea().allowsHitTesting(false)
        }
    }

    private var title: String {
        let what = style.trained == nil ? "Learn tonight" : "Learn again tonight"
        return seconds.map { "\(what), \(NightPlan.about($0))" } ?? what
    }
}

/// A message at the slider's four steps, from the standard way to yours.
struct StyleSample: View {
    /// one for each step
    let texts: [String]
    @Binding var strength: Double

    private var last: Double { Double(MyStyle.levels - 1) }
    private var level: Int { min(MyStyle.levels - 1, max(0, Int((strength * last).rounded()))) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            // as tall as the longest, so the slider stays put under your thumb
            ZStack(alignment: .topLeading) {
                ForEach(texts.indices, id: \.self) { i in
                    Text(texts[i]).font(Theme.Typography.sample).tracking(-0.6)
                        .foregroundStyle(Theme.Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(i == level ? 1 : 0)
                        .accessibilityHidden(i != level)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(Theme.Motion.quick, value: level)
            StyleSlider(strength: $strength)
        }
    }
}

struct StyleSlider: View {
    @Binding var strength: Double
    var body: some View {
        VStack(spacing: Theme.Space.xs) {
            Slider(value: $strength, in: 0...1, step: 1 / Double(MyStyle.levels - 1)) { Text("How much it sounds like you") }
                .tint(Theme.Palette.text)
                .sensoryFeedback(.selection, trigger: strength)
            HStack { Text("Standard"); Spacer(); Text("Like you") }
                .font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
                .accessibilityHidden(true)
        }
    }
}

/// A reply said your way: opened by holding it.
struct LikeMeSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss
    @State private var strength = MyStyle.shared.strength
    @State private var said: String?
    @State private var lost: [String] = []
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Space.xl) {
                    Text(said ?? text).font(Theme.Typography.sample).tracking(-0.4)
                        .foregroundStyle(said == nil ? Theme.Palette.textTertiary : Theme.Palette.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !lost.isEmpty {
                        Text("Left out: \(lost.joined(separator: ", ")).").font(Theme.Typography.aside).foregroundStyle(Theme.Palette.textSecondary)
                    }
                    if let problem { ErrorNotice(text: problem) }
                }
                .padding(.horizontal, Theme.Space.page).padding(.vertical, Theme.Space.m)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: Theme.Space.xl) {
                    StyleSlider(strength: $strength)
                    HStack(spacing: Theme.Space.m) {
                        ShareLink(item: said ?? text) { Text("Share") }.buttonStyle(.wideQuiet)
                        Button("Copy") { UIPasteboard.general.string = said; dismiss() }.buttonStyle(.wideMain)
                    }
                    .disabled(said == nil)
                }
                .padding(Theme.Space.xl)
            }
            .navigationTitle("Your way")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task(id: strength) {
            // the slider passes steps on its way
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            said = nil; problem = nil; lost = []
            do {
                let r = try await MyStyle.shared.write(text, strength: strength)
                said = r.text
                lost = r.lost
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }
}
