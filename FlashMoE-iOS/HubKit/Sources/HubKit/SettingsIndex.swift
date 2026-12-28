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
        case models, accounts, spending, answers, you, voice, tools, connections, app, files
        case tonight, create, journal, companions, developer

        public var name: String {
            switch self {
            case .models: "Models"
            case .accounts: "Accounts"
            case .spending: "Spending"
            case .answers: "Answers"
            case .you: "About you"
            case .voice: "Voice"
            case .tools: "Tools"
            case .connections: "Connections"
            case .app: "App"
            case .files: "Files"
            case .tonight: "Tonight"
            case .create: "Create"
            case .journal: "Journal"
            case .companions: "Companions"
            case .developer: "Developer"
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
        // Models
        s("model.default", "Default model", .models, .pick,
          "main ai which use switch change new chats qwen claude gpt gemini"),
        s("model.auto", "Let the app pick", .models, .looked,
          "auto automatic choose model router smallest best which"),
        s("model.autoCloud", "Auto may use cloud models", .models, .saved("hub.autoCloud", false),
          "auto automatic cloud account paid private"),
        s("model.thinking", "Thinking", .models, .pick,
          "reasoning effort think longer less smarter deeper slow quick fast answers"),
        s("model.context", "Context window", .models, .pick,
          "size tokens long chats remember forgets chat too long full kv"),
        s("model.phone", "Models on this phone", .models, .page,
          "download delete remove local offline on-device gguf mlx storage space free up manage"),
        s("model.find", "Find a model", .models, .page,
          "hugging face download new get more search browse recommended best fastest smartest smallest compare rank which model is"),
        s("model.exam", "Your exam", .models, .page,
          "test examine try blind judge own questions against favourite favorite score wins"),
        s("model.memory", "Let models use more than 6 GB", .models, .saved("hub.moreMemory", false),
          "game mode memory ram limit 8 gb bigger larger"),
        s("model.cellular", "Download over cellular", .models, .saved("allowCellularDownload", false),
          "mobile data 4g 5g wifi wi-fi only downloads network"),
        s("model.apple", "Apple Intelligence", .models, .page,
          "foundation on-device small model status siri"),
        s("model.pc", "Use my PC", .models, .looked,
          "computer desktop windows gpu faster remote link"),
        s("model.pc.new", "Use the PC for new chats", .models, .looked,
          "computer default desktop"),
        s("model.pc.off", "When the PC is off", .models, .pick,
          "computer fallback instead stand in unavailable asleep"),
        s("model.pc.screen", "PC screen", .models, .page,
          "computer see steer control remote desktop mouse keyboard monitor display windows"),
        s("model.pc.asks", "Calendar for Claude Code", .models, .page,
          "always allow ask first computer pc program reads mcp stop"),
        s("model.pc.pair", "Pair a PC", .models, .action,
          "computer app connect unpair exe download link qr windows"),
        s("model.token", "Hugging Face token", .models, .page,
          "private gated access key"),
        s("account.add", "Add an account", .accounts, .page,
          "api key provider openai anthropic claude chatgpt gemini google openrouter groq cloud sign in log in login connect plan plus pro grok xai deepseek mistral kimi server lm studio ollama base url"),
        s("account.edit", "Accounts", .accounts, .page,
          "api key replace provider remove hide show in picker reload model list base url image model favourite star cloud"),
        // Spending
        s("spend", "Spending", .spending, .page,
          "cost money bill usage price dollars how much spent paid"),
        s("spend.budget", "Monthly budget", .spending, .field,
          "limit cap spending money max cost"),
        s("spend.prices", "Model prices", .spending, .page,
          "cost per token update openrouter price"),
        s("spend.clear", "Clear spending history", .spending, .action,
          "reset delete cost"),
        // Answers
        s("answers.instructions", "System prompt", .answers, .field,
          "custom instructions saved prompts replace about me personality tone always every chat how to answer style rules"),
        s("answers.doubt", "Mark unsure words", .answers, .saved("hub.showDoubt", true),
          "not sure doubt confidence dotted line underline hallucination made up wrong uncertain"),
        s("answers.words", "Tap a word to change it", .answers, .saved("hub.tapWords", true),
          "other words nearly wrote alternatives likely token probability another way versions of a reply"),
        s("answers.touch", "Answers you can touch", .answers, .saved("hub.touchCards", true),
          "interactive sliders chart timer checklist calculator widget in reply"),
        s("answers.ahead", "Work ahead", .answers, .looked,
          "start reading while i type answer follow-ups early faster prefetch battery ready"),
        s("answers.names", "Name chats", .answers, .saved("hub.autoTitles", true),
          "title titles rename automatic automatically"),
        // About you
        s("style", "Write like me", .you, .page,
          "my style your model learn how i write tone sounds personal train"),
        // Voice
        s("voice", "Voice", .voice, .page,
          "speak speaker read aloud talk talking sound accent phonon zonos kokoro lively realistic real human natural emotion siri tts sample"),
        s("voice.dictation", "Dictation", .voice, .page,
          "speech to text microphone mic parakeet transcribe type by talking"),
        s("voice.speakers", "Speakers in recordings", .voice, .page,
          "who said what names people meeting tell apart diarization"),
        // Tools
        s("tools.on", "Use tools", .tools, .saved("hub.localTools", true),
          "agent abilities actions on-device functions"),
        s("tools.each", "Single tools", .tools, .page,
          "calendar reminders weather maps contacts python code files widgets scan translate alarms email messages javascript"),
        s("tools.search", "Search with", .tools, .pick,
          "web search engine duckduckgo brave tavily key google internet"),
        s("tools.paid", "Paid web search", .tools, .saved("hub.nativeSearch", false),
          "native provider search cost openai anthropic internet"),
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
        // About you
        s("memory", "Memory", .you, .saved("hub.memoryEnabled", true),
          "remember remembers forget facts about me knows learned"),
        s("skills", "Skills", .you, .page,
          "teach taught learn how to do steps instructions procedure"),
        s("loose", "Loose ends", .you, .page,
          "promises promised said id do todo list owe"),
        s("loose.find", "Find loose ends", .you, .saved("hub.loose.find", true),
          "promises promised said would do chats recordings"),
        s("loose.tell", "One loose end a day", .you, .looked,
          "notification daily time promise nudge"),
        s("photos.search", "Photo search", .you, .page,
          "read my photos screenshots index words in pictures ocr find"),
        s("photos.screens", "Screenshots only", .you, .saved("hub.photos.screenshotsOnly", false),
          "photo search index"),
        s("privacy", "Privacy shield", .you, .saved("hub.shield.on", false),
          "hide personal details names email phone number card redact private secret cloud data"),
        s("privacy.kinds", "What the shield hides", .you, .page,
          "names addresses numbers email phone card personal private"),
        s("privacy.outbox", "Outbox", .you, .page,
          "sent log left the phone history what was sent cloud data privacy requests word for word"),
        // Connections
        s("connect.computers", "Computers", .connections, .page,
          "ssh server mac linux windows pc terminal remote add computer password"),
        s("connect.key", "This iPhone’s key", .connections, .action,
          "ssh key copy let this iphone in public key command"),
        s("connect.agents", "Coding agents", .connections, .page,
          "claude code codex gemini cli aider programming tasks repo"),
        s("connect.mcp", "MCP servers", .connections, .page,
          "plugins extensions connector tools server token add"),
        s("connect.github", "GitHub", .connections, .field,
          "token code repo repository pull request personal access"),
        s("connect.shortcuts", "Shortcuts", .connections, .page,
          "automation siri apple lights home music"),
        s("connect.pictures", "Picture servers", .connections, .page,
          "comfyui automatic1111 image server computer draw stable diffusion"),
        // App
        s("look.scheme", "Light or dark", .app, .pick,
          "dark mode night light mode theme appearance white black automatic day background"),
        // under Light or dark, which is what "dark" is typed for
        s(AfterDark.setting, "After dark", .answers, .looked,
          "adult flirty flirting spicy sexy explicit romance mature reserved mood 18"),
        s("look.colour", "Colour", .app, .pick,
          "glow color app icon light teal blue gold accent theme"),
        s("look.glow", "Coloured glow", .app, .looked,
          "light behind color animation turn off lights"),
        s("look.size", "Text size", .app, .pick,
          "bigger larger smaller letters font size zoom read hard to see"),
        s("look.font", "Font", .app, .pick,
          "typeface rounded mono letters"),
        s("look.messages", "Your messages", .app, .pick,
          "bubble title outline plain chat style"),
        s("look.compact", "Compact spacing", .app, .looked,
          "dense tight space messages closer"),
        s("look.reset", "Back to the default look", .app, .action,
          "reset appearance undo restore"),
        s("look.opening", "Play the opening", .app, .action,
          "intro first launch welcome animation onboarding"),
        s("app.profiles", "Profiles", .app, .page,
          "customize customise change the app theme skin version personal design layout home redesign make your own"),
        s("app.changes", "Changes to the app", .app, .page,
          "wish claude code feature next testflight build ask for a change"),
        s("app.itself", "Do what I say", .app, .saved("hub.app.itself", true),
          "runs itself voice commands control app by talking say open change"),
        s("app.touch", "Hold two fingers to say something", .app, .saved("hub.app.touch", true),
          "touch and say point at hold change this what is this ask about gesture"),
        s("app.own", "My commands", .app, .page,
          "watch this show it once macro routine shortcut phrase record repeat own"),
        s("app.lock", "Lock Screen status", .app, .saved("hub.liveActivity", true),
          "live activity dynamic island progress notification"),
        s("quiz.remind", "Quiz reminder", .app, .looked,
          "notification daily questions practice learn study spaced repetition go over"),
        s("app.import", "Import chats", .app, .page,
          "chatgpt claude export history bring move transfer"),
        s("app.delete", "Delete all chats", .app, .action,
          "clear erase wipe remove history everything"),
        s("app.updates", "Updates", .app, .page,
          "version new build install testflight sideload latest update"),
        // Files
        s("files.library", "Offline library", .files, .page,
          "wikipedia kiwix zim books survival kit without internet maps medical"),
        // Tonight
        s("tonight.routines", "Routines", .tonight, .page,
          "schedule every day daily repeat automatic morning brief watch timer"),
        s("tonight.jobs", "Tonight", .tonight, .page,
          "overnight night sleep while i sleep charging research read"),
        // Create
        s("create.model", "Make pictures with", .create, .pick,
          "image model source generator playground z-image draw"),
        s("create.models", "Picture models", .create, .page,
          "image download stable diffusion lora loras style"),
        s("create.options", "Picture options", .create, .page,
          "steps sampler guidance seed size shape negative prompt quality count"),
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
        s("dev.speed", "Speed test", .developer, .page,
          "benchmark diagnostics tokens per second tok/s slow performance how fast heat memory battery"),
        s("dev.details", "Measurements", .developer, .page,
          "memory ram footprint address space entitlements signature storage heat diagnostics"),
        s("dev.logs", "Logs", .developer, .page,
          "crash error problem report bug debug copy log something wrong"),
        s("dev.io", "Expert I/O fanout", .developer, .pick,
          "read chunks pread flash moe split storage"),
        s("dev.template", "Chat template", .developer, .saved("chatTemplateEnabled", true),
          "raw prompt format"),
        s("dev.clear", "Clear test history", .developer, .action,
          "benchmark errors reset diagnostics"),
    ]
}
