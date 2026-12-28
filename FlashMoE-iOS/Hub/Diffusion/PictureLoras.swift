/*
 * PictureLoras.swift — LoRAs for Create: small files that teach Z-Image, MOSS-Image, FLUX.2
 * klein or Qwen-Image a style or a subject. Each one is a folder in Documents ("lora-…") with
 * the file under loras/, where the picture engine and ComfyUI look, and a lora.json beside it.
 * They come from Hugging Face or from a file on the phone; which model a file fits is read from
 * the file itself. The ones switched on for a model are used for every picture it makes in Create.
 */

import SwiftUI
import UniformTypeIdentifiers
import HubKit

/// A LoRA on this phone, or on its way to it.
struct PictureLora: Codable, Identifiable, Hashable {
    /// Its folder in Documents.
    var id: String
    var name: String
    var repo: String?
    /// The name the engine finds it by.
    var file: String
    /// The model it's for (a ComfyPack's id).
    var pack: String
    /// Words that call it, put in front of the prompt.
    var words: String?
    /// The address of an example made with it.
    var picture: String?
    var strength = 1.0
    var isOn = false
    /// Read from the file once it's here: it fits the model.
    var fits: Bool?
}

@MainActor @Observable
final class PictureLoras {
    static let shared = PictureLoras()
    nonisolated static let runtime = "comfy-lora"
    nonisolated private static let infoFile = "lora.json"

    private(set) var all: [PictureLora] = []

    private init() { refresh() }

    nonisolated private static func marked(_ id: String) -> Bool { LocalModelMarker.read(DiffusionCatalog.folder(id).path) != nil }

    nonisolated private static func names() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: DiffusionCatalog.documents.path)) ?? []).filter { $0.hasPrefix("lora-") }.sorted()
    }

    /// The folders of the LoRAs that have arrived, for the engine to look in.
    nonisolated static func folders() -> [URL] { names().filter(marked).map(DiffusionCatalog.folder) }

    /// The prompt with the words its LoRAs answer to in front, unless they're already in it.
    nonisolated static func prompt(_ text: String, with loras: [PictureLora]) -> String {
        let missing = loras.compactMap(\.words).filter { !text.localizedCaseInsensitiveContains($0) }
        return (missing + [text]).joined(separator: ", ")
    }

    func isHere(_ l: PictureLora) -> Bool { UIDemo.isOn || Self.marked(l.id) }

    /// The ones for a model that are on the phone.
    func here(for pack: String) -> [PictureLora] { all.filter { $0.pack == pack && isHere($0) } }
    func on(for pack: String) -> [PictureLora] { here(for: pack).filter { $0.isOn && $0.fits != false } }

    /// Reads the folders again: a download may have finished.
    func refresh() {
        if UIDemo.isOn { if all.isEmpty { all = UIDemo.loras }; return }
        all = Self.names().compactMap { id in
            guard let d = try? Data(contentsOf: DiffusionCatalog.folder(id).appendingPathComponent(Self.infoFile)),
                  var l = try? JSONDecoder().decode(PictureLora.self, from: d) else { return nil }
            if l.fits == nil, Self.marked(id) {
                let pack = LoraFit.pack((try? LoraFit.shapes(DiffusionCatalog.folder(id).appendingPathComponent("loras/\(l.file)"))) ?? [:])
                l.fits = pack != nil
                if let pack { l.pack = pack }
                // the first one for a model is there to be used
                l.isOn = l.fits == true && !all.contains { $0.pack == l.pack && $0.isOn }
                save(l)
            }
            return l
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func change(_ l: PictureLora, _ edit: (inout PictureLora) -> Void) {
        guard let i = all.firstIndex(where: { $0.id == l.id }) else { return }
        edit(&all[i])
        save(all[i])
    }

    /// Exactly these are on for a model (a picture's settings, used again).
    func use(_ wanted: [String: Double], for pack: String) {
        for l in here(for: pack) {
            change(l) { $0.isOn = wanted[l.name] != nil; if let s = wanted[l.name] { $0.strength = s } }
        }
    }

    func delete(_ l: PictureLora) {
        DownloadManager.shared.unqueue(l.id)
        DownloadManager.shared.deleteModel(catalogId: l.id)
        refresh()
    }

    private func save(_ l: PictureLora) {
        guard !UIDemo.isOn else { return }
        let dir = DiffusionCatalog.folder(l.id)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? JSONEncoder().encode(l).write(to: dir.appendingPathComponent(Self.infoFile), options: .atomic)
    }

    // MARK: getting them

    /// The folder one of a listing's files goes in.
    nonisolated static func folder(_ l: LoraListing, _ file: String) -> String {
        "lora-" + plain(l.id.replacingOccurrences(of: "/", with: "-") + (l.files.count > 1 ? "-" + stem(file) : ""))
    }
    nonisolated private static func stem(_ file: String) -> String { ((file as NSString).lastPathComponent as NSString).deletingPathExtension }
    nonisolated private static func plain(_ s: String) -> String {
        String(s.map { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) ? $0 : "-" }.prefix(90))
    }

    nonisolated static func search(_ query: String, for pack: ComfyPack) async throws -> [LoraListing] {
        if UIDemo.isOn { return UIDemo.loraListings }
        var out: [LoraListing] = []
        for base in pack.loraBases {
            guard let url = LoraListing.searchURL(base: base, query: query) else { continue }
            let (data, resp) = try await URLSession.shared.data(for: HuggingFace.searching(url))
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw DiffusionError("Hugging Face didn't answer. Try again in a moment.") }
            for l in LoraListing.read(data) where !out.contains(where: { $0.id == l.id }) { out.append(l) }
        }
        return out.sorted { $0.downloads > $1.downloads }
    }

    func get(_ l: LoraListing, _ file: String, for pack: ComfyPack) async throws {
        guard let f = try await HuggingFace.files(l.id).first(where: { $0.filename == file }),
              let path = file.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            throw DiffusionError("\(file) isn't in \(l.id) any more.")
        }
        let id = Self.folder(l, file)
        let name = l.files.count > 1 ? LoraListing(id: Self.stem(file)).name : l.name
        // many are called pytorch_lora_weights: the engine needs a name of their own
        let local = Self.plain(String(id.dropFirst(5))) + ".safetensors"
        save(PictureLora(id: id, name: name, repo: l.id, file: local, pack: pack.id, words: l.words, picture: l.picture))
        let entry = CatalogEntry(id: id, displayName: name, repoId: l.id, description: "", totalSizeBytes: f.sizeBytes,
                                 quantization: "LoRA", expertLayers: 0,
                                 files: [RepoFile(filename: "loras/\(local)", sizeBytes: f.sizeBytes, url: "https://huggingface.co/\(l.id)/resolve/main/\(path)")],
                                 runtime: Self.runtime)
        DownloadManager.shared.startDownload(entry: entry)
        if let e = DownloadManager.shared.error, DownloadManager.shared.activeDownload?.catalogId != id { throw DiffusionError(e) }
        refresh()
    }

    /// A .safetensors file from Files.
    func bring(_ file: URL) throws {
        let scoped = file.startAccessingSecurityScopedResource()
        defer { if scoped { file.stopAccessingSecurityScopedResource() } }
        guard let pack = LoraFit.pack(try LoraFit.shapes(file)) else {
            throw DiffusionError("\(file.lastPathComponent) isn't a LoRA for \(ComfyPacks.listed.map(\.name).formatted(.list(type: .or))).")
        }
        let stem = Self.stem(file.lastPathComponent)
        let name = LoraListing(id: stem).name, id = "lora-\(Self.plain(stem))-\(UUID().uuidString.prefix(6))"
        let local = String(id.dropFirst(5)) + ".safetensors", dir = DiffusionCatalog.folder(id)
        do {
            try FileManager.default.createDirectory(at: dir.appendingPathComponent("loras"), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: file, to: dir.appendingPathComponent("loras/\(local)"))
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
        save(PictureLora(id: id, name: name, repo: nil, file: local, pack: pack))
        LocalModelMarker(repo: "", runtime: Self.runtime, displayName: name).write(dir)
        refresh()
    }
}

extension ComfyPack {
    /// What Hugging Face calls the models its LoRAs are made for.
    var loraBases: [String] {
        switch id {
        case "comfy-zimage-turbo": ["Tongyi-MAI/Z-Image-Turbo", "Tongyi-MAI/Z-Image"]
        case "comfy-flux2-klein": ["black-forest-labs/FLUX.2-klein-4B", "black-forest-labs/FLUX.2-klein-base-4B"]
        case "comfy-moss-image": ["OpenMOSS-Team/MOSS-Image-SFT", "OpenMOSS-Team/MOSS-Image-Base"]
        default: []
        }
    }
}

// MARK: - Page

/// The LoRAs for one picture model: the ones on the phone, and Hugging Face's.
struct PictureLorasPage: View {
    let pack: ComfyPack
    @State private var loras = PictureLoras.shared
    @State private var downloads = DownloadManager.shared
    @State private var query = ""
    @State private var found: [LoraListing] = []
    @State private var searching = false
    @State private var problem: String?
    @State private var importing = false

    var body: some View {
        let mine = loras.here(for: pack.id)
        List {
            if !mine.isEmpty {
                SettingsGroup(title: "On this phone") { ForEach(mine) { row($0) } }
            }
            if let problem { ErrorNotice(text: problem) }
            SettingsGroup(title: "Hugging Face") {
                HStack {
                    TextField("Search", text: $query)
                        .submitLabel(.search).onSubmit(search)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    if searching { ProgressView() }
                }
                ForEach(found) { l in
                    if l.files.count == 1 {
                        LoraListingRow(listing: l, file: l.files[0], pack: pack, problem: $problem)
                    } else {
                        NavigationLink { LoraFilesPage(listing: l, pack: pack) } label: { LoraName(listing: l) }
                    }
                }
            }
        }
        .settingsPage()
        .navigationTitle("LoRAs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { importing = true } label: { Image(systemName: "folder") }.accessibilityLabel("Open a file")
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "safetensors") ?? .data]) { r in
            problem = nil
            do { try loras.bring(try r.get()) } catch { problem = error.localizedDescription }
        }
        .onAppear { loras.refresh(); if found.isEmpty { search() } }
        .onChange(of: downloads.activeDownload?.status) { loras.refresh() }
    }

    private func row(_ l: PictureLora) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Toggle(isOn: Binding(get: { l.isOn && l.fits != false }, set: { v in loras.change(l) { $0.isOn = v } })) {
                HStack(spacing: Theme.Space.l) {
                    WebThumb(address: l.picture)
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text(l.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(2)
                        if l.fits == false {
                            Text("Doesn't fit \(pack.name)").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.danger)
                        }
                    }
                }
            }
            .disabled(l.fits == false)
            if l.isOn, l.fits != false {
                HStack(spacing: Theme.Space.l) {
                    Slider(value: Binding(get: { l.strength }, set: { v in loras.change(l) { $0.strength = (v * 20).rounded() / 20 } }), in: 0.1...1.5)
                        .accessibilityLabel("Strength").accessibilityValue("\(Int(l.strength * 100)) percent")
                    Text("\(Int((l.strength * 100).rounded()))%").font(Theme.Typography.line).monospacedDigit()
                        .foregroundStyle(Theme.Palette.textSecondary).frame(minWidth: 44, alignment: .trailing)
                }
            }
        }
        .swipeActions(edge: .trailing) { Button("Delete", systemImage: "trash", role: .destructive) { loras.delete(l) } }
        .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { loras.delete(l) } }
    }

    private func search() {
        searching = true; problem = nil
        let q = query.trimmingCharacters(in: .whitespaces)
        Task {
            do { found = try await PictureLoras.search(q, for: pack) } catch { problem = error.localizedDescription }
            searching = false
        }
    }
}

/// A repository with several LoRA files in it.
private struct LoraFilesPage: View {
    let listing: LoraListing
    let pack: ComfyPack
    @State private var problem: String?

    var body: some View {
        List {
            if let problem { ErrorNotice(text: problem) }
            ForEach(listing.files, id: \.self) { f in
                LoraListingRow(listing: listing, file: f, pack: pack, problem: $problem, title: ((f as NSString).lastPathComponent as NSString).deletingPathExtension)
            }
        }
        .settingsPage()
        .navigationTitle(listing.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LoraName: View {
    let listing: LoraListing
    var title: String?
    var body: some View {
        HStack(spacing: Theme.Space.l) {
            if title == nil { WebThumb(address: listing.picture) }
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(title ?? listing.name).font(Theme.Typography.rowTitle).foregroundStyle(Theme.Palette.text).lineLimit(2)
                if title == nil {
                    Text("\(listing.owner), \(listing.downloads.formatted(.number.notation(.compactName))) downloads")
                        .font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary).lineLimit(1)
                }
            }
        }
    }
}

private struct LoraListingRow: View {
    let listing: LoraListing
    let file: String
    let pack: ComfyPack
    @Binding var problem: String?
    var title: String?

    var body: some View {
        let id = PictureLoras.folder(listing, file)
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack(spacing: Theme.Space.m) {
                LoraName(listing: listing, title: title)
                Spacer(minLength: 0)
                DownloadBadge(id: id, name: title ?? listing.name, isHere: PictureLoras.shared.here(for: pack.id).contains { $0.id == id }, problem: $problem) {
                    try await PictureLoras.shared.get(listing, file, for: pack)
                }
            }
            DownloadLine(id: id, problem: $problem)
        }
    }
}

// MARK: - Pictures from the web

/// A small picture from Hugging Face, shrunk as it's read. Over mobile data only when
/// downloads may use it.
struct WebThumb: View {
    let address: String?
    var side: CGFloat = 52
    @State private var image: UIImage?

    var body: some View {
        Theme.Palette.surface
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else { Image(systemName: "photo").font(.system(size: 17, weight: .light)).foregroundStyle(Theme.Palette.textTertiary) }
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
            .accessibilityHidden(true)
            .task(id: address) { if let address { image = await WebThumbs.load(address, px: side * 3) } }
    }
}

enum WebThumbs {
    private static let kept = NSCache<NSString, UIImage>()

    static func load(_ address: String, px: CGFloat) async -> UIImage? {
        if let n = UIDemo.isOn ? Int(address) : nil { return await UIDemo.picture(n) }
        if let img = kept.object(forKey: address as NSString) { return img }
        guard let url = URL(string: address), url.scheme == "https" else { return nil }
        var r = URLRequest(url: url)
        r.timeoutInterval = 30
        r.allowsExpensiveNetworkAccess = DownloadManager.allowCellular
        guard let (data, _) = try? await URLSession.shared.data(for: r), let source = CGImageSourceCreateWithData(data as CFData, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                                          kCGImageSourceCreateThumbnailWithTransform: true,
                                                                          kCGImageSourceThumbnailMaxPixelSize: px * 1.5] as CFDictionary) else { return nil }
        let img = UIImage(cgImage: small)
        kept.setObject(img, forKey: address as NSString)
        return img
    }
}
