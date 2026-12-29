/*
 * HubPaths.swift — where the app keeps chats, attachments and artifacts
 * (Application Support/Hub, excluded from iCloud backup).
 */

import Foundation
import HubKit
import UniformTypeIdentifiers

enum HubPaths {
    static let root: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var url = base.appendingPathComponent("Hub", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }()

    static func dir(_ name: String) -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// One that can't be read is kept under another name, so that saving doesn't write over it.
    static func putAside(_ file: URL) {
        let to = aside(file)
        try? FileManager.default.removeItem(at: to)
        try? FileManager.default.moveItem(at: file, to: to)
    }
    static func aside(_ file: URL) -> URL { file.deletingPathExtension().appendingPathExtension("unread") }

    static var conversations: URL { dir("conversations") }
    static var attachments: URL { dir("attachments") }
    static var artifacts: URL { dir("artifacts") }
}

/// Files attached to or produced in chats.
enum AttachmentStore {
    static func url(_ a: Attachment) -> URL { HubPaths.attachments.appendingPathComponent(a.fileName) }

    static func data(_ a: Attachment) -> Data? { try? Data(contentsOf: url(a)) }

    /// File bytes for the cloud wire formats; recordings are sent as their transcript.
    static let loader: AttachmentLoader = { a in
        if a.mimeType.hasPrefix("audio/") || a.mimeType.hasPrefix("video/") {
            let t = try? String(contentsOf: HubPaths.attachments.appendingPathComponent(a.fileName + ".txt"), encoding: .utf8)
            return Data("Transcript:\n\(t ?? "(not transcribed)")".utf8)
        }
        return try? Data(contentsOf: HubPaths.attachments.appendingPathComponent(a.fileName))
    }

    static func kind(for mime: String) -> Attachment.Kind {
        if mime.hasPrefix("image/") { return .image }
        if mime == "application/pdf" { return .pdf }
        if mime.hasPrefix("text/") || ["application/json", "application/xml", "application/javascript", "application/x-sh"].contains(mime) { return .text }
        return .other
    }

    static func mimeType(forExtension ext: String) -> String {
        UTType(filenameExtension: ext.lowercased())?.preferredMIMEType ?? "application/octet-stream"
    }

    static func ext(forMime mime: String) -> String {
        UTType(mimeType: mime)?.preferredFilenameExtension ?? "bin"
    }

    @discardableResult
    static func save(_ data: Data, mimeType: String, displayName: String? = nil) -> Attachment? {
        let id = UUID()
        let ext = ext(forMime: mimeType)
        let name = "\(id.uuidString).\(ext)"
        do {
            try data.write(to: HubPaths.attachments.appendingPathComponent(name), options: .atomic)
        } catch {
            NSLog("[attachments] save failed: \(error)")
            return nil
        }
        return Attachment(id: id, kind: kind(for: mimeType), mimeType: mimeType, fileName: name,
                          displayName: displayName ?? "\(kind(for: mimeType) == .image ? "Image" : "File").\(ext)", byteCount: data.count)
    }

    static func remove(_ a: Attachment) { try? FileManager.default.removeItem(at: url(a)) }

    static func importFile(at src: URL) -> Attachment? {
        let scoped = src.startAccessingSecurityScopedResource()
        defer { if scoped { src.stopAccessingSecurityScopedResource() } }
        guard let d = try? Data(contentsOf: src) else { return nil }
        let mime = mimeType(forExtension: src.pathExtension)
        // Text files with unknown types (e.g. .swift, .py) still go in as text.
        let isText = kind(for: mime) == .other && String(data: d.prefix(4096), encoding: .utf8) != nil
        return save(d, mimeType: isText ? "text/plain" : mime, displayName: src.lastPathComponent)
    }
}
