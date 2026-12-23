/*
 * UIDemoQueue.swift — the "queue" scene: sends real messages through the chat runner to a
 * stand-in model on the build machine (tools/ci/fake_model.py) and notes for CI whether
 * waiting, "Send now", Stop and tools that are cut off do what they should. Simulator only.
 */

#if targetEnvironment(simulator)
import Foundation
import HubKit

@MainActor
enum UIDemoQueue {
    private static let account = ProviderConfig(id: UUID(uuidString: "00000000-0000-0000-0000-00000000d3e2")!, kind: .openAICompatible, name: "Stand-in",
                                                baseURL: "http://127.0.0.1:8765/v1", models: ["stand-in"], needsKey: false)
    private static var store: ConversationStore { HubServices.shared.store }
    private static var runner: ChatRunner { HubServices.shared.runner }

    static func run(_ router: AppRouter) {
        let providers = HubServices.shared.providers
        if providers.provider(account.id) == nil { providers.add(account, apiKey: nil) }
        let chat = newChat()
        router.open(.chat(chat))
        Task {
            await inOrder(chat)
            await sendNow(newChat())
            await cutTool(newChat())
            await stopped(newChat())
            await otherChat(newChat(), newChat())
            UIDemo.note("queue: done")
        }
    }

    private static func newChat() -> UUID {
        store.create(model: ModelRef(providerId: account.id, model: "stand-in"), toolsEnabled: true)
    }

    private static func say(_ text: String, _ chat: UUID) { runner.submit(text, attachments: [], mode: .chat, in: chat) }
    private static func messages(_ chat: UUID) -> [Message] { store.conversation(chat)?.messages ?? [] }
    private static func waiting(_ chat: UUID) -> [String] { store.conversation(chat)?.waiting.map(\.text) ?? [] }
    private static func whole(_ m: Message?, _ question: String) -> Bool { m?.text.hasPrefix("Answer to \(question).") == true && m?.text.hasSuffix("w20.") == true }

    private static func until(_ seconds: Double = 25, _ ok: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if ok() { return true }; try? await Task.sleep(for: .milliseconds(40)) }
        return ok()
    }
    private static func writing(_ chat: UUID) async { _ = await until { messages(chat).last.map { $0.role == .assistant && $0.text.count > 30 } ?? false } }

    private static func check(_ what: String, _ ok: Bool, _ chat: UUID) {
        UIDemo.note("queue: \(ok ? "ok" : "FAIL") \(what)")
        guard !ok else { return }
        for m in messages(chat) { UIDemo.note("queue:   \(m.role.rawValue) \(m.text.prefix(80)) \(m.toolResults.map(\.content)) \(m.error ?? "")") }
        UIDemo.note("queue:   waiting \(waiting(chat)) running \(runner.isRunning)")
    }

    private static func inOrder(_ c: UUID) async {
        say("one", c)
        await writing(c)
        say("two", c); say("three", c)
        check("two wait", waiting(c) == ["two", "three"], c)
        _ = await until { !runner.isRunning }
        let m = messages(c)
        check("they go in order", m.map(\.role) == [.user, .assistant, .user, .assistant, .user, .assistant]
              && whole(m[1], "one") && m[2].text == "two" && whole(m[3], "two") && whole(m[5], "three") && waiting(c).isEmpty, c)
    }

    private static func sendNow(_ c: UUID) async {
        say("one", c)
        await writing(c)
        say("two", c); say("three", c)
        if let id = store.conversation(c)?.waiting.last?.id { runner.sendNow(id, in: c) }
        _ = await until { !runner.isRunning && waiting(c).isEmpty }
        let m = messages(c)
        check("send now", m.filter { $0.role == .user }.map(\.text) == ["one", "three", "two"] && m.count == 6
              && !whole(m[1], "one") && !m[1].text.isEmpty && whole(m[3], "three") && whole(m[5], "two"), c)
    }

    private static func cutTool(_ c: UUID) async {
        say("TOOL", c)
        _ = await until { messages(c).last?.toolCalls.isEmpty == false && runner.status != nil }
        try? await Task.sleep(for: .milliseconds(400))
        say("never mind", c)
        if let id = store.conversation(c)?.waiting.first?.id { runner.sendNow(id, in: c) }
        _ = await until { !runner.isRunning }
        let m = messages(c)
        check("a tool cut off", m.map(\.role) == [.user, .assistant, .tool, .user, .assistant] && m[2].toolResults.first?.isError == true
              && whole(m.last, "never mind"), c)
    }

    private static func stopped(_ c: UUID) async {
        say("one", c)
        await writing(c)
        say("two", c)
        runner.stop()
        _ = await until { !runner.isRunning }
        try? await Task.sleep(for: .seconds(1))
        check("stop holds the line", !runner.isRunning && waiting(c) == ["two"] && messages(c).count == 2, c)
        if let id = store.conversation(c)?.waiting.first?.id { runner.sendNow(id, in: c) }
        _ = await until { !runner.isRunning }
        check("and it still goes", whole(messages(c).last, "two") && waiting(c).isEmpty, c)
    }

    private static func otherChat(_ a: UUID, _ b: UUID) async {
        say("one", a)
        await writing(a)
        say("two", b)
        check("another chat waits", waiting(b) == ["two"] && store.conversation(b)?.title == "two", b)
        runner.stop()   // only holds what waits in its own chat
        _ = await until { whole(messages(b).last, "two") && !runner.isRunning }
        check("another chat's turn", messages(b).count == 2 && whole(messages(b).last, "two"), b)
    }
}
#endif
