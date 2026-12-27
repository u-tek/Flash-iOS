# Round 12: build plan

Drawn on `App12`, `App12p`, `App12o`, `Outside12`, `States12` and `Duo12`. All paths are under `FlashMoE-iOS/`. Twenty steps, each one shippable on its own; 1 to 4 are what the owner asked for hardest and should reach the phone first. 11 to 20 build on 1, 2 and 6. Layout stays apart from logic as today: numbers in `Theme`, pieces in `Components`, state in `Store`.

## The one rule for getting around
Right is one step out, left is one step in: **panel ← place ← detail**. Never more than three levels. A detail that opened out of something (picture, companion, journal card) goes back into it, by dragging down or right. Nothing else is a page: a choice unfolds where it is, a menu grows out of what was tapped.

## 1. Springs, haptics, two shared pieces
- `Hub/Design/Theme.swift`, `Motion`: add `follow` (.spring response .42, damping .88), `snap` (.34, .76), `settle` (.46, 1), `pop` (.38, .74), `grow` (.44, .84), `light` (.7, .9). `page`, `pane`, `quick`, `roll` stay as names and point at these, so the 94 animations that already go through `Motion` change in one place; the other 47 are moved onto it. Add `Space.tile` 42, `Radius.tile` 13, `Radius.group` 24, `Theme.Panel.width` (334 phone, 374 cover), `sideList` 404 → 340.
- `Hub/Design/AskLight.swift`, `Feel`: add `tick` (selection), `notch` (a drag passed the point where letting go does something), `pop` (a menu grew). Generators are kept and prepared on touch down, not made per call.
- `Hub/Design/Components.swift`, new: `Seg` (a choice you can slide along; blob is one `matchedGeometryEffect`), `Unfold` (row that opens in place), `StateTile` (42 pt tile with ring and dot), `GrownMenu` (popover with `glassEffect` and `matchedTransitionSource`), `UndoToast`. Raise every target to 44.
- Delete `Appearance.Accent` cases orchid, indigo, purple and the Serif font; read a saved one as standard.
- Tests: none needed beyond the existing theme ones.

## 2. The panel and the page over it (phone and cover)
- `Views/ContentView.swift`, `Hub/Views/Navigation.swift`: replace `NavMenuPanel` and `NavMenuHost` with `PanelHost`. The page is a `ZStack` child moved by `offset`; the panel is mounted once and stays. Drag: one `UIPanGestureRecognizer` through `UIGestureRecognizerRepresentable` (as `RowPan` already does), horizontal only, `shouldRequireFailure` of sideways scrollers unless they're at their start.
- `Hub/Store/HubServices.swift`, `AppRouter`: `place` plus at most one `detail` instead of a free path; `open` keeps each place's scroll position. `AppPage` cases that are now folds or sheets go in step 4.
- Choosing something swaps the page under the finger's spring, so the content is there while it slides back: build the page before the animation starts, not in its completion.
- Remove the edge-swipe-back special cases; the same recognizer pops a detail.
- Cover: same panel, 374 wide, places as one row of icons; header buttons stay in the right-hand column under the clock.

## 3. The chat list
- `Hub/Views/ChatRows.swift`: `ChatRow` becomes tile + title + live line + time. Tile: a picture of the chat's if it has one, the first source's icon for a web answer, a symbol by subject otherwise (`HubKit/Sources/HubKit/Inbox.swift`: add `symbol(for:)`, pure and tested). Ring = progress, dot = new or needs you.
- The live line reads `runner`'s last words through its own small `@Observable` (one per running chat), updated at most four times a second, so only that row's text redraws.
- Needs-you rows carry Send / Not now and call the same approval as in the chat.
- `Hub/Store/InboxState.swift`, HubKit `Inbox`: boxes go; groups Now, Pinned, Projects, Today, Yesterday, This week, months, then Later and Archive as folds. Saved `done` reads as archived, `snoozed` as later: no migration. `InboxTests` get the new grouping. `InboxTitle`, `BoxMenu`, `SnoozeSheet`, `SnoozeOver` are deleted; Later asks its time from the held row's menu.
- Swipes: left Archive (all the way does it) and Delete, right Pin. Delete asks nothing and offers Undo; the chat is really removed when the toast has gone.
- Hold: `contextMenu(menuItems:preview:)` with the last answer as preview: Pin, Later, Project, Rename, Share, Delete.
- `Hub/Views/HubRootView.swift` `ChatListView`: goes; the panel (phone) and `SideChats` (unfolded) are the list.
- Search on top looks through chats, places and settings, results in the same rows.
- Companions stay out of this list; they have their tile and their faces.

## 4. Settings
- `Hub/Views/SettingsView.swift` is rewritten around `SettingsIndex` (in HubKit, done). One `SettingRow(id)` draws the right control for `.saved`, `.looked`, `.pick`, `.field`, `.page`, `.action`; one `SettingsDesk` (new, `Hub/Store/SettingsDesk.swift`) maps the ids that aren't plain saved keys to what they set. A test that every id has a control keeps the index and the page together.
- Search field sticks under the title; results are the same rows, so a switch in the results is the switch. Tapping another result goes to its row, opens the fold it's in and lights it once.
- Pages: `ModelsPage` (from `ModelListView`, `ContextWindowView`, `ProviderDetailView`, PC app part of `SSHViews`, `LeaderboardView`), `SpendingView`, `VoiceSettingsView`, `ToolsPage` (tiles instead of 49 switches, search, Ask first), `ConnectionsPage` (`SSHHostsView`, `PCAgentsView`, `MCPSettingsView`, GitHub, `ShortcutsSettingsView`, `ImageServersView`), `AboutYouPage` (memory, `PhotoSearchView`, `StyleView`, `PrivacyShieldView`), `DeveloperPage` (`DiagnosticsView`, `LogsView`, I/O fanout, chat template). Offline library goes to Files, Routines to Tonight.
- `Hub/Store/ToolRegistry`-side: a `ToolKind` (16) over the 49 tools; the saved keys stay.
- Full table: `settings-map.md`.

## 5. Home
- `Hub/Views/HomeView.swift`: solid greeting (semibold), up to three rows of what's waiting (from the list's Now group, then `Resume`), the row of tiles. Bottom-aligned over the ask box.
- `Hub/Store/Suggestions.swift`: the generic questions and the ones made up on the phone go. New `HubKit/Sources/HubKit/NextThings.swift`: takes what the phone has (latest screenshot's time, kind of thing on the clipboard, next event, unfinished picture, journal state, tonight's jobs, hour) and returns ordered tiles; pure, tested. A put-away tile stays away until its thing changes.
- Reading the phone: `PHAsset` newest screenshot only if Photos is already allowed, `UIPasteboard.detectPatterns` (tells link or not without the paste prompt; the text is read when tapped), EventKit only if already allowed. Nothing asks for permission from Home.
- Typing: `SettingsIndex.find`, chats and places over the box, on the main actor, under 2 ms for 78 entries.

## 6. The ask box
- `Hub/Views/AskBar.swift`: `AskBox` keeps one identity through four shapes (pill, writing, with things attached, tray). Height by `animation(settle)`; `AskMenu`'s three sub-pages go: + is the tray (recent photos, Photos, Camera, Files, Scan, Audio), Look in is a second tap on Search, This chat moves to the model's name.
- Mode lens in the box: `Seg` with icons, the chosen one opens to its word. The light takes the mode's colour.
- Sideways on the box: next and previous chat (`HubChatView` keeps the neighbours' last turn rendered, nothing more). Off while there's text or the tray is open.
- Approvals: `HubChatView`, `VoiceModeView`, `CompanionTalkView` lose the JSON alert; one `ApprovalCard` over the box says what will happen in the tool's own words (each tool gets a `plain(arguments)`; tested in HubKit).

## 7. The chat itself
- `Hub/Views/HubChatView.swift`, `MessageView.swift`, `TurnsScroll.swift`: the question flies from the box to its place; sources arrive one by one; words fade in with a 7 pt rise. `ReplyText` already paces text: animate only the last 12 words, then flatten to plain text so nothing is left behind.
- Pull past the end = new chat (`onScrollGeometryChange`), only when nothing is running.
- `ModelTitle` → `GrownMenu`: models with speed or price, Thinking, Context, and Share, Copy, Compare, Instructions. `ModelPickerView` stays as “All models” behind it.
- Tap on a source: its card grows out of it.

## 8. Create, pictures, companions, journal
- `Hub/Diffusion/ImageStudioView.swift`: canvas, strip, shape and look chips; the 12 controls go under the model's name. Forming: draw the decoder's small previews (64 px) scaled up with `interpolation(.medium)`; no blur filter.
- `Hub/Views/PictureViewer.swift`, `PictureEditor.swift`: one view, opened with `navigationTransition(.zoom)` from the thumbnail; edits as a strip of versions; hold for the one before.
- `Hub/Companions/CompanionsView.swift`: card zooms into `CompanionTalkView`; their name opens `CompanionAboutView`. Unfolded: cards left, talk right.
- `Hub/Journal/JournalView.swift`: the Today card grows into `JournalWriteView`; Done rolls the count (`contentTransition(.numericText)`) and fills the day's square; the squares are one `Canvas`, slid along with a tick per day.

## 9. Files, browser, tonight, voice
- `Hub/Views/LibraryView.swift`: one grid with chips (All, Pictures, Pages, Files, Recordings, Library) instead of four separate lists.
- `Hub/Browser`: start page of favourites and today's visits; the ask box takes an address or a question.
- `Hub/Night/TonightView.swift`: switches with a total that rolls; routines below.
- `Hub/Views/VoiceModeView.swift`: opens as a circle from the button, the light moves with the level, drag down to end.

## 10. Duo unfolded
- `NavRail`, `BezelRailHost`: the marker slides with the finger, labels come out beside it, letting go opens. `SideChats`: 340 wide, dragged by its edge, folds away below 170. Home hides its waiting rows while the list is beside it.
- Settings: list left, page right; search stays on the left.

## 11. Making things: the website builder
What is there: `Site` with `versions`, `SiteShelf` with `stage` (`writing(file, lines)`, `pictures`, `trying`, `fixing`, `done`), `restore`, `SiteWindow`, `SiteTester`.
- `Hub/Make/SiteCard.swift` (new): the row in the chat is the window, small. While `stage` runs: the file being written with its line count, files ticking in as chips, and the page itself drawn small. One `WKWebView` at a third of its size, `isUserInteractionEnabled = false`, reloaded once per finished file, never per line. Done: swap it for a snapshot (`takeSnapshot`) so a scrolled chat holds no web views.
- `SiteWindow`: opens with `navigationTransition(.zoom)` from the card. `Seg` of Page, Files, Versions under the header; `AskBar` below as in any chat, sending to the site's own chat with the version in view as the base. The three icons it has today go: Share stays in the header, the rest is in the page.
- Tap an element: a `WKUserScript` in its own content world listens for a tap, returns a selector, its text and its rect through a message handler; SwiftUI draws the outline over the web view. The ask box then holds “Headline” as a chip and offers three ready changes; what is sent is the selector and the words. Links and buttons work again with Try it.
- Versions: a row of snapshots; sliding along them shows that version straight away, letting go stays there, Bring back calls `restore` (a new version on top, nothing lost).
- Unfolded: a third column. `SideChats` folds away while it is open, chat left, page right, the edge between them draggable (440 to 556). State in `HubServices` (`openSite`), so a fold keeps it: folded, the same site is the full window.
- Tests in HubKit: selector and words into the change request; `restore` order.

## 12. Models: one page instead of three
What is there: `ModelListView`, `ModelBrowserView` with `ModelRepoView`, `ModelPickerView`, `ModelDownloadRow`, `FitEstimate`, `RecommendedModels`.
- `Hub/Views/ModelsPage.swift` (new) replaces the first three; “All models” in the chat's name menu and Settings › Models both open it. The accounts, the PC and the cellular switch sit under it.
- Top: search. Typing filters what is here at once, and Hugging Face answers under it (300 ms after the last letter). `Phone | Studio PC` swaps the numbers on the same rows. One chip cycles Fastest, Smartest, Smallest; chips for what they are good for.
- Row: name, size, speed measured on this phone (or `FitEstimate` with ~ in front), fit as one word. Every format this phone can run is listed the same way (MLX, GGUF, Flash-MoE); the format is inside the row.
- Tap unfolds the row: phone against PC as two lanes, Good for, Format, Context, and Get, Use, Pause, Delete. Delete has Undo; the file goes when the toast is gone.
- Download: the ring is on the model's tile; the same tile appears in the chat list and on Home while it runs, from the one download object. `ModelDownloadRow`'s own numbers move into the row.
- Loading: the name at the top of the chat fills from left to right with the real share of weights read, then the light rises once.
- The leaderboard's scores become the order “Smartest”; its page goes.
- Tests in HubKit: the three orders, fit words, search over names and what they are good for.

## 13. Pictures: editor and gallery
What is there: `PictureEditorView` (tools, `CompareCanvas`, `FrameCanvas`, `PaintCanvas`, version thumbnails), `PictureLoras`, `PictureViewer`.
- Keep the three canvases, rebuild what is around them: the picture stays put, tools sit in one bar (Paint, Frame, Style, Cut out, Sharpen), the versions in a strip above it, the ask box always there. A tool changes the bar in place; the ask box says what it waits for (“What goes here?”).
- Before and after: `CompareCanvas` is always on for a version made from another; its handle rests at the left edge. When a new version lands it wipes across once, by itself.
- Style: `on(for:)` LoRAs as swatches that snap to the middle; up and down on the middle one sets the strength. Swatch pictures: each LoRA's own sample, saved small when it is got. The big picture shows the swatch's look only after Draw it; in the app that is a real redraw, not a filter.
- Frame: pull inwards crops at once; pull outwards shows hatching and Extend.
- Shape: the corner of the empty canvas on Create is dragged; it snaps to the seven shapes with a tick each.
- Gallery: `LazyVGrid` with 1, 3 or 5 across (6 unfolded). `MagnifyGesture` scales the grid as it is, from under the fingers; past the threshold the column count changes inside one `withAnimation`. Thumbnails of 200 px for 3 and 5 across, so pinching never decodes a full picture.

## 14. Companions: making someone, their page, photos
What is there: `CompanionSetupView` (steps), `CompanionAboutView`, `CompanionPortraitView`, `CompanionPictures`, `Companion.prompt`.
- `CompanionSetupView`: one question at a time, nine of them, answered by tapping or in the ask box. The answers build one sentence under the picture; any part of it can be tapped to change it. Its Photos and Skills steps keep their place on the About page. Surprise me is an answer to the first question.
- Portrait: starts when hair is answered, 4 steps at 512 px, and again after a pause in the answers; shows the decoder's small previews scaled up, no blur filter. Never while the writing model is answering.
- Say hi: the portrait flies into the name pill of the talk (`matchedGeometryEffect` over the navigation).
- `CompanionAboutView` as one page: portrait, Remembers, Writes first, Voice, Personality, Photos, Prompt, Delete. No sub-pages. Tapping the portrait unfolds look. The ask box at the bottom adds to what they remember. Hours are one line with two handles.
- Prompt: built from the answers and editable in place; words that come from the answers are underlined and follow them until they are edited by hand; Reset brings them back.
- Talk: their name opens the page. “Send me a photo” appears over the ask box when it is empty; asking for a kind (selfie, mirror, by a friend) is a second tap on it. The photo's bubble is there at once and sharpens in.
- What the app has and the board leaves out stays where it is today, on the About page: the intimacy and Explicit rows, skills.
- Tests in HubKit: answers into the sentence, answers into the prompt, hand edits kept.

## 15. The journal: debrief on the page, charts made of days
What is there: `JournalWriteView`, `JournalBriefView` (four pages after writing), `JournalCharts`, `SeriesChart`, `JournalAskView`, `Compared`, `JournalMind`, `JournalAsk.plan`.
- Today card: two targets, write and talk. `JournalWriteView` gets photo left, talk right, at the bottom.
- `JournalBriefView` stops being pages. After Done the entry stays at the top of the same view and shrinks to its text; `JournalStep` drives what is under it: how it was, a question about it, tomorrow, what was found. Skip stands where Done stood. Going back at any point keeps the entry.
- How was today: one slider with five bars (`Slider` semantics for VoiceOver, five values), the word above it rolls; let go for 0.6 s and it goes on. The light rises and warms with it.
- The question: while `mind.reading` waits, the sentences brighten one after another; `JournalReading` returns which sentence the question is about (one more line in its reply), and only that one stays bright. Needs a small change in HubKit's prompt and parser, with a test.
- An answer flies out of the ask box into the entry as its own line.
- What was found: `JournalReading` already checks that numbers stand in the text; keep their ranges, mark them, and let each figure come out of its own words (`matchedGeometryEffect`).
- The “someone to talk to” page stays exactly as it is and still comes before anything else.
- Charts: one view, `DayMarks`, for all series and for comparisons. Thirty capsules, each keyed by its day, laid out by a `Layout` per kind (columns, line, two groups); changing the kind inside `withAnimation` moves the same thirty. Swift Charts can't move marks between two kinds of axis, so this one is drawn by hand; `HoursChart` can stay on Swift Charts.
- Slide along: `sensoryFeedback(.selection)` per day, the number above rolls, the other days step back to a third.
- Asking: `JournalAskView` opens at once with the marks at rest while the plan is made, they rise when the series is known, and part into the two groups when it is a comparison. `JournalMind.Asked` already has `series` and `groups`; it needs which day is in which group.
- An entry's words are edited where they stand; Delete with Undo instead of a question.

## 16. Outside the app
What is there: `HubStatusActivity`, `HubWidget` with `WidgetDoc`, `VoiceControl`, `AlarmActivity`. Missing: notifications with actions (no `UNNotificationCategory` anywhere in the project).
- Live Activity: tile, name, live line, percent; under it one mark for each page read (`HubStatusAttributes.ContentState` gets `done` and `of`; more than 30 becomes a plain bar), then Stop and Open. Stop is a `LiveActivityIntent`. When it's done the same card holds the answer's first lines, sent with an `AlertConfiguration` so the island opens by itself once.
- Island: compact is the tile and the percent; expanded is the Lock Screen's card. Numbers with `contentTransition(.numericText)`. iOS animates each update for you, up to 2 s: nothing else moves.
- Not in the island while its own chat is open: end or `stale` it on `scenePhase` active in that chat.
- Notifications: two categories. `mail` with Send and Not now (`authenticationRequired` on Send), body is the letter. `companion` with a `UNTextInputNotificationAction` “Reply” and the companion's portrait as a communication notification (`INSendMessageIntent`). The reply runs in the background through the same queue as the app; without a loaded model the answer waits for a cloud model or the next opening, so the plain notification must not promise a time.
- Widgets, four starters in `WidgetStarters`: Ask (box, camera, talk), Next (two rows, Send works in place with an `AppIntent`), Journal squares (tap opens writing), a companion's last picture. Numbers in widgets are not live: iOS decides when they refresh, so Next shows words, not percent.
- Opening from a widget or the island goes to the exact place (`WidgetLink` has most of them; add `journal/write`, `ask`).
- The phone drawn around the app is Apple's: only the parts named here are ours.
- Tests in HubKit: page marks from a run's state, links, the notification's text from a pending approval.

## 17. When something is missing or goes wrong
What is there: `ErrorNotice` in about 40 places, each with its own words and buttons; `ContentUnavailableView` in two; `DownloadManager` (resume data, retry), `ModelFit`, `HeldChat`, `ModelArrival`, `PCLink.away`, and `LeftOff`, which asks again from the start where a reply was lost.
- One type in HubKit, `Trouble`: noInternet, noModel, needsMemory(needs, free), downloadStopped(got, of), cutOff(limit), pcOff, refused(name). Each has a colour (amber or red), the line, and one fix. One view, `TroubleLine`: dot, line, button. It stands right after the last thing that worked: under the last word, on the download's row, in the chat list's row, on Home. Home and the list show the same button, so it can be fixed from there.
- A reply that stopped goes on, it doesn't start again. The words stay in the message; the message keeps `stoppedAt`. Cut off by length and the PC going away use the same call: the text so far is handed to the model as the start of its own reply. On the phone `HeldChat.read(cut: true)` already saves reading the chat again. With a cloud model not every service accepts a reply that has been started: where one doesn't, ask it to go on and drop the words it repeats (up to 12 at the seam). Tests in HubKit for the seam.
- PC off: `PCProvider` tries 15 times today before it gives up. After the second miss show the line at once and keep trying behind it; if the PC comes back first the line goes away by itself and the reply goes on there.
- Needs memory: `ModelFit` knows both numbers before loading. The button names the largest context that fits (`ContextWindow`), and is only there if one does; otherwise it names a smaller model that is on the phone.
- No model: the model button in the header says “Get a model”. A question can be asked anyway and is kept; the model's row stands in the answer's place, `ModelArrival` fills its ring there, and when it is loaded `ChatRunner` sends the question. If the app was closed in between it is sent at the next opening.
- No internet: `NWPathMonitor` in one place (it is in `ModelPack` today). Only when a search is needed, not when the phone can answer without one. The button uses `Hub/Offline` if a library is there, else it is “Answer without searching”.
- Download stopped: `errorMessage` becomes `Trouble`; Go on calls the resume that is there. When the internet is back within 10 minutes it goes on by itself.
- First time: `HomeSuggestions` gives five things to do while there is no history. Chats: “No chats yet” and Import. Files: two empty tiles, record and add. Create, Journal and Companions show their own page with nothing in it yet, not a message about it.

## 18. Folding and unfolding in the middle of something
What is there: `WideScreenTraits` switches the size class at 600 pt, `HubRootView` then builds another layout.
- The rule: the page you're in stays, its list or its chat comes out beside it. Folding puts what was beside on top, and back leads to the rest.
- One `Where` in `AppRouter`, the same for both layouts: place, the pages on it, what is beside. Two pure functions in HubKit, `wide(_:)` and `narrow(_:)`, turn one into the other: website page and its chat, a talk and the people, a file and its chat. Tests: there and back is the same for every pair.
- What must not live in a view, because views are rebuilt: the half-written question with its cursor and picture, strokes in `PictureEditor`, the picked part of a website, the entry being written, the debrief's step, where a recording is. Most of it is `@State` today (`PictureEditorView`, `JournalWriteView`, `JournalBriefView`). It goes into one object per page, kept by the router as long as the page is on it; the ask box's into `AskStage`. `FocusState` is set again after the change, so the keyboard stays up.
- Reading place: keep the first visible paragraph's id and its distance from the top (`ScrollPosition`), not the pixel offset: lines break differently.
- A reply being written is not touched: `ChatRunner` owns it already. Check that no `task` tied to a view stops it.
- iOS draws the fold itself. Nothing of ours moves while the hinge moves; the new layout is simply there. No own spring on top.
- Beside each other, only where both are used at once: a file and its chat, a recording and its chat, your files and the ask box (drag one over: `draggable`, `dropDestination`; the box opens a place for it), answers of two or three models, a website and its chat, a source and its answer (`SourceColumn`, there already). `SourceColumnHost` becomes the one host for all of them.
- Not done: two chats beside each other. On 951 pt with the rail each would be narrower than on the cover, and two ask boxes at once are confusing.

## 19. Compare, files, recordings, routines, sheets
What is there: `CompareView`, `RecordingsView`, `RecorderSheet`, `RoutineEditor`, `SSHHostEditor`, `SSHConsoleView`, `AddProviderView`, `ProviderSetupView`, `ShortcutEditor`, `ImageServersView`, `ImportChatsView`, `PCSection`, and Files, routines on Tonight and the start page from steps 9 and 10.
- Compare: opens on the last question from the model's menu, no setup page. `CompareSession.columns` stays; add seconds and cost per column, a third column with +, and a next question to all. Cards slide sideways on phone and cover, stand side by side unfolded. Two models on the phone run one after the other (one fits in memory), so the second card waits: show “Next” there. Keep: the other cards leave, the kept words move into the chat, the model's pill rolls.
- File page: `PDFView` (PDFKit) for PDFs with its own page strip on the right edge; the ask box asks this file. `AttachmentText` keeps page numbers per chunk, the answer names page and sentence, `PDFSelection` colours it. If the sentence can't be found on the page only the page is opened.
- Recording page: line, times, three buttons, then chapters with the transcript inside. `Recording` has segments with times but no chapters: the notes model returns three to eight of them with a start time, checked against the segments. The sentence being said is bright; tap one to go there. Rename by tapping the title; transcribe again and delete are in the tile's long press. Answers name times, and those become marks on the line. `RecorderSheet` becomes a page: time, line, the words as they are heard; Done puts it into Files and its name comes a moment later.
- Routine: the editor becomes one sentence inside its row on Tonight, each part changed where it stands. Time by dragging up and down (15 minutes a step, `accessibilityAdjustableAction`), the rest by tapping through. “New routine” is written in the ask box; `Routine.parse` in HubKit finds day, time, “only if new” with tests in English and German; what it can't place stays in the text. Tools and “without asking” go into the row's long press, so all of `RoutineEditor` is still reachable.
- Adding something: one `AddSheet` (`presentationDetents` that follow the content, 440 pt wide unfolded). It checks by itself 0.9 s after typing stops and shows what it found; one Done. Account: the key's beginning names the service. Computer: Bonjour for `_ssh._tcp`, user, password or this iPhone's key; Ollama, LM Studio and ComfyUI are offered as switches. Pair: `DataScannerViewController` with our frame. MCP: its tools as chips, the ones that change something off. Picture server: checkpoints and workflow. Shortcut: name, what it does, Test. Import: a number that counts, Undo.
- Console: the ask box is the prompt. A question becomes a command that stands there with Run; nothing runs by itself.
- Moved: “Forget identity” and “Find servers again” into the computer's row, base URL and name into the account's row (both open on tap, as in step 4).

## 20. Five moments
Each plays once, under a second or two, on things that are on the page anyway. Not in Low Power Mode, not at thermal state serious; with Reduce Motion a fade.
- Model downloaded (`ModelDownloadRow`): the ring closes into the tile, the letter drops in, its part of the storage bar turns from blue to white. `.sensoryFeedback(.success)`. Only where the row is on screen; elsewhere the toast is enough.
- Research done (the run in its chat, `ResearchCenter`): the marks of the pages run together into the sources, then the first sentence word by word. `matchedGeometryEffect` for at most 24 marks; words with a `TextRenderer`.
- A companion's first picture (`CompanionTalkView`): it lies down slightly turned with a white edge, sharpens with the steps that come from the picture model anyway, then straightens and the edge goes. Only the first one ever; later ones as in step 14.
- Days in a row (`JournalView`): today's square, then the ones before it one after another, back to the last gap, at most twelve. `phaseAnimator` with a delay per square.
- First launch (`FirstLaunch.phase == .leaving`): the last page of `StartView` goes dark except for its white button, and that button becomes the ask box while the light comes up, then Home. Once, on the very first opening.
- Tests: when each is due (first picture, gap in the days, first opening) as plain functions in HubKit.

## Motion: what moves it, how, what it costs
| Motion | Moved by | Spring (response, damping) | Cost |
|---|---|---|---|
| Page over the panel | finger, then its speed | .42, .88 | one offset; panel already drawn |
| Next chat along the ask box | finger | .42, .88 | two offsets |
| Detail in and out | tap, or finger back | .42, .88 | two offsets |
| Picture, companion, journal card growing | tap; drag down to put back | .44, .84 | system zoom transition |
| Rows changing place | the list's data | .42, .88 | SwiftUI list move, only when something changed |
| Row under a swipe | finger | .34, .76 | one offset |
| Ring round a tile | progress, about once a second | .46, 1 | one trimmed stroke; while working only |
| Live line in the list | the reply's words | none, text swap | one line of text, at most 4 a second |
| Question flying to its place | send | .5, .86 | one move and scale |
| Words arriving | the model | .46, 1 | last 12 words; then plain text |
| Sources arriving | each page read | .34, .76 | one chip each |
| Ask box shapes | focus, +, attachment | .46, 1 | one height; glass resizes, so nothing behind it may animate at the same time |
| Lens and choices | tap or slide | .34, .76 | one offset and width |
| Menus growing | tap or hold | .38, .74 | scale and opacity |
| Light: rises on focus, gathers on send, sways while working, blooms when done | the ask box and the run's state | .7, .9 | moves three ready-drawn spots; sways only while something runs; still otherwise |
| Numbers rolling | the value | .34, .76 | `numericText` |
| Light or dark | tap | .56 s, eased | a snapshot of the window with a growing circular mask, gone afterwards |
| Picture forming | each step | cross-fade .36 s | one 64 px picture scaled |
| Voice opening | the button | .5, .95 | one circular mask |
| Site's window growing out of its row | tap; drag down puts it back | .44, .84 | system zoom; snapshot, not a live web view |
| Files arriving while a site is written | each finished file | .34, .76 | one chip; web view reloads once per file |
| Outline round a tapped element | tap | .34, .76 | one stroked rectangle |
| Sliding through versions | finger | .34, .76 | one snapshot swapped for another |
| Changed part of a page | the new version | .46, 1 | one outline that fades, once |
| Site beside the chat, unfolded | tap, then finger on the edge | .42, .88 | two widths; web view lays out when let go |
| Models changing order | chip | .42, .88 | list move |
| Two lanes in a model | unfolding it | .7, .9 | two capsules, once |
| Ring on a tile being got | download, about once a second | .46, 1 | one trimmed stroke |
| Name filling while a model loads | share of weights read | .46, 1 | one clipped rectangle |
| Before and after | a new version, then finger | .5, .95 | one clip |
| Style swatches | finger, snapping | .34, .76 | scale of two or three small pictures |
| Shape of the canvas | finger on its corner | .34, .76 | one rounded rectangle |
| Pinching pictures | two fingers | .42, .88 | one scale, then one layout change |
| Portrait forming | each step of the picture model | cross-fade .36 s | one 64 px picture scaled |
| Sentence growing | each answer | .46, 1 | opacity of the new words |
| Portrait flying into the talk | Say hi | .5, .86 | one picture, one move |
| Photo arriving in a talk | each step | cross-fade .36 s | one bubble |
| Entry shrinking to the top after Done | Done | .42, .88 | one move |
| Mood | finger | .34, .76 | five fills, one word, the light's colour |
| Sentences read one after another | the reading, about 3 a second | fade .35 s | opacity of a few words; stops when the question is there |
| Answer flying into the entry | send | .5, .86 | one line, one move |
| Figures coming out of the words | the debrief's last step | .55, .84 | up to four numbers |
| Days changing chart, or parting into two groups | chip, or the answer | .46, 1, each day 9 ms later | thirty small capsules, once |
| Line under the days | after them | .46, 1 | one mask |
| Island opening when something is done | the last update, with an alert | iOS's own | none for the app |
| App growing out of a widget, going back into it | tap; finger from the bottom | iOS's own | none for the app |
| Error line coming up | the error | .34, .76 | one row |
| Memory bar over the line and back under it | button | .5, .55 | two capsules |
| Model filling its pill while it loads | loading | .5, 1 | one mask; stops when loaded |
| Sheet up, down with the finger, growing with what's in it | tap, finger | .44, .84 | one layer |
| Frame closing on the code | the code being found | .5 | four corners |
| Page strip, line of a recording | finger | none, it follows | one number, one mask |
| Sentence being coloured | answer | .7 s | one background |
| Kept answer moving into the chat | Keep | .42, .88 | up to three cards, once |
| File carried into the ask box | finger, then .42, .88 | | one picture |
| Folding | the hinge | iOS's own | none for the app |
| Ring closing into the tile | download done | .38, .74 | one row |
| Page marks into the sources | research done | .42, .95, 13 ms apart | 23 small capsules, once |
| First picture laid down and straightened | the picture | .5, .72 and .38, .74 | one bubble |
| Days answering one after another | the debrief kept | .38, .74, 38 ms apart | up to 12 squares, once |
| Pill becoming the ask box | first opening | .62, .8 | one shape and the light |

Reduce Motion: pages and menus cross-fade in .16 s, numbers and words appear, the light changes colour without moving. Low Power or hot phone: the light stops swaying (`LightRules` already knows).

Checks per step: Instruments on the phone with a model answering (no hitch over 8.3 ms while the panel is dragged), idle Home at 0 % GPU, VoiceOver names for every icon, Dynamic Type at XL.

## Risks
- **Pan against scroll.** The page's drag, a row's swipe and sideways strips compete. The board's order works: ask box, row (in the panel), strip that can still scroll, then page. Needs a day on the real phone.
- **Glass over a moving page.** If the ask box's glass costs frames while the panel moves, freeze it to a plain fill for the drag.
- **Swiping the ask box** against text selection and the keyboard's own cursor drag: only with an empty, unfocused box.
- **Delete without a question** relies on Undo; chats go for good only after the toast.
- **Two model jobs at once.** A portrait or a site picture while a language model answers: queue them, the talk goes first.
- **Tapping an element** on pages with their own tap handling: the script listens in the capture phase and only while picking is on.
- **A web view in the chat list** is about 60 MB while a site is being made. One at a time; a snapshot everywhere else.
- **Pinching the gallery** against scrolling: two fingers only, and the scroll is held while they are down.
