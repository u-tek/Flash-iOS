/*
 * Sites.swift — the websites, apps and games made in chats. Each has a folder in the
 * workspace (Sites/<name>), a copy of every version, and a card in the chat it was made in.
 */

import UIKit
import Observation
import HubKit

struct Site: Codable, Identifiable, Equatable {
    struct Version: Codable, Equatable, Identifiable {
        var id: Int
        var at: Date
        /// The answer it came from.
        var run: UUID
    }
    let id: UUID
    let chat: UUID
    var title: String
    /// Its folder in the workspace ("Sites/bakery").
    let folder: String
    var at = Date()
    var versions: [Version] = []
    /// What still doesn't work.
    var problems: [String] = []

    /// A step in making one: its files being written, read or changed.
    static func isWork(_ c: ToolCall) -> Bool {
        c.name == SiteDesk.toolName || ["write_file", "edit_file", "read_file", "list_files", "delete_file"].contains(c.name)
            && (c.arguments["path"]?.stringValue ?? "").split(separator: "/").first { $0 != "." }.map(String.init) == "Sites"
    }

    /// How it looks, for its card.
    nonisolated static let picture = ".picture.jpg"
    @MainActor var url: URL { Workspace.root.appendingPathComponent(folder, isDirectory: true) }
}

/// The desk works off the main thread; what it tells the app arrives on it, in order.
private func onMain(_ f: @escaping @MainActor () -> Void) { DispatchQueue.main.async { MainActor.assumeIsolated(f) } }

/// The website builder as it stands in Settings and among a chat's tools; an answer gets the
/// one that belongs to its own site (`SiteDesk.tool`).
struct BuildWebsiteTool: AgentTool {
    var spec: ToolSpec { SiteDesk.toolSpec }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput { .error("Websites can't be built here.") }
}

@MainActor @Observable
final class SiteShelf {
    static let shared = SiteShelf()
    private(set) var sites: [Site] = []
    /// What's being done to each one now.
    private(set) var stages: [UUID: SiteDesk.Stage] = [:]
    private let file = HubPaths.dir("sites").appendingPathComponent("sites.json")

    private init() {
        if let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode([Site].self, from: d) { sites = s }
    }

    func site(_ id: UUID?) -> Site? { sites.first { $0.id == id } }
    /// The newest one of a chat.
    func site(of chat: UUID) -> Site? { sites.last { $0.chat == chat } }

    /// Where this answer's site is made: the one the chat is about, or a new one.
    func desk(chat: UUID, asked: String, messages: [Message], way: SiteDesk.Way, context: Int?, sees: Bool,
              system: String = "", output: Int? = nil) -> SiteDesk {
        let wants = Building.isAsked(asked)
        var had = site(of: chat)
        if let s = had {
            // models on the phone read the whole site with each message, so only while it's what the chat is about
            let near = messages.suffix(9).contains { $0.parts.contains { if case .artifact(let i, _) = $0 { return i == s.id }; return false } }
            if Building.isAnother(asked) || (way == .reply && !near && !wants) || !FileManager.default.fileExists(atPath: s.url.path) { had = nil }
        }
        let id = had?.id ?? UUID(), folder = had?.folder ?? free(Building.slug(asked)), run = UUID()
        return SiteDesk(id: id, folder: Workspace.root.appendingPathComponent(folder, isDirectory: true), name: folder, way: way, context: context,
                        seesPictures: sees, building: wants, kind: Building.kind(had == nil ? asked : had!.title + " " + folder.replacingOccurrences(of: "-", with: " ")),
                        system: system, output: output, doors: .init(
            open: { await SiteTester.look($0, id: id) },
            pictures: { await SitePictures.get($0, shrink: { Self.shrink($0) }, note: { DiagnosticsCenter.shared.log("[site] \($0)") }) },
            made: { title, problems in onMain { Self.shared.made(id, chat, folder, title, problems, run) } },
            stage: { s in onMain { Self.shared.now(id, chat, folder, s) } }))
    }

    private func free(_ slug: String) -> String {
        var n = 1, name = "Sites/\(slug)"
        while FileManager.default.fileExists(atPath: Workspace.root.appendingPathComponent(name).path) { n += 1; name = "Sites/\(slug)-\(n)" }
        return name
    }

    private func now(_ id: UUID, _ chat: UUID, _ folder: String, _ s: SiteDesk.Stage) {
        if site(id) == nil {
            if case .done = s { return }
            sites.append(Site(id: id, chat: chat, title: "", folder: folder))
        }
        if case .done = s {
            guard stages.removeValue(forKey: id) != nil else { return }
        } else { stages[id] = s }
        switch s {
        case .writing: break
        case .pictures(let n): DiagnosticsCenter.shared.log("site: \(n) photos to find")
        case .trying: DiagnosticsCenter.shared.log("site: trying it")
        case .fixing(let n): DiagnosticsCenter.shared.log("site: \(n) things to fix")
        case .done(let n): DiagnosticsCenter.shared.log("site: done, \(n) problems left")
        }
    }

    private func made(_ id: UUID, _ chat: UUID, _ folder: String, _ title: String, _ problems: [PageReport.Problem], _ run: UUID) {
        if site(id) == nil { sites.append(Site(id: id, chat: chat, title: title, folder: folder)) }
        guard let i = sites.firstIndex(where: { $0.id == id }) else { return }
        sites[i].title = title
        sites[i].problems = problems.map(\.text)
        sites[i].at = Date()
        // one version for each answer
        let same = sites[i].versions.last?.run == run
        let n = (sites[i].versions.last?.id ?? 0) + (same ? 0 : 1)
        if same { sites[i].versions[sites[i].versions.count - 1].at = Date() } else { sites[i].versions.append(.init(id: n, at: Date(), run: run)) }
        copy(sites[i].url, to: place(id, n))
        while sites[i].versions.count > 30 { try? FileManager.default.removeItem(at: place(id, sites[i].versions.removeFirst().id)) }
        save()
    }

    /// Goes back to an earlier version, which becomes the newest.
    func restore(_ v: Site.Version, of id: UUID) {
        guard let i = sites.firstIndex(where: { $0.id == id }), FileManager.default.fileExists(atPath: place(id, v.id).path) else { return }
        copy(place(id, v.id), to: sites[i].url)
        let n = (sites[i].versions.last?.id ?? 0) + 1
        copy(sites[i].url, to: place(id, n))
        sites[i].versions.append(.init(id: n, at: Date(), run: UUID()))
        sites[i].at = Date()
        sites[i].problems = []
        if let t = SiteDesk.read(sites[i].url)["index.html"].flatMap(PageWriting.title) { sites[i].title = t }
        save()
    }

    private func place(_ id: UUID, _ version: Int) -> URL { HubPaths.dir("sites/\(id.uuidString)").appendingPathComponent("\(version)", isDirectory: true) }

    private func copy(_ from: URL, to: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        let half = to.deletingLastPathComponent().appendingPathComponent(".new-\(to.lastPathComponent)")
        try? fm.removeItem(at: half)
        guard (try? fm.copyItem(at: from, to: half)) != nil else { return }   // the old one stays when it can't be copied
        try? fm.removeItem(at: to)
        try? fm.moveItem(at: half, to: to)
    }

    private func save() { try? JSONEncoder().encode(sites.filter { !$0.versions.isEmpty }).write(to: file, options: .atomic) }

    /// Small enough for a page; nil when it isn't a picture.
    nonisolated static func shrink(_ d: Data) -> Data? {
        guard SitePictures.looksLikePicture(d), let source = CGImageSourceCreateWithData(d as CFData, nil),
              let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                          kCGImageSourceThumbnailMaxPixelSize: 1600] as CFDictionary),
              small.width >= 200 else { return nil }
        return UIImage(cgImage: small).jpegData(compressionQuality: 0.8)
    }

    /// For the pictures of the app's screens.
    func demo(_ s: Site, stage: SiteDesk.Stage?) {
        sites.removeAll { $0.id == s.id }
        sites.append(s)
        stages[s.id] = stage
    }
}

extension SiteDesk.Stage {
    var words: String {
        switch self {
        case .writing(let f, let n): return n > 1 ? "Writing \(f) · \(n) lines" : "Writing \(f)"
        case .pictures(let n): return n == 1 ? "Finding a photo" : "Finding \(n) photos"
        case .trying: return "Trying it"
        case .fixing(let n): return n == 1 ? "Fixing 1 thing" : "Fixing \(n) things"
        case .done: return ""
        }
    }
}
