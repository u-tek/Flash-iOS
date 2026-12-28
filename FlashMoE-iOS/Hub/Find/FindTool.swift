/*
 * FindTool.swift — lets a chat look in your other chats, your files and your recordings, by words
 * and by meaning. Never in the journal, in companions' chats or in sealed ones. A cloud model
 * doesn't get to see chats that a model on the phone or the PC answered (AppPage.staysHere).
 */

import Foundation
import HubKit

struct FindTool: AgentTool {
    static let name = "find"
    /// The chat's model runs on the phone or the PC, and the chat stays with it (ChatRunner).
    var isPrivate = false

    var spec: ToolSpec {
        ToolSpec(name: Self.name,
                 description: "Look in the user's other chats, files and recordings, by words and by meaning, for something said, written or kept before. Gives the passages and where they are. Runs on the phone.",
                 parameters: ["type": "object",
                              "properties": ["query": ["type": "string", "description": "What it’s about, with the names and numbers that matter"],
                                             "in": ["type": "string", "enum": ["chats", "files", "recordings"], "description": "Leave out to look in all three"],
                                             "limit": ["type": "integer", "description": "How many (1-12, default 6)"]],
                              "required": ["query"]])
    }

    /// A page may have put the idea there, or someone else's words that started a routine.
    func asksFirst(_ arguments: JSONValue, after: [String]) -> Bool {
        AppTools.startedOutside || after.contains { n in n == "web_search" || n == "fetch_page" || n.hasPrefix("browser_") || n.contains("__") }
    }

    func run(_ a: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let q = (a["query"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return .error("Say what to look for.") }
        let limit = min(12, max(1, a["limit"]?.intValue ?? 6))
        var groups: Set<FindGroup> = [.chats, .files, .recordings]
        switch a["in"]?.stringValue {
        case "chats"?: groups = [.chats]
        case "files"?: groups = [.files]
        case "recordings"?: groups = [.recordings]
        default: break
        }
        let now = await Self.open(isPrivate, but: context.conversationId)
        let things = FindThing.all(now).filter { groups.contains($0.group) }
        let found = await FindLook.look(q, things, sense: await MeaningModel.shared.sense(q), most: groups.count == 1 ? limit : max(3, limit / 2))
        try Task.checkCancellation()
        guard !found.isEmpty else { return ToolOutput("Nothing about that in their \(Self.list(groups)).") }
        return ToolOutput(found.prefix(limit).enumerated().map { "\($0.offset + 1). \(Self.line($0.element))" }.joined(separator: "\n\n"))
    }

    /// The chats and recordings it may look in: not the one it's asked in, no sealed one, and no private one for a
    /// cloud model (nor one that began as that). What was sent or made in a chat goes with it.
    @MainActor private static func open(_ isPrivate: Bool, but here: UUID) -> FindThing.Now {
        var now = FindThing.Now()
        now.chats.removeAll { $0.id == here || $0.companionId != nil || !Sealing.may($0.sealed, .share) || (!isPrivate && (AppPage.chat($0.id).staysHere || $0.wentOut == false)) }
        now.recordings.removeAll { !isPrivate && AppPage.recording($0.id).staysHere }
        return now
    }

    private static func list(_ groups: Set<FindGroup>) -> String {
        groups.sorted { $0.rawValue < $1.rawValue }.map { $0.name.lowercased() }.formatted(.list(type: .or))
    }

    private static func line(_ f: FoundThing) -> String {
        let day = f.date.formatted(date: .abbreviated, time: .omitted)
        let place: String
        switch f.opens {
        case .chat: place = "Chat “\(f.title)”, \(day)"
        case .file(let ref, _, _, let chat):
            // the path is what read_file takes
            let which = chat == nil ? String(f.id.dropFirst(2)) : "\(ref.name), sent in a chat"
            let page = f.note.map { ", \($0.lowercased())" } ?? ""
            place = "File \(which)\(page)"
        case .recording(_, let second):
            let at = second.map { " at \(RecordingReading.clock($0))" } ?? ""
            place = "Recording “\(f.title)”, \(day)\(at)"
        case .picture, .photo, .entry: place = f.title
        }
        return f.passage.isEmpty ? place : place + "\n" + f.passage
    }
}
