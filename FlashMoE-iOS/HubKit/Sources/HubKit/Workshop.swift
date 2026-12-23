import Foundation

/// What the app does with a reply while the model works: takes out the site it wrote, opens
/// it, and sends the model back to what broke. Given to `Agent.run`.
public struct Workshop: Sendable {
    public enum Outcome: Sendable {
        /// A reply like any other.
        case asItIs
        /// What the reply shows from now on; the run is done.
        case made([ContentPart])
        /// What it shows meanwhile. The model is asked again (`prepare` adds what it's told),
        /// and what it answers comes back here.
        case again([ContentPart])
    }

    /// What's added once a round of tools has run.
    public struct AfterTools: Sendable {
        /// Added to the last tool's result.
        public var tell: String?
        /// Shown with the results.
        public var parts: [ContentPart]
        /// Goes to the model after the results (a picture of the page), without being shown.
        public var also: Message?
        public init(tell: String? = nil, parts: [ContentPart] = [], also: Message? = nil) { self.tell = tell; self.parts = parts; self.also = also }
    }

    /// The last word on each request.
    public var prepare: @Sendable (inout ChatRequest) -> Void
    /// What the chat shows of a reply that's being written.
    public var live: @Sendable (Message) -> [ContentPart]
    /// A tool call that's still being written: its name, and its arguments so far.
    public var draft: @Sendable (String, String) -> Void
    /// A reply without tool calls has ended.
    public var reply: @Sendable (Message, StopReason) async -> Outcome
    public var tools: @Sendable ([ToolCall], [ToolResult]) async -> AfterTools
    /// Model calls the job may take, once there's a site to build (0: like any answer).
    public var steps: @Sendable () -> Int

    public init(prepare: @escaping @Sendable (inout ChatRequest) -> Void = { _ in },
                live: @escaping @Sendable (Message) -> [ContentPart] = { $0.parts },
                draft: @escaping @Sendable (String, String) -> Void = { _, _ in },
                reply: @escaping @Sendable (Message, StopReason) async -> Outcome = { _, _ in .asItIs },
                tools: @escaping @Sendable ([ToolCall], [ToolResult]) async -> AfterTools = { _, _ in AfterTools() },
                steps: @escaping @Sendable () -> Int = { 0 }) {
        self.steps = steps
        self.prepare = prepare; self.live = live; self.draft = draft; self.reply = reply; self.tools = tools
    }
}
