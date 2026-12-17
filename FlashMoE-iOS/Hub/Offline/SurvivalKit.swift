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
        var blurb: String {
            ["First aid, medicine, water, food, repair and a compact Wikipedia. Fits on most phones.",
             "Adds full-text Wikipedia, a dictionary, textbooks and how-to Q&A.",
             "Adds Wikipedia with pictures and 70,000 classic books. Needs a lot of space."][rawValue]
        }
    }
    /// Kiwix book name (flavour separate when the catalog splits it out).
    let name: String
    var flavour: String? = nil
    let label: String
    let why: String
    let tier: Tier
    var id: String { name + (flavour ?? "") }
}

enum SurvivalKit {
    static let items: [KitItem] = [
        // Essentials
        .init(name: "wikipedia_en_medicine", flavour: "maxi", label: "WikiMed", why: "Medical encyclopedia: diseases, drugs, anatomy, first aid", tier: .essentials),
        .init(name: "irp.fas.org_en_military-medicine", label: "Military Medicine", why: "Field and emergency care manuals: trauma, burns, evacuation", tier: .essentials),
        .init(name: "nhs.uk_en_medicines", label: "NHS Medicines A–Z", why: "What a medicine is for, how to take it, side effects", tier: .essentials),
        .init(name: "urban-prepper_en_all", label: "Urban Prepper", why: "Emergency preparedness for city life", tier: .essentials),
        .init(name: "zimgit-medicine_en", label: "Medicine guides", why: "Practical field medicine and first aid", tier: .essentials),
        .init(name: "zimgit-water_en", label: "Water", why: "Finding, cleaning and storing safe water", tier: .essentials),
        .init(name: "zimgit-food-preparation_en", label: "Food", why: "Preparing and preserving food", tier: .essentials),
        .init(name: "zimgit-post-disaster_en", label: "After a disaster", why: "Shelter, sanitation and recovery", tier: .essentials),
        .init(name: "zimgit-knots_en", label: "Knots", why: "How to tie the knots that matter", tier: .essentials),
        .init(name: "ifixit_en_all", label: "iFixit", why: "Repair guides for phones, cars, appliances and more", tier: .essentials),
        .init(name: "wikipedia_en_all", flavour: "mini", label: "Wikipedia (compact)", why: "The introduction of every English article", tier: .essentials),
        // Standard
        .init(name: "wikipedia_en_all", flavour: "nopic", label: "Wikipedia (full text)", why: "Every English article, without pictures", tier: .standard),
        .init(name: "wiktionary_en_all", flavour: "nopic", label: "Wiktionary", why: "Dictionary and thesaurus", tier: .standard),
        .init(name: "wikibooks_en_all", flavour: "nopic", label: "Wikibooks", why: "Open textbooks and manuals", tier: .standard),
        .init(name: "wikivoyage_en_all", flavour: "nopic", label: "Wikivoyage", why: "Travel guides for places worldwide", tier: .standard),
        .init(name: "appropedia_en_all", label: "Appropedia", why: "Low-tech solutions: energy, water, building, farming", tier: .standard),
        .init(name: "outdoors.stackexchange.com_en_all", label: "The Great Outdoors Q&A", why: "Camping, hiking, survival skills", tier: .standard),
        .init(name: "diy.stackexchange.com_en_all", label: "Home Improvement Q&A", why: "Wiring, plumbing, building", tier: .standard),
        .init(name: "gardening.stackexchange.com_en_all", label: "Gardening Q&A", why: "Growing food and plants", tier: .standard),
        .init(name: "cooking.stackexchange.com_en_all", label: "Cooking Q&A", why: "Cooking and food safety", tier: .standard),
        .init(name: "medicalsciences.stackexchange.com_en_all", label: "Medical Sciences Q&A", why: "Health questions answered", tier: .standard),
        .init(name: "canadian-prepper_en_preppingfood", label: "Long-term food", why: "Storing food for months and cooking without power", tier: .standard),
        .init(name: "solar.lowtechmagazine.com_mul_all", label: "Low-Tech Magazine", why: "Energy, heating and tools without the grid", tier: .standard),
        .init(name: "ham.stackexchange.com_en_all", label: "Amateur Radio Q&A", why: "Talking over radio when phones are down", tier: .standard),
        .init(name: "electronics.stackexchange.com_en_all", label: "Electronics Q&A", why: "Fixing and building circuits, batteries, solar", tier: .standard),
        .init(name: "libretexts.org_en_eng", label: "Engineering textbooks", why: "LibreTexts engineering courses", tier: .standard),
        // Everything
        .init(name: "wikipedia_en_all", flavour: "maxi", label: "Wikipedia (with pictures)", why: "Every English article with images", tier: .everything),
        .init(name: "gutenberg_en_all", label: "Project Gutenberg", why: "Tens of thousands of classic books", tier: .everything),
        .init(name: "khanacademy_en_all", label: "Khan Academy", why: "Videos and exercises: math, science, history and more", tier: .everything),
        .init(name: "libretexts.org_en_med", label: "Medicine textbooks", why: "LibreTexts medicine courses", tier: .everything),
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
            Section {
                Picker("Size", selection: $tier) {
                    ForEach(KitItem.Tier.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(tier.blurb).font(Theme.Typography.secondary).foregroundStyle(.secondary)
                let total = missing.reduce(UInt64(0)) { $0 + $1.size }
                Button {
                    for b in missing { downloader.start(b) }
                } label: {
                    Label(missing.isEmpty ? "All downloaded or queued" : "Download all (\(KiwixDownloader.bytes(Int64(total))))",
                          systemImage: "arrow.down.circle.fill")
                }
                .disabled(missing.isEmpty)
            } footer: {
                Text("Downloads run one after another and keep going with the app closed. Ask questions about all of it with no internet: Answers › Offline, or the chat with an on-phone model.")
            }
            if downloader.book != nil {
                Section("Downloading") { DownloadProgressRow(downloader: downloader) }
            }
            Section("In this kit") {
                ForEach(shown) { item in row(item) }
            }
        }
        .navigationTitle("Survival kit")
        .task(id: tier) { await load() }
    }

    @ViewBuilder private func row(_ item: KitItem) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.label).font(.body.weight(.medium))
                Text(item.why).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            if let b = books[item.id] {
                if installed(b) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                } else if queued(b) {
                    Text(downloader.book?.id == b.id ? "Downloading" : "Queued").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button(KiwixDownloader.bytes(Int64(b.size))) { downloader.start(b) }
                        .buttonStyle(.bordered).font(.caption)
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
