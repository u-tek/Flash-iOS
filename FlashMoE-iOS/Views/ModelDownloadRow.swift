/*
 * ModelDownloadRow.swift — a model that can be downloaded: its name, its size, and where the
 * download is. The button, the bar and Pause / Cancel are the same as for picture models.
 */

import SwiftUI

struct ModelDownloadRow: View {
    let entry: CatalogEntry
    let downloadManager: DownloadManager
    let isDownloaded: Bool
    /// From a quick Hugging Face check when the list opens; .unknown until it answers.
    var availability: HuggingFace.RepoStatus = .unknown
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.m) {
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text(entry.displayName).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(2)
                    Text("\(Bytes.text(entry.totalSizeBytes)), \(entry.quantization)")
                        .font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
                    if let note { Text(note).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.fitWarn) }
                }
                Spacer(minLength: 0)
                DownloadBadge(id: entry.id, name: entry.displayName, isHere: isDownloaded, problem: $problem) {
                    await start()
                }
                .disabled(availability == .missing)
            }
            DownloadLine(id: entry.id, problem: $problem)
            if let problem { ErrorNotice(text: problem) }
        }
        .contextMenu {
            if isDownloaded {
                Button("Delete", systemImage: "trash", role: .destructive) { downloadManager.deleteModel(catalogId: entry.id) }
            }
        }
    }

    @MainActor private func start() async { downloadManager.startDownload(entry: entry) }

    private var note: String? {
        guard !isDownloaded else { return nil }
        switch availability {
        case .missing: return "Not uploaded to \(entry.sourceName) yet"
        case .needsAccess: return "Needs a Hugging Face token"
        default: return nil
        }
    }
}

/// Sizes and speeds in words.
enum Bytes {
    static func text(_ n: UInt64) -> String { ByteCountFormatter.string(fromByteCount: Int64(clamping: n), countStyle: .file) }

    /// "1.2 of 3.4 GB, 45 MB/s"
    static func progress(_ got: UInt64, of all: UInt64, perSecond: Double) -> String {
        guard all > 0 else { return text(got) }
        let speed = perSecond > 0 ? ", \(text(UInt64(perSecond)))/s" : ""
        return "\(text(got)) of \(text(all))\(speed)"
    }
}
