/*
 * ModelArrival.swift — the model you picked while it's still downloading: what Home says
 * ("Qwen3.5 4B, 27%") and how far the light behind the ask box has filled. Until it's here
 * another model answers (ProviderStore.resolvedDefault).
 */

import SwiftUI
import Observation
import HubKit

@MainActor @Observable
final class ModelArrival {
    static let shared = ModelArrival()

    enum Step: Equatable {
        case downloading(Int)   // percent
        case waiting            // behind another download
        case stopped            // paused or failed
    }

    struct Model: Equatable {
        var ref: ModelRef
        var title: String
        var step: Step

        /// Home's line.
        var words: String {
            switch step {
            case .downloading(let p): return "\(title), \(p)%"
            case .waiting: return "\(title), waiting"
            case .stopped: return "\(title), \(DownloadManager.shared.lostConnection ? "connection lost" : "download stopped")"
            }
        }

        /// What the light behind the ask box shows.
        var light: LightState {
            switch step {
            case .downloading(let p): return .arriving(Double(p) / 100)
            case .waiting: return .arriving(0)
            case .stopped: return .error
            }
        }
    }

    /// nil once it's on the phone (or nothing is on its way)
    private(set) var model: Model?

    /// Look again: the default model, if a download is bringing it.
    func look(_ providers: ProviderStore) {
        if UIDemo.isOn { return }
        let now = arriving(providers)
        if now != model { model = now }
    }

    private func arriving(_ providers: ProviderStore) -> Model? {
        guard let ref = providers.defaultModel, ref.providerId == ProviderStore.onDeviceId,
              !providers.localModels.contains(where: { $0.name == ref.model }) else { return nil }
        let d = DownloadManager.shared
        let title = ModelTitle.short(ref.model)
        if let a = d.activeDownload, a.status != .complete,
           let e = ModelCatalog.all.first(where: { $0.id == a.catalogId }), Self.localName(e) == ref.model {
            return Model(ref: ref, title: title,
                         step: a.status == .downloading ? .downloading(min(99, Int(d.overallProgress * 100))) : .stopped)
        }
        if d.queue.contains(where: { Self.localName($0) == ref.model }) { return Model(ref: ref, title: title, step: .waiting) }
        return nil
    }

    /// Its name in the list of models on the phone, once it's there (ModelScanner).
    static func localName(_ e: CatalogEntry) -> String { e.engine == .flashMoE ? e.id : e.displayName }

    /// Screenshot mode.
    func demo(_ percent: Int) { model = Model(ref: UIDemo.model, title: "Qwen3.5 4B", step: .downloading(percent)) }
}

/// Keeps ModelArrival up to date: a look a second while a model downloads, none otherwise.
/// When one finishes, the list of models on the phone is read again.
struct ArrivalWatcher: View {
    @Environment(ProviderStore.self) private var providers
    @State private var downloads = DownloadManager.shared

    private struct Key: Equatable {
        var id: String?
        var status: DownloadStatus?
        var queued: Int
        var here: Int
        var chosen: ModelRef?
    }

    var body: some View {
        let d = downloads.activeDownload
        Color.clear
            .task(id: Key(id: d?.catalogId, status: d?.status, queued: downloads.queue.count,
                          here: providers.localModels.count, chosen: providers.defaultModel)) {
                if downloads.activeDownload?.status == .complete { await providers.refreshLocalModels() }
                ModelArrival.shared.look(providers)
                HubServices.shared.runner.answerKept()
                while !Task.isCancelled, ModelArrival.shared.model != nil, downloads.activeDownload?.status == .downloading {
                    try? await Task.sleep(for: .seconds(1))
                    ModelArrival.shared.look(providers)
                }
            }
            .accessibilityHidden(true)
    }
}
