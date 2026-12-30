/*
 * ChangesPage.swift — wishes for this app itself. ChangesView: write one in the ask box, and all of
 * them with how far they are. ChangePage: one of them: what Claude Code on the PC changed, what the
 * checks said, a correction through the ask box, and the user's yes or no. On the unfolded Duo what
 * changed in a file is beside the rest. Sending and asking the PC is ChangeDesk.
 */

import HubKit
import SwiftUI

struct ChangesView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.scenePhase) private var phase
    @State private var desk = ChangeDesk.shared
    @State private var link = PCLink.shared
    @State private var stage = AskStage.shared
    @State private var deleting: PCChange?
    /// waits for a tap, where Claude Code is billed by use
    @State private var costly: String?
    private var ask: AskModel { stage.model(for: .changes) }

    var body: some View {
        SettingsPage(title: SettingsDesk.name("app.changes")) {
            if let p = desk.problem { ErrorNotice(text: p).padding(.leading, Theme.Space.s) }
            way
            if desk.isSending { StatusLine(text: "Sending it", color: Theme.Glows.loading.a).padding(.leading, Theme.Space.s) }
            if !desk.changes.isEmpty {
                RowGroup {
                    ForEach(desk.changes) { c in row(c) }
                }
            }
        }
        .animation(Theme.Motion.page, value: desk.changes.map(\.id))
        .roomForAskBox()
        .throwsAway($deleting) { desk.throwAway($0) }
        .saysWhatItCosts($costly) { send($0, paid: true) }
        .onAppear { desk.problem = nil; fillAskBox() }
        .task(id: "\(phase == .active)\(link.use)\(link.pc?.provider.uuidString ?? "")") {
            guard phase == .active else { return }
            while !Task.isCancelled {
                await desk.look()
                try? await Task.sleep(for: .seconds(desk.waits ? 5 : 15))
            }
        }
    }

    /// What it still takes.
    @ViewBuilder private var way: some View {
        if link.pc == nil {
            Button("Pair with your PC") { SettingsDesk.shared.show("model.pc.pair") }.buttonStyle(.wideMain)
        } else if !link.use {
            Button("Use \(link.pc?.name ?? "your PC")") { link.use = true }.buttonStyle(.wideMain)
        } else if let t = desk.trouble ?? desk.tools?.problem {
            ErrorNotice(text: t).padding(.leading, Theme.Space.s)
        } else if desk.tools == nil {
            StatusLine(text: "Asking your PC", color: Theme.Glows.loading.a).padding(.leading, Theme.Space.s)
        }
    }

    private func row(_ c: PCChange) -> some View {
        HStack(spacing: 0) {
            Button { router.push(.change(c.id)) } label: { WishLine(words: c.name, change: c, lines: 2) }.buttonStyle(RowStyle())
            MoreMenu(of: c.name) { delete(c) }
        }
        .contextMenu { delete(c) }
    }

    private func delete(_ c: PCChange) -> some View { Button(c.away, systemImage: "trash", role: .destructive) { deleting = c } }

    private func send(_ words: String, paid: Bool = false) {
        Task {
            guard let id = await desk.send(words, paid: paid) else { return }
            ask.text = ""
            if router.path.last == .changes { router.push(.change(id)) }
        }
    }

    private func fillAskBox() {
        ask.configure { a in
            a.modes = [.chat]; a.mode = .chat
            a.placeholder = "What should the app do?"
            a.allowsAttachments = false
            a.light = { ChangeDesk.shared.isSending ? .loading(nil) : .rest }
            a.canSend = { ChangeDesk.shared.canSend }
            a.onSend = {
                let words = a.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !words.isEmpty, desk.canSend else { return }
                stage.takeCursorOut()
                if desk.costs { costly = words; return }
                stage.sent()
                send(words)
            }
            a.onVoice = nil
        }
    }
}

/// A wish on a row, with how far it is when it has been sent.
struct WishLine: View {
    let words: String
    var change: PCChange?
    var lines: Int?

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(words).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).lineLimit(lines).multilineTextAlignment(.leading)
                if let change { StatusLine(text: change.line, color: change.color) }
            }
            Spacer(minLength: Theme.Space.m)
            RowArrow()
        }
        .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.m)
        .frame(maxWidth: .infinity, minHeight: RowSpace.height, alignment: .leading)
        .contentShape(Rectangle())
    }
}

// MARK: - one of them

struct ChangePage: View {
    let id: String
    @Environment(AppRouter.self) private var router
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var phase
    @State private var desk = ChangeDesk.shared
    @State private var stage = AskStage.shared
    /// the file that's looked at
    @State private var open: String?
    /// the yes is for exactly this one, as it was when it was tapped
    @State private var asking: PCChange?
    @State private var deleting: PCChange?
    @State private var costly: String?
    private var ask: AskModel { stage.model(for: .change(id)) }
    private var wide: Bool { sizeClass == .regular }

    var body: some View {
        whole
            .alert("Build it?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { c in
                Button("Build") { Task { await desk.build(c) } }
                Button("Cancel", role: .cancel) {}
            } message: { c in Text(c.question) }
            .throwsAway($deleting) { c in
                if router.path.last == .change(id) { router.path.removeLast() }
                desk.throwAway(c)
            }
            .saysWhatItCosts($costly) { correct($0, paid: true) }
            .onAppear { desk.problem = nil; fillAskBox() }
            .task(id: "\(phase == .active)\(id)") {
                guard phase == .active else { return }
                while !Task.isCancelled {
                    await desk.look(at: id)
                    if desk.tools == nil { await desk.look() }
                    try? await Task.sleep(for: .seconds(desk.change(id)?.isBusy == false ? 20 : 3))
                }
            }
    }

    /// In a stack, so that what hangs on the page stays when it's laid out anew.
    private var whole: some View {
        ZStack { page }
            .roomForAskBox()
            .screenBackground()
            .navigationTitle(SettingsDesk.name("app.changes"))
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: Binding(get: { !wide && opened != nil }, set: { if !$0 { open = nil } })) { fileSheet }
    }

    /// The file whose lines are shown on their own.
    private var opened: PCChange.Touched? { desk.change(id)?.files.first { $0.path == open } }

    @ViewBuilder private var page: some View {
        if let c = desk.change(id) {
            if wide, c.showsFiles, let file = opened ?? c.files.first {
                TwoSides(AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Space.xxl)), at: .top) { _ in
                    ScrollView { about(c, at: file.path).padding(.top, Theme.Space.s).padding(.bottom, Theme.Space.xxxl) }
                        .scrollIndicators(.hidden).scrollDismissesKeyboard(.interactively)
                        .frame(maxWidth: .infinity)
                } second: { _ in
                    ScrollView { FileChanges(file: file, all: desk.files(of: c)).padding(.top, Theme.Space.s).padding(.bottom, Theme.Space.xxxl) }
                        .scrollDismissesKeyboard(.interactively)
                        .frame(maxWidth: .infinity)
                        .id(file.path)   // each file starts at its top
                }
                .padding(.horizontal, Theme.Space.page)
            } else {
                ScrollView {
                    about(c, at: nil)
                        .padding(.horizontal, Theme.Space.xl).padding(.top, Theme.Space.s).padding(.bottom, Theme.Space.xxxl)
                        .readableWidth()
                }
                .scrollDismissesKeyboard(.interactively)
                .softTop()
            }
        } else {
            VStack {
                if desk.gone.contains(id) { ErrorNotice(text: "Your PC doesn't have this one any more.") }
                else if let t = desk.trouble { ErrorNotice(text: t) }
                else { StatusLine(text: "Asking your PC", color: Theme.Glows.loading.a) }
            }
            .padding(Theme.Space.page)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    // MARK: what it is

    /// `at`: the file that's open beside it.
    private func about(_ c: PCChange, at path: String?) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xxl) {
            head(c)
            if c.state != .working, !c.summary.isEmpty { MarkdownView(text: c.summary).padding(.horizontal, Theme.Space.s) }
            if !c.errors.isEmpty {
                RowGroup(title: "The compiler said") {
                    ForEach(Array(c.errors.enumerated()), id: \.offset) { _, e in small(e) }
                }
            }
            if c.state != .working, !c.checks.isEmpty {
                RowGroup(title: "Checks") {
                    ForEach(c.checks) { CheckRow(check: $0) }
                }
            }
            if c.showsFiles {
                RowGroup(title: "Files") {
                    ForEach(c.files) { f in file(f, isOpen: f.path == path) }
                }
            }
            if !c.title.isEmpty || !c.asks.isEmpty {
                RowGroup(title: "Asked for") {
                    ForEach(Array(([c.wish] + c.asks).enumerated()), id: \.offset) { _, w in
                        Text(w).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.m)
                    }
                }
            }
            if !c.isBusy { answers(c) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func head(_ c: PCChange) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text(c.name).font(Theme.Typography.pageTitle).foregroundStyle(Theme.Palette.text).lineLimit(5)
                .accessibilityAddTraits(.isHeader)
            if c.state == .ready, !c.problem.isEmpty { ErrorNotice(text: c.problem) } else {
                HStack(spacing: Theme.Space.m) {
                    StatusLine(text: c.line, color: c.color)
                    Spacer(minLength: 0)
                    if c.isBusy, let since = c.stepAt {
                        Text(since, style: .timer).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
                    }
                }
            }
            if !c.blocked.isEmpty, c.state == .ready { ErrorNotice(text: c.blocked) }
            if let p = desk.problem ?? desk.trouble { ErrorNotice(text: p) }
        }
        .padding(.horizontal, Theme.Space.s)
    }

    private func small(_ text: String) -> some View {
        Text(text).font(Theme.Typography.code).foregroundStyle(Theme.Palette.textSecondary).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.m)
    }

    private func file(_ f: PCChange.Touched, isOpen: Bool) -> some View {
        Button { open = f.path } label: {
            HStack(spacing: Theme.Space.m) {
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text(f.name).font(Theme.Typography.body).foregroundStyle(Theme.Palette.text).lineLimit(1).truncationMode(.middle)
                    if !f.folder.isEmpty { Text(f.folder).font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1).truncationMode(.head) }
                }
                Spacer(minLength: Theme.Space.s)
                if f.care == true {
                    Image(systemName: "exclamationmark.shield").font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.Palette.needsYou)
                        .accessibilityLabel("Look closely")
                }
                Text(f.counts).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary).fixedSize()
                if !wide { RowArrow() }
            }
            .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.s)
            .frame(minHeight: RowSpace.height)
            .background(isOpen ? Theme.Palette.selected : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle())
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    // MARK: the yes and the no

    private func answers(_ c: PCChange) -> some View {
        HStack(spacing: Theme.Space.m) {
            Button(c.away) { deleting = c }.buttonStyle(.wideQuiet)
            if c.state == .ready {
                Button(c.isPushed ? "Go on" : "Build it") { asking = c }.buttonStyle(.wideMain).disabled(!mayBuild(c))
            }
        }
    }

    /// Not before what it changed is here to look at.
    private func mayBuild(_ c: PCChange) -> Bool { c.canBuild && !desk.isSending && (c.isPushed || desk.files(of: c) != nil) }

    @ViewBuilder private var fileSheet: some View {
        if let c = desk.change(id), let f = opened {
            NavigationStack {
                ScrollView { FileChanges(file: f, all: desk.files(of: c), named: false).padding(Theme.Space.l) }
                    .screenBackground()
                    .navigationTitle(f.name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { open = nil } } }
            }
        }
    }

    // MARK: a correction

    private func correct(_ words: String, paid: Bool = false) {
        Task { if await desk.correct(id, words, paid: paid) { ask.text = "" } }
    }

    private func fillAskBox() {
        let id = self.id
        ask.configure { a in
            a.modes = [.chat]; a.mode = .chat
            a.placeholder = "What should be different?"
            a.allowsAttachments = false
            a.light = {
                let d = ChangeDesk.shared
                return d.isSending || d.change(id)?.isBusy == true ? .loading(nil) : .rest
            }
            // once the release has started, GitHub finishes it
            a.isRunning = { ChangeDesk.shared.change(id).map { $0.state == .working || $0.state == .building && !$0.isCompiled } ?? false }
            a.canSend = { ChangeDesk.shared.canSend && ChangeDesk.shared.change(id)?.state == .ready }
            a.onStop = { ChangeDesk.shared.stop(id) }
            a.onSend = {
                let words = a.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !words.isEmpty, desk.canSend, desk.change(id)?.state == .ready else { return }
                stage.takeCursorOut()
                if desk.costs { costly = words; return }
                stage.sent()
                correct(words)
            }
            a.onVoice = nil
        }
    }
}

/// What a check said: a tap shows the rest.
private struct CheckRow: View {
    let check: PCChange.Checked
    @State private var isOpen = false

    private var said: String { (check.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { if !said.isEmpty { withAnimation(Theme.Motion.quick) { isOpen.toggle() } } } label: {
                RowLine(title: check.name, value: check.isGood ? "Passed" : check.isSkipped ? "Skipped" : "Found something") {
                    if !said.isEmpty { RowArrow(down: isOpen) }
                }
            }
            .buttonStyle(RowStyle())
            if isOpen {
                Text(said).font(Theme.Typography.code).foregroundStyle(Theme.Palette.textSecondary).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, RowSpace.side).padding(.bottom, Theme.Space.m)
                    .transition(.opacity)
            }
        }
        .clipped()
    }
}

/// A file's lines: what's new and what's gone, with a little of what's around it.
private struct FileChanges: View {
    let file: PCChange.Touched
    /// nil until it's here
    let all: [DiffFile]?
    var named = true

    var body: some View {
        let lines = all?.first { $0.path == file.path }?.lines ?? []
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if named { Heading(title: file.name, note: file.counts.isEmpty ? nil : file.counts) }
            if all == nil {
                ProgressRow(text: "Getting it")
            } else if lines.isEmpty {
                Text(file.binary == true ? "Not text" : "No lines").font(Theme.Typography.line).foregroundStyle(Theme.Palette.textSecondary)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(lines.indices, id: \.self) { DiffRow(line: lines[$0]) }
                }
                .background(Theme.Palette.card)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DiffRow: View {
    let line: DiffFile.Line

    private var mark: String {
        switch line.kind {
        case .new: "+"
        case .gone: "−"
        case .same, .gap: " "
        }
    }
    private var tint: Color {
        switch line.kind {
        case .new: Theme.Palette.good.opacity(0.14)
        case .gone: Theme.Palette.danger.opacity(0.14)
        case .gap: Theme.Palette.surface
        case .same: .clear
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
            Text(line.kind == .gap ? "" : "\(line.number)").foregroundStyle(Theme.Palette.textTertiary).frame(width: 38, alignment: .trailing)
            Text(mark).foregroundStyle(Theme.Palette.textSecondary)
            Text(line.text.isEmpty ? " " : line.text.count > 2000 ? "\(line.text.prefix(2000)) … \(line.text.count - 2000) more" : line.text)
                .foregroundStyle(line.kind == .gap ? Theme.Palette.textSecondary : Theme.Palette.text)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(Theme.Typography.code)
        .padding(.horizontal, Theme.Space.s).padding(.vertical, Theme.Space.xxs)
        .background(tint)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(line.kind == .new ? "New: " : line.kind == .gone ? "Gone: " : "")\(line.text)")
    }
}

// MARK: - pieces

private extension PCChange {
    var showsFiles: Bool { state != .working && !files.isEmpty }
    /// what its no is called
    var away: String { state == .done ? "Remove" : "Throw away" }
    var color: Color {
        switch state {
        case .working, .building: Theme.Palette.working
        case .done: Theme.Palette.good
        case .ready: problem.isEmpty ? Theme.Palette.needsYou : Theme.Palette.danger
        }
    }
}

private extension View {
    /// Asks before one goes.
    func throwsAway(_ asked: Binding<PCChange?>, act: @escaping (PCChange) -> Void) -> some View {
        alert(asked.wrappedValue?.state == .done ? "Remove it from the list?" : "Throw this change away?",
              isPresented: Binding(get: { asked.wrappedValue != nil }, set: { if !$0 { asked.wrappedValue = nil } }), presenting: asked.wrappedValue) { c in
            Button(c.away, role: .destructive) { act(c) }
            Button("Cancel", role: .cancel) {}
        } message: { c in
            if c.isPushed { Text("What's on GitHub stays there.") }
        }
    }

    /// Asks before something is sent that Claude Code bills by use.
    func saysWhatItCosts(_ words: Binding<String?>, send: @escaping (String) -> Void) -> some View {
        alert("Claude Code on your PC is billed by use", isPresented: Binding(get: { words.wrappedValue != nil }, set: { if !$0 { words.wrappedValue = nil } }), presenting: words.wrappedValue) { w in
            Button("Send") { send(w) }
            Button("Cancel", role: .cancel) {}
        }
    }
}
