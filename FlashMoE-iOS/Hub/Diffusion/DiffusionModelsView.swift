/*
 * DiffusionModelsView.swift — Create's models: the ones on this phone (tap one to draw with
 * it), Z-Image, MOSS-Image and FLUX.2 klein to download, and one row that opens the Core ML
 * Stable Diffusion models and the Hugging Face search. ImageModelRow is one model with its
 * download.
 */

import SwiftUI
import HubKit

struct DiffusionModelsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("studio.model") private var chosen = ""
    @State private var downloads = DownloadManager.shared
    @State private var installed = DiffusionCatalog.onThisPhone()
    @State private var problem: String?

    private var current: String? { (installed.first { $0.id == chosen } ?? installed.first)?.id }

    var body: some View {
        let packs = ComfyPacks.listed.map(\.model).filter { p in !installed.contains { $0.id == p.id } }
        NavigationStack {
            List {
                if !installed.isEmpty {
                    SettingsGroup(title: "On this phone") {
                        ForEach(installed) { m in
                            ImageModelRow(model: m, problem: $problem, isChosen: m.id == current,
                                          onUse: { DiffusionCatalog.choose(m) }, onDelete: reload)
                        }
                    }
                }
                if !packs.isEmpty {
                    SettingsGroup(title: "Recommended") {
                        ForEach(packs) { m in ImageModelRow(model: m, problem: $problem, onGet: { DiffusionCatalog.choose(m) }) }
                    }
                }
                // a Core ML model on its way, from the page below
                ForEach(DiffusionCatalog.onTheWay(downloads)) { ImageModelRow(model: $0, problem: $problem) }
                SettingsGroup(title: "Songs") { SongModelRow(problem: $problem) }
                if let problem { ErrorNotice(text: problem) }
                SettingsGroup {
                    NavigationLink("Stable Diffusion and Hugging Face") { CoreMLModelsPage() }
                }
            }
            .settingsPage()
            .navigationTitle("Models")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear(perform: reload)
            .onChange(of: downloads.activeDownload?.status) { reload() }
        }
    }

    private func reload() { installed = DiffusionCatalog.onThisPhone() }
}

/// One picture model: its name and size, and its download or, once it's here, whether it's
/// the one in use, and a button to delete it.
struct ImageModelRow: View {
    let model: DiffusionModel
    @Binding var problem: String?
    var isChosen = false
    /// Tapping an installed model; nil when the list isn't for choosing.
    var onUse: (() -> Void)? = nil
    /// Its download has started.
    var onGet: () -> Void = {}
    var onDelete: () -> Void = {}

    @State private var deletions = 0
    @State private var deleting = false
    private let downloads = DownloadManager.shared

    private var download: DownloadState? {
        downloads.activeDownload.flatMap { $0.catalogId == model.id && $0.status != .complete ? $0 : nil }
    }
    private var tooBig: Bool {
        Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824 + 0.5 < model.minRAMGB
    }

    var body: some View {
        let _ = deletions
        let here = download == nil && DiffusionCatalog.isInstalled(model.id)
        HStack(spacing: Theme.Space.s) {
            if here, let onUse {
                Button(action: onUse) { content(here).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
            } else {
                content(here)
            }
            if here { DeleteBadge(name: model.name) { deleting = true } }
        }
        .padding(.vertical, Theme.Space.xxs)
        .alert("Delete \(model.name)?", isPresented: $deleting) {
            Button("Delete", role: .destructive, action: delete)
            Button("Cancel", role: .cancel) {}
        }
    }

    private func delete() {
        DiffusionCatalog.delete(model.id)
        deletions += 1
        onDelete()
    }

    private func content(_ here: Bool) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.m) {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text(model.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                    Text(model.sizeText).font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                    if tooBig {
                        Label("Needs \(Int(model.minRAMGB)) GB of memory", systemImage: "exclamationmark.triangle")
                            .font(Theme.Typography.meta).foregroundStyle(Theme.Palette.fitWarn)
                    }
                }
                Spacer(minLength: 0)
                DownloadBadge(id: model.id, name: model.name, isHere: here, problem: $problem,
                              tick: onUse == nil ? Theme.Palette.textSecondary : isChosen ? Theme.Palette.text : nil,
                              tickLabel: onUse == nil ? "Downloaded" : "In use") {
                    try await DiffusionCatalog.download(model)
                    onGet()
                }
            }
            DownloadLine(id: model.id, problem: $problem)
        }
    }
}

/// Deletes a model that's here, at the end of its row.
struct DeleteBadge: View {
    let name: String
    let delete: () -> Void
    var body: some View {
        Button(action: delete) {
            Image(systemName: "trash").font(.system(size: 17)).foregroundStyle(Theme.Palette.danger)
                .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Delete \(name)")
    }
}

/// Where a download is, at the end of its row: a button to get it, how far it is, or a tick.
struct DownloadBadge: View {
    let id: String
    let name: String
    let isHere: Bool
    @Binding var problem: String?
    /// The tick for something that's here (nil: none).
    var tick: Color? = Theme.Palette.textSecondary
    var tickLabel = "Downloaded"
    let get: () async throws -> Void
    @State private var finding = false
    private let downloads = DownloadManager.shared

    var body: some View {
        if finding {
            ProgressView()
        } else if let d = downloads.activeDownload, d.catalogId == id, d.status != .complete {
            switch d.status {
            case .downloading, .complete: word("\(min(99, Int(downloads.overallProgress * 100)))%")
            case .paused: word("Paused")
            case .failed: word("Stopped")
            }
        } else if downloads.isQueued(id) {
            HStack(spacing: Theme.Space.m) {
                word("Waiting")
                Button("Cancel") { downloads.unqueue(id) }.font(Theme.Typography.line)
            }
            .buttonStyle(.borderless)
        } else if isHere {
            if let tick {
                Image(systemName: "checkmark").font(Theme.Typography.rowTitle).foregroundStyle(tick).accessibilityLabel(tickLabel)
            }
        } else {
            Button {
                Task {
                    finding = true
                    problem = nil
                    do { try await get() } catch { problem = error.localizedDescription }
                    finding = false
                }
            } label: {
                Image(systemName: "arrow.down.circle").font(.system(size: 24, weight: .light))
                    .foregroundStyle(Theme.Palette.text)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Download \(name)")
        }
    }

    private func word(_ s: String) -> some View {
        Text(s).font(Theme.Typography.meta).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary)
    }
}

/// The line, error and buttons under a row while it's downloading.
struct DownloadLine: View {
    let id: String
    @Binding var problem: String?
    private let downloads = DownloadManager.shared

    var body: some View {
        if let d = downloads.activeDownload, d.catalogId == id, d.status != .complete {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                ProgressLine(value: downloads.overallProgress)
                if d.status == .failed, let why = d.errorMessage {
                    ErrorNotice(text: downloads.lostConnection ? "Connection lost, \(Bytes.progress(downloads.bytesDownloaded, of: downloads.totalBytes, perSecond: 0))" : why)
                }
                HStack(spacing: Theme.Space.l) {
                    if d.status == .downloading {
                        Button("Pause") { downloads.pauseDownload() }
                    } else {
                        Button("Go on") {
                            downloads.resumeDownload()
                            problem = downloads.error
                        }
                    }
                    Text(downloads.lostConnection ? "" : Bytes.progress(downloads.bytesDownloaded, of: downloads.totalBytes, perSecond: d.status == .downloading ? downloads.downloadSpeed : 0))
                        .font(Theme.Typography.meta).monospacedDigit().foregroundStyle(Theme.Palette.textSecondary).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Button("Cancel", role: .destructive) { downloads.cancelDownload() }
                }
                .font(Theme.Typography.line)
                .buttonStyle(.borderless)
            }
        }
    }
}

/// The Core ML Stable Diffusion models: a few that are known to work, and any on Hugging Face.
private struct CoreMLModelsPage: View {
    @State private var downloads = DownloadManager.shared
    @State private var query = ""
    @State private var results: [HuggingFace.ModelInfo] = []
    @State private var searching = false
    @State private var picked: HuggingFace.ModelInfo?
    @State private var problem: String?

    var body: some View {
        List {
            let featured = DiffusionCatalog.featured
            ForEach(DiffusionCatalog.onTheWay(downloads).filter { w in !featured.contains { $0.id == w.id } }) {
                ImageModelRow(model: $0, problem: $problem)
            }
            SettingsGroup {
                ForEach(featured) { m in ImageModelRow(model: m, problem: $problem, onGet: { DiffusionCatalog.choose(m) }) }
            }
            SettingsGroup(title: "Hugging Face") {
                HStack {
                    TextField("Search", text: $query)
                        .submitLabel(.search).onSubmit(search)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    if searching { ProgressView() }
                }
                ForEach(results) { r in
                    Button { picked = r } label: {
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text(r.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text)
                            Text("\(r.owner), \(r.downloads) downloads").font(Theme.Typography.meta)
                                .foregroundStyle(Theme.Palette.textSecondary)
                        }
                    }
                }
            }
            if let problem { ErrorNotice(text: problem) }
        }
        .settingsPage()
        .navigationTitle("Stable Diffusion")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $picked) { RepoDiffusionOptions(info: $0) { m in DiffusionCatalog.choose(m); picked = nil } }
        .onAppear { if results.isEmpty { search() } }
    }

    private func search() {
        searching = true; problem = nil
        Task {
            do { results = try await DiffusionCatalog.search(query) } catch { problem = error.localizedDescription }
            searching = false
        }
    }
}

/// What one Hugging Face repo offers: its compiled folders, zips or packages.
private struct RepoDiffusionOptions: View {
    let info: HuggingFace.ModelInfo
    var onStart: (DiffusionModel) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var options: [DiffusionModel]?
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let options {
                    if options.isEmpty {
                        Text("Nothing here runs on this phone").foregroundStyle(Theme.Palette.textSecondary)
                    }
                    ForEach(options) { m in
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text(m.name).font(Theme.Typography.rowTitle)
                            Text("\(m.sizeText), \(m.xl ? "SDXL" : "SD")\(m.path.isEmpty ? "" : ", \(m.path)")")
                                .font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                            Button("Download") {
                                Task {
                                    do { try await DiffusionCatalog.download(m); onStart(m) }
                                    catch { self.error = error.localizedDescription }
                                }
                            }
                            .buttonStyle(.pillQuiet)
                        }
                    }
                } else if error == nil {
                    ProgressView()
                }
                if let error { ErrorNotice(text: error) }
            }
            .settingsPage()
            .navigationTitle(info.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .task {
                do { options = try await DiffusionCatalog.detect(repo: info.id) } catch { self.error = error.localizedDescription }
            }
        }
    }
}
