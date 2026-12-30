/*
 * DocumentScan.swift — paper to text: the system's document camera, text recognition on
 * the phone, and a PDF of the pages in the workspace. Opened by the scan_document tool
 * and by Scan in the ask box's tray.
 *
 * Pages are worked through one at a time (a page is a 12-megapixel picture, and a model
 * may be filling the memory). The PDF has the recognized words behind the pictures, so
 * it can be searched and read again later.
 */

import AVFoundation
import CoreText
import Foundation
import HubKit
import ObjectiveC
import UIKit
import Vision
import VisionKit

struct ScannedDocument: Sendable {
    var file: URL
    var pages: [String]
    var data: Data
}

enum DocumentScan {
    /// The camera, then the text and the PDF. Nil when the user closes the camera.
    /// `reading` hears how many pages there are once the camera has closed.
    static func scan(title: String?, reading: @MainActor @Sendable (Int) -> Void = { _ in }) async throws -> ScannedDocument? {
        guard let scan = try await DocumentCamera.open() else { return nil }
        let count = await scan.pageCount
        await reading(count)
        var pages: [String] = [], drawn: [ScanPDF.Page] = []
        for i in 0..<count {
            try Task.checkCancellation()
            guard let jpeg = await scan.jpeg(i) else { continue }
            let lines = await ScanPDF.read(jpeg)
            pages.append(lines.map(\.text).joined(separator: "\n"))
            drawn.append(ScanPDF.Page(jpeg: jpeg, lines: lines))
        }
        guard !drawn.isEmpty, let pdf = ScanPDF.make(drawn) else { throw ProviderError("The scan couldn't be saved.") }
        let url = Workspace.uniqueURL(try Workspace.resolve("Scans/" + ScanText.fileName(title)))
        try Workspace.write(pdf, to: Workspace.relative(url))
        return ScannedDocument(file: url, pages: pages, data: pdf)
    }
}

// MARK: - The camera

/// What the camera handed back, read a page at a time.
@MainActor
final class CameraScan {
    private let scan: VNDocumentCameraScan
    init(_ scan: VNDocumentCameraScan) { self.scan = scan }
    var pageCount: Int { scan.pageCount }

    /// The page as a JPEG at most 2400 pixels long: plenty for small print.
    func jpeg(_ i: Int) -> Data? {
        autoreleasepool {
            let page = scan.imageOfPage(at: i)
            let long = max(page.size.width, page.size.height) * page.scale
            guard long > 0 else { return nil }
            let k = min(1, 2400 / long) * page.scale
            let size = CGSize(width: (page.size.width * k).rounded(), height: (page.size.height * k).rounded())
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            // drawn again even at full size, so the picture is upright in its own pixels
            return UIGraphicsImageRenderer(size: size, format: format)
                .image { _ in page.draw(in: CGRect(origin: .zero, size: size)) }
                .jpegData(compressionQuality: 0.75)
        }
    }
}

/// Shows the document camera over whatever is on screen and waits for it.
@MainActor
final class DocumentCamera: NSObject, VNDocumentCameraViewControllerDelegate {
    private static var current: DocumentCamera?
    private static var owner: UInt8 = 0
    private var waiting: CheckedContinuation<CameraScan?, Error>?
    private weak var camera: VNDocumentCameraViewController?

    /// The scan, or nil if the user closed the camera.
    static func open() async throws -> CameraScan? {
        guard VNDocumentCameraViewController.isSupported else { throw ProviderError("This device can't scan documents.") }
        guard current == nil else { throw ProviderError("The scanner is already open.") }
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .video)
        }
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            throw ProviderError("Camera access is off. Turn it on in the Settings app → Flash-MoE → Camera.")
        }
        guard current == nil else { throw ProviderError("The scanner is already open.") }
        guard let host = UIApplication.shared.frontController else {
            throw ProviderError("The app has to be open on screen to scan.")
        }
        try Task.checkCancellation()
        let me = DocumentCamera()
        current = me
        defer { current = nil }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<CameraScan?, Error>) in
                me.waiting = c
                let vc = VNDocumentCameraViewController()
                vc.modalPresentationStyle = .fullScreen   // no swiping it away unseen
                vc.delegate = me
                // the camera's delegate is weak: this keeps its Cancel button working however long it's up
                objc_setAssociatedObject(vc, &owner, me, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                me.camera = vc
                host.present(vc, animated: true)
            }
        } onCancel: {
            Task { @MainActor in me.finish(.failure(CancellationError())) }
        }
    }

    private func finish(_ result: Result<CameraScan?, Error>) {
        camera?.dismiss(animated: true)
        waiting?.resume(with: result)
        waiting = nil
    }

    // UIKit calls these on the main thread
    nonisolated func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
        MainActor.assumeIsolated { finish(.success(scan.pageCount > 0 ? CameraScan(scan) : nil)) }
    }
    nonisolated func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
        MainActor.assumeIsolated { finish(.success(nil)) }
    }
    nonisolated func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
        MainActor.assumeIsolated { finish(.failure(ProviderError("The scanner stopped: \(error.localizedDescription)"))) }
    }
}

extension UIApplication {
    /// The view controller on top of the app's window, when the app is on screen.
    @MainActor var frontController: UIViewController? {
        let scenes = connectedScenes.compactMap { $0 as? UIWindowScene }.filter { $0.activationState == .foregroundActive }
        var top = scenes.compactMap(\.keyWindow).first?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}

// MARK: - Text and PDF

enum ScanPDF {
    struct Line: Sendable {
        var text: String
        /// where it is on the page: 0...1 from the bottom left
        var box: CGRect
    }
    struct Page: Sendable {
        var jpeg: Data
        var lines: [Line]
    }

    /// The words on a page, on the phone, off the main thread.
    static func read(_ jpeg: Data) async -> [Line] {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            try? VNImageRequestHandler(data: jpeg).perform([request])
            return (request.results ?? []).compactMap { r in
                r.topCandidates(1).first.map { Line(text: $0.string, box: r.boundingBox) }
            }
        }.value
    }

    /// One PDF page per picture, A4 wide, with the words behind it.
    static func make(_ pages: [Page]) -> Data? {
        let out = NSMutableData()
        guard let consumer = CGDataConsumer(data: out as CFMutableData), let pdf = CGContext(consumer: consumer, mediaBox: nil, nil) else { return nil }
        for page in pages {
            // straight from the JPEG, which the PDF then keeps as it is
            guard let source = CGDataProvider(data: page.jpeg as CFData),
                  let image = CGImage(jpegDataProviderSource: source, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
                  image.width > 0 else { continue }
            var box = CGRect(x: 0, y: 0, width: 595, height: 595 * CGFloat(image.height) / CGFloat(image.width))
            pdf.beginPage(mediaBox: &box)
            pdf.setTextDrawingMode(.invisible)
            for line in page.lines {
                let r = CGRect(x: line.box.minX * box.width, y: line.box.minY * box.height,
                               width: line.box.width * box.width, height: line.box.height * box.height)
                guard r.width > 0, r.height > 0 else { continue }
                let font = CTFontCreateWithName("Helvetica" as CFString, r.height * 0.8, nil)
                let text = NSAttributedString(string: line.text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
                let ct = CTLineCreateWithAttributedString(text)
                let width = CTLineGetTypographicBounds(ct, nil, nil, nil)
                guard width > 0 else { continue }
                pdf.textMatrix = CGAffineTransform(scaleX: r.width / width, y: 1)
                pdf.textPosition = CGPoint(x: r.minX, y: r.minY + r.height * 0.2)
                CTLineDraw(ct, pdf)
            }
            pdf.draw(image, in: box)
            pdf.endPage()
        }
        pdf.closePDF()
        return out.length > 0 ? out as Data : nil
    }
}

// MARK: - The tool

struct ScanDocumentTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "scan_document",
                 description: "Open the camera for the user to scan paper (a letter, receipt, form, book page). Returns the text on the pages and saves them as a PDF in the workspace.",
                 parameters: ["type": "object", "properties": [
                    "title": ["type": "string", "description": "A short name for the file, e.g. Electricity bill"],
                 ]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let doc = try await DocumentScan.scan(title: arguments["title"]?.stringValue) else {
            return ToolOutput("The user closed the scanner without scanning anything.")
        }
        let saved = "Scanned \(doc.pages.count) page\(doc.pages.count == 1 ? "" : "s"), saved as \(Workspace.relative(doc.file))."
        let text = ScanText.joined(doc.pages)
        return ToolOutput(saved + (text.isEmpty ? " No text was found on \(doc.pages.count == 1 ? "it" : "them")." : "\n\n" + text))
    }
}

extension Attachment {
    /// A scan from the + menu: the PDF, with its text ready for models that can't open one.
    static func scan(_ doc: ScannedDocument) -> Attachment? {
        guard let a = AttachmentStore.save(doc.data, mimeType: "application/pdf", displayName: doc.file.lastPathComponent) else { return nil }
        let text = ScanText.joined(doc.pages, limit: 300_000)
        try? (text.isEmpty ? "(no text found on the pages)" : text).write(to: AttachmentText.sidecar(a), atomically: true, encoding: .utf8)
        return a
    }
}
