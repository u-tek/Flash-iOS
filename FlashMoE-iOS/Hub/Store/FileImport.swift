/*
 * FileImport.swift — files shared to the app ("Open in…" / the share sheet's
 * app row, or Files): ask about them in a new chat, or, for audio and video,
 * turn them into a recording with a transcript and notes.
 */

import Foundation
import AVFoundation
import CoreMedia
import UniformTypeIdentifiers
import HubKit

struct IncomingFile: Identifiable, Equatable {
    let id = UUID()
    /// Our own copy (in the temporary folder).
    let url: URL
    let name: String
    let type: UTType?

    var isMedia: Bool { type.map { $0.conforms(to: .audio) || $0.conforms(to: .movie) } ?? false }
    var mimeType: String { type?.preferredMIMEType ?? "application/octet-stream" }
}

@MainActor
enum FileImport {
    /// Copies a file another app handed us (it may be on loan, in place).
    static func receive(_ url: URL) -> IncomingFile? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("incoming-\(UUID().uuidString)", isDirectory: true)
        let copy = dir.appendingPathComponent(url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: copy)
        } catch {
            NSLog("[import] couldn't copy \(url.lastPathComponent): \(error)")
            return nil
        }
        let type = (try? copy.resourceValues(forKeys: [.contentTypeKey]).contentType) ?? UTType(filenameExtension: copy.pathExtension)
        return IncomingFile(url: copy, name: url.lastPathComponent, type: type)
    }

    static func attachment(_ f: IncomingFile) -> Attachment? {
        guard let d = try? Data(contentsOf: f.url) else { return nil }
        return AttachmentStore.save(d, mimeType: f.mimeType, displayName: f.name)
    }

    /// Audio or video → an m4a recording, transcribed on the phone.
    static func recording(_ f: IncomingFile) async throws -> UUID {
        let asset = AVURLAsset(url: f.url)
        let seconds = (try? await asset.load(.duration).seconds) ?? 0
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString).m4a")
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw ProviderError("This file's audio can't be read.")
        }
        try await export.export(to: out, as: .m4a)
        let date = (try? f.url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
        let id = RecordingStore.shared.add(file: out, duration: seconds.isFinite ? seconds : 0, date: date)
        let title = (f.name as NSString).deletingPathExtension
        if !title.isEmpty { RecordingStore.shared.update(id) { $0.title = title } }
        return id
    }
}
