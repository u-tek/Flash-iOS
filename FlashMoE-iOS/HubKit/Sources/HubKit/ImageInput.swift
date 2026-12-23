/*
 * ImageInput.swift — whether a cloud model takes images. Accounts that say so in their
 * model list are believed; for the rest it's known from the model's name, and a model
 * nobody knows counts as text only.
 */

import Foundation

public enum ImageInput {
    /// What a model list says about each model: true or false where it says anything.
    public static func parse(_ data: Data) -> [String: Bool] {
        guard let j = JSONValue.parse(data) else { return [:] }
        let list = j["data"]?.arrayValue ?? j["models"]?.arrayValue ?? j.arrayValue ?? []
        var out: [String: Bool] = [:]
        for m in list {
            guard var id = m["id"]?.stringValue ?? m["name"]?.stringValue else { continue }
            if id.hasPrefix("models/") { id = String(id.dropFirst(7)) }
            if let says = says(m) { out[id] = says }
        }
        return out
    }

    private static func says(_ m: JSONValue) -> Bool? {
        // OpenRouter and others: the kinds of input
        if let kinds = (m["architecture"]?["input_modalities"] ?? m["input_modalities"])?.arrayValue {
            return kinds.contains { $0.stringValue?.lowercased() == "image" }
        }
        let can = m["capabilities"]
        // Anthropic: capabilities.image_input.supported; Mistral: capabilities.vision
        if let b = can?["image_input"]?["supported"]?.boolValue ?? can?["vision"]?.boolValue { return b }
        if let names = can?.arrayValue, !names.isEmpty { return names.contains { $0.stringValue?.lowercased() == "vision" } }
        if let b = (m["supports_image_in"] ?? m["supports_vision"])?.boolValue { return b }
        if m["type"]?.stringValue == "vlm" { return true }   // LM Studio
        return nil
    }

    /// By name, for accounts whose list doesn't say.
    public static func known(_ model: String) -> Bool {
        let id = model.lowercased()
        let name = id.split(separator: "/").last.map(String.init) ?? id
        func has(_ pattern: String) -> Bool { name.range(of: pattern, options: .regularExpression) != nil }

        if has(#"embed|whisper|tts|transcribe|moderation|realtime|rerank|guard|-audio|dall-e|gpt-image|imagen|veo|sora"#) { return false }
        if has(#"(^|[-_.:\d])vl([-_.:\d]|$)|vision|llava|pixtral|omni|moondream|minicpm-v|internvl|-4\.\d+v|smolvlm"#) { return true }
        // Anthropic: every Claude since 3
        if has(#"^claude"#) { return !has(#"^claude-(2|instant)"#) }
        if has(#"^gemini"#) { return !has(#"^gemini-1\.0|^gemini-pro$"#) }
        if has(#"^gemma-?(3|4)"#) { return !has(#"-(270m|1b)\b"#) }
        // OpenAI
        if has(#"^gpt-oss|^gpt-3|^gpt-4$|^gpt-4-0|^o1-(mini|preview)|^o3-mini"#) { return false }
        if has(#"^(gpt-(4o|4\.\d|4-turbo|[5-9])|chatgpt|o[134](-|$))"#) { return true }
        if has(#"^grok"#) { return has(#"^grok-([4-9]|\d{2})"#) && !has(#"code"#) }
        if has(#"^llama-?4|^mistral-(small|medium)-(latest|3\.[1-9]|4|25(0[3-9]|1)|2[6-9])|^mistral-large-(latest|3|2512|2[6-9])"#) { return true }
        return false
    }
}

public extension Attachment {
    /// A photo voice mode's camera took.
    static let voiceCameraName = "Voice camera.jpg"
}

public extension Message {
    /// For a model that takes no images: a chat's earlier camera photos stay out of what it's sent.
    func withoutCameraPhotos() -> Message {
        var m = self
        m.parts.removeAll { if case .attachment(let a) = $0 { return a.displayName == Attachment.voiceCameraName }; return false }
        return m
    }
}
