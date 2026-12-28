/*
 * PhotoSearchView.swift — Settings → Photo search: index status and a search box.
 * Styling comes from Theme / Components.
 */

import SwiftUI

struct PhotoSearchView: View {
    @State private var indexer = PhotoIndexer.shared
    @State private var query = ""
    @State private var hits: [PhotoHit] = []
    @State private var showing: PhotoHit?
    @State private var screenshotsOnly = PhotoIndexer.shared.screenshotsOnly

    var body: some View {
        List {
            SettingsGroup {
                if indexer.total > 0 || indexer.done > 0 {
                    VStack(alignment: .leading, spacing: Theme.Space.s) {
                        ProgressLine(value: Double(indexer.done) / Double(max(indexer.total, 1)))
                        Text("\(indexer.done.formatted()) of \(indexer.total.formatted()) pictures")
                            .font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                    }
                }
                if indexer.running {
                    Button("Pause", systemImage: "pause.fill") { indexer.stop() }
                } else {
                    Button(indexer.done == 0 ? "Read my photos" : "Continue reading", systemImage: "text.viewfinder") {
                        Task { await indexer.start() }
                    }
                }
                Toggle("Screenshots only", isOn: $screenshotsOnly)
                    .onChange(of: screenshotsOnly) { _, v in
                        indexer.screenshotsOnly = v
                        Task { await indexer.refreshCounts() }
                    }
                if let m = indexer.message { ErrorNotice(text: m) }
            }
            if indexer.done > 0 {
                SettingsGroup(title: "Search") {
                    TextField("Words in the picture", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    ForEach(hits) { h in
                        Button { showing = h } label: { HitRow(hit: h) }.buttonStyle(.plain)
                    }
                }
            }
            if indexer.done > 0 && !indexer.running {
                SettingsGroup {
                    Button("Clear the index", role: .destructive) { Task { await indexer.reset() } }
                }
            }
        }
        .settingsPage()
        .navigationTitle("Photo search")
        .navigationBarTitleDisplayMode(.inline)
        .task { await indexer.refreshCounts() }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            hits = query.count < 2 ? [] : await PhotoTextIndex.shared.search(query, limit: 30)
        }
        .sheet(item: $showing) { PhotoViewer(hit: $0) }
    }
}

private struct HitRow: View {
    let hit: PhotoHit
    @State private var image: UIImage?

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            Group {
                if let image { Image(uiImage: image).resizable().scaledToFill() } else { Theme.Palette.surface }
            }
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small))
            VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                Text(hit.snippet).font(Theme.Typography.secondary).lineLimit(3)
                Text((hit.screenshot ? "Screenshot · " : "Photo · ") + (hit.date?.formatted(date: .abbreviated, time: .shortened) ?? ""))
                    .font(Theme.Typography.tiny).foregroundStyle(Theme.Palette.textSecondary)
            }
        }
        .task(id: hit.id) { image = await PhotoIndexer.thumbnail(hit.id, side: 160) }
    }
}

/// One of them, large.
struct PhotoViewer: View {
    let hit: PhotoHit
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?

    var body: some View {
        NavigationStack {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                if let image {
                    ToolbarItem(placement: .topBarLeading) {
                        ShareLink(item: Image(uiImage: image), preview: SharePreview("Photo", image: Image(uiImage: image)))
                    }
                }
            }
        }
        .task { image = await PhotoIndexer.thumbnail(hit.id, side: 2400) }
    }
}
