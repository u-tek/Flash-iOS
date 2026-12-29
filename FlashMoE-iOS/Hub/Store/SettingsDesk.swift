/*
 * SettingsDesk.swift — what Settings shows and where a setting is. The list of settings is
 * SettingsIndex (HubKit); this adds the ones only the app knows (its tools, your models and
 * accounts), reads and flips the switches, and takes you to a setting: its page opens, it
 * scrolls into view and lights up for a moment.
 */

import Foundation
import Observation
import HubKit

@MainActor
@Observable
final class SettingsDesk {
    static let shared = SettingsDesk()

    /// What's typed in Settings' search.
    var query = ""
    /// The rows that are unfolded, by their setting.
    var open: Set<String> = []
    /// The setting that was looked for, while its page shows where it is.
    private(set) var target: String?
    /// Goes up when a switch is flipped, for those that are only a saved value.
    private var flips = 0
    @ObservationIgnored private var looking: Task<Void, Never>?

    // MARK: what there is

    private static let known = Dictionary(uniqueKeysWithValues: SettingsIndex.all.map { ($0.id, $0) })
    /// A setting's name, the same on its page as in the search.
    static func name(_ id: String) -> String { known[id]?.name ?? id }

    /// Everything the search knows.
    var entries: [SettingEntry] {
        let s = HubServices.shared
        let tools = s.tools.entries.map { t in
            SettingEntry(id: "tool.\(t.id)", name: t.title.replacingOccurrences(of: ": ", with: ", "), page: t.group == nil ? .tools : .connections, control: .looked, words: "tool \(t.detail)")
        }
        let models = s.providers.localModels.map { SettingEntry(id: "local.\($0.key)", name: ModelTitle.short($0.name), page: .models, control: .page, words: "model \($0.name) delete context") }
        let accounts = s.providers.cloudProviders.map { SettingEntry(id: "account.\($0.id.uuidString)", name: $0.name, page: .accounts, control: .page, words: "account api key provider") }
        return SettingsIndex.all.filter { isThere($0.id) } + models + accounts + tools
    }

    private func isThere(_ id: String) -> Bool {
        switch id {
        case "model.pc", "model.pc.new", "model.pc.off", "model.pc.screen", "app.changes": PCLink.shared.pc != nil
        case "model.pc.asks": !PCHelp.shared.always.isEmpty
        case "model.memory": MemoryRoom.canGrow
        case "voice.dictation": SpeechModel.knowsLanguage
        case "journal.health": HealthDays.isThere
        default: true
        }
    }

    var results: [SettingEntry] { SettingsIndex.find(query, in: entries, limit: 12) }

    // MARK: the switches

    func isOn(_ e: SettingEntry) -> Bool {
        if case .saved(let key, let standard) = e.control {
            _ = flips
            return UserDefaults.standard.object(forKey: key) as? Bool ?? standard
        }
        return isOn(e.id)
    }

    func isOn(_ id: String) -> Bool {
        if let e = Self.known[id], case .saved = e.control { return isOn(e) }
        _ = flips
        if id.hasPrefix("tool.") { return HubServices.shared.tools.isEnabled(String(id.dropFirst(5))) }
        switch id {
        case "model.pc": return PCLink.shared.use
        case "model.auto": return AutoPick.shared.isOn
        case "model.pc.new": return PCLink.shared.forNewChats
        case "answers.ahead": return WorkAhead.readsWhileTyping || WorkAhead.answersFollowUps
        case "look.glow": return Appearance.shared.glows
        case "look.compact": return Appearance.shared.compact
        case QuizStore.remindKey: return QuizStore.shared.reminds
        case "journal.asks": return JournalStore.shared.settings.asksAt != nil
        case "journal.lock": return JournalStore.shared.settings.locked
        case "journal.companions": return JournalStore.shared.settings.companions
        case "journal.health": return JournalStore.shared.settings.health
        case "loose.tell": return LooseEndDesk.shared.tellsAt != nil
        case AfterDark.setting: return DarkDesk.shared.isOn
        default: return false
        }
    }

    func set(_ id: String, _ on: Bool) {
        AppDesk.shared.noticed(.flip(id, on))
        defer { flips += 1 }
        let saved = UserDefaults.standard
        if let e = Self.known[id], case .saved(let key, _) = e.control {
            saved.set(on, forKey: key)
            if id == "model.memory" {
                DeviceProfile.read()
                ModelShelf.shared.refresh(HubServices.shared.providers)
            }
            if id == "photos.screens" { Task { await PhotoIndexer.shared.refreshCounts() } }
            return
        }
        if id.hasPrefix("tool.") { HubServices.shared.tools.setEnabled(String(id.dropFirst(5)), on); return }
        switch id {
        case "model.pc": PCLink.shared.use = on
        case "model.auto": AutoPick.shared.isOn = on
        case "model.pc.new": PCLink.shared.forNewChats = on
        case "answers.ahead":
            saved.set(on, forKey: WorkAhead.readKey)
            saved.set(on, forKey: WorkAhead.answerKey)
        case "look.glow": Appearance.shared.glows = on
        case "look.compact": Appearance.shared.compact = on
        case QuizStore.remindKey: QuizStore.shared.reminds = on
        case "journal.asks":
            JournalStore.shared.settings.asksAt = on ? 21 * 60 + 30 : nil
            if on { BackgroundRun.requestNotifications() }
        case "journal.lock":
            Task {
                if await JournalLock.shared.unlock(on ? "Lock your journal" : "Unlock your journal") { JournalStore.shared.settings.locked = on; flips += 1 }
            }
        case "journal.companions": JournalStore.shared.settings.companions = on
        case "journal.health": HealthDays.shared.turn(on)
        case "loose.tell":
            LooseEndDesk.shared.tell(at: on ? 9 * 60 : nil)
            if on { BackgroundRun.requestNotifications() }
        case AfterDark.setting: if !on { DarkDesk.shared.turn(byHand: false) }   // on: only DarkSwitch does that
        default: break
        }
    }

    // MARK: going to one

    /// Settings on the first page although their subject has a page of its own.
    private static let inFront: Set<String> = ["model.default", "model.thinking", "privacy"]
    /// What has to be unfolded for a setting to be seen.
    private static let folds: [String: String] = [
        "look.size": "text", "look.font": "text", "look.messages": "text", "look.compact": "text", "look.glow": "text", "look.reset": "text", "look.opening": "text",
        "answers.names": "app.chats", "app.import": "app.chats", "app.delete": "app.chats",
    ]
    /// Rows that unfold themselves.
    private static let unfolds: Set<String> = [
        "model.default", "app.updates", "tools.search", "connect.key",
        "privacy.kinds", "model.token", "connect.github",
    ]

    static func isInFront(_ e: SettingEntry) -> Bool { inFront.contains(e.id) || e.page == .answers || e.page == .app }

    /// The pages to open for it.
    private func way(to e: SettingEntry) -> [AppPage] {
        if Self.isInFront(e) { return [.settings] }
        switch e.page {
        case .files: return [.files, .offline]
        case .tonight: return [.tonight]
        case .create: return e.id == "create.comfy" ? [.create, .comfy] : [.create]
        case .journal: return [.journal]
        case .companions: return [.companions]
        case .you: return e.id == "style" ? [.settings, .style] : e.id.hasPrefix("loose") ? [.settings, .looseEnds] : [.settings, .setting(.you)]
        default: return [.settings, .setting(e.page)]
        }
    }

    func show(_ e: SettingEntry) {
        query = ""
        if let f = Self.folds[e.id] { open.insert(f) }
        if Self.unfolds.contains(e.id) || e.id.hasPrefix("local.") || e.id.hasPrefix("account.") && e.id != "account.add" { open.insert(e.id) }
        if e.page == .create { WidgetShelf.shared.side = .pictures }
        let to = way(to: e), router = HubServices.shared.router
        if router.path != to || PanelState.shared.isOpen {
            if to.count > 1 { router.open(to[1], in: to[0]) } else { router.open(to[0]) }
        }
        light(e.id)
    }

    /// Its row lights up for a moment, where it is. `after`: once a sheet is out of the way.
    func light(_ id: String, after seconds: Double = 0) {
        looking?.cancel()
        if seconds == 0 { target = id }
        looking = Task {
            if seconds > 0 {
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled else { return }
                target = id
            }
            try? await Task.sleep(for: .seconds(2.4))
            if !Task.isCancelled { target = nil }
        }
    }
}

extension SettingEntry.Page {
    var symbol: String {
        switch self {
        case .models: "cpu"
        case .accounts: "person.badge.key"
        case .spending: "dollarsign.circle"
        case .answers: "text.alignleft"
        case .you: "person.crop.circle"
        case .voice: "waveform"
        case .tools: "wrench.and.screwdriver"
        case .connections: "cable.connector"
        case .app: "app"
        case .files: "folder"
        case .tonight: "moon"
        case .create: "paintbrush.pointed"
        case .journal: "book.closed"
        case .companions: "heart"
        case .developer: "waveform.path.ecg"
        }
    }
}

/// One choice for how long every model thinks. Cloud models and the Qwen on the phone have
/// scales of their own, saved apart.
enum Thinking: String, CaseIterable, Identifiable {
    case auto, off, low, medium, high
    var id: String { rawValue }
    var name: String { self == .medium ? "Med" : rawValue.capitalized }

    static var now: Thinking {
        get {
            let saved = UserDefaults.standard
            if let t = Thinking(rawValue: saved.string(forKey: HubSettings.reasoningKey) ?? "") { return t }
            // set for the phone's model alone, when there were two of these
            switch saved.string(forKey: QwenPrompt.effortKey) {
            case "low": return .low
            case "high": return .medium
            case "xhigh": return .high
            default: return .auto
            }
        }
        set {
            let saved = UserDefaults.standard
            saved.set(newValue == .auto ? "default" : newValue.rawValue, forKey: HubSettings.reasoningKey)
            let onPhone: String
            switch newValue {
            case .auto: onPhone = QwenPrompt.defaultEffort
            case .off: onPhone = "off"
            case .low: onPhone = "low"
            case .medium: onPhone = "high"
            case .high: onPhone = "xhigh"
            }
            saved.set(onPhone, forKey: QwenPrompt.effortKey)
        }
    }
}

/// The tools by what they're for: one tile each. Which single ones are on is saved as before.
struct ToolKind: Identifiable {
    let name: String
    let symbol: String
    let tools: [String]
    var id: String { name }

    static let all: [ToolKind] = [
        ToolKind(name: "Web", symbol: "globe", tools: ["web_search", "fetch_page"]),
        ToolKind(name: "Browser", symbol: "safari", tools: ["browser_open", "browser_read", "browser_click", "browser_type", "browser_scroll", "browser_back", "browser_screenshot"]),
        ToolKind(name: "This app", symbol: "theatermasks", tools: ["app_find", "app_open", "app_set", "app_chat", "app_undo", "profile_read", "profile_edit", "profile_use"]),
        ToolKind(name: "Websites", symbol: "macwindow", tools: ["build_website"]),
        ToolKind(name: "Code", symbol: "chevron.left.forwardslash.chevron.right", tools: ["run_python"]),
        ToolKind(name: "Pictures", symbol: "paintbrush.pointed", tools: ["generate_image"]),
        ToolKind(name: "Songs", symbol: "music.note", tools: ["make_song"]),
        ToolKind(name: "Files", symbol: "folder", tools: ["list_files", "read_file", "write_file", "edit_file", "delete_file"]),
        ToolKind(name: "Find", symbol: "text.magnifyingglass", tools: ["find", "offline_lookup"]),
        ToolKind(name: "Memory", symbol: "brain.head.profile", tools: ["remember", "forget"]),
        ToolKind(name: "Skills", symbol: "graduationcap", tools: ["skill_save", "skill_read"]),
        ToolKind(name: "Calendar", symbol: "calendar", tools: ["calendar_events", "calendar_add"]),
        ToolKind(name: "Reminders", symbol: "checklist", tools: ["reminders_list", "reminders_add"]),
        ToolKind(name: "People", symbol: "person.crop.circle", tools: ["contacts_search", "message_draft", "email_draft"]),
        ToolKind(name: "Alarms", symbol: "alarm", tools: ["alarm_set", "timer_start", "alarm_list", "alarm_cancel"]),
        ToolKind(name: "Weather", symbol: "cloud.sun", tools: ["weather"]),
        ToolKind(name: "Maps", symbol: "map", tools: ["places_search", "directions"]),
        ToolKind(name: "Photos", symbol: "photo", tools: ["search_photos", "scan_document"]),
        ToolKind(name: "Translate", symbol: "translate", tools: ["translate_text"]),
        ToolKind(name: "GitHub", symbol: "arrow.triangle.pull", tools: ["github_clone", "github_status", "github_push", "github_pull_request", "github_api"]),
        ToolKind(name: "Computers", symbol: "desktopcomputer", tools: ["ssh_run", "ssh_upload", "ssh_download", "pc_agent_start", "pc_agent_status"]),
        ToolKind(name: "Shortcuts", symbol: "square.2.layers.3d", tools: ["run_shortcut"]),
        ToolKind(name: "Widgets", symbol: "square.grid.2x2", tools: ["widget_edit"]),
        ToolKind(name: "Quiz", symbol: "questionmark.square", tools: ["quiz_me"]),
    ]

    /// One in the app that no tile has (a new tool): it gets its place under Other.
    @MainActor static func other(_ registry: ToolRegistry) -> ToolKind? {
        let had = Set(all.flatMap(\.tools))
        let rest = registry.builtinEntries.map(\.id).filter { !had.contains($0) }
        return rest.isEmpty ? nil : ToolKind(name: "Other", symbol: "ellipsis", tools: rest)
    }
}
