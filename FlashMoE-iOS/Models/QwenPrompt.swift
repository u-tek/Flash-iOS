/*
 * QwenPrompt.swift — chat prompt formats per model family
 *
 * Qwen3.5 uses plain ChatML. Qwen4 (Qwen4ChatEncoder in the model repo's
 * encoding_qwen4.py) differs in three ways:
 *   - a leading system turn "Reasoning effort is set to {effort}." (no default
 *     "You are a helpful assistant" turn),
 *   - past assistant turns are rendered as <think>{reasoning}</think>{reply}
 *     with both parts whitespace-trimmed,
 *   - the generation prompt opens a think block: "<|im_start|>assistant\n<think>",
 *     closed immediately ("<think></think>") when reasoning is off.
 */

import Foundation

enum QwenPrompt {
    static let effortKey = "qwen4ReasoningEffort"
    /// Off: at phone speed even "low" thinking adds a minute or more before the answer
    /// starts. Users can turn it on in Settings → On-device models.
    static let defaultEffort = "off"
    static let efforts = ["off", "low", "high", "xhigh"]

    static func normalizedEffort(_ effort: String) -> String {
        efforts.contains(effort) ? effort : defaultEffort
    }

    /// Text the assistant turn starts with (already part of the prompt).
    static func assistantPrefill(effort: String) -> String {
        normalizedEffort(effort) == "off" ? "<think></think>" : "<think>"
    }

    /// Split "<think>reasoning</think>reply" into its parts (reply only if no think block).
    static func splitThinking(_ text: String) -> (reasoning: String, reply: String) {
        guard let open = text.range(of: "<think>") else {
            return ("", text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let rest = text[open.upperBound...]
        guard let close = rest.range(of: "</think>") else {
            // Unfinished reasoning (generation stopped while thinking)
            return (String(rest).trimmingCharacters(in: .whitespacesAndNewlines), "")
        }
        let reasoning = String(rest[..<close.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let reply = String(rest[close.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return (reasoning, reply)
    }

    /// Full Qwen4 prompt for a conversation (history oldest first, ending with the new user turn).
    static func qwen4(history: [(isUser: Bool, text: String)], effort: String) -> String {
        let e = normalizedEffort(effort)
        var p = "<|im_start|>system\nReasoning effort is set to \(e).<|im_end|>\n"
        for m in history {
            if m.isUser {
                p += "<|im_start|>user\n\(m.text)<|im_end|>\n"
            } else {
                if m.text.isEmpty { continue }
                let parts = splitThinking(m.text)
                p += "<|im_start|>assistant\n<think>\(parts.reasoning)</think>\(parts.reply)<|im_end|>\n"
            }
        }
        p += "<|im_start|>assistant\n" + assistantPrefill(effort: e)
        return p
    }
}
