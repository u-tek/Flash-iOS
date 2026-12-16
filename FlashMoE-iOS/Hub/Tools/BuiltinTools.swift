/*
 * BuiltinTools.swift — registers the app's agent tools.
 */

import Foundation
import HubKit

@MainActor
enum BuiltinTools {
    static func registerAll(in registry: ToolRegistry, providers: ProviderStore) {
        registry.register(WebSearchTool(), title: "Web search", detail: "Find current information", symbol: "magnifyingglass",
                          status: { "Searching for “\($0["query"]?.stringValue ?? "")”…" })
        registry.register(FetchPageTool(), title: "Read web pages", detail: "Open a link and read it", symbol: "doc.text.magnifyingglass",
                          status: { "Reading \(URL(string: $0["url"]?.stringValue ?? "")?.host() ?? "page")…" })
        registry.register(RunPythonTool(), title: "Python", detail: "Calculations, data and charts (sandboxed)", symbol: "chevron.left.forwardslash.chevron.right",
                          status: { _ in "Running Python…" })
        registry.register(RunJavaScriptTool(), title: "JavaScript", detail: "Quick scripts (sandboxed)", symbol: "curlybraces",
                          status: { _ in "Running JavaScript…" })
        registry.register(GenerateImageTool(providers: providers), title: "Image generation", detail: "OpenAI, Gemini or Image Playground",
                          symbol: "photo.badge.plus", status: { _ in "Creating an image…" })
        registry.register(RememberTool(), title: "Memory", detail: "Remember things you tell it to", symbol: "brain.head.profile",
                          status: { _ in "Saving to memory…" })
    }
}
