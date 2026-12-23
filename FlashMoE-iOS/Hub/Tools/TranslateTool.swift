/*
 * TranslateTool.swift — translation on the phone with Apple's Translation framework:
 * nothing is sent anywhere, and long text costs a model nothing but reading the result.
 *
 * Each language is a download the system keeps. When one is missing, the system's own
 * sheet asks for it, which needs a view on screen (TranslationHost).
 */

import Foundation
import HubKit
import NaturalLanguage
import PDFKit
import SwiftUI
import Translation

enum Translator {
    struct Output: Sendable {
        var text: String
        /// language codes
        var from: String
        var to: String
        /// a language was downloaded on the way
        var downloaded: Bool
    }

    /// The language `text` is written in, or nil when it's too short or mixed to tell.
    static func detect(_ text: String) -> String? {
        let r = NLLanguageRecognizer()
        r.processString(String(text.prefix(4000)))
        guard let best = r.languageHypotheses(withMaximum: 1).first, best.key != .undetermined, best.value > 0.4 else { return nil }
        return best.key.rawValue
    }

    static func translate(_ text: String, from: String?, to: String) async throws -> Output {
        guard let source = from ?? detect(text) else {
            throw ProviderError("Couldn't tell what language this is. Pass it in from.")
        }
        if LanguageNames.same(source, to) { return Output(text: text, from: source, to: to, downloaded: false) }

        let offered = await LanguageAvailability().supportedLanguages.map(\.minimalIdentifier)
        guard let s = LanguageNames.best(source, among: offered), let t = LanguageNames.best(to, among: offered) else {
            let missing = LanguageNames.best(source, among: offered) == nil ? source : to
            let list = Set(offered.map { LanguageNames.name($0) }).sorted().joined(separator: ", ")
            throw ProviderError("The phone's translator doesn't have \(LanguageNames.name(missing)). It has: \(list).")
        }
        let a = Locale.Language(identifier: s), b = Locale.Language(identifier: t)
        switch await LanguageAvailability().status(from: a, to: b) {
        case .installed:
            let session = TranslationSession(installedSource: a, target: b)
            let done = try await run(session, text)
            return Output(text: done, from: s, to: t, downloaded: false)
        case .supported:
            let done = try await TranslationHost.run(from: a, to: b, text: text)
            return Output(text: done, from: s, to: t, downloaded: true)
        case .unsupported:
            throw ProviderError("The phone's translator can't go from \(LanguageNames.name(s)) to \(LanguageNames.name(t)).")
        @unknown default:
            throw ProviderError("The phone's translator isn't available for \(LanguageNames.name(t)).")
        }
    }

    /// Paragraph by paragraph, so the layout stays.
    static func run(_ session: TranslationSession, _ text: String) async throws -> String {
        var lines = ScanText.unwrapped(text).components(separatedBy: "\n")
        let asked = lines.indices
            .filter { lines[$0].contains(where: \.isLetter) }
            .map { TranslationSession.Request(sourceText: lines[$0], clientIdentifier: String($0)) }
        guard !asked.isEmpty else { return text }
        for r in try await session.translations(from: asked) {
            if let i = r.clientIdentifier.flatMap({ Int($0) }), lines.indices.contains(i) { lines[i] = r.targetText }
        }
        return lines.joined(separator: "\n")
    }
}

/// An invisible view on the current page: the system shows its download sheet over it.
@MainActor
final class TranslationHost {
    private var waiting: CheckedContinuation<String, Error>?
    private var controller: UIViewController?

    static func run(from: Locale.Language, to: Locale.Language, text: String) async throws -> String {
        let names = "\(LanguageNames.name(from.minimalIdentifier)) to \(LanguageNames.name(to.minimalIdentifier))"
        guard let page = UIApplication.shared.frontController else {
            throw ProviderError("A language for \(names) has to be downloaded first. Open the app and ask again.")
        }
        try Task.checkCancellation()
        let host = TranslationHost()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<String, Error>) in
                host.waiting = c
                let view = TranslationHostView(configuration: .init(source: from, target: to)) { session in
                    do {
                        try await session.prepareTranslation()   // the system asks, and downloads
                        let done = try await Translator.run(session, text)
                        host.finish(.success(done))
                    } catch {
                        let installed = await LanguageAvailability().status(from: from, to: to) == .installed
                        host.finish(.failure(ProviderError(installed
                            ? "The translation stopped: \(error.localizedDescription)"
                            : "\(names) isn't downloaded yet, so nothing was translated. The phone asks for the download when the user tries again.")))
                    }
                }
                let vc = UIHostingController(rootView: view)
                vc.view.backgroundColor = .clear
                vc.view.isUserInteractionEnabled = false
                vc.view.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
                page.addChild(vc)
                page.view.addSubview(vc.view)
                vc.didMove(toParent: page)
                host.controller = vc
            }
        } onCancel: {
            Task { @MainActor in host.finish(.failure(CancellationError())) }
        }
    }

    private func finish(_ result: Result<String, Error>) {
        waiting?.resume(with: result)
        waiting = nil
        controller?.willMove(toParent: nil)
        controller?.view.removeFromSuperview()
        controller?.removeFromParent()
        controller = nil
    }
}

private struct TranslationHostView: View {
    let configuration: TranslationSession.Configuration
    let work: @MainActor (TranslationSession) async -> Void

    var body: some View {
        Color.clear.accessibilityHidden(true).translationTask(configuration) { session in await work(session) }
    }
}

struct TranslateTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "translate_text",
                 description: "Translate text or a workspace file with this phone's own translator: private, works offline, good for long text.",
                 parameters: ["type": "object", "properties": [
                    "text": ["type": "string", "description": "The text to translate"],
                    "path": ["type": "string", "description": "Instead of text: a text file or PDF in the workspace"],
                    "to": ["type": "string", "description": "Language to translate into, e.g. Spanish. The phone's language if left out"],
                    "from": ["type": "string", "description": "Language it's in; found by itself if left out"],
                 ]])
    }
    private static let limit = 30_000

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        var text = arguments["text"]?.stringValue ?? ""
        if text.isEmpty, let path = arguments["path"]?.stringValue, !path.isEmpty {
            let url = try Workspace.resolve(path)
            guard let data = try? Data(contentsOf: url) else { return .error("No such file.") }
            guard let read = url.pathExtension.lowercased() == "pdf" ? PDFDocument(data: data)?.string : String(data: data, encoding: .utf8) else {
                return .error("\(path) has no text to translate.")
            }
            text = read
        }
        guard text.contains(where: \.isLetter) else { return .error("There's no text to translate. Pass text or path.") }
        let cut = text.count - Self.limit
        if cut > 0 { text = String(text.prefix(Self.limit)) }

        var codes: [String: String] = [:]
        for key in ["to", "from"] {
            guard let name = arguments[key]?.stringValue, !name.trimmingCharacters(in: .whitespaces).isEmpty,
                  !(key == "from" && ["auto", "detect", "unknown"].contains(name.lowercased())) else { continue }
            guard let c = LanguageNames.code(name) else { return .error("“\(name)” isn't a language this knows. Use its English name or code, e.g. Spanish or es.") }
            codes[key] = c
        }
        let to = codes["to"] ?? Locale.preferredLanguages.first ?? "en"
        let r = try await Translator.translate(text, from: codes["from"], to: to)
        let from = LanguageNames.name(r.from), into = LanguageNames.name(r.to)
        if LanguageNames.same(r.from, r.to) { return ToolOutput("The text is already in \(into).") }
        return ToolOutput("\(from) to \(into)\(r.downloaded ? " (just downloaded)" : ""):\n\(r.text)"
                          + (cut > 0 ? "\n[… \(cut) more characters weren't translated; pass the rest separately]" : ""))
    }
}
