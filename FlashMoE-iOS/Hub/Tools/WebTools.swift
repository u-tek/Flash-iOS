/*
 * WebTools.swift — web_search and fetch_page.
 *
 * Search uses Brave or Tavily when the user added a key for one (Settings → Tools),
 * otherwise DuckDuckGo's HTML page (no key, but it may rate-limit).
 */

import Foundation
import HubKit

enum SearchBackend: String, CaseIterable, Identifiable {
    case duckduckgo, brave, tavily
    var id: String { rawValue }
    var title: String {
        switch self {
        case .duckduckgo: return "DuckDuckGo (no key)"
        case .brave: return "Brave Search API"
        case .tavily: return "Tavily"
        }
    }
    var keyAccount: String { "search.\(rawValue)" }
    static var current: SearchBackend {
        SearchBackend(rawValue: UserDefaults.standard.string(forKey: "hub.searchBackend") ?? "") ?? .duckduckgo
    }
}

struct SearchResult { var title: String; var url: String; var snippet: String }

enum WebSearch {
    static func search(_ query: String, count: Int) async throws -> [SearchResult] {
        let backend = SearchBackend.current
        let key = Keychain.get(backend.keyAccount)
        switch backend {
        case .brave where !(key ?? "").isEmpty:
            var c = URLComponents(string: "https://api.search.brave.com/res/v1/web/search")!
            c.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "count", value: String(count))]
            var r = URLRequest(url: c.url!)
            r.setValue(key, forHTTPHeaderField: "X-Subscription-Token")
            r.setValue("application/json", forHTTPHeaderField: "Accept")
            let (d, resp) = try await URLSession.shared.data(for: r.leaving(.search))
            try check(resp, d)
            let j = JSONValue.parse(d)
            return (j?["web"]?["results"]?.arrayValue ?? []).map {
                SearchResult(title: $0["title"]?.stringValue ?? "", url: $0["url"]?.stringValue ?? "",
                             snippet: stripTags($0["description"]?.stringValue ?? ""))
            }
        case .tavily where !(key ?? "").isEmpty:
            var r = URLRequest(url: URL(string: "https://api.tavily.com/search")!)
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.setValue("Bearer \(key!)", forHTTPHeaderField: "Authorization")
            r.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "max_results": count])
            let (d, resp) = try await URLSession.shared.data(for: r.leaving(.search))
            try check(resp, d)
            let j = JSONValue.parse(d)
            return (j?["results"]?.arrayValue ?? []).map {
                SearchResult(title: $0["title"]?.stringValue ?? "", url: $0["url"]?.stringValue ?? "",
                             snippet: $0["content"]?.stringValue ?? "")
            }
        default:
            return try await duckDuckGo(query, count: count)
        }
    }

    static func check(_ resp: URLResponse, _ d: Data) throws {
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if !(200..<300).contains(status) { throw ProviderError(status: status, Wire.errorMessage(from: d)) }
    }

    static func duckDuckGo(_ query: String, count: Int) async throws -> [SearchResult] {
        var r = URLRequest(url: URL(string: "https://html.duckduckgo.com/html/")!)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
                   forHTTPHeaderField: "User-Agent")
        let q = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query
        r.httpBody = Data("q=\(q)&kl=wt-wt".utf8)
        let (d, resp) = try await URLSession.shared.data(for: r.leaving(.search))
        try check(resp, d)
        let html = String(decoding: d, as: UTF8.self)
        var out: [SearchResult] = []
        // <a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2F...">Title</a>
        let linkRe = try NSRegularExpression(pattern: #"<a[^>]*class="result__a"[^>]*href="([^"]+)"[^>]*>(.*?)</a>"#, options: [.dotMatchesLineSeparators])
        let snipRe = try NSRegularExpression(pattern: #"class="result__snippet"[^>]*>(.*?)</a>"#, options: [.dotMatchesLineSeparators])
        let ns = html as NSString
        let links = linkRe.matches(in: html, range: NSRange(location: 0, length: ns.length))
        let snips = snipRe.matches(in: html, range: NSRange(location: 0, length: ns.length))
        for (i, m) in links.enumerated() where out.count < count {
            var href = ns.substring(with: m.range(at: 1)).replacingOccurrences(of: "&amp;", with: "&")
            if let c = URLComponents(string: href.hasPrefix("//") ? "https:" + href : href),
               let u = c.queryItems?.first(where: { $0.name == "uddg" })?.value { href = u }
            if href.contains("duckduckgo.com/y.js") { continue }   // ads
            let title = stripTags(ns.substring(with: m.range(at: 2)))
            let snippet = i < snips.count ? stripTags(ns.substring(with: snips[i].range(at: 1))) : ""
            out.append(SearchResult(title: title, url: href, snippet: snippet))
        }
        if out.isEmpty && html.contains("anomaly") {
            throw ProviderError("DuckDuckGo is rate-limiting searches. Add a Brave or Tavily key in Settings → Tools.")
        }
        return out
    }

    static func stripTags(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (a, b) in [("&amp;", "&"), ("&quot;", "\""), ("&#x27;", "'"), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " ")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct WebSearchTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "web_search", description: "Search the web. Returns titles, URLs and snippets. Use fetch_page to read a result.",
                 parameters: ["type": "object",
                              "properties": ["query": ["type": "string", "description": "Search query"],
                                             "count": ["type": "integer", "description": "Number of results (1-10, default 6)"]],
                              "required": ["query"]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let q = arguments["query"]?.stringValue, !q.isEmpty else { return .error("Missing query") }
        let n = max(1, min(10, arguments["count"]?.intValue ?? 6))
        let results = try await WebSearch.search(q, count: n)
        if results.isEmpty { return ToolOutput("No results.") }
        return ToolOutput(results.enumerated().map { i, r in "\(i + 1). \(r.title)\n   \(r.url)\n   \(r.snippet)" }.joined(separator: "\n"))
    }
}

struct FetchPageTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "fetch_page", description: "Open a web page (JavaScript runs) and return its readable text.",
                 parameters: ["type": "object",
                              "properties": ["url": ["type": "string", "description": "http(s) URL"],
                                             "include_links": ["type": "boolean", "description": "Also list the page's links"]],
                              "required": ["url"]])
    }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let s = arguments["url"]?.stringValue, let url = URL(string: s), url.scheme?.hasPrefix("http") == true else {
            return .error("Give a full http(s) URL.")
        }
        let page = try await HeadlessWeb.readPage(url)
        var text = page.text
        if text.count > 24_000 { text = String(text.prefix(24_000)) + "\n…[truncated]" }
        var out = "Title: \(page.title)\nURL: \(page.url)\n\n\(text)"
        if arguments["include_links"]?.boolValue == true {
            out += "\n\nLinks:\n" + page.links.prefix(80).map { "- \($0.0): \($0.1)" }.joined(separator: "\n")
        }
        return ToolOutput(out)
    }
}
