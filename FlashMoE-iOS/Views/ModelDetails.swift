/*
 * ModelDetails.swift — one recommended model: what it's good for, its size and speed on this
 * phone, and its published results, each with who measured it and on which files. A test
 * opens to the other models that tester gave it to. Numbers: HubKit's ModelScores.swift.
 */

import SwiftUI
import HubKit

struct ModelDetails: View {
    let model: RecommendedModel
    var onAdded: () -> Void = {}

    @State private var device = DeviceProfile.current
    @State private var finding = false
    @State private var problem: String?
    /// "liquid/2": the tests that show the other models
    @State private var open: Set<String> = []

    private var fit: FitEstimate { model.fit(on: device) }
    private var tables: [ScoreTable] { ModelScores.of(model.repo) }

    var body: some View {
        List {
            SettingsGroup {
                fact("Good for", model.goodFor.joined(separator: ", "))
                fact("Download", model.size)
                fact("Memory", fit.ramBytes.map { String(format: "%.1f GB", Double($0) / 1_073_741_824) } ?? "Unknown")
                LabeledContent { FitBadge(fit: fit) } label: { Text("On this phone").foregroundStyle(Theme.Palette.textSecondary) }
                if let q = ModelFit.quality(model.spec), model.spec.runtime != .flashMoE { fact("Quality", q.label) }
                if let problem { ErrorNotice(text: problem) }
            }
            .font(Theme.Typography.line)
            Section { download }
                .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            ForEach(tables) { results($0) }
            SettingsGroup {
                link("Model page", "https://huggingface.co/\(model.repo)")
                NavigationLink { ModelRepoView(repo: model.repo, info: nil, onAdded: onAdded) } label: { Text("Other sizes") }
            }
            .font(Theme.Typography.line)
        }
        .settingsPage()
        .navigationTitle(model.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if UIDemo.scene == "pick", let t = tables.first(where: { $0.lines.count > 2 && $0.tests.count > 1 }) { open = [key(t, 2)] } }
        .task {
            await DeviceProfile.measureIfNeeded()
            device = DeviceProfile.current
        }
    }

    // MARK: facts

    private func fact(_ name: String, _ value: String) -> some View {
        LabeledContent {
            Text(value).foregroundStyle(Theme.Palette.text).monospacedDigit().multilineTextAlignment(.trailing)
        } label: { Text(name).foregroundStyle(Theme.Palette.textSecondary) }
    }

    private func link(_ name: String, _ url: String) -> some View {
        Link(destination: URL(string: url)!) {
            HStack {
                Text(name)
                Spacer(minLength: Theme.Space.m)
                Image(systemName: "arrow.up.right").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textTertiary)
            }
            .foregroundStyle(Theme.Palette.text)
        }
    }

    @ViewBuilder private var download: some View {
        let stage = model.stage
        Button {
            Task {
                finding = true
                problem = await model.get()
                finding = false
                if problem == nil { onAdded() }
            }
        } label: {
            switch stage {
            case .none: if finding { ProgressView() } else { Text("Download") }
            case .waiting: Text("Waiting")
            case .coming(let s): Text(s).monospacedDigit()
            case .here: Text("Downloaded")
            }
        }
        .buttonStyle(.wideMain)
        .disabled(stage != .none || finding || !fit.runs)
    }

    // MARK: results

    private func results(_ t: ScoreTable) -> some View {
        Section {
            ForEach(Array(t.tests.enumerated()), id: \.offset) { i, test in
                if let mine = t.line(model.repo)?.scores[i] { result(t, i, test, mine) }
            }
            link("Source", t.page).font(Theme.Typography.line)
        } header: {
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text(t.line(model.repo)?.own == true ? "\(t.by), its maker" : t.by)
                Text(t.tested.label + (t.thinking ? ", thinking on" : "")).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
            }
        }.groupRows()
    }

    @ViewBuilder private func result(_ t: ScoreTable, _ i: Int, _ test: ScoreTable.Test, _ mine: Double) -> some View {
        let others = t.ranked(i)
        let head = VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                Text(test.about).font(Theme.Typography.line).foregroundStyle(Theme.Palette.text)
                Text(test.name).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                Spacer(minLength: 0)
                Text(ModelScores.format(mine)).font(Theme.Typography.line.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.Palette.text)
            }
            .lineLimit(1).minimumScaleFactor(0.85)
            ProgressLine(value: mine / 100)
        }
        .padding(.vertical, Theme.Space.xxs)
        .accessibilityElement(children: .combine)
        if others.count > 1 {
            DisclosureGroup(isExpanded: isOpen(key(t, i))) {
                ForEach(others) { o in
                    let me = o.repo == model.repo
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
                    .accessibilityElement(children: .combine)
                }
            } label: { head }
            .tint(Theme.Palette.textSecondary)
        } else {
            head
        }
    }

    private func key(_ t: ScoreTable, _ i: Int) -> String { "\(t.id)/\(i)" }

    private func isOpen(_ k: String) -> Binding<Bool> {
        Binding { open.contains(k) } set: { on in if on { open.insert(k) } else { open.remove(k) } }
    }
}
