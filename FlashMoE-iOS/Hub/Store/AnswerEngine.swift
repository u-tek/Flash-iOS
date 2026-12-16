/*
 * AnswerEngine.swift — Perplexity-style answers: search, read the top pages,
 * answer with numbered citations, suggest follow-ups.
 *
 * What Perplexity gets right, and what this copies: sources first (shown while the
 * answer is written), every claim tied to a numbered source you can open, a short
 * direct answer instead of a chat essay, focus modes that narrow where it looks,
 * and follow-up questions that keep the thread. It works with any model the app
 * has (cloud keys or on-device); on-device models get fewer, shorter sources.
 *
 * Speed: pages are fetched in parallel as plain HTML (no browser), with the
 * in-app headless browser only for pages that need JavaScript.
 */

import Foundation
import HubKit
import Observation

enum AnswerFocus: String, CaseIterable, Identifiable {
    case web = "Web", news = "News", academic = "Academic", reddit = "Reddit", youtube = "YouTube", code = "Code"
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .web: return "globe"
        case .news: return "newspaper"
        case .academic: return "graduationcap"
        case .reddit: return "bubble.left.and.text.bubble.right"
        case .youtube: return "play.rectangle"
        case .code: return "chevron.left.forwardslash.chevron.right"
        }
    }

    func searchQuery(_ q: String) -> String {
        switch self {
        case .web: return q
        case .news: return q + " news"
        case .academic: return q + " (site:arxiv.org OR site:pubmed.ncbi.nlm.nih.gov OR site:semanticscholar.org OR site:nature.com OR site:science.org)"
        case .reddit: return q + " site:reddit.com"
        case .youtube: return q + " site:youtube.com"
        case .code: return q + " (site:stackoverflow.com OR site:github.com OR site:developer.apple.com OR site:docs.python.org)"
        }
    }
}

struct AnswerSource: Identifiable, Hashable {
    let id: Int          // the [n] it is cited as
    var title: String
    var url: String
    var snippet: String
    var read = false
    var domain: String { URL(string: url)?.host()?.replacingOccurrences(of: "www.", with: "") ?? url }
}

@MainActor
@Observable
final class AnswerSession {
    enum Phase: Equatable { case searching, reading, writing, done }

    struct Turn: Identifiable {
        let id = UUID()
        var question: String
        var focus: AnswerFocus
        var sources: [AnswerSource] = []
        var answer = ""
        var related: [String] = []
        var phase: Phase = .searching
        var error: String?
        var model: String = ""
    }

    var turns: [Turn] = []
    private var task: Task<Void, Never>?

    var isRunning: Bool { task != nil }

    func stop() {
        task?.cancel()
        task = nil
        if let i = turns.indices.last, turns[i].phase != .done { turns[i].phase = .done }
    }

    func clear() { stop(); turns = [] }

    func ask(_ question: String, focus: AnswerFocus, model: ModelRef, providers: ProviderStore, engine: FlashMoEEngine) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        stop()
        let history = turns.suffix(2).filter { !$0.answer.isEmpty }
        turns.append(Turn(question: q, focus: focus))
        let i = turns.count - 1
        task = Task { [weak self] in
            await self?.run(i, q, focus, history: Array(history), model: model, providers: providers, engine: engine)
            self?.task = nil
        }
    }

    private func edit(_ id: UUID, _ f: (inout Turn) -> Void) {
        if let k = turns.firstIndex(where: { $0.id == id }) { f(&turns[k]) }
    }

    private func run(_ i: Int, _ q: String, _ focus: AnswerFocus, history: [Turn], model: ModelRef,
                     providers: ProviderStore, engine: FlashMoEEngine) async {
        let tid = turns[i].id
        do {
            let resolved = try ProviderFactory.make(model, providers: providers, engine: engine)
            edit(tid) { $0.model = resolved.label }
            let onDevice = providers.provider(model.providerId)?.kind == .onDevice
            // a follow-up is searched with the previous question for context
            let searchText = history.last.map { "\($0.question) \(q)" } ?? q
            let results = try await WebSearch.search(focus.searchQuery(searchText), count: 8)
            try Task.checkCancellation()
            var sources = results.enumerated().map {
                AnswerSource(id: $0.offset + 1, title: $0.element.title, url: $0.element.url, snippet: $0.element.snippet)
            }
            if sources.isEmpty { throw ProviderError("The search found nothing. Try other words, or another focus.") }
            edit(tid) { $0.sources = sources; $0.phase = .reading }

            let readCount = onDevice ? 3 : 5
            let perSource = onDevice ? 1_500 : 4_000
            let texts = await Self.readPages(Array(sources.prefix(readCount)), limit: perSource)
            try Task.checkCancellation()
            for k in sources.indices where texts[sources[k].id] != nil { sources[k].read = true }
            edit(tid) { $0.sources = sources; $0.phase = .writing }

            var block = ""
            for s in sources {
                block += "[\(s.id)] \(s.title) — \(s.domain)\n\(texts[s.id] ?? s.snippet)\n\n"
            }
            let today = Date().formatted(date: .long, time: .omitted)
            let system = """
            You answer questions from web search results. Today is \(today).
            - Start with the direct answer in one or two sentences, then add only the detail that helps.
            - Use only the numbered sources below. After each claim, cite its source like [1] or [2][4].
            - If the sources disagree, say so. If they don't answer the question, say what is missing.
            - Use short paragraphs or a short list. No heading at the start.
            - Finish with a line that says exactly RELATED: followed by three short follow-up questions, one per line.
            """
            var messages: [Message] = []
            for h in history {
                messages.append(.user(h.question))
                messages.append(Message(role: .assistant, parts: [.text(h.answer)]))
            }
            messages.append(.user("Question: \(q)\n\nSources:\n\(block)"))
            let request = ChatRequest(model: model.model, system: system, messages: messages,
                                      maxTokens: onDevice ? 700 : 1_200, temperature: 0.3)
            var raw = ""
            for try await ev in resolved.provider.stream(request) {
                try Task.checkCancellation()
                if case .text(let t) = ev {
                    raw += t
                    let shown = Self.answerPart(raw)
                    edit(tid) { $0.answer = shown }
                }
            }
            let answer = Self.answerPart(raw), related = Self.relatedPart(raw)
            edit(tid) { $0.answer = answer; $0.related = related; $0.phase = .done }
        } catch is CancellationError {
            edit(tid) { $0.phase = .done }
        } catch {
            let message = error.localizedDescription
            edit(tid) { $0.error = message; $0.phase = .done }
        }
    }

    // MARK: Reading pages

    /// Page text for each source id, read in parallel (plain fetch first, browser fallback).
    nonisolated static func readPages(_ sources: [AnswerSource], limit: Int) async -> [Int: String] {
        await withTaskGroup(of: (Int, String?).self) { group in
            for s in sources {
                group.addTask {
                    guard let url = URL(string: s.url) else { return (s.id, nil) }
                    if let t = await fetchText(url), t.count > 600 { return (s.id, String(t.prefix(limit))) }
                    let rendered = try? await withTimeout(10) { try await HeadlessWeb.readPage(url).text }
                    return (s.id, rendered.map { String($0.prefix(limit)) })
                }
            }
            var out: [Int: String] = [:]
            for await (id, text) in group { if let text, !text.isEmpty { out[id] = text } }
            return out
        }
    }

    nonisolated static func fetchText(_ url: URL) async -> String? {
        var r = URLRequest(url: url)
        r.timeoutInterval = 6
        r.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
                   forHTTPHeaderField: "User-Agent")
        guard let (d, resp) = try? await URLSession.shared.data(for: r),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              (http.value(forHTTPHeaderField: "Content-Type") ?? "text/html").contains("html") else { return nil }
        return htmlText(String(decoding: d.prefix(1_500_000), as: UTF8.self))
    }

    /// Readable text from HTML: drops scripts, styles and navigation, then tags.
    nonisolated static func htmlText(_ html: String) -> String {
        var s = html
        for tag in ["script", "style", "noscript", "svg", "nav", "header", "footer", "form", "aside"] {
            s = s.replacingOccurrences(of: "<\(tag)[^>]*>[\\s\\S]*?</\(tag)>", with: " ", options: [.regularExpression, .caseInsensitive])
        }
        s = s.replacingOccurrences(of: "<(br|/p|/div|/li|/h[1-6]|/tr)[^>]*>", with: "\n", options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        for (e, c) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'")] {
            s = s.replacingOccurrences(of: e, with: c)
        }
        s = s.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: "\\s*\\n\\s*", with: "\n", options: .regularExpression)
        // keep lines that read like text, not menus
        return s.split(separator: "\n").filter { $0.count > 40 }.joined(separator: "\n")
    }

    nonisolated static func withTimeout<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { g in
            g.addTask { try await work() }
            g.addTask { try await Task.sleep(for: .seconds(seconds)); throw CancellationError() }
            let first = try await g.next()!
            g.cancelAll()
            return first
        }
    }

    // MARK: Parsing the reply

    nonisolated static func answerPart(_ raw: String) -> String {
        guard let r = raw.range(of: "RELATED:") else {
            // hide a marker that is still arriving
            if let tail = raw.range(of: "\nRELA", options: .backwards), raw[tail.lowerBound...].count < 9 {
                return String(raw[..<tail.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return raw.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return String(raw[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated static func relatedPart(_ raw: String) -> [String] {
        guard let r = raw.range(of: "RELATED:") else { return [] }
        let bullets = CharacterSet(charactersIn: "-*•0123456789. )")
        var out: [String] = []
        for line in raw[r.upperBound...].split(separator: "\n") {
            let trimmed: String = line.trimmingCharacters(in: .whitespaces)
            let q: String = trimmed.trimmingCharacters(in: bullets)
            if q.count > 3 { out.append(q) }
            if out.count == 3 { break }
        }
        return out
    }
}
