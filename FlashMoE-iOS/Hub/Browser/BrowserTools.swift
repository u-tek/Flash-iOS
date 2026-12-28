/*
 * BrowserTools.swift — let the agent drive the in-app browser (the user can watch
 * in the Browser tab). Clicking and typing ask for approval unless turned off.
 */

import Foundation
import UIKit
import HubKit

enum BrowserSettings {
    static var askBeforeActions: Bool {
        UserDefaults.standard.object(forKey: "hub.browserAsk") as? Bool ?? true
    }
}

@MainActor
private func describe(_ s: BrowserModel.Snapshot, textLimit: Int = 6000) -> String {
    var t = s.text
    if t.count > textLimit { t = String(t.prefix(textLimit)) + "\n…[more text: use browser_read]" }
    return """
    Page: \(s.title)
    URL: \(s.url)

    Interactive elements (use the numbers with browser_click / browser_type):
    \(s.elements.isEmpty ? "(none found)" : s.elements.joined(separator: "\n"))

    Text:
    \(t)
    """
}

struct BrowserOpenTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "browser_open", description: "Open a URL (or search words) in the user's in-app browser. Returns the page's interactive elements and text.",
                 parameters: ["type": "object", "properties": ["url": ["type": "string", "description": "URL or search words"]], "required": ["url"]])
    }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let input = arguments["url"]?.stringValue, let url = BrowserModel.destination(for: input) else { return .error("Missing url") }
        return try await MainActor.run { BrowserModel.shared }.withActivity("Opening \(url.host() ?? "page")…") { b in
            await b.openAndWait(url)
            return ToolOutput(describe(try await b.snapshot()))
        }
    }
}

struct BrowserReadTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "browser_read", description: "Read the current browser page again: elements and full text.",
                 parameters: ["type": "object", "properties": [:]])
    }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        try await MainActor.run { BrowserModel.shared }.withActivity("Reading the page…") { b in
            ToolOutput(describe(try await b.snapshot(maxText: 30_000), textLimit: 30_000))
        }
    }
}

struct BrowserClickTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "browser_click", description: "Click an element by its number from the latest page listing.",
                 parameters: ["type": "object", "properties": ["element": ["type": "integer", "description": "Element number"]], "required": ["element"]])
    }
    var needsApproval: Bool { BrowserSettings.askBeforeActions || AppTools.startedOutside }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let id = arguments["element"]?.intValue else { return .error("Missing element") }
        return try await MainActor.run { BrowserModel.shared }.withActivity("Clicking [\(id)]…") { b in
            let msg = try await b.act(id, """
              if (el.tagName === 'A' && el.target === '_blank' && el.href) { location.href = el.href; return 'navigating'; }
              el.focus(); el.click(); return 'clicked';
            """)
            if msg.hasPrefix("No element") { return .error(msg) }
            await b.waitForLoad(timeout: 10)
            return ToolOutput("\(msg)\n\n" + describe(try await b.snapshot()))
        }
    }
}

struct BrowserTypeTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "browser_type", description: "Type text into an input by its number. Set submit to press Enter / submit the form.",
                 parameters: ["type": "object",
                              "properties": ["element": ["type": "integer"], "text": ["type": "string"],
                                             "submit": ["type": "boolean", "description": "Press Enter after typing"]],
                              "required": ["element", "text"]])
    }
    var needsApproval: Bool { BrowserSettings.askBeforeActions || AppTools.startedOutside }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        guard let id = arguments["element"]?.intValue, let text = arguments["text"]?.stringValue else { return .error("Missing element or text") }
        let submit = arguments["submit"]?.boolValue ?? false
        let textJSON = JSONValue.string(text).jsonString
        return try await MainActor.run { BrowserModel.shared }.withActivity("Typing into [\(id)]…") { b in
            let hidden = (try? await b.act(id, "return el.type === 'password' ? 'password' : ''")) == "password"
            try SentLog.shared.leaves(.page, to: b.url?.host() ?? "") { [SentPart(.you, hidden ? "•••" : text)] }
            let msg = try await b.act(id, """
              el.focus();
              const v = \(textJSON);
              if (el.isContentEditable) { el.innerText = v; }
              else {
                const proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : (el.tagName === 'SELECT' ? HTMLSelectElement.prototype : HTMLInputElement.prototype);
                const setter = Object.getOwnPropertyDescriptor(proto, 'value').set;
                setter.call(el, v);
              }
              el.dispatchEvent(new Event('input', { bubbles: true }));
              el.dispatchEvent(new Event('change', { bubbles: true }));
              if (\(submit ? "true" : "false")) {
                const opts = { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true };
                el.dispatchEvent(new KeyboardEvent('keydown', opts));
                el.dispatchEvent(new KeyboardEvent('keypress', opts));
                el.dispatchEvent(new KeyboardEvent('keyup', opts));
                if (el.form) { el.form.requestSubmit ? el.form.requestSubmit() : el.form.submit(); }
              }
              return 'typed';
            """)
            if msg.hasPrefix("No element") { return .error(msg) }
            if submit { await b.waitForLoad(timeout: 12) }
            return ToolOutput("\(msg)\n\n" + describe(try await b.snapshot()))
        }
    }
}

struct BrowserScrollTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "browser_scroll", description: "Scroll the page up or down by a screen, then list what's visible.",
                 parameters: ["type": "object", "properties": ["direction": ["type": "string", "enum": ["up", "down"]]], "required": ["direction"]])
    }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let down = arguments["direction"]?.stringValue != "up"
        return try await MainActor.run { BrowserModel.shared }.withActivity("Scrolling…") { b in
            _ = try? await b.webView.evaluateJavaScript("window.scrollBy(0, \(down ? "" : "-")window.innerHeight * 0.85); 'ok'")
            try? await Task.sleep(for: .milliseconds(400))
            return ToolOutput(describe(try await b.snapshot()))
        }
    }
}

struct BrowserBackTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "browser_back", description: "Go back to the previous page.", parameters: ["type": "object", "properties": [:]])
    }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        try await MainActor.run { BrowserModel.shared }.withActivity("Going back…") { b in
            guard b.webView.canGoBack else { return .error("No previous page.") }
            b.webView.goBack()
            await b.waitForLoad(timeout: 10)
            return ToolOutput(describe(try await b.snapshot()))
        }
    }
}

struct BrowserScreenshotTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "browser_screenshot", description: "Show the user a screenshot of the current browser page.",
                 parameters: ["type": "object", "properties": [:]])
    }
    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        try await MainActor.run { BrowserModel.shared }.withActivity("Taking a screenshot…") { b in
            let img = try await b.screenshot()
            guard let d = img.jpegData(compressionQuality: 0.8), let a = AttachmentStore.save(d, mimeType: "image/jpeg", displayName: "Screenshot.jpg") else {
                return .error("Screenshot failed")
            }
            return ToolOutput("Screenshot shown to the user.", images: [a])
        }
    }
}

extension BrowserModel {
    /// Show what the agent is doing in the Browser tab while `op` runs.
    func withActivity(_ text: String, _ op: @MainActor (BrowserModel) async throws -> ToolOutput) async throws -> ToolOutput {
        agentActivity = text
        defer { agentActivity = nil }
        if webView.frame.size == .zero { webView.frame = CGRect(x: 0, y: 0, width: 390, height: 844) }
        return try await op(self)
    }
}
