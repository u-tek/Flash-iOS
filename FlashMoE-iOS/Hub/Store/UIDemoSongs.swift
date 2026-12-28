/*
 * UIDemoSongs.swift — screenshot mode: the Songs page (with songs, while one is made, with its
 * lyrics or its lengths open, before the model is there) and a song in a chat.
 */

import Foundation
import HubKit

extension UIDemo {
    @MainActor static func songScene(_ scene: String, _ store: ConversationStore, _ router: AppRouter) {
        let all = [song(1, "Night train home", 160, "96", "A minor"), song(2, "Rain on the tent", 95, "72", "D major"), song(3, "Sunday kitchen", 200, "118", "G major"),
                   song(4, "Slow lights", 60, "64", "F minor"), song(5, "Harbour, early", 250, "88", "E minor"), song(6, "Paper boats", 125, "104", "C major")]
        let maker = SongMaker.shared
        SongShelf.shared.demo(scene == "songs-model" ? [] : all)
        maker.demo(model: scene != "songs-model")
        WidgetShelf.shared.side = .songs
        switch scene {
        case "song-chat":
            let call = ToolCall(id: "demo", name: MakeSongTool.name, argumentsJSON: "{}")
            var c = Conversation(title: "The last train home", model: model)
            c.messages = [.user("Make me a song about the last train home, with singing"),
                          Message(role: .assistant, parts: [.toolCall(call)], modelLabel: model.model),
                          Message(role: .tool, parts: [.toolResult(ToolResult(callId: call.id, name: call.name, content: SongNote.said(all[0], asked: 160)))]),
                          Message(role: .assistant, parts: [.text("Slow indie folk, a low voice and brushed drums.")], modelLabel: model.model)]
            router.open(.chat(store.add(c)))
            return
        case "songs-making":
            maker.demo(model: true, id: UUID(), title: "Night drive, no hurry", seconds: 180, done: 104, bars: Array(bars(7).prefix(46)))
        case "songs-model": break
        default: SongPlayer.shared.demo(all[0].id, at: 58, playing: scene == "songs-lyrics")
        }
        router.open(.create)
    }

    private static func song(_ k: Int, _ title: String, _ seconds: Double, _ bpm: String, _ key: String) -> Song {
        Song(date: Date(timeIntervalSinceNow: -Double(k) * 86_000), title: title, style: "Slow indie folk, brushed drums, a low voice close to the microphone",
             lyrics: "[verse]\nLast train out, the windows black\nMy own face looking back\n\n[chorus]\nTake me home the long way round\nOver every sleeping town",
             seconds: seconds, bpm: bpm, key: key, seed: UInt64(k), bars: bars(k))
    }

    /// How loud a made-up song is.
    private static func bars(_ k: Int) -> [Float] {
        (0..<SongBars.count).map { i in
            let x = Double(i), swell = 0.42 + 0.4 * abs(sin(x / 9 + Double(k)))
            let jump = abs(sin(x * 7.23 + Double(k) * 12.9)) * 0.75 + 0.35
            let ends = min(1, (x + 2) / 6, (Double(SongBars.count) + 2 - x) / 6)
            return Float(max(0.05, min(1, swell * jump * ends)))
        }
    }
}
