/*
 * InklingChat.swift — how Inkling 2 writes a chat. It isn't one of llama.cpp's built-in
 * formats, and its replies are messages of their own, each with a kind:
 *
 *   <|message_user|><|content_text|>Hi<|end_message|>
 *   <|message_model|><|content_thinking|>…<|end_message|>
 *   <|message_model|>get_weather<|content_invoke_tool_json|>{"name":…,"args":{…}}<|end_message|>
 *   <|message_model|><|content_text|>…<|end_message|><|content_model_end_sampling|>
 *
 * The same text the template in the model's file makes (InklingChatTests).
 */

import Foundation

enum InklingChat {
    static let user = "<|message_user|>", model = "<|message_model|>", system = "<|message_system|>", tool = "<|message_tool|>"
    static let text = "<|content_text|>", thinking = "<|content_thinking|>", callJSON = "<|content_invoke_tool_json|>",
               callText = "<|content_invoke_tool_text|>", xml = "<|content_xml|>"
    static let endMessage = "<|end_message|>", endReply = "<|content_model_end_sampling|>"
    static let marks: Set<String> = [user, model, system, tool, text, thinking, callJSON, callText, xml, endMessage, endReply]

    static func speaks(_ template: String?) -> Bool {
        guard let template else { return false }
        return template.contains(model) && template.contains(callJSON) && template.contains(endReply)
    }

    /// The chat, ending where the model starts its reply (it writes the reply's header itself).
    /// `marker`: put in front of a message once per photo it carries.
    static func prompt(_ messages: [LocalMessage], tools: [[String: any Sendable]]? = nil, thinking think: Bool, marker: String? = nil) -> String {
        var out = ""
        if let tools, !tools.isEmpty {
            let specs = tools.map { t -> [String: Any] in
                let f = (t["function"] as? [String: any Sendable]) ?? t
                return ["name": f["name"] ?? "", "description": f["description"] ?? "",
                        "parameters": f["parameters"] ?? [String: any Sendable](), "type": t["type"] ?? "function"]
            }
            out += system + "tool_declare" + xml + json(specs) + endMessage
        }
        // how long it may think, once, before the first message that isn't an instruction
        let effort = system + text + "Thinking effort level: " + (think ? "0.7" : "0") + endMessage
        var said = false
        for m in messages {
            if !said, m.role != "system" { out += effort; said = true }
            let photos = marker.map { String(repeating: $0, count: m.images.count) + (m.images.isEmpty ? "" : "\n") } ?? ""
            switch m.role {
            case "system": out += system + text + m.content + endMessage
            case "assistant":
                if !m.content.isEmpty || m.toolCalls.isEmpty { out += model + text + m.content + endMessage }
                for c in m.toolCalls {
                    out += model + c.name + callJSON + "{\"name\":" + json(c.name) + ",\"args\":" + json(LlamaJSON.object(c.argumentsJSON)) + "}" + endMessage
                }
                out += endReply
            case "tool": out += tool + (m.toolName ?? "") + text + m.content + endMessage
            default: out += user + text + photos + m.content + endMessage
            }
        }
        return said ? out : out + effort
    }

    static func json(_ v: Any) -> String {
        // (JSONSerialization stops the app over a value it can't write, so ask it first)
        guard v is String || JSONSerialization.isValidJSONObject(v) else { return "null" }
        return (try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]))
            .map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }

    /// Turns what the model writes into the app's events: the answer as text, its thinking
    /// between think tags like every other model's, and tool calls.
    final class Reader {
        private enum Part { case header, text, thinking, call }
        private let onEvent: (LocalEvent) -> Void
        private var part = Part.header
        private var name = "", call = ""
        private var wrote = false

        init(onEvent: @escaping (LocalEvent) -> Void) { self.onEvent = onEvent }

        /// It's writing the answer itself.
        var isAnswering: Bool { part == .text }

        func mark(_ m: String) {
            switch m {
            case InklingChat.text:
                part = .text
                if wrote { onEvent(.text("\n\n")) }
            case InklingChat.thinking:
                part = .thinking
                onEvent(.text("<think>\n"))
            case InklingChat.callJSON, InklingChat.callText: part = .call; call = ""
            case InklingChat.endMessage, InklingChat.endReply, InklingChat.model: close()
            default: break
            }
        }

        func write(_ s: String) {
            guard !s.isEmpty else { return }
            switch part {
            case .header: name += s
            case .text: wrote = true; onEvent(.text(s))
            case .thinking: onEvent(.text(s))
            case .call: call += s
            }
        }

        func finish() { if part == .call { close() } }

        private func close() {
            switch part {
            case .thinking: onEvent(.text("\n</think>\n\n"))
            case .call:
                let o = LlamaJSON.object(call)
                let called = (o["name"] as? String) ?? name.trimmingCharacters(in: .whitespacesAndNewlines)
                if called.isEmpty || o.isEmpty { onEvent(.text(call)) }   // cut off, or not a call after all
                else { onEvent(.toolCall(LocalToolCall(name: called, argumentsJSON: InklingChat.json(o["args"] ?? o["arguments"] ?? [String: Any]())))) }
            case .header, .text: break
            }
            part = .header; name = ""; call = ""
        }
    }
}

enum LlamaJSON {
    static func object(_ json: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
    }
}
