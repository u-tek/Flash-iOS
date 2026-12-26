# Round 12: build plan

Drawn on `App12`, `App12p`, `App12o`. All paths are under `FlashMoE-iOS/`. Ten steps, each one shippable on its own; 1 to 4 are what the owner asked for hardest and should reach the phone first. Layout stays apart from logic as today: numbers in `Theme`, pieces in `Components`, state in `Store`.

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

Reduce Motion: pages and menus cross-fade in .16 s, numbers and words appear, the light changes colour without moving. Low Power or hot phone: the light stops swaying (`LightRules` already knows).

Checks per step: Instruments on the phone with a model answering (no hitch over 8.3 ms while the panel is dragged), idle Home at 0 % GPU, VoiceOver names for every icon, Dynamic Type at XL.

## Risks
- **Pan against scroll.** The page's drag, a row's swipe and sideways strips compete. The board's order works: ask box, row (in the panel), strip that can still scroll, then page. Needs a day on the real phone.
- **Glass over a moving page.** If the ask box's glass costs frames while the panel moves, freeze it to a plain fill for the drag.
- **Swiping the ask box** against text selection and the keyboard's own cursor drag: only with an empty, unfocused box.
- **Delete without a question** relies on Undo; chats go for good only after the toast.
