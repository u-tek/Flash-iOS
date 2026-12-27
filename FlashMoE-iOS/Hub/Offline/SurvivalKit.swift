// SurvivalKit — a one-tap offline library of practical human knowledge: medicine and
// first aid, water, food, shelter and repair, plus Wikipedia, dictionaries and books.
// Everything is a free Kiwix library (.zim), looked up live in the Kiwix catalog by
// name, so sizes are current and anything the catalog has dropped is just left out.
// Answers (Offline focus) and the chat search whatever is installed, with no internet.

import SwiftUI

struct KitItem: Identifiable, Hashable {
    enum Tier: Int, CaseIterable, Identifiable {
        case essentials, standard, everything
        var id: Int { rawValue }
        var label: String { ["Essentials", "Standard", "Everything"][rawValue] }
    }
    /// Kiwix book name (flavour separate when the catalog splits it out).
    let name: String
    var flavour: String? = nil
    let label: String
    let tier: Tier
    var id: String { name + (flavour ?? "") }
}

enum SurvivalKit {
    static let items: [KitItem] = [
        // Essentials
        .init(name: "wikipedia_en_medicine", flavour: "maxi", label: "Medical encyclopedia", tier: .essentials),
        .init(name: "irp.fas.org_en_military-medicine", label: "Emergency care", tier: .essentials),
        .init(name: "nhs.uk_en_medicines", label: "Medicines A–Z", tier: .essentials),
        .init(name: "urban-prepper_en_all", label: "City emergencies", tier: .essentials),
        .init(name: "zimgit-medicine_en", label: "Field medicine", tier: .essentials),
        .init(name: "zimgit-water_en", label: "Safe water", tier: .essentials),
        .init(name: "zimgit-food-preparation_en", label: "Preserving food", tier: .essentials),
        .init(name: "zimgit-post-disaster_en", label: "After a disaster", tier: .essentials),
        .init(name: "zimgit-knots_en", label: "Knots", tier: .essentials),
        .init(name: "ifixit_en_all", label: "Repair guides", tier: .essentials),
        .init(name: "wikipedia_en_all", flavour: "mini", label: "Wikipedia, introductions", tier: .essentials),
        // Standard
        .init(name: "wikipedia_en_all", flavour: "nopic", label: "Wikipedia, full text", tier: .standard),
        .init(name: "wiktionary_en_all", flavour: "nopic", label: "Dictionary", tier: .standard),
        .init(name: "wikibooks_en_all", flavour: "nopic", label: "Open textbooks", tier: .standard),
        .init(name: "wikivoyage_en_all", flavour: "nopic", label: "Travel guides", tier: .standard),
        .init(name: "appropedia_en_all", label: "Low-tech building", tier: .standard),
        .init(name: "outdoors.stackexchange.com_en_all", label: "Camping and survival", tier: .standard),
        .init(name: "diy.stackexchange.com_en_all", label: "Home repair", tier: .standard),
        .init(name: "gardening.stackexchange.com_en_all", label: "Growing food", tier: .standard),
        .init(name: "cooking.stackexchange.com_en_all", label: "Cooking", tier: .standard),
        .init(name: "medicalsciences.stackexchange.com_en_all", label: "Health questions", tier: .standard),
        .init(name: "canadian-prepper_en_preppingfood", label: "Long-term food", tier: .standard),
        .init(name: "solar.lowtechmagazine.com_mul_all", label: "Off-grid energy", tier: .standard),
        .init(name: "ham.stackexchange.com_en_all", label: "Amateur radio", tier: .standard),
        .init(name: "electronics.stackexchange.com_en_all", label: "Electronics", tier: .standard),
        .init(name: "libretexts.org_en_eng", label: "Engineering textbooks", tier: .standard),
        // Everything
        .init(name: "wikipedia_en_all", flavour: "maxi", label: "Wikipedia, with pictures", tier: .everything),
        .init(name: "gutenberg_en_all", label: "Classic books", tier: .everything),
        .init(name: "khanacademy_en_all", label: "Khan Academy", tier: .everything),
        .init(name: "libretexts.org_en_med", label: "Medicine textbooks", tier: .everything),
    ]

    static func items(upTo tier: KitItem.Tier) -> [KitItem] { items.filter { $0.tier.rawValue <= tier.rawValue } }

    /// The newest catalog entry for an item, or nil if the catalog doesn't have it.
    static func lookup(_ item: KitItem) async -> KiwixBook? {
        guard let found = try? await KiwixCatalog.fetch(name: item.name) else { return nil }
        let matching = found.filter { b in
            guard let f = item.flavour else { return true }
            return b.flavour == f || b.fileName.contains("_\(f)_")
        }
        return matching.max { $0.date < $1.date }
    }
}

struct SurvivalKitView: View {
    @State private var tier: KitItem.Tier = .essentials
    @State private var books: [String: KiwixBook] = [:]
    @State private var looked: Set<String> = []
    @State private var downloader = KiwixDownloader.shared
    @State private var library = OfflineLibrary.shared

    private var shown: [KitItem] { SurvivalKit.items(upTo: tier).filter { !looked.contains($0.id) || books[$0.id] != nil } }
    private var missing: [KiwixBook] { shown.compactMap { books[$0.id] }.filter { !installed($0) && !queued($0) } }

    var body: some View {
        List {
            SettingsGroup {
                Picker("Size", selection: $tier) {
                    ForEach(KitItem.Tier.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                let total = missing.reduce(UInt64(0)) { $0 + $1.size }
                Button {
                    for b in missing { downloader.start(b) }
                } label: {
                    Label(missing.isEmpty ? "All downloaded or queued" : "Download all (\(KiwixDownloader.bytes(Int64(total))))",
                          systemImage: "arrow.down.circle.fill")
                }
                .disabled(missing.isEmpty)
            }
            if downloader.book != nil {
                SettingsGroup(title: "Downloading") { DownloadProgressRow(downloader: downloader) }
            }
            SettingsGroup(title: "In this kit") {
                ForEach(shown) { item in row(item) }
            }
        }
        .settingsPage()
        .navigationTitle("Survival kit")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: tier) { await load() }
    }

    @ViewBuilder private func row(_ item: KitItem) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.label).font(Theme.Typography.body)
            }
            Spacer()
            if let b = books[item.id] {
                if installed(b) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.Palette.fitGood)
                } else if queued(b) {
                    Text(downloader.book?.id == b.id ? "Downloading" : "Queued").font(Theme.Typography.meta).foregroundStyle(Theme.Palette.textSecondary)
                } else {
                    Button(KiwixDownloader.bytes(Int64(b.size))) { downloader.start(b) }
                        .buttonStyle(.pillQuiet)
                }
            } else {
                ProgressView()
            }
        }
    }

    private func installed(_ b: KiwixBook) -> Bool {
        let id = (b.fileName as NSString).deletingPathExtension
        return library.books.contains { $0.id == id }
    }

    private func queued(_ b: KiwixBook) -> Bool {
        downloader.book?.id == b.id || downloader.queue.contains { $0.id == b.id }
    }

    private func load() async {
        await withTaskGroup(of: (String, KiwixBook?).self) { g in
            for item in SurvivalKit.items(upTo: tier) where !looked.contains(item.id) {
                g.addTask { (item.id, await SurvivalKit.lookup(item)) }
            }
            for await (id, b) in g {
                looked.insert(id)
                if let b { books[id] = b }
            }
        }
    }
}
