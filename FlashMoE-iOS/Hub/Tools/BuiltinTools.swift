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
        registry.register(BrowserOpenTool(), title: "Browser: open", detail: "Open pages in the Browser tab", symbol: "safari",
                          status: { "Opening \($0["url"]?.stringValue ?? "a page")…" })
        registry.register(BrowserReadTool(), title: "Browser: read", detail: "Read the open page", symbol: "doc.plaintext",
                          status: { _ in "Reading the page…" })
        registry.register(BrowserClickTool(), title: "Browser: click", detail: "Click links and buttons (asks first)", symbol: "cursorarrow.click",
                          status: { "Clicking element \($0["element"]?.intValue ?? 0)…" })
        registry.register(BrowserTypeTool(), title: "Browser: type", detail: "Fill in fields (asks first)", symbol: "keyboard",
                          status: { "Typing “\($0["text"]?.stringValue ?? "")”…" })
        registry.register(BrowserScrollTool(), title: "Browser: scroll", detail: "Scroll the page", symbol: "arrow.up.and.down",
                          status: { _ in "Scrolling…" })
        registry.register(BrowserBackTool(), title: "Browser: back", detail: "Go back a page", symbol: "chevron.backward",
                          status: { _ in "Going back…" })
        registry.register(BrowserScreenshotTool(), title: "Browser: screenshot", detail: "Show you the page", symbol: "camera.viewfinder",
                          status: { _ in "Taking a screenshot…" })
        registry.register(ListFilesTool(), title: "Files: list", detail: "See what's in your workspace folder", symbol: "folder",
                          status: { _ in "Looking at your files…" })
        registry.register(ReadFileTool(), title: "Files: read", detail: "Read workspace files", symbol: "doc.text",
                          status: { "Reading \($0["path"]?.stringValue ?? "a file")…" })
        registry.register(WriteFileTool(), title: "Files: write", detail: "Create files in the workspace", symbol: "square.and.pencil",
                          status: { "Writing \($0["path"]?.stringValue ?? "a file")…" })
        registry.register(EditFileTool(), title: "Files: edit", detail: "Change workspace files", symbol: "pencil.line",
                          status: { "Editing \($0["path"]?.stringValue ?? "a file")…" })
        registry.register(DeleteFileTool(), title: "Files: delete", detail: "Delete workspace files (asks first)", symbol: "trash",
                          status: { "Deleting \($0["path"]?.stringValue ?? "a file")…" })
        registry.register(RememberTool(), title: "Memory", detail: "Remember things you tell it to", symbol: "brain.head.profile",
                          status: { _ in "Saving to memory…" })
    }
}
