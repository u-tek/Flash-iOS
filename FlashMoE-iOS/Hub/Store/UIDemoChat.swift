/*
 * UIDemoChat.swift — screenshot mode: a reply that can be touched, a question on the side, a
 * chat that was split, and what comes of comparing answers.
 */

import Foundation
import HubKit

extension UIDemo {
    /// What's marked in the side sheet's picture.
    static let sideWords = "salts the water"

    @MainActor static func chatScene(_ scene: String, _ store: ConversationStore, _ router: AppRouter) {
        let model = "Qwen4 35B"
        func chat(_ title: String, _ msgs: [Message]) -> UUID {
            var c = Conversation(title: title)
            c.messages = msgs
            return store.add(c)
        }
        func says(_ t: String) -> Message { Message(role: .assistant, parts: [.text(t)], modelLabel: model, tokensPerSecond: 11.4) }
        switch scene {
        case "card":
            let card = """
            {"title":"Your loan","items":[
              {"slider":"amount","label":"Loan","min":5000,"max":60000,"step":1000,"value":24000,"unit":"$"},
              {"slider":"years","label":"Years","min":1,"max":10,"step":1,"value":5},
              {"slider":"rate","label":"Interest","min":1,"max":12,"step":0.1,"value":4.9,"unit":"%"},
              {"result":"month","label":"Each month","formula":"amount*(rate/1200)/(1-(1+rate/1200)^(-years*12))","unit":"$","digits":0,"big":true},
              {"result":"interest","label":"Interest in all","formula":"month*years*12-amount","unit":"$","digits":0},
              {"result":"total","label":"You pay back","formula":"month*years*12","unit":"$","digits":0},
              {"chart":"Each month, by years","formula":"amount*(rate/1200)/(1-(1+rate/1200)^(-years*12))","over":"years","unit":"$"},
              {"ask":"Is that a good rate?","says":"Is {rate}% a good rate for a car loan of ${amount}?"}]}
            """
            router.open(.chat(chat("Car loan", [.user("What would a car loan cost me a month?"),
                                                says("About $452 a month for $24,000 over five years at 4.9%. Move the sliders to your numbers.\n\n```touch\n\(card)\n```")])))
        case "side", "split":
            let reply = says("Salt it like the sea, about 10 g for each litre.\n\nThe salt goes into the pasta while it cooks, and it can’t be added later in the same way. The starch that leaves the pasta thickens the sauce, so keep a cup of the water. If a recipe salts the water less, it’s because the sauce is salty already, as with capers or anchovies.")
            let id = chat("Pasta water", [.user("How much salt goes in pasta water?"), reply])
            SideNotes.shared.add(SideNote(words: "keep a cup of the water", question: "Why?", answer: "The starch in it helps oil and water mix, so the sauce clings to the pasta instead of running off.", model: model), to: reply.id)
            if scene == "split" {
                for q in ["And for rice?", "What about a pressure cooker?"] {
                    guard let other = store.branch(id, at: 1) else { continue }
                    store.update(other) { $0.messages.append(.user(q)) }
                }
            } else { sideSpot = SideSpot(chat: id, message: reply.id) }
            router.open(.chat(id))
        case "verdict":
            let id = chat("Eiffel Tower", [.user("How tall is the Eiffel Tower, and who built it?"), says("330 metres with its antennas. Gustave Eiffel’s company built it for the 1889 World’s Fair.")])
            CompareSession.on(id).demo()
            router.path = [.chat(id), .compare(id)]
        default: break
        }
    }

    /// The reply whose side sheet is open.
    @MainActor private(set) static var sideSpot: SideSpot?
}

extension CompareSession {
    func demo() {
        guard let q = HubServices.shared.store.conversation(chat).flatMap({ Comparing.last(in: $0.messages) }) else { return }
        func column(_ label: String, _ says: String, _ seconds: Double, _ cost: Double?) -> Column {
            var c = Column(ref: ModelRef(providerId: ProviderStore.onDeviceId, model: label), label: label)
            c.reply = Message(role: .assistant, parts: [.text(says)], modelLabel: label); c.state = .done; c.seconds = seconds; c.cost = cost
            return c
        }
        fill(q, [column("Qwen4 35B", "It is 330 metres tall with its antennas. Gustave Eiffel’s company built it for the 1889 World’s Fair.", 4.2, nil),
                 column("Gemma 4 12B", "The tower is 324 metres tall. It was built by Eiffel’s company, and designed by Maurice Koechlin and Émile Nouguier.", 6.1, nil)],
             Verdict(agree: ["Gustave Eiffel’s company built it"],
                     split: [.init(about: "How tall it is", sides: [.init(who: 0, says: "330 m, with its antennas"), .init(who: 1, says: "324 m")])],
                     alone: [.init(who: 1, says: "Koechlin and Nouguier designed it")]))
    }
}
