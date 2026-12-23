/*
 * RecommendedModels.swift — the short list of recommended models as rows: what each is
 * for, its name and size, how it runs on this phone, and one tap to download the right file.
 * On the Models page and at the top of the Hugging Face screen. The list itself is
 * Models/SuggestedModels.swift; colours and type come from Theme.
 */

import SwiftUI
import HubKit

struct RecommendedModels: View {
    var onAdded: () -> Void = {}

    @State private var device = DeviceProfile.current
    @State private var problem: String?

    var body: some View {
        Section {
            ForEach(SuggestedModels.list(for: device)) { m in
                RecommendedRow(role: m.role, name: m.title, bytes: m.weightBytes, fit: estimate(m.spec),
                               entryId: m.entryId, sees: m.vision, problem: $problem) {
                    let found = try await HuggingFace.options(m.repo)
                    guard let v = m.pick(found.variants) else { throw NotOffered(errorDescription: found.problem ?? "Couldn’t find \(m.title)") }
                    CustomModels.add(v.entry)
                    onAdded()
                    return v.entry
                }
            }
            if let e = SuggestedModels.biggest {
                RecommendedRow(role: "Biggest", name: "Qwen4 35B", bytes: e.totalSizeBytes, fit: estimate(SuggestedModels.spec(e)),
                               entryId: e.id, sees: false, problem: $problem) { e }
            }
            if let problem { ErrorNotice(text: problem) }
        } header: {
            Text("Recommended")
        }
        .task {
            await DeviceProfile.measureIfNeeded()
            device = DeviceProfile.current
        }
    }

    private func estimate(_ spec: ModelSpec) -> FitEstimate {
        ModelFit.estimate(spec, on: device, calibration: ModelSpeeds.calibration(spec.runtime))
    }
}

private struct NotOffered: LocalizedError { let errorDescription: String? }

private struct RecommendedRow: View {
    let role: String
    let name: String
    let bytes: UInt64
    let fit: FitEstimate
    let entryId: String
    let sees: Bool
    @Binding var problem: String?
    /// What to download; looks the repo up first when it's on Hugging Face.
    let find: () async throws -> CatalogEntry

    @State private var finding = false
    private let downloads = DownloadManager.shared

    private var size: String {
        let gb = Double(bytes) / 1e9
        return String(format: gb >= 10 ? "%.0f GB" : "%.1f GB", gb)
    }

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(role).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                HStack(spacing: Theme.Space.xs) {
                    Text("\(name), \(size)").lineLimit(1)
                    if sees { Image(systemName: "photo").accessibilityLabel("Reads photos") }
                }
                .font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                FitBadge(fit: fit)
            }
            Spacer(minLength: 0)
            state
        }
        .padding(.vertical, Theme.Space.xxs)
    }

    @ViewBuilder private var state: some View {
        let active = downloads.activeDownload.flatMap { $0.catalogId == entryId && $0.status != .complete ? $0.status : nil }
        if finding {
            ProgressView()
        } else if let active {
            word(active == .downloading ? "\(min(99, Int(downloads.overallProgress * 100)))%" : active == .paused ? "Paused" : "Stopped")
        } else if downloads.isQueued(entryId) {
            word("Waiting")
        } else if downloads.isModelDownloaded(entryId) {
            Image(systemName: "checkmark").font(Theme.Typography.body).foregroundStyle(Theme.Palette.textSecondary)
                .accessibilityLabel("Downloaded")
        } else {
            Button { Task { await get() } } label: {
                Image(systemName: "arrow.down.circle").font(.system(size: 24, weight: .light))
                    .foregroundStyle(Theme.Palette.text)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(!fit.runs)
            .opacity(fit.runs ? 1 : 0.35)
            .accessibilityLabel("Download \(name)")
        }
    }

    private func word(_ s: String) -> some View {
        Text(s).font(Theme.Typography.meta).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
    }

    private func get() async {
        finding = true
        defer { finding = false }
        problem = nil
        do {
            downloads.startDownload(entry: try await find())
            problem = downloads.error
        } catch { problem = error.localizedDescription }
    }
}
