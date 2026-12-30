/*
 * QwenPrompt.swift — how long Qwen4 on the phone thinks before it answers. How its chats are
 * written out for it is HubKit's QwenChat.swift.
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
}
