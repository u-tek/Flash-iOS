/*
 * UIDemo.swift — screenshot mode, for checking the design without a phone.
 *
 * Launched with `-uiDemo <scene>` (CI does this in the iOS Simulator, see
 * .github/workflows/ui-screens.yml), the app fills itself with sample chats, pictures,
 * spending and test runs, and opens one screen or state (`open(_:)` lists them). Nothing
 * here runs in a normal launch.
 */

import SwiftUI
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

    /// Notes for CI whether the main thread answers, once a second for 40 s.
    static func watchMain() {
        guard isOn else { return }
        Thread.detachNewThread {
            var stuck = false
            for i in 0..<40 {
                let answered = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { answered.signal() }
                let ok = answered.wait(timeout: .now() + 2) == .success
                if !ok, !stuck { note("main thread stuck at \(i) s") }
                if ok, stuck || i % 10 == 9 { note("main thread fine at \(i) s") }
                stuck = !ok
                Thread.sleep(forTimeInterval: 1)
            }
        }
    }

    /// A model name that reads like a real one (no provider behind it).
    static let model = ModelRef(providerId: UUID(uuidString: "00000000-0000-0000-0000-00000000d3e0")!, model: "Qwen4 35B A3B")

    /// A cloud account, for the choices on Home.
    static let cloud = ProviderConfig(id: UUID(uuidString: "00000000-0000-0000-0000-00000000d3e1")!, kind: .anthropic, name: "Anthropic",
                                      baseURL: "https://api.anthropic.com", models: ["claude-sonnet-5-6"], favoriteModels: ["claude-sonnet-5-6"])

    /// The phone the pictures show (a simulator has no memory limit to report), as one reported it.
    static let device = DeviceSpec(name: "iPhone Duo", chip: "A20 Pro", ramBytes: 12_133_122_867, appMemoryLimitBytes: 6_442_450_944,
                                   bandwidthGBps: 96, freeDiskBytes: 210_000_000_000)

    /// Voice mode's model: one that takes images, or in `voice-text` one that doesn't.
    static var voiceModel: ModelRef {
        scene == "voice-text" ? ModelRef(providerId: ProviderStore.onDeviceId, model: localModels[1].name) : ModelRef(providerId: cloud.id, model: cloud.models[0])
    }

    static let cloudModel = ModelRef(providerId: cloud.id, model: cloud.models[0])

    // MARK: scenes

    /// The chat whose reply is "in progress" in the loading, reading, thinking and writing scenes.
    static var busyChat: UUID?
    /// Opens a site's window (the chat's, once it's there).
    @MainActor static var siteToOpen: ((Site) -> Void)?
    static func isStreaming(_ chat: UUID) -> Bool { isOn && chat == busyChat }

    /// The picture model that's on the phone.
    static let imageModel = ComfyPacks.listed[0].model

    /// LoRAs for it, and what a search finds.
    static let loras = [PictureLora(id: "lora-1", name: "Pixel art style", file: "a", pack: imageModel.id, picture: "1", strength: 0.8, isOn: true, fits: true),
                        PictureLora(id: "lora-2", name: "Realism", file: "b", pack: imageModel.id, picture: "3", fits: true)]
    static let loraListings = [LoraListing(id: "tarn59/pixel_art_style_lora_z_image_turbo", downloads: 28_023, picture: "1", files: ["a"]),
                               LoraListing(id: "renderartist/Technically-Color-Z-Image-Turbo", downloads: 9_468, picture: "2", files: ["a"]),
                               LoraListing(id: "suayptalha/Z-Image-Turbo-Realism-LoRA", downloads: 14_744, picture: "3", files: ["a"]),
                               LoraListing(id: "ostris/z_image_turbo_childrens_drawings", downloads: 7_310, picture: "0", files: ["a", "b"])]

    /// Models on the phone, for the picker.
    static let localModels = [
        LocalModel(name: "Qwen4 35B A3B", path: "/demo/Qwen4-35B-A3B", sizeBytes: 21_000_000_000, hasTiered: false, has4bit: true, has2bit: false),
        LocalModel(name: "Qwen3.5 4B", path: "/demo/Qwen3.5-4B-4bit", sizeBytes: 2_400_000_000, hasTiered: false, has4bit: true, has2bit: false, engine: .mlx),
    ]

    /// The panel, or the list down the left with a chat beside it.
    @MainActor private static func showChats(_ router: AppRouter) {
        if let id = besideList, !PanelState.shared.isHere { router.open(.chat(id)) } else { router.chats() }
    }

    /// Opens the screen CI asked for.
    @MainActor static func open(_ scene: String, _ router: AppRouter, _ store: ConversationStore) {
        if inboxScenes.contains(scene) { store.showOnly(inboxChats()); showChats(router); return }
        if siteScenes.contains(scene) { openSite(scene, router, store); return }
        switch scene {
        case "thread":
            if let id = router.demoChat { router.open(.chat(id)) }
        case "queue":
            #if targetEnvironment(simulator)
            UIDemoQueue.run(router)
            #endif
        case "loading", "reading", "thinking", "writing", "waiting", "unfold":   // unfold: folded for 3 s, then unfolded (WideScreenTraits)
            for old in store.conversations where old.title == "Tides" { store.delete(old.id) }   // from the scene before
            let id = store.add(inProgress(scene))
            busyChat = id
            router.open(.chat(id))
            if scene == "waiting" {
                store.update(id) { $0.waiting = [WaitingMessage(text: "Which coast has the biggest tides?"),
                                                 WaitingMessage(text: "Draw the Moon and the two bulges so my daughter gets it", mode: .image)] }
                AskStage.shared.model(for: .chat(id)).text = "And why are spring tides higher?"
            }
            let set = {
                let a = ModelActivity.shared
                switch scene {
                case "loading": a.set(.loading, "Loading Qwen4 35B A3B", progress: 0.42)
                case "reading": a.set(.reading, "Reading the conversation", progress: 0.6)
                case "thinking": a.set(.thinking, "Thinking")
                default: a.set(.writing, "Writing", readout: "11.4 tok/s", speed: 11.4)
                }
            }
            set()
            // again after the chat's own start-up clears it
            Task { try? await Task.sleep(for: .seconds(2)); set() }
        case "answer", "facts", "bars", "source", "sources", "nosources":
            let s = AnswerSession(), all = bridgeTurns()
            s.turns = scene == "facts" ? [all[0]] : scene == "bars" ? [all[1]] : scene == "source" ? [skyTurn()]
                : scene.hasSuffix("sources") ? [dutiesTurn()] : all
            openDoubt = scene == "facts" ? 0 : nil
            if scene == "answer" { s.demoReady(["Why is it called the Coathanger?"]) }
            let id = UUID()
            router.answers[id] = s
            router.open(.answer(id))
            if scene == "source", let first = s.turns.first {   // beside the answer when there's room for it
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    let ask = AskStage.shared.model(for: .answer(id))
                    guard ask.column > 0 else { return }
                    ask.stop = SourceStop(reply: first.id, cite: 0, source: first.sources[0], claim: "Blue light is scattered far more than red")
                }
            }
        case "library": showChats(router)
        case "files": router.open(.files)
        case "create", "create-wide", "options", "imagemodels", "loras", "viewer", "describe", "described": router.open(.create)
        case "songs", "songs-making", "songs-lyrics", "songs-length", "songs-model", "song-chat": songScene(scene, store, router)
        case "edit", "edit-paint", "edit-frame", "edit-compare", "edit-making", "edit-cutout":
            let said = ["Original", "Make it evening", "Removed", "Extended"]
            let made = [2, 0, 3, 0].enumerated().compactMap { i, n -> PictureVersion? in
                guard let d = picture(n).pngData(), let a = AttachmentStore.save(d, mimeType: "image/png", displayName: "Picture") else { return nil }
                return PictureVersion(picture: a, said: said[i], from: nil, width: 1024, height: 1024)
            }
            guard made.count == 4 else { break }
            let s = PictureSessions.shared.open(made[0].picture)
            var rest = Array(made.dropFirst())
            for i in rest.indices { rest[i].from = i == 0 ? s.id : rest[i - 1].id }
            s.demo(rest, shown: rest[0].id, work: scene == "edit-making" ? PictureSession.Work(said: "Make it winter", step: 2, steps: 4, preview: picture(1)) : nil)
            if scene == "edit-cutout" { s.cutOut() }
            router.push(.edit(s.id))
        case "making":
            router.open(.create)
            LocalDiffusion.shared.demo(step: 5, of: 8, picture(1, .classicTall))
        case "widgets", "widget":
            let docs = widgets(changed: scene == "widget")
            WidgetShelf.shared.demo(docs, widgetValues())
            guard scene == "widget" else { router.open(.create); break }
            for old in store.conversations where old.widgetId != nil { store.delete(old.id) }
            var c = Conversation(title: docs[0].name, model: model)
            c.widgetId = docs[0].id
            c.messages = [.user("Make the countdown bigger and add the weather"), Message(role: .assistant, parts: [.text("Changed")], modelLabel: WidgetChat.label),
                          .user("Add reminders"), Message(role: .assistant, parts: [.text("Changed")], modelLabel: WidgetChat.label)]
            router.open(.chat(store.add(c)))
        case "browser": router.open(.browser)
        case "settings": router.open(.settings)
        case "models": router.open(.setting(.models), in: .settings)
        case "context": router.open(.setting(.models), in: .settings)
        case "accounts":
            SpendLedger.shared.seedDemo()
            HubServices.shared.providers.demo([("chatgpt", 9), ("openrouter", 412), ("gemini", 38), ("deepseek", 2)])
            router.open(.setting(.accounts), in: .settings)
        case "accounts-first", "account-chatgpt", "account-claude": router.open(.setting(.accounts), in: .settings)
        case "diagnostics": DiagnosticsCenter.shared.seedDemoBenchmarks(); router.open(.setting(.developer), in: .settings)
        case "spending": SpendLedger.shared.seedDemo(); router.open(.setting(.spending), in: .settings)
        case "menu": router.chats()
        case "plus", "plus-chat":
            if scene == "plus-chat", let id = router.demoChat { router.open(.chat(id)) }
            Task { try? await Task.sleep(for: .seconds(2)); AskStage.shared.menuOpen = true }
        case "typing":
            let ask = AskStage.shared.model(for: nil)
            ask.mode = .research
            ask.text = "Compare the battery life of the folding phones that came out this year, and say which one lasts longest"
        case "dictate", "dictate-chat":
            let page: AppPage? = scene == "dictate" ? nil : router.demoChat.map { .chat($0) }
            if let page { router.open(page) }
            let said = scene == "dictate" ? "Find me a quiet place for dinner on Friday near the station, somewhere that takes"
                : "Okay, that makes sense. Can you turn it into a plan for the weekend, with the train times, and keep Sunday afternoon free because Priya is coming over? Also, what should I book"
            Task {
                try? await Task.sleep(for: .seconds(1))   // after the page change, which ends dictation
                Dictation.shared.demo(AskStage.shared.model(for: page), said, settled: said.count - 14)
            }
        case "sending", "choices", "research":   // where it goes: typed, the models, research
            SpendLedger.shared.setOverride(ModelPrice(inputPerMillion: 3, outputPerMillion: 15), providerId: cloud.id, model: cloud.models[0])
            let ask = AskStage.shared.model(for: nil)
            if scene == "sending" { ask.mode = .chat; ask.text = "Write a birthday message for my sister that isn’t cheesy" }
            if scene == "research" { ask.mode = .research }
            openChoices = scene != "sending"
        case "resume":
            Tonight.shared.demo(done: true, report: seedReport(store))
        case "tonight": Tonight.shared.demo(); router.open(.tonight)
        case "bedside": Tonight.shared.demo(running: true); router.open(.tonight)
        case "morning": Tonight.shared.demo(done: true, report: seedReport(store)); router.open(.tonight)
        case "report": router.open(.chat(seedReport(store)))
        case "yours": MyStyle.shared.demo(); router.open(.style)
        case "arriving": ModelArrival.shared.demo(27)
        case "voice": VoicePack.shared.demo(.ready)
        case "voice-settings": DictationPack.shared.demo(.downloading(0.42)); router.open(.setting(.voice), in: .settings)
        case "voice-text": VoicePack.shared.demo(.downloading(0.42))
        case "start-colour": Appearance.shared.glowColour = .coral
        case "journal", "journal-written": journal(written: scene == "journal-written"); router.open(.journal)
        case "journal-write": router.path = [.journal, .journalWrite(journal())]
        case "journal-mood": router.path = [.journal, .journalWrite(journal(after: .mood))]
        case "journal-about": router.path = [.journal, .journalWrite(journal(after: .about))]
        case "journal-kept": router.path = [.journal, .journalWrite(journal(after: .kept))]
        case "journal-care": router.path = [.journal, .journalCare(journal(written: true))]
        case "journal-entry": router.path = [.journal, .journalEntry(journal(written: true))]
        case "journal-ask": journal(); router.path = [.journal, .journalAsk]
        case "journal-month": journal(written: true); router.path = [.journal, .journalMonth]
        case "journal-earlier":
            journal()
            let old: [JournalEntry] = JournalStore.shared.entries.filter { $0.topics.contains("Ana") }.suffix(2).sorted { $0.at < $1.at }
            var asked = JournalMind.Earlier(question: "What did I say about Ana?", day: old.last.map { JournalCounts.day($0.at) } ?? Date())
            asked.lines = old.compactMap { JournalEarlier.lines(of: $0).first }
            asked.isDone = true
            JournalMind.shared.demo(earlier: [asked])
            router.path = [.journal, .journalEarlier]
        case "companions": companions(); router.open(.companions)
        case "companion-talk", "companion-photo": router.path = [.companions, .companion(companions())]
        case "companion-about", "companion-age": router.path = [.companions, .companionAbout(companions())]
        case "companion-new": companions(); router.path = [.companions, .companionSetup(CompanionStore.shared.draft())]
        case "companion-made": router.path = [.companions, .companionSetup(made())]
        case "profiles": ProfileDemo.fill(); router.open(.profiles)
        case "profile": ProfileDemo.fill(); router.path = [.profiles, .profile(ProfileDemo.paper)]
        case "wear-paper": ProfileDemo.fill(); ProfileShelf.shared.wear(ProfileDemo.paper)
        case "wear-terminal": ProfileDemo.fill(); ProfileShelf.shared.wear(ProfileDemo.terminal)
        case "wear-study": ProfileDemo.fill(); ProfileShelf.shared.wear(ProfileDemo.study)
        case "wear-chat": ProfileDemo.fill(); ProfileShelf.shared.wear(ProfileDemo.terminal); if let id = router.demoChat { router.open(.chat(id)) }
        case "wear-menu": ProfileDemo.fill(); ProfileShelf.shared.wear(ProfileDemo.paper); router.chats()
        case "made": ProfileDemo.fill(); ProfileShelf.shared.wear(ProfileDemo.paper); router.open(.made("habits"))
        case "profile-chat":
            ProfileDemo.fill(); ProfileShelf.shared.wear(ProfileDemo.paper)
            for old in store.conversations where old.profileId != nil { store.delete(old.id) }
            var c = Conversation(title: "Paper", model: cloudModel)
            c.profileId = ProfileDemo.paper
            let call = ToolCall(id: "demo", name: ProfileEditTool.name, argumentsJSON: "{}")
            c.messages = [.user("Make it feel like a warm paper notebook, and give me a page where I tick off habits"),
                          Message(role: .assistant, parts: [.toolCall(call)], modelLabel: "Claude Sonnet 5.6"),
                          Message(role: .tool, parts: [.toolResult(ToolResult(callId: call.id, name: call.name, content: "\(ProfileEditTool.changed)Paper: it’s on the screen now."))]),
                          Message(role: .assistant, parts: [.text("It’s cream paper with brown ink now, set in a serif. Habits is on Home and among your places.")], modelLabel: "Claude Sonnet 5.6")]
            router.open(.chat(store.add(c)))
        case "card", "side", "split", "verdict": chatScene(scene ?? "", store, router)
        case "touch": break   // two fingers on Home (TouchSayCatcher)
        case "talking":   // voice mode as a bar, over a page
            if let id = router.demoChat { VoicePack.shared.demo(.ready); VoiceStage.shared.start(id); VoiceStage.shared.shrink(); router.open(.settings) }
        default: break   // home, model, start…: their views
        }
    }

    /// The service whose sheet is open on the accounts page.
    static var service: String? {
        switch scene { case "account-chatgpt": "chatgpt"; case "account-claude": "anthropic"; default: nil }
    }

    /// The choices sheet is open on Home.
    private(set) static var openChoices = false

    /// The chat last night's report is in.
    @MainActor private static func seedReport(_ store: ConversationStore) -> UUID {
        if let old = store.conversations.first(where: { $0.title == report.job.question }) { return old.id }
        var c = Conversation(title: report.job.question, model: model)
        var m = Message(role: .assistant, parts: [.text(report.job.markdown)], modelLabel: "Qwen4 35B A3B")
        m.research = report.id
        c.messages = [.user(report.job.question), m]
        c.updatedAt = Date().addingTimeInterval(-10 * 86_400)
        return store.add(c)
    }

    /// Research with real pages and their own words.
    static let report: ResearchRun = {
        var j = ResearchJob(question: "Can a phone run a 35B model well?")
        j.id = UUID(uuidString: "5C1E0000-0000-4000-8000-000000000035")!   // the same at every launch: its chat is saved
        let pages: [(String, String)] = [("Qwen3.5-35B-A3B model card", "https://huggingface.co/Qwen/Qwen3.5-35B-A3B"),
                     ("LLM in a flash", "https://huggingface.co/papers/2312.11514"),
                     ("Flash-MoE README", "https://github.com/Anemll/Flash-iOS")]
        j.pages = (0..<9).map { i in
            var p = ResearchJob.Page(id: i + 1, topic: 1, title: i < 3 ? pages[i].0 : "Page \(i + 1)", url: i < 3 ? pages[i].1 : "https://example.com/\(i)")
            p.opened = true
            return p
        }
        let claims: [(String, String, Int)] = [("Of 35 billion parameters, about 3 billion are active at once.", "Number of Parameters: 35B in total and 3B activated", 1),
                      ("Models up to twice the size of memory can run from flash.", "These methods collectively enable running models up to twice the size of the available DRAM", 2),
                      ("A quarter of the experts do most of the work.", "~25% of experts handle ~80% of activations", 3),
                      ("At 2 bits it breaks the format tools need.", "making tool calling unreliable", 3)]
        for (i, c) in claims.enumerated() { j.claims.append(ResearchJob.Claim(id: i + 1, topic: i < 3 ? 1 : 2, text: c.0, quote: c.1, page: c.2)) }
        for i in 5...12 { j.claims.append(ResearchJob.Claim(id: i, topic: 1, text: "", quote: "", page: i - 3)) }
        j.rejected = 2
        j.answer = "Yes, if most of it stays in storage. Only a sliver runs for each word: of its 35 billion parameters, about 3 billion are active at once [1]."
        var a = ResearchJob.Topic(id: 1, question: "How does it fit?", searches: [])
        a.written = "The rest can wait in storage. Apple’s researchers ran models up to twice the size of the memory available by reading weights from flash as needed [2]."
        var b = ResearchJob.Topic(id: 2, question: "What stays in memory?", searches: [])
        b.written = "A few experts do most of the work. So the phone can keep the popular ones in memory and skip most of the reading [3]."
        var c = ResearchJob.Topic(id: 3, question: "How far can it be squeezed?", searches: [])
        c.written = "Don’t squeeze it too hard. At 2 bits it gets faster, but it starts breaking the format that tools need [4]."
        j.topics = [a, b, c]
        j.stage = .done
        j.finished = Date()
        return ResearchRun(job: j, budget: .night, model: model, chat: UUID(), overnight: true, watch: .init())
    }()

    // MARK: widgets

    /// One of each kind of thing a widget shows; `changed`: the first after a few changes.
    @MainActor private static func widgets(changed: Bool) -> [WidgetDoc] {
        let trip = Calendar.current.date(byAdding: .day, value: 12, to: Date()) ?? Date()
        func doc(_ n: Int, _ name: String, _ items: [WidgetItem]) -> WidgetDoc {
            WidgetDoc(id: UUID(uuidString: String(format: "5C1E0000-0000-4000-8000-%012d", 700 + n))!, name: name, items: items,
                      changed: Date().addingTimeInterval(Double(-n) * 60))
        }
        var first = [WidgetItem(.event), WidgetItem(.countdown, label: "Kyoto", date: trip)]
        if changed { first = [first[0], WidgetItem(.weather), WidgetItem(.countdown, label: "Kyoto", date: trip, big: true), WidgetItem(.reminders)] }
        return [
            doc(0, "Kyoto", first),
            doc(1, "Flights", [WidgetItem(.web, label: "Flights to Osaka", url: "https://example.com/osaka")]),
            doc(2, "Spending", [WidgetItem(.spending)]),
            doc(3, "Report", [WidgetItem(.report)]),
            doc(4, "Ask", [WidgetItem(.resume), WidgetItem(.ask)]),
            doc(5, "Download", [WidgetItem(.download)]),
            doc(6, "Your PC", [WidgetItem(.pc)]),
            doc(7, "Before the trip", [WidgetItem(.list, rows: [WidgetRow(text: "Renew passport"), WidgetRow(text: "Book the train", done: true), WidgetRow(text: "Call Mum")])]),
        ]
    }

    private static func widgetValues() -> [String: WidgetValue] {
        let cal = Calendar.current, now = Date()
        var dentist = cal.date(bySettingHour: 14, minute: 30, second: 0, of: now) ?? now
        if dentist < now { dentist = dentist.addingTimeInterval(86_400) }
        return [
            "event": WidgetValue(rows: [WidgetRow(text: "Dentist", date: dentist, end: dentist.addingTimeInterval(3600))]),
            "weather:": WidgetValue(text: "14°", title: "Sydney", detail: "Dry until 5 pm", symbol: "cloud"),
            "reminders:": WidgetValue(rows: [WidgetRow(text: "Renew passport"), WidgetRow(text: "Book the train"), WidgetRow(text: "Call Mum", done: true)]),
            "web:https://example.com/osaka|": WidgetValue(text: "$612", detail: "was $740", values: [728, 735, 712, 716, 690, 694, 662, 612]),
            "spending": WidgetValue(text: "$4.20", title: "December", detail: "$10 limit"),
            "report": WidgetValue(text: "Ready at 6:40", title: "Which heat pump suits a 1930s house?", detail: "14 sources", dot: "green"),
            "resume": WidgetValue(title: "Three days in Kyoto"),
            "download": WidgetValue(text: "62%", title: "Bonsai 2 9B", detail: "2.0 of 3.2 GB", fraction: 0.62),
            "pc": WidgetValue(text: "6", suffix: "min", title: "Claude Code", detail: "Your PC", dot: "blue"),
        ]
    }

    /// A chat whose reply is on its way.
    private static func inProgress(_ scene: String) -> Conversation {
        var c = Conversation(title: "Tides", model: model)
        c.messages = [.user("Why are there two high tides a day?")]
        if scene == "writing" || scene == "waiting" || scene == "unfold" {
            c.messages.append(Message(role: .assistant, parts: [.text("""
            The Moon pulls on the near side of the Earth more than on its centre, and on the centre more than on the far side. That stretches the ocean into **two bulges**: one facing the Moon and one facing away.

            As the Earth turns, your coast passes through both, so
            """)], modelLabel: "Qwen4 35B A3B"))
        }
        return c
    }

    /// Adds the sample chats once (a fresh simulator has none).
    @MainActor static func seed(_ store: ConversationStore) -> UUID? {
        if let existing = store.conversations.first(where: { $0.title == threadTitle }) { return existing.id }
        var first: UUID?
        for (i, c) in conversations().enumerated() {
            let id = store.add(c)
            if i == 0 { first = id }
        }
        _ = store.add(pictures())
        return first
    }

    // MARK: pictures

    /// The "Image Studio" chat with four drawn landscapes.
    /// Three people, one of them mid-chat. Returns that one.
    @discardableResult @MainActor private static func companions() -> UUID {
        let store = CompanionStore.shared
        store.all.map(\.id).forEach(store.remove)
        var first = UUID()
        for (i, p) in [("Mara", 29, "Potter", "Lisbon"), ("Theo", 34, "Architect", "Copenhagen"), ("June", 31, "Nurse", "Glasgow")].enumerated() {
            var c = Companion(name: p.0, age: p.1, traits: ["Warm", "Dry"], voice: "en_gb_Maeve", city: p.3, work: p.2)
            c.into = ["Cooking", "Films"]
            if i == 0 {
                first = c.id
                c.memories = [Remembered(text: "Job interview at the design studio", day: "2027-01-08"), Remembered(text: "Allergic to peanuts")]
            }
            store.save(c)
            for n in 0..<(i == 0 ? 3 : 1) { if let d = picture(i + n, .classicTall).pngData() { store.add(face: d, look: c.portrait, to: c.id) } }
        }
        if let chat = store.chat(with: first), let d = picture(2, .classicTall).pngData(), let a = AttachmentStore.save(d, mimeType: "image/png", displayName: "Selfie at work") {
            HubServices.shared.store.update(chat) { c in
                c.messages = [Message(role: .assistant, parts: [.text("Morning. The kiln's finally cooling down.\nHow did you sleep?")]), .user("Badly. Interview is on Friday"),
                              Message(role: .assistant, parts: [.text("The design studio one? You've been ready for weeks.")]), .user("Send me a photo?"),
                              Message(role: .assistant, parts: [.attachment(a), .text("Clay everywhere, as usual.")])]
            }
        }
        return first
    }

    /// Someone halfway through being made.
    @MainActor private static func made() -> UUID {
        companions()
        let id = CompanionStore.shared.draft()
        CompanionStore.shared.update(id) { c in
            CompanionMaking.pick("Woman", for: .kind, in: &c); CompanionMaking.pick("Ines", for: .name, in: &c)
            _ = CompanionMaking.take("34", for: .age, in: &c); c.answered.insert(.look); CompanionMaking.pick("Architect", for: .work, in: &c)
        }
        if let d = picture(4, .classicTall).pngData() { CompanionStore.shared.add(face: d, look: CompanionStore.shared.companion(id)?.portrait ?? Portrait(), to: id) }
        return id
    }

    /// A made-up journal of four months, in memory only. Returns today's entry, or the page it's being written on.
    @discardableResult @MainActor private static func journal(written: Bool = false, after step: JournalStep? = nil) -> UUID {
        let written = written || step != nil
        let c = Calendar.current, noon = c.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()
        let texts = ["Five hours of sleep and it showed. Snapped at Priya in the stand-up, said sorry at lunch. Ran 6 km after work and it helped more than I expected.",
                     "Ana called about Christmas. She’s bringing the dog. I said I’d cook, so now I have to learn how.",
                     "The agent wrote back. Viewing on Thursday at eleven. Second floor, balcony, a bakery downstairs.",
                     "Long day, the release slipped again. Nobody is angry, which is somehow worse.",
                     "Mum’s knee is better. Walked with her to the market and back.",
                     "Quiet. Read half the book, made soup."]
        let topics = [["Work", "Running", "Sleep"], ["Ana"], ["The flat"], ["Work"], ["Mum"], []]
        var all: [JournalEntry] = [], r: UInt64 = 7
        func next(_ n: Int) -> Int { r = r &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return Int((r >> 33) % UInt64(n)) }
        for back in 1..<122 where back < 10 || next(back > 90 ? 4 : 10) > (back > 90 ? 2 : 3) {
            guard let day = c.date(byAdding: .day, value: -back, to: noon) else { continue }
            let i = back <= 6 ? back - 1 : next(6)
            var e = JournalEntry(at: day.addingTimeInterval(Double([10, 10, 10, 9, 11, 10, -4, 10][next(8)]) * 3600), text: String(repeating: texts[i] + (next(3) == 0 ? "\n\n" : " "), count: 1 + next(4)).trimmingCharacters(in: .whitespacesAndNewlines),
                                 mood: [3, 4, 5, 2, 4, 3][i])
            let coffee = next(4), sleep = 7.6 - Double(coffee) * 0.45 + Double(next(9)) / 4 - 1
            e.numbers = [.init("Sleep", (sleep * 2).rounded() / 2, "h"), .init("Coffee", Double(coffee))]
            if i == 0 || next(5) == 0 { e.did = ["Run"] }
            e.topics = topics[i]
            all.append(e)
        }
        let now = Date()
        let known = [Remembered(text: "The flat: second floor, balcony", learned: now), Remembered(text: "Ana comes for Christmas, with the dog", day: "2026-12-25", learned: now.addingTimeInterval(-86_400)),
                     Remembered(text: "Priya runs the stand-up", learned: now.addingTimeInterval(-172_800)), Remembered(text: "Mum’s birthday", day: "01-09", learned: now.addingTimeInterval(-259_200), weight: 3)]
        var today = JournalEntry(at: now, text: "The flat is good. Second floor, a balcony, morning light in the kitchen. 1,450 a month, more than I wanted. They answer by Tuesday. Ana wants to see it before I sign anything. Slept 7.5 hours, one coffee.")
        if written {
            today.mood = 5; today.numbers = [.init("Sleep", 7.5, "h"), .init("Coffee", 1)]; today.topics = ["The flat", "Ana"]
            today.debrief = [.init(question: "What does Ana need to see before you’d sign?", answer: "The kitchen, and how loud the bakery is at five.")]
            all.append(today)
        }
        let store = JournalStore.shared, mind = JournalMind.shared
        store.demo(all, known: known, draft: written ? nil : today)
        var asked = JournalMind.Asked(question: "Do I sleep worse after coffee?", text: "Yes. On days with coffee you sleep about an hour less.")
        asked.groups = JournalAsk.compare("Sleep", by: "Coffee", in: all) ?? []
        asked.series = store.series.first { $0.name == "Sleep" }; asked.isPlanned = true; asked.entries = store.entries.prefix(2).map(\.id); asked.isDone = true
        mind.demo(today.id, question: "What does Ana need to see before you’d sign?",
                  kept: [Remembered(text: "The flat: second floor, balcony", learned: now), Remembered(text: "They answer by Tuesday", day: "2026-12-29", learned: now)], asked: [asked])
        if let step {
            let w = JournalWriting.on(today.id)
            w.sentences = JournalText.sentences(today.text)
            w.step = step
            if step == .about || step == .kept { w.question = mind.questions[today.id]; w.about = mind.abouts[today.id] }
        }
        return today.id
    }

    @MainActor private static func pictures() -> Conversation {
        var c = Conversation(title: Conversation.pictureStudio, toolsEnabled: false)
        let shapes: [PictureShape] = [.square, .classicTall, .phone, scene == "create-wide" ? .screen : .tall]
        for (i, prompt) in ["Moonlit forest", "Desert at noon", "Quiet green lake", "Misty mountains at dawn"].enumerated() {
            guard let data = picture(3 - i, shapes[i]).pngData(), let a = AttachmentStore.save(data, mimeType: "image/png", displayName: "Picture") else { continue }
            c.messages.append(.user(prompt))
            c.messages.append(Message(role: .assistant, parts: [.generatedImage(a)], modelLabel: "Z-Image Turbo · 8 steps · guidance 1.0 · seed 7 · 41 s"))
        }
        c.updatedAt = Date().addingTimeInterval(-9 * 86_400)
        return c
    }

    /// A simple landscape: sky, sun and three ridges.
    @MainActor static func picture(_ n: Int, _ shape: PictureShape = .square) -> UIImage {
        let palettes: [[Int]] = [[0x1F3B63, 0xF0A878, 0x5C7FA8, 0x35516F, 0x14202E], [0x4E8C86, 0xCFE3C4, 0x6FA79C, 0x3F7A74, 0x1E4746],
                                 [0x2D77B8, 0xF6D9A5, 0xE4A95C, 0xC6783A, 0x8A4A24], [0x0A1226, 0x3C5A78, 0x24405A, 0x16293C, 0x070D16]]
        let p = palettes[n % palettes.count].map { UIColor(red: CGFloat($0 >> 16 & 255) / 255, green: CGFloat($0 >> 8 & 255) / 255, blue: CGFloat($0 & 255) / 255, alpha: 1) }
        let size = CGSize(width: shape.size(512).width, height: shape.size(512).height), side = size.height
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let g = CGGradient(colorsSpace: nil, colors: [p[0].cgColor, p[1].cgColor] as CFArray, locations: nil)!
            ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: side * 0.65), options: .drawsAfterEndLocation)
            UIColor(white: 1, alpha: 0.85).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: size.width * 0.6, y: side * 0.3, width: 46, height: 46))
            for r in 0..<3 {
                let path = UIBezierPath()
                path.move(to: CGPoint(x: 0, y: side))
                for x in stride(from: CGFloat(0), through: size.width + 8, by: 8) {
                    let k = Double(x / side)
                    let y = 0.55 + 0.15 * Double(r) + 0.05 * sin(k * 9 + Double(r * 2 + n)) + 0.025 * sin(k * 23 + Double(n * 3 + r))
                    path.addLine(to: CGPoint(x: x, y: side * CGFloat(y)))
                }
                path.addLine(to: CGPoint(x: size.width + 8, y: side))
                p[2 + r].setFill()
                path.fill()
            }
        }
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

    /// The doubted word that's open in the "facts" scene.
    private(set) static var openDoubt: Int?

    /// A cited answer.
    @MainActor static func skyTurn() -> AnswerSession.Turn {
        var t = AnswerSession.Turn(question: "Why is the sky blue?", focus: .web)
        t.sources = [
            AnswerSource(id: 1, title: "Rayleigh scattering", url: "https://en.wikipedia.org/wiki/Rayleigh_scattering", snippet: "", read: true,
                         quote: "The strong wavelength dependence of the scattering means that shorter (blue) wavelengths are scattered more strongly than longer (red) wavelengths."),
            AnswerSource(id: 2, title: "Why Is the Sky Blue?", url: "https://spaceplace.nasa.gov/blue-sky/", snippet: "", read: true,
                         quote: "Blue light is scattered more than the other colors because it travels as shorter, smaller waves."),
            AnswerSource(id: 3, title: "Why is the sky blue?", url: "https://www.britannica.com/story/why-is-the-sky-blue", snippet: "How the colours of sunlight scatter in the air.", read: true),
        ]
        t.answer = """
        Air scatters blue light more than red.

        **Sunlight holds every colour.** Gas molecules in the air scatter its short waves far more than its long ones, so blue reaches you from all over the sky [1].

        **It isn’t violet** because sunlight has less of it, and our eyes pick up blue more easily [2].

        **Sunsets turn red** because the light crosses more air, and most of the blue is gone before it gets to you [3].
        """
        t.related = ["Why are sunsets red?", "What colour is the sky on Mars?", "Why are clouds white?"]
        t.phase = .done
        t.model = "Qwen4 35B A3B"
        return t
    }

    /// Many sources, all cited in a narrow table column.
    @MainActor static func dutiesTurn() -> AnswerSession.Turn {
        var t = AnswerSession.Turn(question: "What does a harbour pilot do?", focus: .web)
        let pages = [("Maritime pilot", "en.wikipedia.org"), ("What Does a Harbour Pilot Do? Duties, Pay and How to Start", "marineinsight.com"),
                     ("Pilotage", "amsa.gov.au"), ("Becoming a Marine Pilot", "ampi.org.au"), ("Port Procedures Guide", "portauthoritynsw.com.au"),
                     ("The Pilots Who Guide the Biggest Ships Into Port", "bbc.com"), ("Pilot Ladder Safety", "imo.org"), ("Harbour Pilots at Work", "youtube.com")]
        t.sources = pages.enumerated().map { AnswerSource(id: $0.offset + 1, title: $0.element.0, url: "https://\($0.element.1)/", snippet: "", read: true) }
        t.answer = """
        A harbour pilot guides ships safely in and out of port.

        | Duty | What it involves |
        |---|---|
        | Boarding | Climbing a ladder from a small boat, often at sea and at night [1][2][3][4][5][6][7][8] |
        | Steering advice | Telling the captain the course, speed and tug orders [1][3] |
        | Berthing | Bringing the ship alongside with tugs, wind and tide in mind [2][5][6] |
        """
        t.related = ["How do you become a harbour pilot?", "How much do harbour pilots earn?"]
        t.phase = .done
        t.model = "Qwen4 35B A3B"
        return t
    }

    /// A few questions about one thing: a table with a doubted number, bars, short answers.
    @MainActor static func bridgeTurns() -> [AnswerSession.Turn] {
        func turn(_ q: String, _ a: String, doubts: [Doubt] = [], related: [String] = []) -> AnswerSession.Turn {
            var t = AnswerSession.Turn(question: q, focus: .web)
            t.answer = a; t.doubts = doubts; t.related = related; t.phase = .done; t.model = "Qwen4 35B A3B"
            return t
        }
        return [
            turn("When did the Sydney Harbour Bridge open?", """
            19 March 1932.

            It took eight years to build, and sixteen workers died.

            | | |
            |---|---|
            | Length | 1,149 m |
            | Height | 134 m |
            | Steel | 52,800 tonnes |
            """, doubts: [Doubt(text: "sixteen", occurrence: 0, confidence: 0.4, nearly: ["fourteen", "eighteen"], sentence: "It took eight years to build, and sixteen workers died."),
                          Doubt(text: "52,800", occurrence: 0, confidence: 0.4, nearly: ["38,000", "53,000"], sentence: "Steel 52,800 tonnes")]),
            turn("How does it compare to other big bridges?", """
            It’s long, but far from the longest.

            | Bridge | Main span |
            |---|---|
            | 1915 Çanakkale | 2,023 m |
            | Akashi Kaikyō | 1,991 m |
            | Golden Gate | 1,280 m |
            | Sydney Harbour | 503 m |
            """),
            turn("How much did it cost?", "About £10 million.\n\nThat was more than twice the first quote. The loans were paid off in 1988."),
            turn("Who designed the Sydney one?", "John Bradfield led it.\n\nHe oversaw the design and the build. Ralph Freeman did the detailed design for the contractor, Dorman Long."),
            turn("Can you climb it?", "Yes, with a guide.\n\nBridgeClimb has run tours over the arch since 1998. You wear a harness clipped to the bridge the whole way.",
                 related: ["Why is it called the Coathanger?", "How often is it repainted?"]),
        ]
    }
}
