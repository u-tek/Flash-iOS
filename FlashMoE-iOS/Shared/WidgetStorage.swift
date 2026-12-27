// WidgetStorage — what the app and the widget extension share: the widgets, the app's own
// numbers for them, and what was last fetched. Compiled into both.
//
// How they share depends on who signed the app. A sideloading program makes its own App
// Group, so the groups are looked up at run time: the ones in the signing profile, "group."
// and the app's id, AltStore's, then the one in the project. Everything is written to every
// group that opens, and read from the newest copy. If no group opens, the small files go
// through the keychain: that's how TestFlight builds share (ios-release.yml), because the key
// CI signs with can't put a group on the widgets' id. Each side also keeps a copy of its own.

import Foundation
import HubKit
import Security

/// The widgets, as they were last changed.
struct WidgetFile: Codable {
    var saved = Date()
    var docs: [WidgetDoc]
    /// which of the widgets that come with the app are in there
    var starters: Int? = WidgetStarters.version
}

/// The extension's sign of life, for the report in Diagnostics.
struct WidgetSeen: Codable {
    var date = Date()
    /// where it found the widgets
    var via: String
    var families: [String] = []
}

enum WidgetStorage {
    enum File: String { case widgets, feed, live, seen }

    static let isExtension = Bundle.main.bundleURL.pathExtension == "appex"

    /// The app's id; the extension's is one part longer.
    static let appId: String = {
        let id = Bundle.main.bundleIdentifier ?? "io.github.utek.flashmoe"
        guard isExtension, let dot = id.lastIndex(of: ".") else { return id }
        return String(id[..<dot])
    }()

    // MARK: where

    /// The signing profile's contents, when there is one (not on the App Store or in the simulator).
    private static let profile: [String: Any] = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"), let d = try? Data(contentsOf: url),
              let a = d.range(of: Data("<?xml".utf8)), let b = d.range(of: Data("</plist>".utf8), in: a.lowerBound..<d.endIndex) else { return [:] }
        return (try? PropertyListSerialization.propertyList(from: d.subdata(in: a.lowerBound..<b.upperBound), options: [], format: nil)) as? [String: Any] ?? [:]
    }()
    private static var profileEntitlements: [String: Any] { profile["Entitlements"] as? [String: Any] ?? [:] }

    static let groups: [String] = {
        var all = profileEntitlements["com.apple.security.application-groups"] as? [String] ?? []
        all.append("group." + appId)
        all += Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        all.append("group.io.github.utek.flashmoe")
        var seen = Set<String>()
        return all.filter { !$0.contains("*") && seen.insert($0).inserted }
    }()

    /// The groups that open, with their folder.
    static let shared: [(group: String, folder: URL)] = groups.compactMap { g in
        guard let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: g) else { return nil }
        let dir = base.appendingPathComponent("widgets", isDirectory: true)
        guard (try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else { return nil }
        return (g, dir)
    }

    private static let own: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("widgets", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// The keychain group CI signed both sides with; TestFlight apps carry no profile to read it from.
    private static let signedKeychainGroup = Bundle.main.object(forInfoDictionaryKey: "WidgetKeychainGroup") as? String

    /// Keychain groups both sides may have: the one named above, or the profile's, a "TEAM.*" one filled in.
    private static let keychainGroups: [String] = {
        if let g = signedKeychainGroup { return [g] }
        let all = (profileEntitlements["keychain-access-groups"] as? [String] ?? []).flatMap { g -> [String] in
            guard g.hasSuffix("*") else { return [g] }
            let team = String(g.dropLast())
            return [team + appId, team + appId + ".widgets"]
        }
        return Array(Set(all)).sorted()
    }()

    /// For the report: "group group.x", "keychain", "nothing shared".
    static var route: String {
        if signedKeychainGroup == nil, let g = shared.first { return "group \(g.group)" }
        return keychainGroups.isEmpty ? "nothing shared" : "keychain"
    }

    // MARK: reading and writing

    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; return e }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }()

    static func save<T: Encodable>(_ value: T, _ file: File) {
        guard let d = try? encoder.encode(value) else { return }
        for dir in shared.map(\.folder) + [own] {
            // readable while the phone is locked: widgets draw then too
            try? d.write(to: dir.appendingPathComponent("\(file.rawValue).json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        if usesKeychain, d.count < 200_000 { keychainWrite(d, file) }
    }

    static func load<T: Decodable>(_ type: T.Type, _ file: File) -> T? {
        var copies: [(Date, Data)] = []
        for dir in shared.map(\.folder) + [own] {
            let url = dir.appendingPathComponent("\(file.rawValue).json")
            guard let d = try? Data(contentsOf: url) else { continue }
            let when = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            copies.append((when ?? .distantPast, d))
        }
        if usesKeychain { copies += keychainRead(file) }
        for (_, d) in copies.sorted(by: { $0.0 > $1.0 }) {
            if let v = try? decoder.decode(type, from: d) { return v }
        }
        return nil
    }

    // MARK: keychain

    private static let usesKeychain = shared.isEmpty || signedKeychainGroup != nil

    private static func query(_ file: File, _ group: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "flashmoe.widgets",
         kSecAttrAccount as String: file.rawValue, kSecAttrAccessGroup as String: group]
    }

    private static func keychainWrite(_ d: Data, _ file: File) {
        for g in keychainGroups {
            let q = query(file, g)
            if SecItemUpdate(q as CFDictionary, [kSecValueData as String: d] as CFDictionary) == errSecItemNotFound {
                var new = q
                new[kSecValueData as String] = d
                new[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
                SecItemAdd(new as CFDictionary, nil)
            }
        }
    }

    private static func keychainRead(_ file: File) -> [(Date, Data)] {
        keychainGroups.compactMap { g in
            var q = query(file, g)
            q[kSecReturnData as String] = true
            q[kSecReturnAttributes as String] = true
            var out: CFTypeRef?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let o = out as? [String: Any],
                  let d = o[kSecValueData as String] as? Data else { return nil }
            return (o[kSecAttrModificationDate as String] as? Date ?? .distantPast, d)
        }
    }

    // MARK: the widgets

    /// The widgets to choose from: the user's (newest first), then the ones that come with the app.
    static func docs() -> [WidgetDoc] { sorted(saved() ?? WidgetStarters.all) }

    /// As they were saved, with the ones that came with the app since.
    static func saved() -> [WidgetDoc]? {
        load(WidgetFile.self, .widgets).map { WidgetStarters.adding(to: $0.docs, savedWith: $0.starters) }
    }

    static func sorted(_ docs: [WidgetDoc]) -> [WidgetDoc] {
        docs.filter { !$0.items.isEmpty }.enumerated()
            .sorted { $0.element.changed != $1.element.changed ? $0.element.changed > $1.element.changed : $0.offset < $1.offset }.map(\.element)
    }

    /// A line of a list was ticked, on the Home Screen or in the app.
    static func tick(widget: UUID, row: String) {
        var docs = saved() ?? WidgetStarters.all
        guard let k = docs.firstIndex(where: { $0.id == widget }) else { return }
        func flip(_ items: inout [WidgetItem]) {
            for i in items.indices {
                if let r = items[i].rows?.firstIndex(where: { $0.id == row }) { items[i].rows?[r].done.toggle() }
                if items[i].items != nil { flip(&items[i].items!) }
            }
        }
        flip(&docs[k].items)
        save(WidgetFile(docs: docs), .widgets)
    }
}
