/*
 * SpeedHelpers.swift — small models that make a GGUF model write faster: each guesses its
 * model's next words, and the model checks several in one go (LocalEngines' GuessAhead).
 * The words stay the model's own. A helper is fetched after its model, over Wi-Fi
 * (DownloadManager.fetchAdditions), into the same folder, and used once it's there.
 *
 * Add one only once it's shown to keep the text the same (PickTests' testHelper). Whether it
 * is faster is timed on the phone itself: LlamaRunner lets go of one that isn't.
 */

import Foundation

struct SpeedHelper {
    let repo: String
    let file: String
    let bytes: UInt64

    var asFile: RepoFile {
        RepoFile(filename: file, sizeBytes: bytes, url: "https://huggingface.co/\(repo)/resolve/main/\(file)")
    }
}

enum SpeedHelpers {
    /// By the model's repo.
    private static let all: [String: SpeedHelper] = [
        "LiquidAI/LFM3-1.7B-GGUF": SpeedHelper(repo: "LiquidAI/LFM3-1.7B-DFlash2-GGUF", file: "LFM3-1.7B-DFlash2-Q4_0.gguf", bytes: 231_948_000),
        "Nanbeige/Nanbeige4.3-3B-GGUF": SpeedHelper(repo: "Nanbeige/Nanbeige4.3-3B-Dflash2-GGUF", file: "Nanbeige4.3-3B-Dflash2-Q4_K_M.gguf", bytes: 513_918_176),
        "unsloth/Qwen3.5-2B-GGUF": SpeedHelper(repo: "oneiron-dev/Qwen3.5-2B-DFlash2-GGUF", file: "qwen3.5-2b-dflash2-Q4_0-mix.gguf", bytes: 278_534_080),
    ]

    static func of(_ repo: String?) -> SpeedHelper? { repo.flatMap { all[$0] } }

    /// The helper's file next to a downloaded model.
    static func path(for model: LocalModel) -> String? {
        guard model.engine == .gguf, let h = of(model.repo) else { return nil }
        let p = (model.path as NSString).appendingPathComponent(h.file)
        return FileManager.default.fileExists(atPath: p) ? p : nil
    }
}
