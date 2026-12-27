/*
 * RecommendedModels.swift — getting a recommended model: its size and fit here, its download,
 * and the card that offers one when there's none yet. The list is Models/SuggestedModels.swift;
 * the page with all of them is Hub/Views/ModelsPage.swift.
 */

import SwiftUI
import HubKit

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

    /// Looks it up and starts its download; returns what went wrong.
    @MainActor func get() async -> String? {
        do {
            DownloadManager.shared.startDownload(entry: try await find())
            return DownloadManager.shared.error
        } catch { return error.localizedDescription }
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
