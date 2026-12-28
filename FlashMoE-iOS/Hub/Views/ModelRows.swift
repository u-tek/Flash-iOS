/*
 * ModelRows.swift — a model in the Models page's list: its letter (with a ring while it
 * downloads), whether it runs here, how fast it writes; and what it unfolds to: the phone
 * next to the PC, what it's good for, its test results, its other sizes, and what can be
 * done with it. The page is ModelsPage.swift.
 */

import SwiftUI
import HubKit

/// Something that writes with a model, and how fast.
struct WritingLane: Identifiable, Equatable {
    let symbol: String
    let speed: Double
    let about: Bool
    var id: String { symbol }
}

struct ModelRow: View {
    let item: ModelItem
    let isOpen: Bool
    let speed: Double?
    /// the speed is worked out, not measured
    let about: Bool
    /// the fastest in the list: a full bar
    let top: Double
    /// it's the one in use
    let isOn: Bool
    /// tapping it picks it
    let picks: Bool
    let onPC: Bool
    let lanes: [WritingLane]
    let problem: String?
    let unfold: () -> Void
    let choose: () -> Void
    let get: () async -> Void
    let delete: () -> Void
    @State private var finding = false

    private var name: String { item.listing.name }
    private var canPick: Bool { picks && item.isHere }

    var body: some View {
        let coming = Coming.of(item.id)
        VStack(spacing: 0) {
            HStack(spacing: Theme.Space.m) {
                tile(coming)
                Button(action: canPick ? choose : unfold) {
                    HStack(spacing: Theme.Space.m) {
                        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                            HStack(spacing: Theme.Space.s) {
                                Text(name).font(Theme.Typography.rowTitle.weight(isOn ? .semibold : .medium)).foregroundStyle(Theme.Palette.text).truncationMode(.middle)
                                if item.listing.vision { ImagesMark() }
                            }
                            ModelLine(item: item, coming: coming, onPC: onPC)
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                        if let speed, coming == nil { rate(speed) }
                        if isOn { Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.Palette.text).transition(.scale.combined(with: .opacity)) }
                    }
                    .frame(minHeight: Theme.Size.tile + Theme.Space.l)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                .accessibilityValue(canPick ? "" : isOpen ? "Open" : "Closed")
                end(coming)
            }
            .padding(.leading, RowSpace.side - 2).padding(.trailing, Theme.Space.m)
            if let problem { ErrorNotice(text: problem).padding(.horizontal, RowSpace.side).padding(.bottom, Theme.Space.m) }
            if isOpen {
                ModelInside(item: item, lanes: lanes, coming: coming, isOn: isOn, picks: picks, finding: finding, choose: choose, get: fetch, delete: delete)
                    .transition(.opacity.combined(with: .offset(y: -Theme.Space.m)))
            }
        }
        .clipped()
        .contextMenu {
            if item.isHere, !isOn { Button(picks ? "Use here" : "Use for new chats", systemImage: "checkmark", action: choose) }
            if let repo = item.repo, let url = URL(string: "https://huggingface.co/\(repo)") { Link(destination: url) { Label("Model page", systemImage: "arrow.up.right") } }
            if item.local != nil { Button("Delete", systemImage: "trash", role: .destructive, action: delete) }
        }
    }

    // MARK: its square

    @ViewBuilder private func tile(_ c: Coming?) -> some View {
        if let c, c.status != nil {
            Button { Feel.tick(); Coming.goOn(item.id) } label: { square(c) }
                .buttonStyle(.press)
                .accessibilityLabel(c.isHeld ? "Go on with \(name)" : "Pause \(name)")
        } else { square(c) }
    }

    private func square(_ c: Coming?) -> some View {
        LandingTile(lands: Moment.shared.model == item.id) { Group {
            if let c, c.isHeld { Image(systemName: "arrow.down").font(.system(size: 16, weight: .semibold)) }
            else if let c { Text("\(min(99, Int(c.share * 100)))").font(Theme.Typography.line.weight(.semibold)).monospacedDigit().contentTransition(.numericText()) }
            else if item.id == "apple" { Image(systemName: "apple.logo").font(.system(size: 17, weight: .medium)) }
            else { Text(String(name.prefix(1)).uppercased()).font(Theme.Typography.rowTitle.weight(.semibold)) }
        }
        .foregroundStyle(Theme.Palette.text) }
        .overlay { if let c { StateRing(progress: c.status == nil ? 0 : c.share, color: c.status == .failed ? Theme.Palette.danger : Theme.Palette.working) } }
        .animation(Theme.Motion.quick, value: c?.isHeld)
    }

    // MARK: how fast

    private func rate(_ s: Double) -> some View {
        VStack(alignment: .trailing, spacing: Theme.Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text((about ? "~" : "") + ModelFit.formatSpeed(s)).fontWeight(.semibold).foregroundStyle(Theme.Palette.text).contentTransition(.numericText(value: s))
                Text("tok/s").font(Theme.Typography.tiny).foregroundStyle(Theme.Palette.textSecondary)
            }
            .font(Theme.Typography.line).monospacedDigit()
            Pill().fill(Theme.Palette.surfaceStrong).frame(width: 62, height: 3)
                .overlay(alignment: .leading) {
                    Pill().fill(Theme.Palette.text).frame(width: max(3, 62 * CGFloat(min(1, s / max(1, top)))), height: 3)
                }
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }

    // MARK: its end

    @ViewBuilder private func end(_ c: Coming?) -> some View {
        if canPick {
            Button(action: unfold) { RowArrow(down: isOpen).frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle()) }
                .buttonStyle(.press)
                .accessibilityLabel("More about \(name)")
        } else if finding {
            ProgressView().frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
        } else if !item.isHere, c == nil, item.listing.runs != false {
            Button { fetch() } label: {
                Image(systemName: "arrow.down.to.line").font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.Palette.text)
                    .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
                    .background(Theme.Palette.surfaceStrong, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.press)
            .accessibilityLabel("Get \(name)")
        }
    }

    private func fetch() {
        guard !finding else { return }
        Feel.send()
        finding = true
        Task { await get(); finding = false }
    }
}

/// Under the name: how far the download is, that it's loading, or how it runs and its size.
private struct ModelLine: View {
    let item: ModelItem
    let coming: Coming?
    let onPC: Bool
    private let activity = ModelActivity.shared

    var body: some View {
        HStack(spacing: Theme.Space.s) {
            if coming == nil, loading == nil, !onPC, let f = item.fit { Circle().fill(f.color).frame(width: 6, height: 6) }
            Text(words).contentTransition(.numericText())
        }
        .font(Theme.Typography.line).monospacedDigit()
        .foregroundStyle(coming?.status == .failed ? Theme.Palette.danger : Theme.Palette.textSecondary)
    }

    private var loading: String? {
        guard activity.phase == .loading, let m = item.local, activity.title == "Loading \(m.name)" else { return nil }
        return activity.progress.map { "Loading, \(Int($0 * 100))%" } ?? "Loading"
    }

    private var words: String {
        if let coming { return coming.line }
        if let loading { return loading }
        let size = item.listing.bytes.map { Bytes.text(UInt64($0)) }
        if onPC { return [size, item.listing.format].compactMap { $0 }.joined(separator: ", ") }
        if let r = ExamStore.shared.won(ExamStore.shared.ref(of: item)) { return [r, size].compactMap { $0 }.joined(separator: ", ") }
        return [item.fit?.title, size].compactMap { $0 }.joined(separator: ", ")
    }
}

// MARK: - unfolded

private struct ModelInside: View {
    let item: ModelItem
    let lanes: [WritingLane]
    let coming: Coming?
    let isOn: Bool
    let picks: Bool
    let finding: Bool
    let choose: () -> Void
    let get: () -> Void
    let delete: () -> Void
    /// How many times over it runs its loop, when it has one.
    @State private var loops = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isModelsSheet) private var isSheet

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: Theme.Space.s) {
                if item.listing.runs == false {
                    HStack(spacing: Theme.Space.m) {
                        Image(systemName: "iphone").frame(width: 22).foregroundStyle(Theme.Palette.textSecondary)
                        Text(tooBig).foregroundStyle(Theme.Palette.danger)
                        Spacer(minLength: 0)
                    }
                    .font(Theme.Typography.line)
                }
                ForEach(lanes) { LaneLine(lane: $0) }
            }
            .padding(.horizontal, RowSpace.side).padding(.bottom, Theme.Space.s)
            if !item.listing.goodFor.isEmpty { RowLine(title: "Good for", value: item.listing.goodFor.joined(separator: ", ")) }
            RowLine(title: "Format", value: item.format)
            if let r = item.fit?.ramBytes { RowLine(title: "Memory", value: Bytes.text(UInt64(r))) }
            if let ref = ExamStore.shared.ref(of: item) {
                GoRow(title: SettingsDesk.name("model.exam"), value: ExamStore.shared.round(of: ref)?.line) {
                    if isSheet { dismiss() }
                    ExamStore.shared.open(ref)
                }
            }
            if let m = item.local, m.loops != nil {
                RowLine(title: "Effort") {
                    EffortSlider(model: m, loops: $loops).frame(maxWidth: 170)
                    Text("\(loops)").foregroundStyle(Theme.Palette.textSecondary).rolling(loops)
                }
                .onAppear { loops = m.loops ?? 1 }
            }
            if let m = item.local {
                RowLine(title: SettingsDesk.name("model.context")) {
                    ContextPicker(model: m) { Text(SettingsDesk.name("model.context")) }.labelsHidden().id(loops).padding(.trailing, -Theme.Space.m)
                }
                .setting("model.context")
            }
            if let repo = item.repo {
                if !ModelScores.of(repo).isEmpty { UnfoldRow(id: "tests.\(item.id)", title: "Test results") { ModelTests(repo: repo) } }
                UnfoldRow(id: "sizes.\(item.id)", title: "Sizes") { ModelSizes(repo: repo) }
                if let url = URL(string: "https://huggingface.co/\(repo)") {
                    Link(destination: url) { RowLine(title: "Model page", value: item.listing.owner) { Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.Palette.textTertiary) } }
                        .buttonStyle(RowStyle())
                }
            }
            buttons.padding(.horizontal, RowSpace.side).padding(.top, Theme.Space.s).padding(.bottom, Theme.Space.l)
        }
    }

    private var tooBig: String {
        if item.fit?.verdict == .noDisk { return "Not enough space left" }
        return item.fit?.ramBytes.map { "Needs \(Bytes.text(UInt64($0))) of memory" } ?? "Too big"
    }

    private var buttons: some View {
        HStack(spacing: Theme.Space.s + 2) {
            if let coming {
                if coming.status != nil { Button(coming.isHeld ? "Go on" : "Pause") { Coming.goOn(item.id) }.buttonStyle(.wideMain) }
                Button("Stop") { withAnimation(Theme.Motion.pane) { Coming.stop(item.id) } }.buttonStyle(.wideQuiet)
            } else if item.isHere {
                Button(isOn && !picks ? "New chat" : "Use", action: choose).buttonStyle(.wideMain)
                if item.local != nil {
                    Button(action: delete) { Text("Delete").foregroundStyle(Theme.Palette.danger) }.buttonStyle(.wideQuiet).frame(maxWidth: 124)
                }
            } else if item.listing.runs != false {
                Button(action: get) { if finding { ProgressView().tint(Theme.Palette.onProminent) } else { Text(size.map { "Get \($0)" } ?? "Get") } }
                    .buttonStyle(.wideMain).disabled(finding)
            }
        }
    }

    private var size: String? {
        if case .pick(let m) = item.kind { return m.size }
        if case .found = item.kind { return nil }   // which of its files comes is found out first
        return item.listing.bytes.map { Bytes.text(UInt64($0)) }
    }
}

/// A line that's written as fast as the model would write it.
private struct LaneLine: View {
    let lane: WritingLane
    @State private var began = Date()
    @State private var isDone = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let words = """
        The sourdough needs one more fold, then forty minutes on the counter. After that it goes into the cold until tomorrow, \
        and you bake it straight from the fridge in a hot pot with the lid on for the first half hour.
        """.split(separator: " ").map(String.init)

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            Image(systemName: lane.symbol).frame(width: 22).foregroundStyle(Theme.Palette.textSecondary)
            TimelineView(.animation(minimumInterval: 1 / 30, paused: isDone || reduceMotion)) { t in
                Text(written(at: t.date)).lineLimit(1).truncationMode(.head).foregroundStyle(Theme.Palette.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityHidden(true)
            Text("\(lane.about ? "~" : "")\(ModelFit.formatSpeed(lane.speed)) tok/s").fontWeight(.semibold).monospacedDigit().foregroundStyle(Theme.Palette.text).fixedSize()
        }
        .font(Theme.Typography.line)
        .frame(minHeight: 30)
        .task {
            began = Date()
            try? await Task.sleep(for: .seconds(5))
            isDone = true
        }
    }

    /// A word is about 1.35 tokens.
    private func written(at now: Date) -> String {
        let past = isDone || reduceMotion ? 5 : max(0, now.timeIntervalSince(began))
        return Self.words.prefix(max(1, Int(past * lane.speed / 1.35))).joined(separator: " ")
    }
}

/// Published results, with who measured them and on which files. A test unfolds to the others
/// that were given it. The numbers are HubKit's ModelScores.swift.
private struct ModelTests: View {
    let repo: String
    @State private var open: Set<String> = []

    var body: some View {
        ForEach(ModelScores.of(repo)) { t in
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        Text(t.line(repo)?.own == true ? "\(t.by), its maker" : t.by).font(Theme.Typography.heading).foregroundStyle(Theme.Palette.text)
                        Text(t.tested.label + (t.thinking ? ", thinking on" : "")).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                    }
                    Spacer(minLength: Theme.Space.m)
                    if let url = URL(string: t.page) {
                        Link(destination: url) {
                            Image(systemName: "arrow.up.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.Palette.textSecondary)
                                .frame(width: Theme.Size.iconButton, height: 30).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Source")
                    }
                }
                ForEach(Array(t.tests.enumerated()), id: \.offset) { i, test in
                    if let mine = t.line(repo)?.scores[i] { result(t, i, test, mine) }
                }
            }
            .padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.m)
        }
    }

    @ViewBuilder private func result(_ t: ScoreTable, _ i: Int, _ test: ScoreTable.Test, _ mine: Double) -> some View {
        let others = t.ranked(i), key = "\(t.id)/\(i)", isOpen = open.contains(key)
        Button {
            withAnimation(Theme.Motion.grow) { if isOpen { open.remove(key) } else { open.insert(key) } }
        } label: {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                    Text(test.about).font(Theme.Typography.line).foregroundStyle(Theme.Palette.text)
                    Text(test.name).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                    Spacer(minLength: 0)
                    Text(ModelScores.format(mine)).font(Theme.Typography.line.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.Palette.text)
                    if others.count > 1 { RowArrow(down: isOpen) }
                }
                .lineLimit(1).minimumScaleFactor(0.85)
                ProgressLine(value: mine / 100)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .disabled(others.count < 2)
        if isOpen {
            ForEach(others) { o in
                let me = o.repo == repo
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    HStack {
                        Text(o.name)
                        Spacer(minLength: Theme.Space.m)
                        Text(ModelScores.format(o.score)).monospacedDigit()
                    }
                    .font(me ? Theme.Typography.meta.weight(.semibold) : Theme.Typography.meta)
                    .foregroundStyle(me ? Theme.Palette.text : Theme.Palette.textSecondary)
                    ProgressLine(value: o.score / 100, color: me ? Theme.Palette.text : Theme.Palette.bar)
                }
                .padding(.leading, Theme.Space.l)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// The files of its page that a phone could run, with how each would do here.
private struct ModelSizes: View {
    let repo: String
    @Environment(ProviderStore.self) private var providers
    @State private var options: HuggingFace.Options?
    @State private var problem: String?
    private let shelf = ModelShelf.shared

    var body: some View {
        VStack(spacing: 0) {
            if let o = options {
                let best = shelf.best(o)?.id
                ForEach(o.variants) { v in line(v, isBest: v.id == best) }
                if let p = o.problem { note(p) }
            } else if problem == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: RowSpace.height)
            }
            if let problem { note(problem) }
        }
        .task {
            do { options = try await shelf.options(repo) } catch { if !Task.isCancelled { problem = Trouble.from(error)?.line ?? error.localizedDescription } }
        }
    }

    private func note(_ s: String) -> some View {
        ErrorNotice(text: s).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, RowSpace.side).padding(.vertical, Theme.Space.s)
    }

    private func line(_ v: HuggingFace.Variant, isBest: Bool) -> some View {
        let fit = ModelShelf.estimate(v.spec, shelf.device), coming = Coming.of(v.id), isHere = providers.localModels.contains { $0.key == v.id }
        return HStack(spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text(v.title).font(Theme.Typography.line.weight(isBest ? .semibold : .regular)).foregroundStyle(Theme.Palette.text)
                HStack(spacing: Theme.Space.s) {
                    Circle().fill(fit.color).frame(width: 6, height: 6)
                    Text(coming?.line ?? [fit.title, Bytes.text(v.entry.totalSizeBytes), fit.runs ? fit.tokensPerSecond.map { "~\(ModelFit.formatSpeed($0)) tok/s" } : nil]
                        .compactMap { $0 }.joined(separator: ", "))
                }
                .font(Theme.Typography.meta).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if isHere {
                Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(Theme.Palette.text)
                    .frame(width: Theme.Size.iconButton).accessibilityLabel("On this phone")
            } else if coming == nil, fit.runs {
                Button { Feel.send(); problem = shelf.get(v.entry) } label: {
                    Image(systemName: "arrow.down.to.line").font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.Palette.text)
                        .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .accessibilityLabel("Get \(v.title)")
            }
        }
        .padding(.leading, RowSpace.side).padding(.trailing, Theme.Space.m)
        .frame(minHeight: RowSpace.height)
    }
}
