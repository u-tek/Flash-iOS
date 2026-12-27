/*
 * RecommendedModels.swift — the recommended models as rows: what each is good for, its size,
 * how it runs on this phone, and one tap to download the right file. On the Models page and
 * at the top of the Hugging Face screen, grouped by purpose; the model picker shows the same
 * ones in its own rows. Tapping one opens Views/ModelDetails.swift. The list itself is
 * Models/SuggestedModels.swift; colours and type come from Theme.
 */

import SwiftUI
import HubKit

struct RecommendedModels: View {
    var onAdded: () -> Void = {}

    @State private var device = DeviceProfile.current
    @State private var problem: String?

    var body: some View {
        let groups = SuggestedModels.groups(for: device)
        ForEach(groups) { group in
            SettingsGroup(title: group.purpose.rawValue) {
                ForEach(group.models) { m in
                    NavigationLink { ModelDetails(model: m, onAdded: onAdded) } label: {
                        RecommendedRow(model: m, fit: m.fit(on: device), problem: $problem, onAdded: onAdded)
                    }
                }
            }
            .task {
                guard group.purpose == groups.first?.purpose else { return }   // once is enough
                await DeviceProfile.measureIfNeeded()
                device = DeviceProfile.current
            }
        }
        if let problem { SettingsGroup { ErrorNotice(text: problem) } }
    }
}

extension RecommendedModel {
    /// How it runs on this phone.
    func fit(on device: DeviceSpec) -> FitEstimate {
        ModelFit.estimate(spec, on: device, calibration: ModelSpeeds.calibration(spec.runtime))
    }

    /// "3.2 GB", with the helper that follows it
    var size: String {
        let gb = Double(bytes + (SpeedHelpers.of(repo)?.bytes ?? 0)) / 1e9
        return String(format: gb >= 10 ? "%.0f GB" : "%.1f GB", gb)
    }

    enum Stage: Equatable { case none, waiting, coming(String), here }

    /// Where its download is.
    @MainActor var stage: Stage {
        let downloads = DownloadManager.shared
        if let d = downloads.activeDownload, d.catalogId == id, d.status != .complete {
            return .coming(d.status == .downloading ? "\(min(99, Int(downloads.overallProgress * 100)))%" : d.status == .paused ? "Paused" : "Stopped")
        }
        if downloads.isQueued(id) { return .waiting }
        return downloads.isModelDownloaded(id) ? .here : .none
    }

    /// Looks it up and starts its download; returns what went wrong.
    @MainActor func get() async -> String? {
        do {
            DownloadManager.shared.startDownload(entry: try await find())
            return DownloadManager.shared.error
        } catch { return error.localizedDescription }
    }
}

private struct RecommendedRow: View {
    let model: RecommendedModel
    let fit: FitEstimate
    @Binding var problem: String?
    let onAdded: () -> Void

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                HStack(spacing: Theme.Space.s) {
                    Text(model.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(1)
                    if model.vision { ImagesMark() }
                }
                Text(model.goodFor.joined(separator: ", ")).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                HStack(spacing: Theme.Space.s) {
                    FitBadge(fit: fit)
                    Text(model.size).font(Theme.Typography.tiny).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            GetModelButton(model: model, fit: fit, problem: $problem, onAdded: onAdded)
        }
        .padding(.vertical, Theme.Space.xxs)
    }
}

/// The end of a recommended model's row: a button to download it, how far it is, or that it's here.
struct GetModelButton: View {
    let model: RecommendedModel
    let fit: FitEstimate
    @Binding var problem: String?
    var onAdded: () -> Void = {}

    @State private var finding = false

    var body: some View {
        if finding {
            ProgressView().frame(width: 44, height: 44)
        } else {
            switch model.stage {
            case .coming(let s): word(s)
            case .waiting: word("Waiting")
            case .here:
                Image(systemName: "checkmark").font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary)
                    .accessibilityLabel("Downloaded")
            case .none:
                Button { Task { await get() } } label: {
                    Image(systemName: "arrow.down.circle").font(.system(size: 24, weight: .light))
                        .foregroundStyle(Theme.Palette.text)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(!fit.runs)
                .opacity(fit.runs ? 1 : 0.35)
                .accessibilityLabel("Download \(model.name)")
            }
        }
    }

    private func word(_ s: String) -> some View {
        Text(s).font(Theme.Typography.meta).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
    }

    private func get() async {
        finding = true
        defer { finding = false }
        problem = await model.get()
        if problem == nil { onAdded() }
    }
}

/// In place of an answer when there's no model yet: a good one, and the button to get it. The
/// question is answered as soon as it's here.
struct GetModelCard: View {
    @Environment(ProviderStore.self) private var providers
    @State private var finding = false
    @State private var problem: String?
    @State private var arrival = ModelArrival.shared

    private var model: RecommendedModel? {
        let here = DeviceProfile.current
        return SuggestedModels.groups(for: here).first?.models.first { $0.fit(on: here).runs }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.m + 3) {
                if let a = arrival.model {
                    tile(a.title, line(a.step), progress: share(a.step))
                    Spacer(minLength: 0)
                    if a.step == .stopped { Button("Go on") { DownloadManager.shared.resumeDownload() }.buttonStyle(.pillMain) }
                } else if let model {
                    tile(model.name, model.size, progress: nil)
                    Spacer(minLength: 0)
                    Button { get(model) } label: {
                        if finding { ProgressView().tint(Theme.Palette.onProminent) } else { Text("Get") }
                    }
                    .buttonStyle(.pillMain)
                    .disabled(finding)
                }
            }
            if let problem { ErrorNotice(text: problem) }
        }
        .padding(Theme.Space.m + 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
        .animation(Theme.Motion.quick, value: arrival.model)
    }

    @ViewBuilder private func tile(_ name: String, _ line: String, progress: Double?) -> some View {
        ListTile(symbol: "cpu", strong: true).overlay { if let progress { StateRing(progress: progress) } }
        VStack(alignment: .leading, spacing: Theme.Space.xxs) {
            Text(name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
            Text(line).font(Theme.Typography.line).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary).contentTransition(.numericText())
        }
        .lineLimit(1)
    }

    private func line(_ s: ModelArrival.Step) -> String {
        let d = DownloadManager.shared
        switch s {
        case .waiting: return "Waiting"
        case .downloading: return Bytes.progress(d.bytesDownloaded, of: d.totalBytes, perSecond: d.downloadSpeed)
        case .stopped: return d.lostConnection ? "Connection lost, \(Bytes.progress(d.bytesDownloaded, of: d.totalBytes, perSecond: 0))" : "Download stopped"
        }
    }

    private func share(_ s: ModelArrival.Step) -> Double { if case .downloading(let p) = s { return Double(p) / 100 }; return 0 }

    private func get(_ m: RecommendedModel) {
        guard !finding else { return }
        finding = true
        problem = nil
        Task {
            defer { finding = false }
            do {
                let e = try await m.find()
                DownloadManager.shared.startDownload(entry: e)
                if let why = DownloadManager.shared.error { problem = why; return }
                providers.defaultModel = ModelRef(providerId: ProviderStore.onDeviceId, model: ModelArrival.localName(e))
                ModelArrival.shared.look(providers)
            } catch { problem = Trouble.from(error)?.line ?? error.localizedDescription }
        }
    }
}
