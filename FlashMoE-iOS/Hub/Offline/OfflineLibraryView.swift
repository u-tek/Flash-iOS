/*
 * OfflineLibraryView.swift — Settings → Offline library: what's on the phone, the
 * running download, and the Kiwix catalog. Styling comes from Theme / Components.
 */

import SwiftUI
import UniformTypeIdentifiers

struct OfflineLibraryView: View {
    @State private var library = OfflineLibrary.shared
    @State private var downloader = KiwixDownloader.shared
    @State private var importing = false
    @State private var importError: String?
    @State private var reading: ReaderTarget?

    var body: some View {
        List {
            if downloader.book != nil {
                Section("Downloading") { DownloadProgressRow(downloader: downloader) }
            }
            Section {
                if library.books.isEmpty {
                    Text(library.scanning ? "Looking for libraries…" : "Nothing yet. Get Wikipedia below: it lets Answers and the chat look things up with no internet.")
                        .font(Theme.Typography.secondary).foregroundStyle(.secondary)
                }
                ForEach(library.books) { b in
                    BookRow(book: b, enabled: Binding(get: { library.isEnabled(b) }, set: { library.setEnabled(b, $0) }),
                            onOpen: { reading = ReaderTarget(url: URL(string: "zim://\(b.id)/")!) })
                }
                .onDelete { idx in for i in idx { library.delete(library.books[i]) } }
            } header: {
                Text("On this phone")
            } footer: {
                Text("Switched-on libraries are searched by Answers (Offline focus) and by the chat's offline lookup tool. Swipe to delete.")
            }
            Section {
                NavigationLink { SurvivalKitView() } label: {
                    Label("Survival kit: medicine, water, food, repair, Wikipedia", systemImage: "cross.case")
                }
                NavigationLink { KiwixCatalogView() } label: {
                    Label("Get Wikipedia and more", systemImage: "arrow.down.circle")
                }
                Button { importing = true } label: { Label("Import a .zim file", systemImage: "square.and.arrow.down") }
                if let importError { ErrorNotice(text: importError) }
            } footer: {
                Text("Big files are quicker over a cable: on your PC open Apple Devices (or iTunes), pick your iPhone → Files → Flash-MoE and drop the .zim file in. Then pull down here to refresh.")
            }
        }
        .navigationTitle("Offline library")
        .refreshable { library.refresh() }
        .onAppear { library.refresh() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "zim") ?? .data, .data],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                Task {
                    do { try await library.importFiles(urls); importError = nil }
                    catch { importError = error.localizedDescription }
                }
            case .failure(let e): importError = e.localizedDescription
            }
        }
        .sheet(item: $reading) { ZimReaderView(start: $0.url) }
    }
}

struct ReaderTarget: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct BookRow: View {
    let book: ZimBook
    @Binding var enabled: Bool
    let onOpen: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text(book.title).font(Theme.Typography.body).foregroundStyle(.primary)
                    Text(details).font(Theme.Typography.meta).foregroundStyle(.secondary)
                    if !book.summary.isEmpty {
                        Text(book.summary).font(Theme.Typography.meta).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            Toggle("Use for answers", isOn: $enabled).labelsHidden()
        }
    }

    private var details: String {
        var parts = [KiwixDownloader.bytes(Int64(book.size))]
        if book.articleCount > 0 { parts.append("\(book.articleCount.formatted()) articles") }
        if !book.language.isEmpty { parts.append(book.language) }
        if !book.date.isEmpty { parts.append(book.date) }
        return parts.joined(separator: " · ")
    }
}

struct DownloadProgressRow: View {
    let downloader: KiwixDownloader

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text(downloader.book?.title ?? "Download").font(Theme.Typography.body)
            ProgressView(value: downloader.progress)
            HStack {
                Text(line).font(Theme.Typography.meta).foregroundStyle(.secondary)
                Spacer()
                switch downloader.status {
                case .downloading:
                    Button("Pause") { downloader.pause() }.buttonStyle(.borderless)
                case .paused, .failed:
                    Button("Resume") { downloader.resume() }.buttonStyle(.borderless)
                case .idle:
                    EmptyView()
                }
                Button("Cancel", role: .destructive) { downloader.cancel() }.buttonStyle(.borderless)
            }
            if case .failed(let e) = downloader.status { ErrorNotice(text: e) }
        }
    }

    private var line: String {
        let got = KiwixDownloader.bytes(downloader.received)
        let total = downloader.expected > 0 ? KiwixDownloader.bytes(downloader.expected) : "?"
        var s = "\(got) of \(total)"
        if downloader.status == .downloading, downloader.bytesPerSecond > 0 {
            s += " · \(KiwixDownloader.bytes(Int64(downloader.bytesPerSecond)))/s"
            if downloader.expected > downloader.received {
                let secs = Double(downloader.expected - downloader.received) / downloader.bytesPerSecond
                s += " · \(Duration.seconds(secs).formatted(.units(allowed: [.hours, .minutes], width: .narrow))) left"
            }
        } else if downloader.status == .paused {
            s += " · paused"
        }
        return s
    }
}

struct KiwixCatalogView: View {
    @State private var library = OfflineLibrary.shared
    @State private var downloader = KiwixDownloader.shared
    @State private var category: KiwixCatalog.Category = .wikipedia
    @State private var allLanguages = false
    @State private var query = ""
    @State private var books: [KiwixBook] = []
    @State private var loading = false
    @State private var error: String?

    private var key: String { "\(category.rawValue)|\(allLanguages)|\(query)" }

    var body: some View {
        List {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Space.s) {
                        ForEach(KiwixCatalog.Category.allCases) { c in
                            Button { category = c } label: { Chip(text: c.title, selected: category == c) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                Toggle("All languages", isOn: $allLanguages)
            } footer: {
                if category == .wikipedia {
                    Text("“Introductions only” is the smallest and is enough for most answers. “Full text, no pictures” gives the most detail. Downloads use Wi-Fi and keep going in the background.")
                }
            }
            if downloader.book != nil {
                Section("Downloading") { DownloadProgressRow(downloader: downloader) }
            }
            if let error { Section { ErrorNotice(text: error) } }
            Section {
                if loading && books.isEmpty {
                    HStack { ProgressView(); Text("Loading the Kiwix library…").foregroundStyle(.secondary) }
                }
                ForEach(books) { b in
                    CatalogRow(book: b, state: state(b), onGet: { downloader.start(b) })
                }
                if !loading && books.isEmpty && error == nil {
                    Text("Nothing found.").foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Kiwix library")
        .searchable(text: $query, prompt: "Search, e.g. medicine, chemistry, travel")
        .task(id: key) { await load() }
    }

    private func state(_ b: KiwixBook) -> CatalogRow.Availability {
        let stem = (b.fileName as NSString).deletingPathExtension
        if library.books.contains(where: { $0.id == stem }) { return .installed }
        if downloader.book?.id == b.id { return .downloading(downloader.progress) }
        return .available
    }

    private func load() async {
        try? await Task.sleep(for: .milliseconds(query.isEmpty ? 0 : 350))
        guard !Task.isCancelled else { return }
        loading = true
        defer { loading = false }
        do {
            let found = try await KiwixCatalog.fetch(query: query, category: category,
                                                     language: allLanguages ? nil : KiwixCatalog.deviceLanguage, count: 60)
            guard !Task.isCancelled else { return }
            // newest edition of each title first, smallest first within a title
            books = found.sorted { a, b in a.name == b.name ? a.date > b.date : a.size < b.size }
            error = nil
        } catch is CancellationError {
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

private struct CatalogRow: View {
    enum Availability: Equatable { case available, downloading(Double), installed }
    let book: KiwixBook
    let state: Availability
    let onGet: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                Text(book.title).font(Theme.Typography.body)
                HStack(spacing: Theme.Space.xs) {
                    if !book.flavourLabel.isEmpty { TagPill(text: book.flavourLabel) }
                    TagPill(text: KiwixDownloader.bytes(Int64(book.size)))
                    if book.articleCount > 0 { TagPill(text: "\(book.articleCount.formatted(.number.notation(.compactName))) articles") }
                }
                if !book.summary.isEmpty {
                    Text(book.summary).font(Theme.Typography.meta).foregroundStyle(.secondary).lineLimit(2)
                }
                if !book.date.isEmpty { Text(book.date).font(Theme.Typography.tiny).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            switch state {
            case .available:
                Button("Get", action: onGet).buttonStyle(.bordered)
            case .downloading(let p):
                ProgressView(value: p).frame(width: 44)
            case .installed:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.Palette.fitGood)
            }
        }
    }
}
