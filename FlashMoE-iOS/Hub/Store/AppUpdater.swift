/*
 * AppUpdater.swift — updates without a computer. CI publishes signed ad hoc
 * builds as GitHub releases named ota-N with a manifest.plist; this checks for
 * a newer one and installs it through iOS's itms-services link (the app's
 * data and downloaded models stay). It also points at the newest unsigned
 * build-N for sideloading.
 */

import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class AppUpdater {
    static let shared = AppUpdater()
    static let repo = "u-tek/Flash-iOS"

    struct Release: Hashable {
        var tag: String
        var sha: String
        var date: Date
        var notes: String
        var manifest: URL?
        var ipa: URL?
    }

    /// Newer signed build that installs over the air.
    private(set) var update: Release?
    /// Newest unsigned build (install from a computer with Sideloadly).
    private(set) var sideload: Release?
    private(set) var checking = false
    private(set) var lastError: String?
    private(set) var lastChecked: Date?

    let currentSHA = Bundle.main.object(forInfoDictionaryKey: "FMGitSHA") as? String ?? "dev"
    let buildTime: Date? = {
        guard let s = Bundle.main.object(forInfoDictionaryKey: "FMBuildTime") as? String,
              let t = TimeInterval(s), t > 0 else { return nil }
        return Date(timeIntervalSince1970: t)
    }()

    /// Installed with a development or ad hoc profile (sideloaded or OTA),
    /// so an ad hoc update can install over it. App Store/TestFlight have none.
    let canInstallOTA = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") != nil

    private let checkedKey = "hub.update.lastChecked"
    private let dismissedKey = "hub.update.dismissed"

    private init() {
        lastChecked = UserDefaults.standard.object(forKey: checkedKey) as? Date
    }

    /// An update the user hasn't waved away yet (for the launch prompt).
    var promptable: Release? {
        guard let u = update, canInstallOTA else { return nil }
        return UserDefaults.standard.string(forKey: dismissedKey) == u.tag ? nil : u
    }

    func dismissPrompt() {
        if let u = update { UserDefaults.standard.set(u.tag, forKey: dismissedKey) }
    }

    /// Without `force`, checks at most every 6 hours.
    func check(force: Bool = false) async {
        if checking { return }
        if !force, let last = lastChecked, Date().timeIntervalSince(last) < 6 * 3600 { return }
        checking = true; lastError = nil
        defer { checking = false }
        do {
            var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases?per_page=30")!)
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            req.timeoutInterval = 20
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            let releases = Self.parse(data)
            let ota = releases.filter { $0.tag.hasPrefix("ota-") && $0.manifest != nil }.max { $0.date < $1.date }
            sideload = releases.filter { $0.tag.hasPrefix("build-") && $0.ipa != nil }.max { $0.date < $1.date }
            update = ota.flatMap { isNewer($0) ? $0 : nil }
            lastChecked = Date()
            UserDefaults.standard.set(lastChecked, forKey: checkedKey)
        } catch {
            lastError = "Couldn't reach GitHub. Check your connection and try again."
        }
    }

    /// Different commit and published after this build was made.
    func isNewer(_ r: Release) -> Bool {
        if currentSHA != "dev", r.sha.hasPrefix(currentSHA) { return false }
        guard let built = buildTime else { return true }
        return r.date > built.addingTimeInterval(60)
    }

    func install(_ r: Release) {
        guard let m = r.manifest,
              let enc = m.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let url = URL(string: "itms-services://?action=download-manifest&url=\(enc)") else { return }
        UIApplication.shared.open(url)
    }

    nonisolated static func parse(_ data: Data) -> [Release] {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        let iso = ISO8601DateFormatter()
        var out: [Release] = []
        for r in arr {
            guard let tag = r["tag_name"] as? String,
                  let d = (r["published_at"] as? String) ?? (r["created_at"] as? String),
                  let date = iso.date(from: d) else { continue }
            if (r["draft"] as? Bool) == true { continue }
            var manifest: URL?, ipa: URL?
            for a in (r["assets"] as? [[String: Any]]) ?? [] {
                guard let name = a["name"] as? String, let s = a["browser_download_url"] as? String else { continue }
                if name == "manifest.plist" { manifest = URL(string: s) }
                if name.hasSuffix(".ipa") { ipa = URL(string: s) }
            }
            out.append(Release(tag: tag, sha: r["target_commitish"] as? String ?? "", date: date,
                               notes: r["body"] as? String ?? "", manifest: manifest, ipa: ipa))
        }
        return out
    }
}
