/*
 * ModelScores.swift — published benchmark results for the recommended models.
 *
 * Each table is one tester's, copied from the page it links to, so the models in it were
 * asked the same questions the same way. Results from different testers can't be compared
 * (Qwen's own page gives Qwen3.5 4B 59.2 on IFBench, Liquid AI's gives it 38.2), so a table
 * never mixes them and nothing here is averaged or filled in: a model without published
 * results has none. Models are named by their download's repository
 * (Models/SuggestedModels.swift). To add results, add a table or a line to one.
 */

import Foundation

public struct ScoreTable: Identifiable, Sendable {
    /// Which files were tested.
    public enum Tested: Sendable {
        /// the original, before it was made smaller for a phone
        case fullSize
        /// the very file the app downloads
        case download
        /// 4 bits or smaller, on phones
        case phoneSize

        public var label: String {
            switch self {
            case .fullSize: return "Full-size model"
            case .download: return "This download"
            case .phoneSize: return "Phone-size model"
            }
        }
    }

    public struct Test: Sendable, Hashable {
        /// What it's about: "Science questions"
        public var about: String
        /// The test's own name: "GPQA Diamond"
        public var name: String
        public init(_ about: String, _ name: String) { self.about = about; self.name = name }
    }

    public struct Line: Sendable {
        public var repo: String
        public var name: String
        /// One for each test, out of 100; nil where the page has none.
        public var scores: [Double?]
        /// The tester made this model.
        public var own: Bool
        public init(_ repo: String, _ name: String, own: Bool = false, _ scores: [Double?]) {
            self.repo = repo; self.name = name; self.own = own; self.scores = scores
        }
    }

    public var id: String
    /// Who measured it.
    public var by: String
    public var tested: Tested
    /// The model could think before answering, by the page's own account.
    public var thinking: Bool
    public var page: String
    public var tests: [Test]
    public var lines: [Line]

    public func line(_ repo: String) -> Line? { lines.first { $0.repo == repo } }

    public struct Result: Identifiable, Sendable {
        public var repo: String
        public var name: String
        public var score: Double
        public var id: String { repo }
    }

    /// The models with a result on test `i`, best first.
    public func ranked(_ i: Int) -> [Result] {
        lines.compactMap { l in
            guard l.scores.indices.contains(i), let s = l.scores[i] else { return nil }
            return Result(repo: l.repo, name: l.name, score: s)
        }.sorted { $0.score > $1.score }
    }
}

public enum ModelScores {
    /// The tables a model is in: independent testers and the actual download first.
    public static func of(_ repo: String) -> [ScoreTable] { tables.filter { $0.line(repo) != nil } }

    /// "63", "63.4"
    public static func format(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)
    }

    private typealias T = ScoreTable.Test
    private typealias L = ScoreTable.Line

    private static let bonsai9 = "prism-ml/Ternary-Bonsai-2-9B-gguf", bonsai27one = "prism-ml/Bonsai-27B-gguf"
    private static let bonsai27 = "prism-ml/Ternary-Bonsai-2.5-27B-GGUF"
    private static let lfm = "LiquidAI/LFM3-1.7B-GGUF", lfmVL = "LiquidAI/LFM3-VL-2B-GGUF"
    private static let granite3 = "ibm-granite/granite-4.2-3b-GGUF", granite8 = "ibm-granite/granite-4.2-8b-GGUF"
    private static let mini2 = "openbmb/MiniCPM5-2B-GGUF", mini15 = "bartowski/MiniCPM5-15B-A2.5B-GGUF"
    private static let qwen08 = "unsloth/Qwen3.5-0.8B-GGUF", qwen2 = "unsloth/Qwen3.5-2B-GGUF"
    private static let qwen4 = "mlx-community/Qwen3.5-4B-4bit", qwen9 = "unsloth/Qwen3.5-9B-GGUF"
    private static let nanbeige = "Nanbeige/Nanbeige4.3-3B-GGUF", ornith = "bartowski/Ornith-1.5-9B-GGUF"
    private static let mellum = "JetBrains/Mellum2.1-12B-A2.5B-Instruct-GGUF"
    private static let nemotron = "nvidia/NVIDIA-Nemotron-3.5-Bolt-E4B-4GB"
    private static let dory = "maternion/Nemotron-Labs-Dory2.0-4B-GGUF", zaya = "mradermacher/ZAYA1.5-8B-Diffusion-i1-GGUF"
    private static let inkling = "ISTA-DASLab/Inkling-2-Mini-GSQ-RCO-GGUF"

    public static let tables: [ScoreTable] = [
        ScoreTable(id: "aa", by: "Artificial Analysis", tested: .phoneSize, thinking: false,
                   page: "https://x.com/ArtificialAnlys/status/2127454251488289076",
                   tests: [T("Average of 5 tests", "Phone benchmark")],
                   lines: [L(lfm, "LFM3 1.7B", [69]), L(granite8, "Granite 4.2 8B", [65]), L(bonsai9, "Bonsai 2 9B", [65]),
                           L(granite3, "Granite 4.2 3B", [64])]),
        ScoreTable(id: "prism1", by: "PrismML", tested: .download, thinking: true, page: card(bonsai27one),
                   tests: [T("Knowledge", "MMLU-Redux"), T("Maths", "AIME 2026"), T("Code", "LiveCodeBench"),
                           T("Instructions", "IFEval"), T("Tools", "BFCL v3"), T("Photos", "MMMU-Pro")],
                   lines: [L(bonsai27one, "Bonsai 27B", own: true, [82.75, 87.08, 76.40, 79.11, 70.72, 60.48])]),
        ScoreTable(id: "prism25", by: "PrismML", tested: .download, thinking: true, page: card(bonsai27),
                   tests: [T("Knowledge", "MMLU-Redux"), T("Maths", "AIME 2026"), T("Fixing code", "SWE-bench Verified"),
                           T("Instructions", "IFEval"), T("Tools", "BFCL v4")],
                   lines: [L(bonsai27, "Bonsai 2.5 27B", own: true, [89.1, 94.2, 75.6, 90.8, 67.2])]),
        ScoreTable(id: "gsq", by: "ISTA-DASLab", tested: .download, thinking: false, page: card(inkling),
                   tests: [T("Science", "GPQA Diamond"), T("Maths", "AIME 2025"), T("Code", "LiveCodeBench v6")],
                   lines: [L(inkling, "Inkling 2 Mini", [84.34, 92.33, 73.90])]),
        ScoreTable(id: "nvidia", by: "NVIDIA", tested: .download, thinking: false, page: card(nemotron),
                   tests: [T("Instructions", "IFBench"), T("Tools", "ToolSandbox"), T("Calling functions", "BFCL v3"),
                           T("Long chats", "MultiChallenge"), T("Remembering", "LongMemEval")],
                   lines: [L(nemotron, "Nemotron 3.5 Bolt", own: true, [64.00, 74.13, 67.31, 55.60, 69.92])]),
        ScoreTable(id: "liquid", by: "Liquid AI", tested: .fullSize, thinking: false, page: card("LiquidAI/LFM3-1.7B"),
                   tests: [T("Science", "GPQA Diamond"), T("Instructions", "IFEval"), T("Code", "LiveCodeBench v6"),
                           T("Tools", "BFCL v4"), T("Long documents", "RULER 128K")],
                   lines: [L(lfm, "LFM3 1.7B", own: true, [63.37, 96.66, 73.46, 71.39, 65.56]),
                           L(mini2, "MiniCPM5 2B", [65.15, 87.83, 70.52, 62.65, 37.96]),
                           L(qwen4, "Qwen3.5 4B", [75.76, 92.52, 61.99, 55.12, 84.63]),
                           L(qwen9, "Qwen3.5 9B", [80.40, 92.08, 69.86, 62.83, 87.11])]),
        ScoreTable(id: "liquid-vl", by: "Liquid AI", tested: .fullSize, thinking: true, page: card("LiquidAI/LFM3-VL-2B"),
                   tests: [T("Photos", "Average of 62 tests"), T("Everyday photos", "RealWorldQA"), T("Reading text", "OCRBench v1"),
                           T("Charts", "ChartQA"), T("Maths in pictures", "MathVista"), T("Expert questions", "MMMU-Pro")],
                   lines: [L(lfmVL, "LFM3-VL 2B", own: true, [71.4, 79.3, 86.3, 92.7, 84.2, 45.7]),
                           L(qwen4, "Qwen3.5 4B", [73.4, 81.0, 86.0, 85.8, 84.8, 67.2]),
                           L(qwen2, "Qwen3.5 2B", [64.0, 75.7, 83.6, 85.2, 75.5, 50.3])]),
        ScoreTable(id: "nanbeige", by: "Nanbeige", tested: .fullSize, thinking: true, page: card("Nanbeige/Nanbeige4.3-3B"),
                   tests: [T("Science", "GPQA Diamond"), T("Maths", "AIME 2026"), T("Code", "LiveCodeBench v6"),
                           T("Fixing code", "SWE-bench Pro"), T("Using a terminal", "Terminal-Bench 2.1")],
                   lines: [L(nanbeige, "Nanbeige 4.3 3B", own: true, [89.40, 95.08, 80.15, 67.85, 68.57]),
                           L(lfm, "LFM3 1.7B", [63.37, 68.33, 73.46, 17.37, 12.92]),
                           L(mini2, "MiniCPM5 2B", [70.20, 86.50, 69.10, 19.70, 12.36]),
                           L(qwen9, "Qwen3.5 9B", [81.70, 88.20, 69.29, 33.80, 29.20]),
                           L(ornith, "Ornith 1.5 9B", [86.40, 80.92, 47.43, 47.50, 55.06]),
                           L(mini15, "MiniCPM5 15B", [86.87, 95.20, 88.55, 45.55, 50.20])]),
        ScoreTable(id: "ibm", by: "IBM", tested: .fullSize, thinking: false, page: card("ibm-granite/granite-4.2-8b"),
                   tests: [T("Knowledge", "MMLU-Pro"), T("Science", "GPQA"), T("Instructions", "IFBench (prompt)"),
                           T("Code", "LiveCodeBench v6"), T("Tools", "BFCL v4"), T("Long documents", "RULER 128K")],
                   lines: [L(granite8, "Granite 4.2 8B", own: true, [74.04, 64.14, 79.33, 73.24, 52.39, 71.41]),
                           L(granite3, "Granite 4.2 3B", own: true, [67.84, 54.80, 74.33, 69.71, 52.41, 55.30])]),
        ScoreTable(id: "openbmb", by: "OpenBMB", tested: .fullSize, thinking: true, page: card("openbmb/MiniCPM5-15B-A2.5B"),
                   tests: [T("Science", "GPQA Diamond"), T("Maths", "AIME 2026"), T("Code", "LiveCodeBench v6"),
                           T("Instructions", "IFBench"), T("Tools", "BFCL v4")],
                   lines: [L(mini15, "MiniCPM5 15B", own: true, [84.4, 95.8, 82.1, 64.3, 65.1]),
                           L(qwen9, "Qwen3.5 9B", [80.6, 87.9, 65.1, 65.3, 66.1])]),
        ScoreTable(id: "jetbrains", by: "JetBrains", tested: .fullSize, thinking: true, page: card("JetBrains/Mellum2.1-12B-A2.5B-Instruct"),
                   tests: [T("Code", "LiveCodeBench v6"), T("Short programs", "HumanEval+"), T("Fixing code", "SWE-bench Verified"),
                           T("Tools", "BFCL v4"), T("Instructions", "IFEval")],
                   lines: [L(mellum, "Mellum 2.1 12B", own: true, [82.0, 91.5, 47.0, 62.3, 90.6])]),
        // going round its loop twice, the app's setting to start with
        ScoreTable(id: "dory", by: "NVIDIA", tested: .fullSize, thinking: true, page: card("nvidia/NVIDIA-Nemotron-Labs-Dory2.0-4B-BF16"),
                   tests: [T("Code", "LiveCodeBench v6"), T("Fixing code", "SWE-bench Verified"), T("Using a terminal", "Terminal-Bench 2.1"),
                           T("Maths", "AIME 2025"), T("Science", "GPQA"), T("Instructions", "IFBench")],
                   lines: [L(dory, "Dory 2.0 4B", own: true, [72.8, 61.5, 25.8, 91.4, 72.5, 72.7]),
                           L(qwen4, "Qwen3.5 4B", [56.7, 54.7, 14.9, 78.3, 77.7, 53.8]),
                           L(qwen9, "Qwen3.5 9B", [66.5, 61.0, 24.2, 86.4, 80.9, 58.9])]),
        ScoreTable(id: "zyphra", by: "Zyphra", tested: .fullSize, thinking: true, page: card("Zyphra/ZAYA1.5-8B-Diffusion"),
                   tests: [T("Code", "LiveCodeBench v6"), T("Fixing code", "SWE-bench Verified"), T("Using a terminal", "Terminal-Bench 2.1"),
                           T("Instructions", "IFBench"), T("Long documents", "AA-LCR")],
                   lines: [L(zaya, "ZAYA1.5 8B", own: true, [77.3, 61.1, 27.7, 68.5, 57.7]),
                           L(qwen4, "Qwen3.5 4B", [60.0, 51.1, 17.5, 58.6, 64.0])]),
        ScoreTable(id: "ornith", by: "Ornith", tested: .fullSize, thinking: false, page: card("ornith-ai/Ornith-1.5-9B"),
                   tests: [T("Science", "GPQA Diamond"), T("Fixing code", "SWE-bench Verified"), T("Using a terminal", "Terminal-Bench 2.1"),
                           T("Tools", "MCP-Atlas")],
                   lines: [L(ornith, "Ornith 1.5 9B", own: true, [86.4, 70.6, 46.2, 54.2]),
                           L(qwen9, "Qwen3.5 9B", [81.7, 53.2, 21.3, 46.8])]),
        ScoreTable(id: "qwen", by: "Qwen", tested: .fullSize, thinking: true, page: card("Qwen/Qwen3.5-0.8B"),
                   tests: [T("Knowledge", "MMLU-Redux"), T("Science", "GPQA"), T("Instructions", "IFBench"), T("Tools", "BFCL v4"),
                           T("Photos", "RealWorldQA"), T("Reading text", "OCRBench")],
                   lines: [L(qwen08, "Qwen3.5 0.8B", own: true, [59.5, 11.9, 21.0, 25.3, 63.4, 74.5]),
                           L(qwen2, "Qwen3.5 2B", own: true, [79.6, 51.6, 41.3, 43.6, 74.5, 84.5])]),
    ]

    private static func card(_ repo: String) -> String { "https://huggingface.co/\(repo)" }
}
