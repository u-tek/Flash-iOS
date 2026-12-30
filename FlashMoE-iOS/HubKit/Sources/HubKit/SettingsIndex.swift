/*
 * SettingsIndex.swift — every setting there is: its name, the page it's on, what kind of
 * control it has and the words people would type for it. Settings' search looks things up
 * here, so "dark mode", "wifi only" or "stop asking before it clicks" lead somewhere.
 *
 * Plain data and matching, nothing that draws. A new setting gets a line in `all`. What
 * only the app knows (the tools it has, your accounts and models) is added to the list by
 * the app before it searches.
 */

import Foundation

public struct SettingEntry: Identifiable, Equatable, Sendable {
    /// Where a setting is. Some aren't in Settings but where they're used.
    public enum Page: String, CaseIterable, Sendable {
        case profiles, look
        case models, answers, voice
        case computers, tools
        case shield, memory, sent
        case chats, notifications, books, updates, developer
        /// behind Models
        case every, accounts, spending
        case tonight, create, journal, companions

        /// Pages that are gone, and where what was on them is now.
        public static let you = memory, connections = computers, app = look, files = books

        public var name: String {
            switch self {
            case .answers: "How it answers"
            case .shield: "Hide personal details"
            case .sent: "What was sent"
            case .books: "Offline books"
            case .every: "All models"
            case .tonight: "Routines"
            default: rawValue.capitalized
            }
        }
    }

    public enum Control: Equatable, Sendable {
        /// a switch saved under a key; `standard` is what it is until it's been touched
        case saved(_ key: String, _ standard: Bool)
        /// a switch the app looks up by the entry's id
        case looked
        case pick
        case field
        /// opens a page
        case page
        /// does something
        case action

        /// It can be flipped right in the results.
        public var flips: Bool {
            switch self {
            case .saved, .looked: true
            default: false
            }
        }
    }

    public var id: String
    public var name: String
    public var page: Page
    public var control: Control
    /// what else people call it
    public var words: String

    public init(id: String, name: String, page: Page, control: Control, words: String) {
        self.id = id; self.name = name; self.page = page; self.control = control; self.words = words
    }
}

public enum SettingsIndex {
    // MARK: searching

    /// The settings that fit what was typed, best first: every word has to fit somewhere, or,
    /// when nothing has them all, most of them. "How do I turn off the …" doesn't count.
    public static func find(_ text: String, in list: [SettingEntry] = all, limit: Int = 8) -> [SettingEntry] {
        let typed = split(text)
        guard !typed.isEmpty else { return [] }
        let meant = typed.filter { !filler.contains($0) }
        let query = meant.isEmpty ? typed : meant
        let whole = typed.joined(separator: " "), core = query.joined(separator: " ")
        var found: [(entry: SettingEntry, missing: Int, score: Int, at: Int)] = []
        for (at, e) in list.enumerated() {
            let name = split(e.name), words = split(e.words), page = split(e.page.name)
            var score = 0, missing = 0
            for q in query {
                let best = max(name.map { fit(q, $0) * 3 }.max() ?? 0, words.enumerated().map { near(fit(q, $0.element) * 2, $0.offset) }.max() ?? 0, page.map { fit(q, $0) }.max() ?? 0)
                if best == 0 { missing += 1 }
                score += best
            }
            guard missing * 2 < query.count else { continue }
            let title = name.joined(separator: " ")
            if title == whole || title == core { score += 100 } else if title.hasPrefix(core) { score += 30 }
            // two words that belong together ("dark mode") count for more than two that are just both there
            if query.count > 1, words.joined(separator: " ").contains(core) { score += 10 }
            // "turn off …": something that can be turned off
            if typed.contains(where: switching.contains), e.control.flips { score += 4 }
            found.append((e, missing, score, at))
        }
        let fewest = found.map(\.missing).min() ?? 0
        return found.filter { $0.missing == fewest }
            .sorted { ($1.score, $0.at) < ($0.score, $1.at) }
            .prefix(limit).map(\.entry)
    }

    /// The words of a text as the search sees them.
    public static func words(_ s: String) -> [String] { split(s) }

    /// Lowercase words without accents or marks: "Wi-Fi’s" is wi, fis.
    static func split(_ s: String) -> [String] {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .replacingOccurrences(of: "’", with: "").replacingOccurrences(of: "'", with: "")
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// How well a typed word fits one of ours: the same, its beginning, another form of it
    /// (asking, ask), or a slip of the finger; 0 when it doesn't.
    static func fit(_ typed: String, _ word: String) -> Int {
        if typed == word { return 5 }
        if word.hasPrefix(typed) { return typed.count > 1 ? 4 : 1 }
        let shared = zip(typed, word).prefix { $0 == $1 }.count
        if shared >= 3, shared >= word.count - 3, shared >= typed.count - 3, shared * 2 > max(typed.count, word.count) { return 3 }
        if typed.count >= 4, typed.first == word.first, abs(typed.count - word.count) <= 2,
           slips(typed, word) <= (typed.count >= 7 ? 2 : 1) { return 2 }
        return 0
    }

    /// The first few words of a setting are the ones most people would use.
    private static func near(_ score: Int, _ at: Int) -> Int { score > 0 && at < 3 ? score + 1 : score }

    /// Letters missing, extra, wrong or swapped between two words.
    static func slips(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var before: [Int] = [], last = Array(0...b.count)
        for i in 1...max(1, a.count) where i <= a.count {
            var row = [i] + Array(repeating: 0, count: b.count)
            for j in 1...max(1, b.count) where j <= b.count {
                row[j] = min(last[j] + 1, row[j - 1] + 1, last[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { row[j] = min(row[j], before[j - 2] + 1) }
            }
            before = last; last = row
        }
        return last[b.count]
    }

    private static let switching: Set<String> = ["turn", "switch", "disable", "enable", "stop", "off"]
    private static let filler: Set<String> = [
        "a", "an", "the", "my", "to", "of", "for", "in", "on", "off", "at", "is", "it", "its", "i", "me", "be", "how", "do", "does", "dont", "can", "cant", "could",
        "turn", "set", "change", "make", "stop", "disable", "enable", "please", "want", "where", "what", "with", "and", "or", "setting", "settings", "option", "options",
        "so", "have", "did", "are", "was", "that", "this", "you", "your", "should", "would", "get", "app", "from",
    ]

    // MARK: the settings

    private static func s(_ id: String, _ name: String, _ page: SettingEntry.Page, _ control: SettingEntry.Control, _ words: String) -> SettingEntry {
        SettingEntry(id: id, name: name, page: page, control: control, words: words)
    }

    public static let all: [SettingEntry] = [
        // Profiles
        s("app.profiles", "Profiles", .profiles, .page,
          "customize customise change the app theme skin version personal design layout home redesign make your own"),
        // Look
        s("look.scheme", "Light or dark", .look, .pick,
          "dark mode night light mode theme appearance white black automatic day background"),
        s("look.colour", "Colour", .look, .pick,
          "glow color app icon light teal blue gold accent theme"),
        s("look.glow", "Coloured glow", .look, .looked,
          "light behind color animation turn off lights"),
        s("look.size", "Text size", .look, .pick,
          "bigger larger smaller letters font size zoom read hard to see"),
        s("look.font", "Font", .look, .pick,
          "typeface rounded mono letters"),
        s("look.messages", "Your messages", .look, .pick,
          "bubble title outline plain chat style"),
        s("look.compact", "Compact spacing", .look, .looked,
          "dense tight space messages closer"),
        s("look.reset", "Back to the standard look", .look, .action,
          "reset appearance undo restore default"),
        // Models
        s("model.default", "Model for new chats", .models, .pick,
          "main ai which use switch change new chats qwen claude gpt gemini default"),
        s("model.auto", "Pick the model automatically", .models, .looked,
          "auto choose let the app model router smallest best which"),
        s("model.autoCloud", "Cloud models too", .models, .saved("hub.autoCloud", false),
          "auto automatic cloud account paid private may use"),
        s("model.thinking", "Thinking", .models, .pick,
          "reasoning effort think longer less smarter deeper slow quick fast answers"),
        s("model.exam", "Test a new model", .models, .page,
          "your exam examine test try blind judge own questions against favourite favorite score wins"),
        s("model.memory", "Use more than 6 GB of memory", .models, .saved("hub.moreMemory", false),
          "game mode memory ram limit 8 gb bigger larger let models"),
        s("model.cellular", "Download over cellular", .models, .saved("allowCellularDownload", false),
          "mobile data 4g 5g wifi wi-fi only downloads network"),
        // The list of models
        s("model.context", "Context window", .every, .pick,
          "size tokens long chats remember forgets chat too long full kv"),
        s("model.phone", "Models on this iPhone", .every, .page,
          "download delete remove local offline on-device gguf mlx storage space free up manage phone"),
        s("model.find", "Find a model", .every, .page,
          "hugging face download new get more search browse recommended best fastest smartest smallest compare rank which model is"),
        s("model.apple", "Apple Intelligence", .every, .page,
          "foundation on-device small model status siri"),
        // Accounts
        s("model.token", "Hugging Face token", .accounts, .page,
          "access key gated private"),
        s("account.add", "Add an account", .accounts, .page,
          "api key provider openai anthropic claude chatgpt gemini google openrouter groq cloud sign in log in login connect plan plus pro grok xai deepseek mistral kimi server lm studio ollama base url"),
        s("account.edit", "Accounts", .accounts, .page,
          "api key replace provider remove hide show in picker reload model list base url image model favourite star cloud"),
        s("connect.github", "GitHub", .accounts, .page,
          "token code repo repository pull request personal access"),
        // Spending
        s("spend", "Spending", .spending, .page,
          "cost money bill usage price dollars how much spent paid"),
        s("spend.budget", "Monthly budget", .spending, .field,
          "limit cap spending money max cost"),
        s("spend.prices", "Model prices", .spending, .page,
          "cost per token update openrouter price"),
        s("spend.clear", "Clear spending history", .spending, .action,
          "reset delete cost"),
        // How it answers
        s("answers.instructions", "System prompt", .answers, .field,
          "custom instructions saved prompts replace about me personality tone always every chat how to answer style rules"),
        s("answers.doubt", "Mark unsure words", .answers, .saved("hub.showDoubt", true),
          "not sure doubt confidence dotted line underline hallucination made up wrong uncertain"),
        s("answers.words", "Tap a word to change it", .answers, .saved("hub.tapWords", true),
          "other words nearly wrote alternatives likely token probability another way versions of a reply"),
        s("answers.touch", "Interactive answers", .answers, .saved("hub.touchCards", true),
          "touch answers you can sliders chart timer checklist calculator widget in reply"),
        s("answers.ahead", "Start while I type", .answers, .looked,
          "work ahead reading answer follow-ups early faster prefetch battery ready"),
        s("style", "Write like me", .answers, .page,
          "my style your model learn how i write tone sounds personal train your way"),
        s(AfterDark.setting, "After dark", .answers, .looked,
          "adult flirty flirting spicy sexy explicit romance mature reserved mood 18"),
        // Voice
        s("voice", "Voice", .voice, .page,
          "speak speaker read aloud talk talking sound accent phonon zonos lively realistic real human natural emotion siri tts sample"),
        s("voice.dictation", "Dictation", .voice, .page,
          "speech to text microphone mic parakeet transcribe type by talking"),
        s("voice.speakers", "Speakers in recordings", .voice, .page,
          "who said what names people meeting tell apart diarization"),
        s("app.itself", "Control the app by asking", .voice, .saved("hub.app.itself", true),
          "say do what i voice commands runs itself talking open change"),
        s("app.touch", "Hold two fingers and speak", .voice, .saved("hub.app.touch", true),
          "touch point at hold change this what is this ask about gesture say something"),
        s("app.own", "My commands", .voice, .page,
          "watch this show it once macro routine shortcut phrase record repeat own"),
        // Computers
        s("model.pc", "Use my PC", .computers, .looked,
          "computer desktop windows gpu faster remote link"),
        s("model.pc.new", "Use the PC for new chats", .computers, .looked,
          "computer default desktop"),
        s("model.pc.off", "When the PC is off", .computers, .pick,
          "computer fallback instead stand in unavailable asleep"),
        s("model.pc.screen", "PC screen", .computers, .page,
          "computer see steer control remote desktop mouse keyboard monitor display windows"),
        s("model.pc.asks", "Calendar for Claude Code", .computers, .page,
          "always allow ask first computer pc program reads mcp stop"),
        s("model.pc.pair", "Pair a PC", .computers, .action,
          "computer app connect unpair exe download link qr windows"),
        s("connect.computers", "Computers", .computers, .page,
          "ssh server mac linux windows pc terminal remote add computer password connections"),
        s("connect.key", "This iPhone’s key", .computers, .action,
          "ssh key copy let this iphone in public key command"),
        s("connect.agents", "Coding agents", .computers, .page,
          "claude code codex gemini cli aider programming tasks repo"),
        s("app.changes", "Changes to the app", .computers, .page,
          "wish claude code feature next testflight build ask for a change"),
        // Tools
        s("tools.on", "Use tools", .tools, .saved("hub.localTools", true),
          "agent abilities actions on-device functions"),
        s("tools.each", "Single tools", .tools, .page,
          "calendar reminders weather maps contacts python code files widgets scan translate alarms email messages javascript"),
        s("tools.search", "Search the web with", .tools, .pick,
          "web search engine duckduckgo brave tavily key google internet"),
        s("tools.ask.browser", "Ask before it clicks or types", .tools, .saved("hub.browserAsk", true),
          "browser permission confirm approve allow asking website"),
        s("tools.ask.shortcuts", "Ask before running a shortcut", .tools, .saved("hub.shortcutsAsk", true),
          "permission confirm approve allow asking"),
        s("tools.ask.computer", "Ask before each command", .tools, .saved("hub.sshAsk", true),
          "permission confirm approve allow asking computer terminal ssh"),
        s("tools.shortcuts.any", "Allow any shortcut by name", .tools, .saved("hub.shortcutsAny", false),
          "automation all"),
        s("tools.python", "Python packages", .tools, .page,
          "pip pypi install library module code"),
        s("connect.mcp", "MCP servers", .tools, .page,
          "plugins extensions connector tools server token add"),
        s("connect.shortcuts", "My shortcuts", .tools, .page,
          "automation siri apple lights home music"),
        s("connect.pictures", "Picture servers", .tools, .page,
          "comfyui automatic1111 image server computer draw stable diffusion"),
        // Hide personal details
        s("privacy", "Hide personal details", .shield, .saved("hub.shield.on", false),
          "privacy shield names email phone number card redact private secret cloud data"),
        s("privacy.kinds", "What is hidden", .shield, .page,
          "names addresses numbers email phone card personal private shield hides"),
        // Memory
        s("memory", "Memory", .memory, .saved("hub.memoryEnabled", true),
          "remember remembers forget facts about me knows learned things"),
        s("skills", "Skills", .memory, .page,
          "teach taught learn how to do steps instructions procedure"),
        s("loose", "To do", .memory, .page,
          "loose ends promises promised said id todo list owe"),
        s("loose.find", "Find things to do in chats", .memory, .saved("hub.loose.find", true),
          "loose ends promises promised said would recordings"),
        s("photos.search", "Search my photos", .memory, .page,
          "photo search read screenshots index words in pictures ocr find"),
        s("photos.screens", "Screenshots only", .memory, .saved("hub.photos.screenshotsOnly", false),
          "photo search index"),
        // What was sent
        s("privacy.outbox", "What was sent", .sent, .page,
          "outbox sent log left the phone history cloud data privacy requests word for word"),
        // Chats
        s("answers.names", "Name chats automatically", .chats, .saved("hub.autoTitles", true),
          "title titles rename automatic"),
        s("app.import", "Import chats", .chats, .page,
          "chatgpt claude export history bring move transfer"),
        s("app.delete", "Delete all chats", .chats, .action,
          "clear erase wipe remove history everything"),
        // Notifications
        s("loose.tell", "Daily to-do", .notifications, .looked,
          "one loose end a day notification time promise nudge reminder"),
        s("app.lock", "Lock Screen status", .notifications, .saved("hub.liveActivity", true),
          "live activity dynamic island progress notification"),
        s("quiz.remind", "Quiz reminder", .notifications, .looked,
          "notification daily questions practice learn study spaced repetition go over"),
        // Offline books
        s("files.library", "Offline books", .books, .page,
          "wikipedia kiwix zim offline library survival kit without internet maps medical"),
        // Updates
        s("app.updates", "Updates", .updates, .page,
          "version new build install testflight sideload latest update"),
        // Routines
        s("tonight.routines", "Routines", .tonight, .page,
          "schedule every day daily repeat automatic morning brief watch timer"),
        s("tonight.jobs", "Tonight", .tonight, .page,
          "overnight night sleep while i sleep charging research read"),
        // Create
        s("create.model", "Make pictures with", .create, .pick,
          "image model source generator playground z-image draw"),
        s("create.models", "Picture models", .create, .page,
          "image download lora loras style"),
        s("create.options", "Picture options", .create, .page,
          "steps guidance seed size shape negative prompt quality count"),
        s("create.forming", "Show the picture forming", .create, .saved("studio.previews", true),
          "preview image steps progress"),
        s("create.comfy", "ComfyUI", .create, .page,
          "workflow nodes graph image"),
        // Journal
        s("journal.asks", "Journal reminder", .journal, .looked,
          "asks at notification remind time evening diary write every day"),
        s("journal.lock", "Lock the journal", .journal, .looked,
          "face id passcode private diary"),
        s("journal.companions", "Companions can read the journal", .journal, .looked,
          "diary share mara private"),
        s("journal.health", "Sleep and steps", .journal, .looked,
          "health app healthkit slept walked watch hours"),
        s("journal.model", "Journal model", .journal, .pick,
          "which ai diary reads"),
        s("journal.export", "Export the journal", .journal, .action,
          "save backup diary download share"),
        // Companions
        s("companions", "Companions’ settings", .companions, .page,
          "personality photos voice portrait skills writes first messages me how often prompts"),
        // Developer
        s("dev.logs", "Logs", .developer, .page,
          "crash error problem report bug debug copy log something wrong diagnostics slow performance heat memory ram battery"),
        s("dev.io", "Split reads", .developer, .pick,
          "expert i/o fanout read chunks pread flash moe split storage"),
        s("dev.clear", "Clear errors", .developer, .action,
          "reset diagnostics"),
    ]
}
