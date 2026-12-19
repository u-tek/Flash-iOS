/*
 * UIDemo.swift — screenshot mode, for checking the design without a phone.
 *
 * Launched with `-uiDemo <scene>` (CI does this in the iOS Simulator, see
 * .github/workflows/ui-screens.yml), the app fills itself with sample chats and an
 * answer and opens one screen: home, thread, answer, library, create, files,
 * settings. Nothing here runs in a normal launch.
 */

import Foundation
import HubKit

enum UIDemo {
    /// The screen to open, from the launch arguments (they land in UserDefaults).
    static var scene: String? { UserDefaults.standard.string(forKey: "uiDemo") }
    static var isOn: Bool { scene != nil }

    /// A line for CI's log (Documents/uidemo-notes.txt, printed after each scene).
    static func note(_ line: String) {
        guard isOn, let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let url = dir.appendingPathComponent("uidemo-notes.txt")
        let data = Data((line + "\n").utf8)
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(data); try? h.close() }
        else { try? data.write(to: url) }
    }

    /// A model name that reads like a real one (no provider behind it).
    static let model = ModelRef(providerId: UUID(uuidString: "00000000-0000-0000-0000-00000000d3e0")!, model: "Qwen4 35B A3B")

    /// Adds the sample chats once (a fresh simulator has none).
    @MainActor static func seed(_ store: ConversationStore) -> UUID? {
        if let existing = store.conversations.first(where: { $0.title == threadTitle }) { return existing.id }
        var first: UUID?
        for (i, c) in conversations().enumerated() {
            let id = store.add(c)
            if i == 0 { first = id }
        }
        return first
    }

    static let threadTitle = "How do MoE models run on a phone?"

    static func conversations() -> [Conversation] {
        let now = Date()
        var main = Conversation(title: threadTitle, model: model)
        let search = ToolCall(id: "c1", name: "web_search",
                              argumentsJSON: #"{"query":"mixture of experts on device SSD streaming"}"#)
        let results = """
        1. LLM in a flash: Efficient Large Language Model Inference with Limited Memory
           https://arxiv.org/abs/2312.11514
           Running models larger than DRAM by streaming weights from flash storage on demand.
        2. Mixture of experts - Wikipedia
           https://en.wikipedia.org/wiki/Mixture_of_experts
           A machine learning technique where multiple expert networks divide a problem space.
        3. Mixtral of experts | Mistral AI
           https://mistral.ai/news/mixtral-of-experts
           A sparse mixture of experts model: each token uses 2 of 8 experts.
        4. Apple unified memory architecture explained
           https://developer.apple.com/documentation/metal
           CPU and GPU share one pool of memory on Apple silicon.
        """
        main.messages = [
            .user("How do mixture-of-experts models run on a phone with only 12 GB of memory?"),
            Message(role: .assistant, parts: [.toolCall(search)], createdAt: now.addingTimeInterval(-3590)),
            Message(role: .tool, parts: [.toolResult(ToolResult(callId: "c1", name: "web_search", content: results))]),
            Message(role: .assistant, parts: [.text("""
            A mixture-of-experts (MoE) model splits each layer into many small **experts** and only runs a few of them for each word [2]. A 35B model like Qwen4 35B A3B uses about 3B parameters per token, so most of the model sits idle at any moment [3].

            That makes a phone feasible:

            - **The small core stays in memory**: attention, embeddings and the router, about 2 GB.
            - **Experts stream from storage**: the router picks 8 experts per layer, and only those are read from the SSD for that token [1].
            - **The OS keeps hot experts cached**: popular experts stay in memory, so most reads never touch the disk [1].

            On Apple silicon the GPU and CPU share the same memory, so streamed weights go straight to the GPU without copying [4]. Expect roughly 8–12 tokens a second on a recent iPhone.
            """)], modelLabel: "Qwen4 35B A3B", usage: Usage(inputTokens: 1840, outputTokens: 212), tokensPerSecond: 11.4),
            .user("What limits the speed most?"),
            Message(role: .assistant, parts: [.text("""
            Mostly **storage reads**. Each token needs a fresh set of experts, and every expert that isn't cached has to come off the SSD. Faster flash and a bigger page cache help more than a faster GPU.
            """)], modelLabel: "Qwen4 35B A3B", tokensPerSecond: 10.9),
        ]

        func simple(_ title: String, _ q: String, _ a: String, hoursAgo: Double, pinned: Bool = false) -> Conversation {
            var c = Conversation(title: title, model: model)
            c.messages = [.user(q), Message(role: .assistant, parts: [.text(a)], modelLabel: "Claude Sonnet")]
            c.updatedAt = now.addingTimeInterval(-hoursAgo * 3600)
            c.pinned = pinned
            return c
        }
        return [
            main,
            simple("3 days in Kyoto on a budget", "Plan 3 days in Kyoto on a budget",
                   "Day 1: Fushimi Inari at sunrise, then Nishiki Market for lunch…", hoursAgo: 3, pinned: true),
            simple("Sourdough starter not rising", "My sourdough starter stopped rising, why?",
                   "Usually temperature: below 22 °C the yeast slows right down. Try a warmer spot…", hoursAgo: 26),
            simple("Explain transformers like I'm 12", "Explain transformers like I'm 12",
                   "Imagine reading a sentence and, for every word, glancing back at the other words that matter…", hoursAgo: 50),
            simple("Fix a SwiftUI list that jumps", "My SwiftUI List jumps when rows update",
                   "Give each row a stable id. When ids change on every update, SwiftUI rebuilds the rows…", hoursAgo: 75),
        ]
    }

    /// A finished cited answer for the Answers screen.
    @MainActor static func answerTurn() -> AnswerSession.Turn {
        var t = AnswerSession.Turn(question: "Why is the sky blue?", focus: .web)
        t.sources = [
            AnswerSource(id: 1, title: "Rayleigh scattering - Wikipedia", url: "https://en.wikipedia.org/wiki/Rayleigh_scattering",
                         snippet: "", read: true),
            AnswerSource(id: 2, title: "Why Is the Sky Blue? | NASA Space Place", url: "https://spaceplace.nasa.gov/blue-sky/",
                         snippet: "", read: true),
            AnswerSource(id: 3, title: "Why is the sky blue? | Britannica", url: "https://www.britannica.com/story/why-is-the-sky-blue",
                         snippet: "", read: true),
            AnswerSource(id: 4, title: "Blue sky - Met Office", url: "https://www.metoffice.gov.uk/weather/learn-about/blue-sky",
                         snippet: "", read: false),
        ]
        t.answer = """
        Sunlight looks white but holds every colour. As it passes through the air, it bumps into nitrogen and oxygen molecules that are much smaller than its wavelength, and they scatter short wavelengths far more than long ones [1]. Blue light is scattered about five times more than red, so it reaches your eyes from every direction of the sky [2].

        **Why not violet?** Violet scatters even more, but sunlight contains less of it, some is absorbed high in the atmosphere, and our eyes are less sensitive to it [3].

        At sunrise and sunset the light crosses much more air, so most of the blue is scattered away before it reaches you, leaving reds and oranges [4].
        """
        t.related = ["Why are sunsets red?", "What colour is the sky on Mars?", "What is Rayleigh scattering?"]
        t.phase = .done
        t.model = "Qwen4 35B A3B"
        return t
    }
}
