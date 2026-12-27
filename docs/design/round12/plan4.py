"""Adds steps 17 to 20 to build-plan.md. Put in once; safe to run again."""
import os
P = os.path.dirname(os.path.abspath(__file__)) + '/../build-plan.md'
STEPS = {
'## 17. When something': '''## 17. When something is missing or goes wrong
What is there: `ErrorNotice` in about 40 places, each with its own words and buttons; `ContentUnavailableView` in two; `DownloadManager` (resume data, retry), `ModelFit`, `HeldChat`, `ModelArrival`, `PCLink.away`, and `LeftOff`, which asks again from the start where a reply was lost.
- One type in HubKit, `Trouble`: noInternet, noModel, needsMemory(needs, free), downloadStopped(got, of), cutOff(limit), pcOff, refused(name). Each has a colour (amber or red), the line, and one fix. One view, `TroubleLine`: dot, line, button. It stands right after the last thing that worked: under the last word, on the download's row, in the chat list's row, on Home. Home and the list show the same button, so it can be fixed from there.
- A reply that stopped goes on, it doesn't start again. The words stay in the message; the message keeps `stoppedAt`. Cut off by length and the PC going away use the same call: the text so far is handed to the model as the start of its own reply. On the phone `HeldChat.read(cut: true)` already saves reading the chat again. With a cloud model not every service accepts a reply that has been started: where one doesn't, ask it to go on and drop the words it repeats (up to 12 at the seam). Tests in HubKit for the seam.
- PC off: `PCProvider` tries 15 times today before it gives up. After the second miss show the line at once and keep trying behind it; if the PC comes back first the line goes away by itself and the reply goes on there.
- Needs memory: `ModelFit` knows both numbers before loading. The button names the largest context that fits (`ContextWindow`), and is only there if one does; otherwise it names a smaller model that is on the phone.
- No model: the model button in the header says “Get a model”. A question can be asked anyway and is kept; the model's row stands in the answer's place, `ModelArrival` fills its ring there, and when it is loaded `ChatRunner` sends the question. If the app was closed in between it is sent at the next opening.
- No internet: `NWPathMonitor` in one place (it is in `ModelPack` today). Only when a search is needed, not when the phone can answer without one. The button uses `Hub/Offline` if a library is there, else it is “Answer without searching”.
- Download stopped: `errorMessage` becomes `Trouble`; Go on calls the resume that is there. When the internet is back within 10 minutes it goes on by itself.
- First time: `HomeSuggestions` gives five things to do while there is no history. Chats: “No chats yet” and Import. Files: two empty tiles, record and add. Create, Journal and Companions show their own page with nothing in it yet, not a message about it.

''',
'## 18. Folding and': '''## 18. Folding and unfolding in the middle of something
What is there: `WideScreenTraits` switches the size class at 600 pt, `HubRootView` then builds another layout.
- The rule: the page you're in stays, its list or its chat comes out beside it. Folding puts what was beside on top, and back leads to the rest.
- One `Where` in `AppRouter`, the same for both layouts: place, the pages on it, what is beside. Two pure functions in HubKit, `wide(_:)` and `narrow(_:)`, turn one into the other: website page and its chat, a talk and the people, a file and its chat. Tests: there and back is the same for every pair.
- What must not live in a view, because views are rebuilt: the half-written question with its cursor and picture, strokes in `PictureEditor`, the picked part of a website, the entry being written, the debrief's step, where a recording is. Most of it is `@State` today (`PictureEditorView`, `JournalWriteView`, `JournalBriefView`). It goes into one object per page, kept by the router as long as the page is on it; the ask box's into `AskStage`. `FocusState` is set again after the change, so the keyboard stays up.
- Reading place: keep the first visible paragraph's id and its distance from the top (`ScrollPosition`), not the pixel offset: lines break differently.
- A reply being written is not touched: `ChatRunner` owns it already. Check that no `task` tied to a view stops it.
- iOS draws the fold itself. Nothing of ours moves while the hinge moves; the new layout is simply there. No own spring on top.
- Beside each other, only where both are used at once: a file and its chat, a recording and its chat, your files and the ask box (drag one over: `draggable`, `dropDestination`; the box opens a place for it), answers of two or three models, a website and its chat, a source and its answer (`SourceColumn`, there already). `SourceColumnHost` becomes the one host for all of them.
- Not done: two chats beside each other. On 951 pt with the rail each would be narrower than on the cover, and two ask boxes at once are confusing.

''',
'## 19. Compare, files': '''## 19. Compare, files, recordings, routines, sheets
What is there: `CompareView`, `RecordingsView`, `RecorderSheet`, `RoutineEditor`, `SSHHostEditor`, `SSHConsoleView`, `AddProviderView`, `ProviderSetupView`, `ShortcutEditor`, `ImageServersView`, `ImportChatsView`, `PCSection`, and Files, routines on Tonight and the start page from steps 9 and 10.
- Compare: opens on the last question from the model's menu, no setup page. `CompareSession.columns` stays; add seconds and cost per column, a third column with +, and a next question to all. Cards slide sideways on phone and cover, stand side by side unfolded. Two models on the phone run one after the other (one fits in memory), so the second card waits: show “Next” there. Keep: the other cards leave, the kept words move into the chat, the model's pill rolls.
- File page: `PDFView` (PDFKit) for PDFs with its own page strip on the right edge; the ask box asks this file. `AttachmentText` keeps page numbers per chunk, the answer names page and sentence, `PDFSelection` colours it. If the sentence can't be found on the page only the page is opened.
- Recording page: line, times, three buttons, then chapters with the transcript inside. `Recording` has segments with times but no chapters: the notes model returns three to eight of them with a start time, checked against the segments. The sentence being said is bright; tap one to go there. Rename by tapping the title; transcribe again and delete are in the tile's long press. Answers name times, and those become marks on the line. `RecorderSheet` becomes a page: time, line, the words as they are heard; Done puts it into Files and its name comes a moment later.
- Routine: the editor becomes one sentence inside its row on Tonight, each part changed where it stands. Time by dragging up and down (15 minutes a step, `accessibilityAdjustableAction`), the rest by tapping through. “New routine” is written in the ask box; `Routine.parse` in HubKit finds day, time, “only if new” with tests in English and German; what it can't place stays in the text. Tools and “without asking” go into the row's long press, so all of `RoutineEditor` is still reachable.
- Adding something: one `AddSheet` (`presentationDetents` that follow the content, 440 pt wide unfolded). It checks by itself 0.9 s after typing stops and shows what it found; one Done. Account: the key's beginning names the service. Computer: Bonjour for `_ssh._tcp`, user, password or this iPhone's key; Ollama, LM Studio and ComfyUI are offered as switches. Pair: `DataScannerViewController` with our frame. MCP: its tools as chips, the ones that change something off. Picture server: checkpoints and workflow. Shortcut: name, what it does, Test. Import: a number that counts, Undo.
- Console: the ask box is the prompt. A question becomes a command that stands there with Run; nothing runs by itself.
- Moved: “Forget identity” and “Find servers again” into the computer's row, base URL and name into the account's row (both open on tap, as in step 4).

''',
'## 20. Five moments': '''## 20. Five moments
Each plays once, under a second or two, on things that are on the page anyway. Not in Low Power Mode, not at thermal state serious; with Reduce Motion a fade.
- Model downloaded (`ModelDownloadRow`): the ring closes into the tile, the letter drops in, its part of the storage bar turns from blue to white. `.sensoryFeedback(.success)`. Only where the row is on screen; elsewhere the toast is enough.
- Research done (the run in its chat, `ResearchCenter`): the marks of the pages run together into the sources, then the first sentence word by word. `matchedGeometryEffect` for at most 24 marks; words with a `TextRenderer`.
- A companion's first picture (`CompanionTalkView`): it lies down slightly turned with a white edge, sharpens with the steps that come from the picture model anyway, then straightens and the edge goes. Only the first one ever; later ones as in step 14.
- Days in a row (`JournalView`): today's square, then the ones before it one after another, back to the last gap, at most twelve. `phaseAnimator` with a delay per square.
- First launch (`FirstLaunch.phase == .leaving`): the last page of `StartView` goes dark except for its white button, and that button becomes the ask box while the light comes up, then Home. Once, on the very first opening.
- Tests: when each is due (first picture, gap in the days, first opening) as plain functions in HubKit.

''',
}
ROWS = '''| Error line coming up | the error | .34, .76 | one row |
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
'''
s = open(P).read()
for h, t in STEPS.items():
    if h in s:
        i = s.index(h); s = s[:i] + s[s.index('\n## ', i) + 1:]
    s = s.replace('## Motion: what moves it', t + '## Motion: what moves it', 1)
if '| Error line coming up' not in s:
    a = "| App growing out of a widget, going back into it | tap; finger from the bottom | iOS's own | none for the app |\n"
    assert a in s; s = s.replace(a, a + ROWS)
s = s.replace('Sixteen steps, each one shippable', 'Twenty steps, each one shippable').replace('11 to 16 build on 1, 2 and 6.', '11 to 20 build on 1, 2 and 6.')
s = s.replace('Drawn on `App12`, `App12p`, `App12o`, and `Outside12`.', 'Drawn on `App12`, `App12p`, `App12o`, `Outside12`, `States12` and `Duo12`.')
open(P, 'w').write(s); print(s.count('\n## '), 'Twenty steps' in s, 'States12' in s)
