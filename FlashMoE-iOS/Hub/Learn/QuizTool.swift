/*
 * QuizTool.swift — "quiz me on the French Revolution", asked in a chat: the model says what
 * it's about, and the questions are written once its reply is done (QuizStore waits for it).
 */

import Foundation
import HubKit

struct QuizTool: AgentTool {
    var spec: ToolSpec {
        ToolSpec(name: "quiz_me", description: "Make the user a quiz, when they ask to be quizzed or tested on something. The app writes the questions, shows them and marks the answers: don't write questions yourself. Without text and file it's about your last answer in this chat.",
                 parameters: AppTools.takes(["title": AppTools.says("what it's about, in a few words"),
                                             "text": AppTools.says("what to ask about when nothing in this chat has it: 10 to 20 plain sentences, one fact in each"),
                                             "file": AppTools.says("the name of a file in this chat to ask about")], ["title"]))
    }
    func asksFirst(_ arguments: JSONValue, after: [String]) -> Bool { AppTools.hasReadOutside(after) }
    func run(_ a: JSONValue, context: ToolContext) async throws -> ToolOutput { await Self.make(a, context.conversationId) }

    @MainActor private static func make(_ a: JSONValue, _ chat: UUID) -> ToolOutput {
        let hub = HubServices.shared, store = QuizStore.shared
        func said(_ key: String) -> String { a[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        let title = said("title"), text = said("text"), file = said("file")
        var made: UUID?
        if !file.isEmpty {
            let all = hub.store.conversation(chat)?.messages.flatMap(\.attachments).filter { FileRef.reads($0) } ?? []
            guard let f = all.last(where: { $0.displayName.localizedCaseInsensitiveContains(file) }) ?? (all.count == 1 ? all.first : nil) else {
                return .error("There's no file “\(file)” in this chat that can be read.")
            }
            made = store.about(FileRef(f), chat: chat)
        } else if !text.isEmpty {
            guard QuizText.sentences(QuizText.plain(text), limit: 40_000).count > 3 else { return .error("Too little text: send 10 to 20 sentences with one fact in each.") }
            made = store.make(title, stays: AppPage.chat(chat).staysHere, chat: chat, with: hub.store.conversation(chat)?.model) { QuizText.plain(text) }
        } else {
            made = store.about(chat: chat)
        }
        guard let made else { return .error("Nothing in this chat to ask about yet. Send text: 10 to 20 sentences with one fact in each.") }
        guard hub.router.openChat == chat else { return ToolOutput("The quiz is being written and will be in Files, under Quizzes. Say so in a few words, without questions.") }
        VoiceStage.shared.shrink()
        hub.router.push(.quiz(made))
        return ToolOutput("The quiz is being written and opens by itself. Say so in a few words, without questions.")
    }
}
