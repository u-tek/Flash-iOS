import Foundation

/// The two Qwen3.5 35B models the app offered once. Nothing in it runs them any more: a
/// folder of theirs is only listed, to be deleted.
public enum GoneModels {
    /// What their downloads were called: from the app's own list, and by their Hugging Face page.
    public static let ids: Set<String> = ["qwen3.5-35b-a3b-q4", "qwen3.5-35b-a3b-tiered",
                                          "hf-alexintosh--Qwen3.5-35B-A3B-Q4-FlashMoE", "hf-alexintosh--Qwen3.5-35B-A3B-Q4-Tiered-FlashMoE"]

    /// A download of a model the app has no use for any more: one of theirs, or a Stable Diffusion one ("sd-xl-base-ios").
    public static func isGone(download id: String) -> Bool { ids.contains(id) || id.hasPrefix("sd-") }

    /// Whether a folder is one of theirs, or a part of one: by its name, or, copied here by hand,
    /// by experts next to a config.json that isn't Qwen4's.
    public static func isLeft(folder: String, hasExperts: Bool, config: Data?) -> Bool {
        if ids.contains(folder) { return true }
        guard hasExperts, let root = config.flatMap(JSONValue.parse), root.objectValue != nil else { return false }
        let text = root["text_config"].flatMap { $0.objectValue == nil ? nil : $0 } ?? root   // read like the engine does
        return (text["hc_count"]?.intValue ?? 0) <= 1
    }
}
