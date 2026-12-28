/*
 * SongModel.swift — ACE Music V1 Flash on the phone: what's downloaded, where the engine looks
 * for it, and the one time it's made smaller. The download is 7.75 GB; the sound model in it
 * comes at 16 bits and is packed to 8 on the phone (MusicFiles.pack), which needs room for both
 * until it's done. Making songs is SongMaker.
 *
 * Its licence allows the owner's own use. When anyone else gets the app, "ACE Music" has to be
 * linked to `site` on the music page, the about page and in the README.
 */

import Foundation
import ComfyEngine

enum SongModel {
    static let id = "music-ace-flash"
    static let name = "ACE Music Flash"
    static let repo = "ACE-Music/ACE-Music-V1-Flash"
    static let site = URL(string: "https://acemusic.ai")!
    static let download: UInt64 = 7_755_000_000
    /// free space for the download and the smaller copy next to it
    static let room: UInt64 = 11_000_000_000
    static let kept: UInt64 = 5_000_000_000

    static var folder: URL { DiffusionCatalog.folder(id) }
    static var isHere: Bool { LocalModelMarker.read(folder.path) != nil }
    static var isPacked: Bool { MusicFiles.isPacked(folder) }

    /// Its folders on Hugging Face, and what the engine calls them.
    private static let folders = [("lm-mlx-4bit/", "lm/"), ("dit/", "dit/"), ("decoder/", "decoder/")]
    private static let needed = ["lm/config.json", "lm/model.safetensors", "lm/tokenizer.json", "lm/tokenizer_config.json", "lm/loop/config.json", "lm/loop/weights.safetensors",
                                 "dit/config.json", "dit/weights.safetensors", "dit/tokenizer/tokenizer.json", "dit/tokenizer/tokenizer_config.json",
                                 "decoder/config.json", "decoder/weights.safetensors"]

    static func entry() async throws -> CatalogEntry {
        let files = try await HuggingFace.files(repo).compactMap { f -> RepoFile? in
            guard let (theirs, ours) = folders.first(where: { f.filename.hasPrefix($0.0) }) else { return nil }
            return RepoFile(filename: ours + f.filename.dropFirst(theirs.count), sizeBytes: f.sizeBytes, url: "https://huggingface.co/\(repo)/resolve/main/\(f.filename)")
        }
        let names = Set(files.map(\.filename))
        if let gone = needed.first(where: { !names.contains($0) }) { throw DiffusionError("\(gone) isn't in \(repo) any more.") }
        return CatalogEntry(id: id, displayName: name, repoId: repo, description: "", totalSizeBytes: files.reduce(0) { $0 + $1.sizeBytes },
                            quantization: "MLX", expertLayers: 0, files: files, runtime: "music")
    }

    @MainActor static func startDownload() async throws {
        let free = (try? DiffusionCatalog.documents.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
        guard free >= Int64(room) else {
            let f = ByteCountFormatter()
            throw DiffusionError("Not enough space: \(f.string(fromByteCount: Int64(room))) needed, \(f.string(fromByteCount: free)) free")
        }
        DownloadManager.shared.startDownload(entry: try await entry())
        if let e = DownloadManager.shared.error, DownloadManager.shared.activeDownload?.catalogId != id { throw DiffusionError(e) }
    }

    @MainActor static func delete() async {
        await SongMaker.shared.giveWay()
        DownloadManager.shared.deleteModel(catalogId: id)
        SongMaker.shared.refresh()
    }
}
