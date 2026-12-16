/*
 * AttachmentText.swift — text pulled out of attachments, for models that can't
 * read the file itself: PDF text (PDFKit), text in photos (Vision OCR) and audio
 * or video transcripts (on-device speech recognition). Saved next to the
 * attachment so it is worked out once.
 */

import Foundation
import PDFKit
import Vision
import Speech
import HubKit

enum AttachmentText {
    static func sidecar(_ a: Attachment) -> URL {
        HubPaths.attachments.appendingPathComponent(a.fileName + ".txt")
    }

    /// Text already extracted for this attachment.
    static func cached(_ a: Attachment) -> String? {
        try? String(contentsOf: sidecar(a), encoding: .utf8)
    }

    static func isMedia(_ a: Attachment) -> Bool {
        a.mimeType.hasPrefix("audio/") || a.mimeType.hasPrefix("video/")
    }

    /// Whether a model that reads only text needs this attachment converted.
    static func needsExtraction(_ a: Attachment, modelReadsFiles: Bool) -> Bool {
        if isMedia(a) { return true }            // no provider here takes audio
        if modelReadsFiles { return false }
        return a.kind == .pdf || a.kind == .image
    }

    /// Work out and save the text (no-op if done before).
    static func prepare(_ a: Attachment) async {
        if FileManager.default.fileExists(atPath: sidecar(a).path) { return }
        let url = AttachmentStore.url(a)
        var text: String?
        if isMedia(a) {
            text = await transcribe(url).map { $0.isEmpty ? "(no speech found)" : $0 }
        } else if a.kind == .pdf {
            text = PDFDocument(url: url)?.string.map { String($0.prefix(300_000)) }
        } else if a.kind == .image {
            text = await recognizeText(url).map { $0.isEmpty ? "(no text found in the image)" : "Text found in the image:\n" + $0 }
        }
        if let text { try? text.write(to: sidecar(a), atomically: true, encoding: .utf8) }
    }

    /// Resumes a continuation once, however many callbacks arrive.
    private final class Once<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var c: CheckedContinuation<T, Never>?
        init(_ c: CheckedContinuation<T, Never>) { self.c = c }
        func resume(_ v: T) {
            lock.lock(); let cont = c; c = nil; lock.unlock()
            cont?.resume(returning: v)
        }
    }

    private static func recognizeText(_ url: URL) async -> String? {
        await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            let once = Once(c)
            let request = VNRecognizeTextRequest { req, _ in
                let lines = (req.results as? [VNRecognizedTextObservation] ?? []).compactMap { $0.topCandidates(1).first?.string }
                once.resume(lines.joined(separator: "\n"))
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            do { try VNImageRequestHandler(url: url).perform([request]) } catch { once.resume(nil) }
        }
    }

    private static func transcribe(_ url: URL) async -> String? {
        let ok = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard ok, let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else { return nil }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
        request.addsPunctuation = true
        return await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            let once = Once(c)
            recognizer.recognitionTask(with: request) { result, error in
                if let r = result, r.isFinal { once.resume(r.bestTranscription.formattedString) }
                else if error != nil { once.resume(result?.bestTranscription.formattedString) }
            }
        }
    }

    /// The attachment as text for a text-only model ("" if there's nothing to say).
    static func inline(_ a: Attachment) -> String {
        if a.kind == .text, let d = AttachmentStore.data(a) {
            return "Attached file \(a.displayName):\n```\n\(String(decoding: d.prefix(60_000), as: UTF8.self))\n```"
        }
        if let t = cached(a) {
            let label = isMedia(a) ? "Transcript of \(a.displayName)" : a.kind == .image ? "Image \(a.displayName)" : "Text of \(a.displayName)"
            return "\(label):\n```\n\(t.prefix(60_000))\n```"
        }
        return "[\(a.displayName) is attached, but this model can't read it]"
    }
}
