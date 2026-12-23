/*
 * SpeedHelpers.swift — small models that make a GGUF model write faster: each guesses its
 * model's next words, and the model checks several in one go (LocalEngines' GuessAhead).
 * The words stay the model's own. A helper is fetched after its model, over Wi-Fi
 * (DownloadManager.fetchAdditions), into the same folder, and used once it's there.
 *
 * Add one only with its line in tools/ci/test_picks.sh's test: faster, and the same text.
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
    ]

    static func of(_ repo: String?) -> SpeedHelper? { repo.flatMap { all[$0] } }

    /// The helper's file next to a downloaded model.
    static func path(for model: LocalModel) -> String? {
        guard model.engine == .gguf, let h = of(model.repo) else { return nil }
        let p = (model.path as NSString).appendingPathComponent(h.file)
        return FileManager.default.fileExists(atPath: p) ? p : nil
    }
}
