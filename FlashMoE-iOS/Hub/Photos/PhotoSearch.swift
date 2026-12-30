/*
 * PhotoSearch.swift — find any photo or screenshot by the text in it ("the
 * screenshot with the flight number", "that Wi-Fi password"). The phone reads the
 * text in each picture once (Vision, on-device) and keeps a small index; nothing
 * leaves the phone. Indexing runs while the app is open and overnight while
 * charging; screenshots go first.
 */

import Foundation
import Photos
import Vision
import UIKit
import Observation
import BackgroundTasks
import HubKit

struct PhotoHit: Identifiable, Sendable, Hashable {
    let id: String          // PHAsset localIdentifier
    let date: Date?
    let snippet: String
    let screenshot: Bool
}

/// asset id → recognised text, saved as JSON in Application Support.
actor PhotoTextIndex {
    static let shared = PhotoTextIndex()

    struct Item: Codable { var date: Date?; var text: String; var screenshot: Bool }
    private var items: [String: Item] = [:]
    private var loaded = false
    private var unsaved = 0

    private var url: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("photo-text-index.json")
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let d = try? Data(contentsOf: url), let i = try? JSONDecoder().decode([String: Item].self, from: d) { items = i }
    }

    func count() -> Int { load(); return items.count }
    func withText() -> Int { load(); return items.values.filter { !$0.text.isEmpty }.count }
    func has(_ id: String) -> Bool { load(); return items[id] != nil }

    func put(_ id: String, _ item: Item) {
        load()
        items[id] = item
        unsaved += 1
        if unsaved >= 40 { save() }
    }

    func save() {
        guard loaded, unsaved > 0 || !FileManager.default.fileExists(atPath: url.path) else { return }
        unsaved = 0
        if let d = try? JSONEncoder().encode(items) { try? d.write(to: url, options: .atomic) }
    }

    /// Forget photos that were deleted from the library.
    func prune(keeping ids: Set<String>) {
        load()
        let before = items.count
        items = items.filter { ids.contains($0.key) }
        if items.count != before { unsaved += 1; save() }
    }

    func reset() {
        items = [:]
        loaded = true
        try? FileManager.default.removeItem(at: url)
    }

    /// Photos whose text contains the query's words; all words first, then most words. `all`: only those with every word.
    func search(_ query: String, limit: Int, all: Bool = false) -> [PhotoHit] {
        load()
        let terms = Self.fold(query).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count > 1 }
        guard !terms.isEmpty else { return [] }
        let phrase = Self.fold(query).trimmingCharacters(in: .whitespaces)
        var scored: [(String, Item, Double)] = []
        for (id, item) in items where !item.text.isEmpty {
            let t = Self.fold(item.text)
            var s = 0.0
            for term in terms where t.contains(term) { s += 1 }
            guard s > 0, !all || s == Double(terms.count) else { continue }
            s /= Double(terms.count)
            if terms.count > 1, t.contains(phrase) { s += 0.5 }
            if item.screenshot { s += 0.05 }
            scored.append((id, item, s))
        }
        scored.sort { $0.2 != $1.2 ? $0.2 > $1.2 : ($0.1.date ?? .distantPast) > ($1.1.date ?? .distantPast) }
        return scored.prefix(limit).map { id, item, _ in
            PhotoHit(id: id, date: item.date, snippet: Self.snippet(item.text, terms), screenshot: item.screenshot)
        }
    }

    static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    static func snippet(_ text: String, _ terms: [String]) -> String {
        let lines = text.split(separator: "\n").map(String.init)
        guard !lines.isEmpty else { return "" }
        let i = lines.firstIndex { l in terms.contains { fold(l).contains($0) } } ?? 0
        let around = lines[max(0, i - 1)...min(lines.count - 1, i + 1)].joined(separator: " · ")
        return around.count > 200 ? String(around.prefix(200)) + "…" : around
    }
}

@MainActor
@Observable
final class PhotoIndexer {
    static let shared = PhotoIndexer()

    private(set) var running = false
    private(set) var total = 0
    private(set) var done = 0
    private(set) var withText = 0
    private(set) var message: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    static let screenshotsOnlyKey = "hub.photos.screenshotsOnly"
    nonisolated static var taskIdentifier: String { (Bundle.main.bundleIdentifier ?? "io.github.utek.flashmoe") + ".photoindex" }

    var screenshotsOnly: Bool {
        get { UserDefaults.standard.object(forKey: Self.screenshotsOnlyKey) as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: Self.screenshotsOnlyKey) }
    }

    var authorized: Bool {
        let s = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return s == .authorized || s == .limited
    }

    func refreshCounts() async {
        withText = await PhotoTextIndex.shared.withText()
        done = await PhotoTextIndex.shared.count()
        if authorized { total = Self.fetch(screenshotsOnly: screenshotsOnly).count }
    }

    /// Asks for photo access (first time) and indexes what isn't indexed yet.
    func start(budget: TimeInterval? = nil) async {
        guard !running else { return }
        if !authorized {
            let s = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            guard s == .authorized || s == .limited else {
                message = "Photo access is off. Turn it on in the Settings app → Flash-MoE → Photos."
                return
            }
        }
        message = nil
        running = true
        let shotsOnly = screenshotsOnly
        task = Task.detached(priority: .utility) { [weak self] in
            await PhotoIndexer.indexAll(screenshotsOnly: shotsOnly, budget: budget) { done, total, found in
                Task { @MainActor in
                    self?.done = done; self?.total = total; self?.withText = found
                }
            }
            await MainActor.run {
                self?.running = false
                self?.task = nil
            }
        }
        await task?.value
    }

    func stop() {
        task?.cancel()
    }

    func reset() async {
        stop()
        await PhotoTextIndex.shared.reset()
        UserDefaults.standard.set(false, forKey: "hub.photos.indexed")
        await refreshCounts()
    }

    nonisolated static func fetch(screenshotsOnly: Bool) -> PHFetchResult<PHAsset> {
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        if screenshotsOnly {
            o.predicate = NSPredicate(format: "mediaType == %d AND (mediaSubtypes & %d) != 0",
                                      PHAssetMediaType.image.rawValue, PHAssetMediaSubtype.photoScreenshot.rawValue)
        } else {
            o.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        }
        return PHAsset.fetchAssets(with: o)
    }

    /// Screenshots first (most likely to hold text), newest first.
    nonisolated private static func indexAll(screenshotsOnly: Bool, budget: TimeInterval?,
                                             progress: @escaping @Sendable (Int, Int, Int) -> Void) async {
        let index = PhotoTextIndex.shared
        let started = Date()
        let shots = fetch(screenshotsOnly: true)
        let all = screenshotsOnly ? shots : fetch(screenshotsOnly: false)
        var order: [PHAsset] = []
        var ids = Set<String>()
        shots.enumerateObjects { a, _, _ in order.append(a); ids.insert(a.localIdentifier) }
        if !screenshotsOnly {
            all.enumerateObjects { a, _, _ in if !ids.contains(a.localIdentifier) { order.append(a); ids.insert(a.localIdentifier) } }
        }
        let existing = screenshotsOnly ? allPhotoIds() : ids
        await index.prune(keeping: existing)
        var done = await index.count()
        var found = await index.withText()
        let total = order.count
        progress(done, total, found)
        for a in order {
            if Task.isCancelled { break }
            if let budget, Date().timeIntervalSince(started) > budget { break }
            if await index.has(a.localIdentifier) { continue }
            let shot = a.mediaSubtypes.contains(.photoScreenshot)
            let text = autoreleasepool { recognize(a, accurate: shot) }
            await index.put(a.localIdentifier, .init(date: a.creationDate, text: text, screenshot: shot))
            done += 1
            if !text.isEmpty { found += 1 }
            if done % 10 == 0 { progress(done, total, found) }
        }
        await index.save()
        if done > 0 { UserDefaults.standard.set(true, forKey: "hub.photos.indexed") }
        progress(done, total, found)
    }

    /// Every photo in the library (so an earlier full run isn't thrown away).
    nonisolated private static func allPhotoIds() -> Set<String> {
        var ids = Set<String>()
        fetch(screenshotsOnly: false).enumerateObjects { a, _, _ in ids.insert(a.localIdentifier) }
        return ids
    }

    nonisolated static func recognize(_ asset: PHAsset, accurate: Bool) -> String {
        let o = PHImageRequestOptions()
        o.isSynchronous = true
        o.deliveryMode = .highQualityFormat
        o.resizeMode = .fast
        o.isNetworkAccessAllowed = false       // iCloud-only originals are skipped, not downloaded
        var image: CGImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 1800, height: 1800),
                                              contentMode: .aspectFit, options: o) { img, _ in image = img?.cgImage }
        guard let cg = image else { return "" }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = accurate ? .accurate : .fast
        req.usesLanguageCorrection = accurate
        req.automaticallyDetectsLanguage = true
        do { try VNImageRequestHandler(cgImage: cg).perform([req]) } catch { return "" }
        let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence > 0.3 }.map(\.string)
        return lines.joined(separator: "\n")
    }

    // MARK: Overnight indexing

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: nil) { task in
            guard let t = task as? BGProcessingTask else { task.setTaskCompleted(success: false); return }
            let work = Task { @MainActor in
                await PhotoIndexer.shared.start(budget: 25 * 60)
                t.setTaskCompleted(success: true)
            }
            t.expirationHandler = {
                work.cancel()
                Task { @MainActor in PhotoIndexer.shared.stop() }
            }
        }
    }

    /// Ask for an overnight run (on charger) when there's indexing left to do.
    static func scheduleOvernight() {
        let s = shared
        guard s.authorized, s.done < s.total else { return }
        let r = BGProcessingTaskRequest(identifier: taskIdentifier)
        r.requiresExternalPower = true
        r.requiresNetworkConnectivity = false
        try? BGTaskScheduler.shared.submit(r)
    }

    /// A small JPEG of a photo, for showing results.
    nonisolated static func thumbnail(_ id: String, side: CGFloat) async -> UIImage? {
        guard let a = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        return await withCheckedContinuation { c in
            let o = PHImageRequestOptions()
            o.deliveryMode = .highQualityFormat
            o.isNetworkAccessAllowed = true
            o.resizeMode = .fast
            PHImageManager.default().requestImage(for: a, targetSize: CGSize(width: side, height: side),
                                                  contentMode: .aspectFill, options: o) { img, _ in c.resume(returning: img) }
        }
    }
}

// MARK: - Chat tool

struct SearchPhotosTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "search_photos",
                 description: "Find the user's photos and screenshots by the text in them (receipts, tickets, Wi-Fi passwords, messages, codes). Returns matching text and shows the pictures. Runs on the phone.",
                 parameters: ["type": "object",
                              "properties": ["query": ["type": "string", "description": "Words that appear in the picture"],
                                             "limit": ["type": "integer", "description": "How many (1-8, default 4)"]],
                              "required": ["query"]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let q = arguments["query"]?.stringValue, !q.isEmpty else { return .error("Missing query") }
        let n = max(1, min(8, arguments["limit"]?.intValue ?? 4))
        let indexed = await PhotoTextIndex.shared.count()
        guard indexed > 0 else {
            return .error("The photo text index is empty. The user can have the photos read in Settings → Memory → Search my photos.")
        }
        let hits = await PhotoTextIndex.shared.search(q, limit: n)
        if hits.isEmpty { return ToolOutput("No photo or screenshot contains “\(q)” (\(indexed) pictures indexed).") }
        var images: [Attachment] = []
        var lines: [String] = []
        for (i, h) in hits.enumerated() {
            let when = h.date?.formatted(date: .abbreviated, time: .shortened) ?? "unknown date"
            lines.append("\(i + 1). \(h.screenshot ? "Screenshot" : "Photo") from \(when): \(h.snippet)")
            if let img = await PhotoIndexer.thumbnail(h.id, side: 900), let jpeg = img.jpegData(compressionQuality: 0.8),
               let a = AttachmentStore.save(jpeg, mimeType: "image/jpeg", displayName: "Photo \(i + 1).jpg") {
                images.append(a)
            }
        }
        return ToolOutput(lines.joined(separator: "\n"), images: images)
    }
}
