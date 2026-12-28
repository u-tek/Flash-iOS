/*
 * MakeSongTool.swift — `make_song`: a chat makes a song when it's asked for one. SongMaker frees
 * the chat's own model first, and the reply goes on once the song is there, which the chat shows
 * as a card (SongCard) from the moment it's begun. It's kept on the Songs page.
 */

import Foundation
import HubKit

struct MakeSongTool: AgentTool {
    static let name = "make_song"

    var spec: ToolSpec {
        ToolSpec(name: Self.name, description: """
            Make a song or a piece of music on the user’s phone, which they can then play here. It takes minutes: use it only when the user asks for a song or music to hear, \
            one song at a time, and not for lyrics alone. Never offer or make a song in the voice or name of a real singer, band or other person; describe the voice and the music themselves instead.
            """, parameters: Self.parameters)
    }

    private static let parameters: JSONValue = {
        var p: [String: JSONValue] = [:]
        p["style"] = AppTools.says("The music in two or three sentences: genre, instruments, tempo, mood, and what the voice is like, or that it’s instrumental")
        p["lyrics"] = AppTools.says("All the words, with [verse], [chorus] and [bridge] on lines of their own. Leave it out when nobody sings")
        p["seconds"] = ["type": "integer", "description": "How long, 10 to 600. Leave it out unless the user said"]
        p["title"] = AppTools.says("A few words")
        return AppTools.takes(p, ["style"])
    }()

    /// A page or a file that was read before it may have put the idea there.
    func asksFirst(_ arguments: JSONValue, after: [String]) -> Bool { AppTools.hasReadOutside(after) }

    func run(_ arguments: JSONValue, context: ToolContext) async throws -> ToolOutput {
        let style = Self.style(arguments), title = arguments["title"]?.stringValue ?? "", lyrics = arguments["lyrics"]?.stringValue ?? ""
        guard !style.isEmpty else { return .error("Missing style") }
        guard !Songs.asksForSomeonesVoice(style), !Songs.asksForSomeonesVoice(title) else {
            return .error("Songs aren’t made in a real person’s voice. Describe the voice itself without a name (how high, how rough, how close) and try again, and tell the user so in a few words.")
        }
        let seconds = Int(min(Double(Songs.longest), max(10, arguments["seconds"]?.doubleValue ?? Double(Songs.usual(for: lyrics)))))
        let chat = context.conversationId, isPrivate = await MainActor.run { AppPage.chat(chat).staysHere }
        do {
            let song = try await withTaskCancellationHandler {
                try await SongMaker.shared.make(style: style, lyrics: lyrics, seconds: seconds, title: title, isPrivate: isPrivate)
            } onCancel: {
                Task { @MainActor in SongMaker.shared.cancel() }
            }
            return ToolOutput(SongNote.said(song, asked: seconds))
        } catch is CancellationError where !Task.isCancelled {
            // stopped on the Songs page before there was enough of it to keep
            return .error("The song was stopped before it was done.")
        }
    }

    private static func style(_ a: JSONValue) -> String { a["style"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }

    /// The song this call made, or the one it's making right now.
    @MainActor static func song(_ call: ToolCall, _ result: ToolResult?) -> UUID? {
        if let result {
            guard result.content == Message.stopped else { return SongNote.id(in: result.content) }
            // the reply was stopped, and what there was of its song is kept
            let asked = Self.style(call.arguments)
            return SongShelf.shared.songs.last { $0.style == asked }?.id
        }
        guard let id = SongMaker.shared.id, style(call.arguments) == SongMaker.shared.style else { return nil }
        return id
    }
}
