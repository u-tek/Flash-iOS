/*
 * BuiltinTools.swift — registers the app's agent tools.
 */

import Foundation
import HubKit

@MainActor
enum BuiltinTools {
    static func registerAll(in registry: ToolRegistry, providers: ProviderStore) {
        AppTools.registerAll(in: registry)
        registry.register(BuildWebsiteTool(), title: "Website builder", detail: "Websites, apps and games, shown live", symbol: "macwindow",
                          status: { _ in "Building…" })
        registry.register(WebSearchTool(), title: "Web search", detail: "Find current information", symbol: "magnifyingglass",
                          status: { "Searching for “\($0["query"]?.stringValue ?? "")”…" })
        registry.register(FetchPageTool(), title: "Read web pages", detail: "Open a link and read it", symbol: "doc.text.magnifyingglass",
                          status: { "Reading \(URL(string: $0["url"]?.stringValue ?? "")?.host() ?? "page")…" })
        registry.register(RunPythonTool(), title: "Python", detail: "Calculations, data and charts (sandboxed)", symbol: "chevron.left.forwardslash.chevron.right",
                          status: { _ in "Running Python…" })
        registry.register(RunJavaScriptTool(), title: "JavaScript", detail: "Quick scripts (sandboxed)", symbol: "curlybraces",
                          status: { _ in "Running JavaScript…" })
        registry.register(GenerateImageTool(providers: providers), title: "Image generation", detail: "OpenAI, Gemini, your computer or Image Playground",
                          symbol: "photo.badge.plus", status: { _ in "Creating an image…" })
        registry.register(MakeSongTool(), title: "Songs", detail: "Make a song on this phone when you ask for one", symbol: "music.note",
                          status: { _ in "Making a song…" }, available: { SongModel.isHere })
        registry.register(BrowserOpenTool(), title: "Browser: open", detail: "Open pages in the Browser tab", symbol: "safari",
                          status: { "Opening \($0["url"]?.stringValue ?? "a page")…" })
        registry.register(BrowserReadTool(), title: "Browser: read", detail: "Read the open page", symbol: "doc.plaintext",
                          status: { _ in "Reading the page…" })
        registry.register(BrowserClickTool(), title: "Browser: click", detail: "Click links and buttons (asks first)", symbol: "cursorarrow.click",
                          status: { "Clicking element \($0["element"]?.intValue ?? 0)…" })
        registry.register(BrowserTypeTool(), title: "Browser: type", detail: "Fill in fields (asks first)", symbol: "keyboard",
                          status: { "Typing “\($0["text"]?.stringValue ?? "")”…" })
        registry.register(BrowserScrollTool(), title: "Browser: scroll", detail: "Scroll the page", symbol: "arrow.up.and.down",
                          status: { _ in "Scrolling…" })
        registry.register(BrowserBackTool(), title: "Browser: back", detail: "Go back a page", symbol: "chevron.backward",
                          status: { _ in "Going back…" })
        registry.register(BrowserScreenshotTool(), title: "Browser: screenshot", detail: "Show you the page", symbol: "camera.viewfinder",
                          status: { _ in "Taking a screenshot…" })
        registry.register(ListFilesTool(), title: "Files: list", detail: "See what's in your workspace folder", symbol: "folder",
                          status: { _ in "Looking at your files…" })
        registry.register(ReadFileTool(), title: "Files: read", detail: "Read workspace files", symbol: "doc.text",
                          status: { "Reading \($0["path"]?.stringValue ?? "a file")…" })
        registry.register(WriteFileTool(), title: "Files: write", detail: "Create files in the workspace", symbol: "square.and.pencil",
                          status: { "Writing \($0["path"]?.stringValue ?? "a file")…" })
        registry.register(EditFileTool(), title: "Files: edit", detail: "Change workspace files", symbol: "pencil.line",
                          status: { "Editing \($0["path"]?.stringValue ?? "a file")…" })
        registry.register(DeleteFileTool(), title: "Files: delete", detail: "Delete workspace files (asks first)", symbol: "trash",
                          status: { "Deleting \($0["path"]?.stringValue ?? "a file")…" })
        registry.register(GitHubCloneTool(), title: "GitHub: clone", detail: "Download a repository into the workspace", symbol: "arrow.down.circle",
                          status: { "Downloading \($0["repo"]?.stringValue ?? "a repository")…" })
        registry.register(GitHubStatusTool(), title: "GitHub: status", detail: "See what changed in a clone", symbol: "list.bullet.indent",
                          status: { _ in "Checking changes…" })
        registry.register(GitHubPushTool(), title: "GitHub: push", detail: "Commit and push changes (asks first)", symbol: "arrow.up.circle",
                          status: { "Pushing to \($0["branch"]?.stringValue ?? "GitHub")…" })
        registry.register(GitHubPullRequestTool(), title: "GitHub: pull request", detail: "Open a pull request (asks first)", symbol: "arrow.triangle.pull",
                          status: { _ in "Opening a pull request…" })
        registry.register(GitHubAPITool(), title: "GitHub: read", detail: "Issues, pull requests, files, search", symbol: "doc.text.magnifyingglass",
                          status: { _ in "Reading GitHub…" })
        registry.register(SSHRunTool(), title: "Run on a computer", detail: "Commands on your PC, Mac or server over SSH", symbol: "terminal",
                          status: { "Running on \($0["host"]?.stringValue ?? "a computer")…" },
                          available: { !SSHHosts.all.isEmpty })
        registry.register(SSHUploadTool(), title: "Send to a computer", detail: "Copy a workspace file to your PC or server", symbol: "arrow.up.doc",
                          status: { "Sending to \($0["host"]?.stringValue ?? "a computer")…" }, available: { !SSHHosts.all.isEmpty })
        registry.register(SSHDownloadTool(), title: "Get from a computer", detail: "Copy a file from your PC or server", symbol: "arrow.down.doc",
                          status: { "Fetching from \($0["host"]?.stringValue ?? "a computer")…" }, available: { !SSHHosts.all.isEmpty })
        registry.register(PCAgentStartTool(), title: "Coding agent on a computer", detail: "Hand a task to Claude Code, Codex, Gemini CLI or Aider on your PC",
                          symbol: "hammer", status: { "Starting a coding agent on \($0["host"]?.stringValue ?? "a computer")…" },
                          available: { !SSHHosts.all.isEmpty })
        registry.register(PCAgentStatusTool(), title: "Coding agent progress", detail: "Check what the coding agent on your PC is doing",
                          symbol: "hammer.circle", status: { _ in "Checking the coding agent…" }, available: { !SSHHosts.all.isEmpty })
        registry.register(RunShortcutTool(), title: "Shortcuts", detail: "Run your Shortcuts: smart home, messages, reminders… (set them up in Settings → Shortcuts)",
                          symbol: "square.2.layers.3d", status: { "Running shortcut \($0["name"]?.stringValue ?? "")…" },
                          available: { UserShortcuts.usable })
        registry.register(CalendarEventsTool(), title: "Calendar: read", detail: "Your events, for briefings and planning", symbol: "calendar",
                          status: { _ in "Checking your calendar…" })
        registry.register(CalendarAddTool(), title: "Calendar: add", detail: "Add events (asks first)", symbol: "calendar.badge.plus",
                          status: { "Adding \($0["title"]?.stringValue ?? "an event")…" })
        registry.register(RemindersListTool(), title: "Reminders: read", detail: "Your open reminders", symbol: "checklist",
                          status: { _ in "Checking your reminders…" })
        registry.register(RemindersAddTool(), title: "Reminders: add", detail: "Add reminders (asks first)", symbol: "plus.circle",
                          status: { "Adding \($0["title"]?.stringValue ?? "a reminder")…" })
        registry.register(WeatherTool(), title: "Weather", detail: "Now and the days ahead, here or anywhere", symbol: "cloud.sun",
                          status: WeatherTool.status)
        registry.register(PlacesSearchTool(), title: "Places", detail: "Find places near you or anywhere", symbol: "mappin.and.ellipse",
                          status: { "Looking for \($0["query"]?.stringValue ?? "places")…" })
        registry.register(DirectionsTool(), title: "Directions", detail: "Time and distance, driving, walking or by transit", symbol: "arrow.triangle.turn.up.right.diamond",
                          status: { "Checking the way to \($0["to"]?.stringValue ?? "a place")…" })
        registry.register(ContactsSearchTool(), title: "Contacts", detail: "Look up the people you ask about", symbol: "person.crop.circle",
                          status: { "Looking up \($0["query"]?.stringValue ?? "a contact")…" })
        registry.register(MessageDraftTool(), title: "Messages: draft", detail: "Write a text for you to send", symbol: "message",
                          status: { _ in "Drafting a message…" })
        registry.register(EmailDraftTool(), title: "Email: draft", detail: "Write an email for you to send", symbol: "envelope",
                          status: { _ in "Drafting an email…" })
        registry.register(WidgetEditTool(), title: "Widgets", detail: "Make and change widgets on your Home Screen", symbol: "square.grid.2x2",
                          status: { _ in "Editing the widget…" })
        registry.register(SearchPhotosTool(), title: "Photo search", detail: "Find photos and screenshots by the text in them",
                          symbol: "photo.badge.magnifyingglass", status: { "Searching photos for “\($0["query"]?.stringValue ?? "")”…" },
                          available: { UserDefaults.standard.bool(forKey: "hub.photos.indexed") })
        registry.register(FindTool(), title: "Find", detail: "Look in your chats, files and recordings", symbol: "text.magnifyingglass",
                          status: { "Looking for “\($0["query"]?.stringValue ?? "")”…" })
        registry.register(OfflineLookupTool(), title: "Offline library", detail: "Look things up in Wikipedia on this phone, no internet needed",
                          symbol: "books.vertical", status: { "Looking up \($0["query"]?.stringValue ?? "")…" },
                          available: { ZimShelf.shared.hasBooks })
        // the phone's own: alarms and timers, the document camera, the translator
        registry.register(AlarmSetTool(), title: "Alarms: set", detail: "Ring at a time, once or on chosen days", symbol: "alarm",
                          status: { "Setting an alarm for \($0["time"]?.stringValue ?? "later")…" })
        registry.register(TimerStartTool(), title: "Timers: start", detail: "Count down and ring", symbol: "timer",
                          status: { "Starting a timer: \(AlarmTools.label($0["label"], or: AlarmTools.words($0["duration"])))…" })
        registry.register(AlarmListTool(), title: "Alarms: list", detail: "The alarms and timers this app set", symbol: "list.bullet",
                          status: { _ in "Checking your alarms…" })
        registry.register(AlarmCancelTool(), title: "Alarms: cancel", detail: "Cancel one this app set (asks first)", symbol: "alarm.waves.left.and.right",
                          status: { "Cancelling \(AlarmTools.label($0["which"], or: "an alarm"))…" })
        registry.register(ScanDocumentTool(), title: "Scan", detail: "Scan paper to text and a PDF in your workspace", symbol: "doc.viewfinder",
                          status: { _ in "Opening the scanner…" })
        registry.register(TranslateTool(), title: "Translate", detail: "On this phone, offline once a language is downloaded", symbol: "translate",
                          status: { "Translating to \($0["to"]?.stringValue ?? "your language")…" })
        registry.register(RememberTool(), title: "Memory", detail: "Remember things you tell it to", symbol: "brain.head.profile",
                          status: { _ in "Saving to memory…" })
        registry.register(ForgetTool(), title: "Memory: forget", detail: "Forget things you tell it to", symbol: "brain.head.profile",
                          status: { _ in "Forgetting…" })
        registry.register(QuizTool(), title: "Quiz", detail: "Ask you questions about something", symbol: "questionmark.square",
                          status: { _ in "Making a quiz…" })
        registry.register(SkillSaveTool(), title: "Learn skills", detail: "Keep how you want something done", symbol: "graduationcap",
                          status: { "Learning “\($0["name"]?.stringValue ?? "a skill")”…" })
        registry.register(SkillReadTool(), title: "Use skills", detail: "Read a skill you taught before doing it", symbol: "graduationcap",
                          status: { "Reading “\($0["name"]?.stringValue ?? "a skill")”…" })
    }
}
