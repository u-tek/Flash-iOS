/*
 * DiffusionModels.swift — the picture models on the phone: which are here, which one Create
 * draws with, and getting and deleting them. They are ComfyUI's packs (ComfyPacks). Downloads
 * go through the app's DownloadManager like any model.
 */

import Foundation
import HubKit
import ComfyEngine

enum DiffusionCatalog {
    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    static func folder(_ id: String) -> URL { documents.appendingPathComponent(id) }

    /// Everything Create can draw with.
    static func onThisPhone() -> [ComfyPack] { ComfyPacks.listed.filter(ComfyPacks.isInstalled) }

    /// Makes a model Create's model. One that's still downloading takes over once it's ready.
    static func choose(_ p: ComfyPack) { UserDefaults.standard.set(p.id, forKey: "studio.model") }

    /// Starts downloading a model (DownloadManager shows the progress).
    @MainActor
    static func download(_ p: ComfyPack) async throws {
        DownloadManager.shared.startDownload(entry: try await ComfyPacks.entry(for: p))
        if let err = DownloadManager.shared.error, DownloadManager.shared.activeDownload?.catalogId != p.id {
            throw DiffusionError(err)
        }
    }

    /// Deletes a model, freeing it first.
    @MainActor
    static func delete(_ p: ComfyPack) {
        EngineModels.shared.unloadAll()
        DownloadManager.shared.deleteModel(catalogId: p.id)
    }

    // MARK: - Models from before

    /// A Stable Diffusion model, from when the app could draw with those: all that's left to do is delete it.
    struct Old: Identifiable {
        let id: String
        let name: String
        let bytes: UInt64
    }

    static func old() -> [Old] {
        ((try? FileManager.default.contentsOfDirectory(atPath: documents.path)) ?? []).sorted().compactMap { id in
            guard let info = try? Data(contentsOf: folder(id).appendingPathComponent(".diffusion.json")) else { return nil }
            return Old(id: id, name: JSONValue.parse(info)?["name"]?.stringValue ?? id, bytes: ModelScanner.directorySize(at: folder(id).path))
        }
    }

    @MainActor
    static func delete(_ old: Old) {
        let downloads = DownloadManager.shared
        downloads.unqueue(old.id)
        if downloads.activeDownload?.catalogId == old.id { downloads.cancelDownload() } else { downloads.deleteModel(catalogId: old.id) }
    }
}

struct DiffusionError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
