# Flash-MoE: an all-in-one AI app for iPhone

One app for language models that run on the phone, on your own PC or in the cloud, with
pictures, websites, research, companions, a journal and a lot more. It's built for the
**iPhone Duo** (A20 Pro, 12 GB) and works on any iPhone with iOS 26. It started as a way to run
**Qwen4-35B-A3B**, a 35-billion-parameter model, entirely on the phone by reading its experts from
storage as each word needs them.

This page is the handover: read it once and you can carry on without the conversations it came
from. Everything was written and shipped from Linux, **without a Mac or Xcode**.

- [Where things stand](#where-things-stand) · [Start here](#start-here) · [Building and shipping](#building-and-shipping)
- [Checking without a Mac](#checking-without-a-mac) · [What's where](#whats-where) · [How the app works](#how-the-app-works)
- [Models and engines](#models-and-engines) · [What's known about the phone](#whats-known-about-the-phone) · [The features and their files](#the-features-and-their-files)
- [The PC app](#the-pc-app) · [Design](#design) · [Rules the app keeps](#rules-the-app-keeps) · [How the owner wants it done](#how-the-owner-wants-it-done)
- [Swift that won't compile](#swift-that-wont-compile) · [What's open](#whats-open) · [Older documents](#older-documents)

## Where things stand

*29 December 2026*

| | |
|---|---|
| Newest build on TestFlight | **1085** (commit `d9931fb`), out since 29 December, from [u-tek/Flash-iOS](https://github.com/u-tek/Flash-iOS) |
| Newest code | **`main` here**; finished features are gathered on a branch until they compile, then go to `main` |
| Does `main` compile? | Yes: `61495af` (build 1085 is that and notes), with Xcode 27 |
| Logic tests | 1,336 pass on Linux, 3 are skipped |
| PC app | 1.9, on Flash-iOS's [pc-app release](https://github.com/u-tek/Flash-iOS/releases/tag/pc-app) |

**In build 1076 to 1085, and nobody has reported back on it:**

- **Profiles** (`Hub/Profiles`, `HubKit/AppProfile.swift`): ask for a change in plain words and the app changes:
  colours, type, shapes, background, Home, places, buttons, rules, whole new pages and tools
- **The app runs itself** (`Hub/Itself`, `HubKit/AppSpeech.swift`): "turn on dark mode", "open my journal", typed
  or said, done without a model when it's simple. Hold two fingers on anything and say something about it
- **Accounts** (`Hub/Accounts`): one page for every service, with ChatGPT and OpenRouter by signing in
- **Interactive answers** (`HubKit/TouchCard.swift`): sliders, results, charts, timers and lists inside a reply.
  Also side questions, a new chat from any reply, a verdict after Compare, and **Auto**, which picks the smallest model that will do
- **Drawings, graphs, diagrams and small working pieces right in the reply** (`HubKit/InReply.swift` has the words models are told, `SVGDrawing`, `GraphFigure`,
  `SmallPage`; `Hub/Views/DrawnView.swift`, `GraphView.swift`, `Hub/Store/DrawingDesk.swift`). Open large they stand beside the chat on the unfolded Duo
- **Prompt builder** in Create (`PromptBuilderView.swift`)

**Also never tried on a phone** (the first four came with 1077, the rest with 1078):

- **Everything that left the phone** (`HubKit/SentLog.swift`): What was sent shows it word for word, and a chat can be **private** (`sealed` in the code), so nothing of it leaves except to the owner's PC
- **Memories say which chat they're from**, a reply says which it used, and **skills** are taught once (`HubKit/MemoryUse.swift`, `Skills.swift`)
- **Recordings know who says what**, and two voices talk a report or file through (`HubKit/WhoSays.swift`, `TwoVoices.swift`)
- **Journal:** a month on one page, and asking an earlier you (`HubKit/JournalMonth.swift`, `JournalEarlier.swift`)
- **Routines that start when something happens**, more for Siri and Shortcuts, and Speak for the Action button (`Hub/Routines/RoutineWatch.swift`, `Hub/Intents`)
- **Songs** in Create (`Hub/Music`, `ComfyEngine/…/Music`): ACE Music V1 Flash makes a song on the phone, up to ten minutes. Page, player and the chat
  tool `make_song` compile, and on a Mac the engine matches the original's own code on small random weights (`comfyengine-test.yml`). Nobody has heard a song from the real model yet

**New in build 1079, never tried on a phone either** (so are the drawings above):

- **Search in Chats finds everything**, by meaning too: chats, files, recordings, pictures and the journal behind its lock (`Hub/Find`, `HubKit/Finding.swift`, `FindIndex.swift`)
- **Quiz me**, with missed ones coming back, and **Test a new model**, judged blind (`Hub/Learn`, `HubKit/Quiz.swift`, `Exam.swift`)
- **To do** (loose ends in the code): what you said you'd do in chats, recordings and the journal, with your own sentence; one message a day at most, off until switched on (`Hub/Store/LooseEndDesk.swift`, `HubKit/LooseEnds.swift`)
- **Pages made in a profile** may see the owner's things, each page and kind asked for (`HubKit/PageData.swift`, `Hub/Profiles/ProfileData.swift`), and have no internet (`HubKit/PageWall.swift`, `Hub/Profiles/ProfileWall.swift`)
- **The phone helps the PC, and the PC's screen on the phone** (`Hub/PC/PCHelp.swift`, `PCScreenDesk.swift`, `PCScreenPage.swift`, `HubKit/PCAsk.swift`, `PCScreen.swift`, `PCRisk.swift`): needs PC app 1.9; the screen was never tried on real Windows
- **Tone** for GGUF models, in a chat's "…": Blunt to Kind, Calm to Lively, Serious to Playful, each with a stop measured for the model (`Hub/Mood`, `HubKit/MoodMeasure.swift`)
- **Long cloud chats cost less:** what changes (time, memories, skills, a site's files) goes with the message it belongs to and stays there, so a service can reuse what it
  has read. And the newest Claude models (`Hub/Store/CloudTalk.swift`, `HubKit/Asides.swift`, `ClaudeModels.swift`, `Seals.swift`). Never tried with a real key
- **Which source mattered**, which writes a reply again without each source, and **Check in my books**, which looks a reply up in the offline books (`Hub/Store/SourceTrials.swift`, `BookOpinion.swift`)
- **A wish becomes a build:** Claude Code on the PC makes the change, the phone shows every line, a yes builds it; and **videos** made on the PC (`Hub/PC/ChangeDesk.swift`,
  `ChangesPage.swift`, `VideosPage.swift`). Needs PC app 1.9; never tried with a real Claude Code or ComfyUI
- **A voice that talks rather than reads:** ZONOS3-Mini, to pick in Settings → Voice and for companions (`Hub/Tools/LivelyVoice.swift`, `VoiceEngine`). It's set for every
  sentence from what both sides say (`HubKit/SpeakingManner.swift`), and replies are written for it (`Prompts.livelyVoice`). Phonon stays the app's own choice

**New in build 1080, never tried on a phone either:**

- **The Duo opened and half open:** in a chat the page, file, sources or side question it goes with comes up on the other half; like a book, the journal has earlier years beside today, two models' answers have
  a page each and a song its lines; standing like a laptop, voice mode, songs, the PC's screen and pictures have their controls on the lower half (`Hub/Views/SourceColumn.swift`, `HubKit/Beside.swift`)
- **The Duo's back screen and its hinge:** large words, a picture, a code or a quiz for somebody opposite (needs iOS 27.1, a fully open phone and a running camera). Closing the phone muffles a song, and goes
  through a picture's versions (`Hub/Duo/BackDesk.swift`, `BackPages.swift`)
- **After dark** (`Hub/Mood/DarkDesk.swift`, `HubKit/AfterDark.swift`): a slider from Reserved to Flirty in normal chats, words only, for models on the phone and the owner's PC. Off at first.
  With the switch on, saying so in a chat ("After dark") brings its slider out (`AfterDark.isWanted`); models are only told what it is, never how it stands. In 1080 to 1082 Mood froze the app as soon as it was on

**New in build 1086, never tried on a phone either:** a simpler design as the owner approved it, and Stable Diffusion, both
Qwen 3.5 35B, Kokoro, the speed test, the first-start show and the old Mac files are gone.

**New in build 1081, never tried on a phone either:**
- **System prompts of your own:** for one chat or for every chat, kept under a name, and with a switch they stand in for the app's own (`Hub/Views/SystemPromptSheet.swift`,
  `Hub/Store/PromptShelf.swift`, `HubKit/SavedPrompts.swift`)

**New in build 1082, never tried on a phone either:**

- **Learning a language with a teacher** (`Hub/Learn/Learn*.swift`, `HubKit/Language*.swift`, `Words*`, `Reading*`, `Tone*`, `Stroke*`, `LearnBoards`): Diǎn for Mandarin, Tilde for Spanish. She finds out
  what somebody knows without asking for a level, opens with the one thing to do, and her exercises are new words, recalling, hearing, saying (with the pitch curve, never a mark), writing
  characters, stories, talks in a scene, gaps from one's own mistakes, and words in a photo. Since build 1084 also hearing the tones, character parts with the hinge, sentences by hand, a minute of falling words, a conversation heard again in one's own voice, and an audio lesson for the walk (`Learn*.swift`, `HubKit/Drill*.swift`). The language is the page's title, with a menu for the languages and the settings. Exercises lists all there is to do (`LearnExercises.groups`), Words shows the days and every known word, fading as it's forgotten. Code checks what a
  model says: readings, meanings and tones come from the dictionary, grammar from short rules in the language's pack. She only uses a model on the phone or the PC unless a cloud one is picked
  there. The word data is made by `tools/language`, lies in `language-data` with its credits and is downloaded when asked for (Mandarin 23 MB, Spanish 13 MB). The HSK list isn't in it, because nobody says who may pass it on

What every earlier build brought is in [docs/BUILD_NOTES.md](docs/BUILD_NOTES.md).

## Start here

1. Read this page, then `git log --oneline -40`. Commit messages say why, not only what.
2. `python3 tools/check/map.py` prints every app file with what it says about itself. Nearly all open with
   a few lines on what they're for: read those before the code, and keep them true.
3. `FlashMoE-iOS/Hub/Design/README.md` before touching how anything looks.
4. Fetch before you start and before you push: more than one session may be at work.

**The two repositories.** This one has the newest code. **Flash-iOS is still needed**: the app downloads from
its releases and from its code, so don't rename, empty or delete it, and don't rewrite its history.

| What | Where it's fetched from | Named in |
|---|---|---|
| Qwen4 35B, converted | release `model-qwen4-35b-a3b` | `Models/ModelCatalog.swift` |
| Z-Image, MOSS-Image, FLUX.2 klein in 4 bits | release `models-comfy-4bit` | `Hub/Diffusion/ComfyUIScreen.swift` |
| llama.cpp with Dory's patch | release `llama-b13361-dory2` | `LocalEngines/Package.swift` (with its checksum) |
| The PC app | release `pc-app` | `Hub/PC/PCViews.swift` |
| Words for learning Mandarin and Spanish | the folder `language-data`, at one fixed commit | `HubKit/LanguageMandarin.swift`, `LanguageSpanish.swift` (with size and checksum) |

## Building and shipping

Everything runs on GitHub's Macs, free because the repositories are public. `gh`'s REST calls work
(`gh api …`); its GraphQL ones may be refused where you are.

### A TestFlight build

Write what's new in `ci/whats_new.txt` (testers see it), then:

**The way that works today, through Flash-iOS.** `main` here continues Flash-iOS's `claude/iphone-duo`, so it
goes in without a merge. Signing and build numbers are set up there.

```bash
git commit -am "What changed [skip ci]" && git push origin HEAD:main
git push https://github.com/u-tek/Flash-iOS.git HEAD:claude/iphone-duo HEAD:claude/comfykit   # never with force

# 1. does it compile? about 10 minutes, once it has a Mac
gh workflow run ios-build.yml --repo u-tek/flash-ios --ref claude/comfykit -f runner=macos-26
# 2. build, sign, upload: 20 to 30 minutes, and Apple takes a few more
gh workflow run ios-release.yml --repo u-tek/flash-ios --ref claude/iphone-duo -f channel=testflight

REPO=u-tek/flash-ios tools/check/watch_run.sh <run id> release "error: |ARCHIVE FAILED|VALID|build-1"
```

**From this repository.** Three things first, or it fails:

1. **Secrets** (Settings → Secrets and variables → Actions; only the owner can add them): `ASC_KEY_ID`,
   `ASC_ISSUER_ID`, `ASC_KEY_P8`, `APPLE_TEAM_ID`. `DEVICE_UDID` is only for ad hoc builds, `HF_TOKEN` only for
   converting models. How they're made: [docs/IPHONE_DUO.md](docs/IPHONE_DUO.md).
2. **The build number.** It's the run's number + 1000, and runs start again at 1 here, so the first build would be
   1001. TestFlight wants one above 1085: in `.github/workflows/ios-release.yml`, raise the `1000` in
   `build="$((GITHUB_RUN_NUMBER + 1000))…"` to `2000`.
3. **The branch.** Run it with `--ref main`; the automatic release on a push listens to `claude/iphone-duo` only.

Things to know about releases:

- `VALID` in the log means testers can install it. The build also becomes the release `build-<number>` with an
  IPA for sideloading; the newest is always `releases/latest/download/FlashMoE.ipa`.
- Release runs wait for each other, and a third one replaces the second.
- **GitHub is short of Macs with Xcode 27.** After about 15 minutes without one it drops the job: *cancelled, 0
  steps*. That isn't a build failure; `watch_run.sh` starts it again by itself. (So stop that script before you
  cancel a run on purpose.)
- `409` and `422` lines about encryption and notes in a good release's log are normal.
- Other switches of `ios-release.yml`: `status=true` (which builds testers have, and the crashes they sent; under
  a minute, no Mac), `hold=true` (only build) and later `archive_from=<run id>` (sign and send that one),
  `signing_check=true`, `channel=adhoc`, `entitlements=debug-memory`.
- **Always put `[skip ci]` in the commit's title.** Without it a push starts every check whose files changed, and on
  `claude/iphone-duo` a release.

### The other things that are built

| What | How | Then |
|---|---|---|
| llama.cpp for the phone | `llama-engine.yml` (`build=false` only checks that its GPU code compiles) | put the new address, size and checksum in `LocalEngines/Package.swift` |
| The PC app | `pc-app.yml` | replaces the `.exe` on the `pc-app` release; version 1.<run number> |
| Qwen4's files | `qwen4-convert.yml`, `tools/qwen4/README.md` | sizes go in `ModelCatalog.swift` |
| The picture models' files | `comfy-models.yml`, `tools/comfy/convert_dit_4bit.py` | sizes go in `ComfyUIScreen.swift` |

The rest of `.github/workflows` are tests: each says at its top what it compares. They need Macs and time; run
one only when you changed the engine it's about (`qwen4-engine-test`, `comfyengine-test`, `local-engines-test`, …).

### When it crashes on the phone

In the app: Settings → Developer → Logs → Previous run → Copy. The log survives a crash and holds memory, pages and
what the engines did, never what was written. For a crash report: `tools/ci/crash_summary.py <report.ips>`. Names
for its addresses: `FlashMoE-dSYMs.zip` from that build's release, then
`llvm-symbolizer --obj=<the dSYM's binary> --demangle --inlines 0x1000<offset>`.

## Checking without a Mac

A compile on GitHub costs 10 minutes and a place in the queue, so find what you can first. All of these are in
`tools/check` and run on Linux.

| | What it does | Takes |
|---|---|---|
| `hubkit_linux.sh [--filter Companion]` | HubKit's tests, all but those that need Apple's networking. 1,336 pass, 3 are skipped | 1 min, then 15 s |
| `hubkit_types.sh` | type-checks all of HubKit. One line is always there: `URLSession` has no member `bytes` | 30 s |
| `voice.sh <mlx-swift> <model> [golden]` | builds `VoiceEngine` here and compares it with the original on the real model (`tools/voice/golden.py`) | 30 min the first time, then 10 |
| `all.sh [last good commit]` | eleven checks that read the app's code as text | 5 s |
| `watch_run.sh <run> <job> <pattern>` | follows a run on GitHub | |
| `map.py [folders]` | the file map | 1 s |
| `python.sh` | the page Python runs in and its installer, with the real Pyodide and PyPI, in Chromium | 2 min |

The first two need Swift 6.2: the `swift:6.2` Docker image, or `SWIFT_BIN=/path/to/usr/bin`. (Without Docker, the
image's layers can be fetched with `curl` from `registry-1.docker.io` and unpacked.)

`all.sh` guesses, so it also names things that are fine. **Look at what's new compared with before your change.** What
it says when all is well: `observed: 0`, `empties: 0`, nothing under `leaves` and `widths`, 24 `twice in` lines, no `type twice`, no `no SwiftUI
import`. `members`, `names`, `enums`, `once` and `assigned` always have a list.

| Check | Finds |
|---|---|
| `enums` | a `case` that doesn't exist, or a `switch` that leaves one out |
| `members`, `names` | a member a type doesn't have; an initialiser called with the wrong labels |
| `bindings`, `scope`, `assigned` | a `$name` or `name =` without its `@State` |
| `dups` | two types or functions with one name; SwiftUI used without its import |
| `observed` | two variables on one line in an `@Observable` class |
| `empties` | `.task` or `.onAppear` on something that can be empty: it never runs |
| `once` | a `static let` whose setup comes back to itself: it hangs |
| `leaves` | a network call the outbox doesn't know of: send it with `.leaving(...)`, or add it to the list in `leaves.py` with the reason |
| `widths` | a measured width that what's inside is made from: without `minWidth: 0` it can widen itself for ever, and the app stands still (Mood with After dark on, builds 1080 to 1082). Heights do the same without `minHeight: 0`, and the check doesn't look for those |
| `removed` | names that are gone since that commit but still used |

ComfyKit and ComfyEngine can be type-checked on Linux too, against MLX built from source; that setup isn't in the
repository. For the PC app: `cd pc && go vet ./... && go test ./...`.

## What's where

```
FlashMoE-iOS/          the app (project.yml is the project: XcodeGen makes the Xcode one in CI)
  App/  Views/         start, root view
  Hub/                 nearly all of the app, by feature (see the table further down)
    Store/             state and services: chats, models, settings, what's running
    Views/             pages and what they're made of
    Design/            the look: Theme, Components, the light, how warm the phone is
    Providers/         one file for each way to get a reply on the phone
    Tools/             what models can do: web, files, SSH, calendar, alarms, voice …
  HubKit/              the logic without UI, with its tests: agent loop, the cloud APIs' formats, prompts,
                       Markdown, memory sums, companions, journal, profiles … Put new logic here
  Models/  Services/   the lists of models, downloads, Hugging Face
  Diagnostics/         memory, log, the report you can copy
  LocalEngines/        llama.cpp (GGUF) and MLX
  ForgeEngine/         Qwen4 35B "Fast": ANEMLL Forge's engine, Neural Engine and GPU together
  FlashMoEEngine/      wraps metal_infer for the app; Bridge/ is its Swift side
  ComfyKit/            ComfyUI's server, in Swift
  ComfyEngine/         ComfyUI's model nodes on MLX: Z-Image, MOSS-Image, FLUX.2 klein; the music engine
  VoiceEngine/         ZONOS3-Mini on MLX, the lively voice
  ZimKit/              reads offline Wikipedia (.zim)
  Shared/ StatusWidget/  widgets, Live Activity, Dynamic Island
metal_infer/           the app's own engine: Metal, experts from storage (infer.m, shaders.metal, qwen4_*.inc)
pc/                    the Windows app (Go)
tools/                 check/ (above), ci/, qwen4/, comfy/, llama/ …
ci/                    signing, App Store Connect, whats_new.txt
docs/                  build notes, setup, design round 12, the engine's history
```

New files under the app's folders are picked up by themselves; a new top-level folder or package goes in
`project.yml`.

## How the app works

- **`HubServices.shared`** (`Hub/Store/HubServices.swift`) owns everything that lives as long as the app: `engine`, `store`
  (chats), `providers`, `tools`, `runner`, `mcp`, `projects`, `router`. Siri and Shortcuts use the same one.
- **A reply:** the ask box → `ChatRunner` (`Hub/Store/ChatRunner.swift`) builds a `ChatRequest` with the system prompt for
  the mode (`HubKit/Prompts.swift`) and the tools → `ProviderFactory` turns the `ModelRef` into a provider → `HubKit/Agent.swift` runs
  the loop: stream, run tools, again. One reply is written at a time, for the whole app; more wait in line.
- **Providers:** the cloud formats are in HubKit (`OpenAIWire`, `AnthropicWire`, `GeminiWire`, `ResponsesWire`); on the phone
  `LocalEngineProvider` (own engine), `LocalModelProvider` (GGUF, MLX), `ForgeProvider`, `AppleIntelligenceProvider`; the PC is
  `Hub/PC/PCProvider.swift`. A single question outside a chat: `OneShot(provider:model:).ask(…)`.
- **When a reply goes wrong:** `GoingOn.swift` says what stopped it and goes on from the same word; `Circles.swift` notices a model
  that repeats itself; `Fixes.swift` is the one button next to an error; `LeftOff.swift` picks up what was cut off when the app closed.
- **Pages:** `AppPage` (`HubServices.swift`) lists them, `PageView` (`Navigation.swift`) draws them, `AppRouter` moves between
  them. Home is the root, no tab bar. **There's one ask box for the whole app** (`AskBar.swift`); a page fills it in through
  `AskStage`, and `AppPage.hasAskBox` says which have it.
- **What can't be brought back asks first**, with one question for all (`asksToDelete` in `Hub/Design/Components.swift`), or has Undo over the ask box
  (`AskStage.say(_:undo:)`). In a sheet it's always the question: the Undo would be behind it.
- **Settings:** fifteen rows, a page each. Every setting is one line in `HubKit/SettingsIndex.swift` with its page, which also feeds the
  search; its id is saved in profiles and commands, so it stays. The list is `SettingsView.swift`, the pages `SettingsPages.swift` and
  `Hub/PC/ComputersPage.swift`, the rows `SettingsPieces.swift`; what only the app knows is in `SettingsDesk.swift`.
- **Names:** the words on the screen changed in 1086, ids and types didn't (`tonight` is Routines, `sealed` is Private, `Mood` is Tone, `outbox` is What was
  sent). When something gets a new name, add the old one to `AppPlace.names` or `AppSpeech.was`, so that saying it still works.
  In a chat that has begun a page's name alone ("what was sent") is a question to the model and not a command (`AppSpeech.inTalk`); "open …" always is one.
- **Routines** start at a time or when something happens. What the app sees itself goes through `RoutineWatch.shared.ready(…)`, `.file` or `.pc`; `RoutineLog` decides which routine that
  starts and holds back (never twice for the same thing, pauses, slower after failures). What only Shortcuts is told goes through `RunRoutineIntent`.
- **Kept on the phone:** chats, attachments, companions and the journal are JSON files in Application Support/Hub (`HubPaths`), out of
  backups. Models, LoRAs and the workspace are in Documents, visible in Files. Keys are in the Keychain. Quizzes are in `quizzes.json`, the exam in `exam.json` and saved system prompts in `prompts.json`, in the same folder.
  A store with one file keeps it in a `KeptFile` (`Hub/Store/KeptFile.swift`, `HubKit/SafeFile.swift`): one that can't be opened yet is waited for, one that can't be read is put aside as `.unread`, and neither is written over.
- **Only one big model is in memory at a time.** `MemoryRoom` (`Fixes.swift`) and `HubKit/ModelFit.swift` decide what fits; pictures
  unload the language model first.
- **What waits for what:** `PhoneWork.isTaken` is a picture or a song, everything waits for those; `PhoneWork.isMaking` adds an answer that's being written again (`TrialDesk`),
  only what the app does by itself waits for that.
- **A system prompt that stands alone** leaves out the app's own, the profile's, the date, memories and skills. The project and how the tools work stay in, and voice mode and After dark keep their rules (`ChatRunner.isAlone`).
- **A cloud chat's instructions never hold anything that changes.** Time, memories, skills and a site's files go with the message they belong to and stay there
  (`Hub/Store/CloudTalk.swift`, `HubKit/Asides.swift`), or the service charges for reading the whole chat again. `ClaudeModels.swift` decides by name how a Claude model is asked;
  `Seals.swift` leaves out signed thoughts whose conversation has changed.
- **In the background** iOS gives half a minute; `BackgroundWork` and `BackgroundRun` ask for more, a Live Activity shows it, and a reply on
  the PC goes on without the phone.

## Models and engines

| Engine | Runs | Notes |
|---|---|---|
| **Own engine** (`metal_infer`) | Qwen4 35B | Core in memory, experts from storage; keeps the most used ones, up to 2 GB (`expert_ram.inc`). Qwen4's 11.5 GB n-gram table is only looked up in its file |
| **Forge** (`ForgeEngine`) | Qwen4 35B **Fast**, 28.8 GB, 2.75 bits | iOS 27 and A20 Pro. Neural Engine and GPU share the work, and a small model guesses ahead. Takes photos, which the regular one doesn't. Pinned to one commit of `anemll/Qwen4-35B-A3B-CoreAI-ANE` |
| **llama.cpp** b13361 | any GGUF | Own build, for Dory's loops (`tools/llama/dory2-b13361.patch`). Guesses ahead from the chat itself |
| **MLX** 0.33 | any MLX folder | Also learns the owner's way of writing (LoRA, `MLXTrainer.swift`) |
| **ComfyEngine** | Z-Image Turbo, MOSS-Image, FLUX.2 klein | Checked against ComfyUI's own code. ComfyUI's real web app runs on the phone on top of it |
| **VoiceEngine** | ZONOS3-Mini (1.12 GB, about 1.6 GB of memory) | A port of Zyphra's own MLX version. On the GPU, so not in the background; Phonon speaks then, when there's no room beside the chat's model, and for ten minutes when it's slower than 0.6 of what's heard |
| **Apple** | Apple Intelligence | |

- **The recommended list** is `Models/SuggestedModels.swift`; the screens follow it. A pick names one exact file, its size and how it uses memory, so
  the fit badges are right. Published scores are in `HubKit/ModelScores.swift`.
- Everything downloads from Hugging Face or GitHub **without a token**, resumes, and survives the app closing (`DownloadManager.swift`).
- **Context:** automatic up to 32K for GGUF and MLX (`ContextChoice`, `ContextWindow`), 8K for the 35B models. A reply gets up to a
  quarter of it, at most 8192 tokens; a website gets all that's left.
- **Songs:** `SongPlayer` plays for the whole app, one song at a time, also with the phone locked. Whatever else makes or takes sound calls `SongPlayer.makeWay()` first. Calls, headphones and the lock screen for songs, audio lessons and talks heard again are in `Hub/Tools/PhoneSound.swift`.
- **Another way:** a tapped word is a link of the app's own (`word:12`). `ReplyWords` finds the token under it, `ChatRunner.goAnotherWay` writes on from there, and the versions are in `Message.ways`. Only the own engine, GGUF and MLX give scores. They're kept in a `.words` file beside the chat and deleted with it.
- **Tone** (`Hub/Mood`, GGUF only; a page of the chat's "…"): a direction per mood is added to the middle layers while the answer is written (`LlamaMoods`), never to the thinking. All in the
  middle: no call is made for it. Directions and stops are found once per model, on the phone, in some minutes, and kept in `moods/`: `MoodMeasure` pushes until the text falls
  apart (`FallingApart`), goes well below, and longer replies have to hold 25% past every stop. Only kinds in `MoodVectors.engines` may be read, any other stops the app: look for
  `t_layer_inp` and `build_cvec` in llama.cpp's `src/models` first. Change the sentences or the arithmetic: raise `MoodFile.version`.
- **Which experts wrote a reply:** `ChatRequest.draws` names the chat it counts for. The counts are in Application Support/Hub/experts. ForgeCore differs from ANEMLL's only in the lines marked "expert use" and in `q4_expert_use.h`: put them back after an update of Forge.
- **Nothing you touch lies on the fold, flat or partly folded.** New pages use `TwoSides(…, open: true)`, `FoldGrid` (as many columns on each side, all as wide) or `TileGrid` (`WorkspaceView.swift`, each side filled). `clearOfFold` and `readableOffFold` only keep off it when the phone is partly folded, or flat as well with `flat: true`. Apple's interfaces for it came with Xcode 27.1, so **a compile check on `macos-26` only sees the half without a fold**; the other half needs the `xcode-27` runner.
  `\.fold` is where the phone is folded now, `\.crease` where it would be, flat as well: only a border between two things stands on the crease, and `TwoSides(open: true)`, `FoldGrid` and `TileGrid` go by it. What stands beside a chat follows from the chat
  (`BesideKind`, `BesideChat`); one thing at a time (`AskModel.alone`), and what came up by opening the phone goes when it's shut (`cameByOpening`).
- **The line being sung** is worked out from the length of the lines (`SongWords`): the music model gives no times.
  Create opens on the side it was last on (`WidgetShelf.side`): code that means the pictures sets the side before it opens `.create`.
- **Pictures:** MOSS-Image draws in 4 steps with its quick LoRA (28 without). Its edit LoRA is what keeps a companion's face alike.

## What's known about the phone

Measured on the owner's iPhone Duo with builds up to 1067, unless it says otherwise.

| | |
|---|---|
| Memory | 11.3 GB, and **the app may use 6.0 GB** under TestFlight, with both memory entitlements in place |
| Game Mode | iOS then allows 8 GB. The switch is in the app since 1071; **nobody has reported back on it** |
| GGUF files | mapped, so they hardly count towards the limit; what ends it is the phone's own memory. **MLX copies its weights** into the app's |
| Memory speed | 96 GB/s |
| Qwen4 35B, regular | 6.6 to 7.6 tokens a second in build 1067; the owner later saw about 4. 53 to 59% of the experts were found in memory, and waiting for storage took 44 to 55 ms a word |
| Bonsai 27B, 1 bit | 5.9 to 12.1 tokens a second |
| Qwen3.5 0.8B | 58 to 62 tokens a second |
| MOSS-Image, 1024 × 1024, 28 steps | 808 seconds, before the 4-step way |

**The screens.** Folded (the cover): 466 × 678 points, with the clock and battery in a column on the right (`\.isCover`). Unfolded:
about 951 × 669, `horizontalSizeClass == .regular`, 84 points kept free on the right. Type steps up two sizes there. An app only
fills the inner screen when it's built with Xcode 27.

## The features and their files

All under `FlashMoE-iOS/`; `HubKit/X.swift` is short for `HubKit/Sources/HubKit/X.swift`, and a name alone is in `Hub/Views`. The logic of most is
in HubKit under a similar name.

| Feature | Files |
|---|---|
| Home, what to do next | `Hub/Views/HomeView.swift`, `Hub/Store/HomeShelf.swift`, `WhereItGoes.swift`, `Resume.swift` |
| Chats, queue, projects, the list | `HubChatView.swift`, `MessageView.swift` (`ReplyRow`: what stands under a reply), `ChatMenu.swift` ("…" at the top of a chat), `ModelMenu.swift` (the model's name, the models by where they run), `ChatRows.swift`, `Hub/Store/ConversationStore.swift`, `InboxState.swift`, `ProjectStore.swift` |
| Finding anything by meaning, and the `find` tool | `Hub/Find` (`FindKeeper` updates it when idle, `FindShelf` the two files, `MeaningModel` Apple's language model), `HubKit/Finding.swift`, `FindIndex.swift` |
| A picture for every chat | `HubKit/ExpertPicture.swift` (the maths), `Hub/Store/ExpertShelf.swift` (the counts), `Hub/Views/ChatPicture.swift`; counted in `FlashMoEEngine.m` and `ForgeCore/q4_expert_use.h` |
| Watching the model think and write | `LiveWindow.swift`, `Hub/Store/LiveWork.swift`, `HubKit/LiveDraft.swift`, `LetterPace.swift` |
| Answers with sources, doubted words | `AnswersView.swift`, `Hub/Store/AnswerEngine.swift`, `HubKit/Doubt.swift` |
| Which source mattered; Check in my books | `TrialSheet.swift`, `Hub/Store/SourceTrials.swift`, `HubKit/SourceTrial.swift`; `OpinionSheet.swift`, `Hub/Store/BookOpinion.swift`, `HubKit/SecondOpinion.swift`; both compare with `Meaning.swift` and `Quantities.swift` |
| Changes to the app; videos made on the PC | `Hub/PC/ChangeDesk.swift`, `ChangesPage.swift`, `HubKit/PCChange.swift`, `pc/wish.go`; `Hub/PC/VideosPage.swift`, `PCVideos.swift`, `pc/video.go` |
| Tap a word, another way | `WordPanel.swift`, `Hub/Store/WordDesk.swift`, `WordBook.swift`, `Hub/Providers/WordEnds.swift`, `HubKit/OtherWords.swift`, `Ways.swift` |
| Deep research with quotes that are checked | `Hub/Research`, `HubKit/Research.swift`, `Receipts.swift` |
| Overnight work, reading books, a model that writes like you, an exam's answers | `Hub/Night` |
| Websites, apps and games made in a chat | `Hub/Make`, `HubKit/Building.swift`, `SiteDesk.swift`, `PageWriting.swift` |
| Pictures: Create, editor, LoRAs, ComfyUI | `Hub/Diffusion`, `PictureEditor.swift`, `ComfyKit`, `ComfyEngine` |
| Songs (the third side of Create) | `Hub/Music`: `SongsPage`, `SongPieces` (wave, card, download), `SongMaker`, `SongPlayer`, `SongModel`, `MakeSongTool`; `HubKit/Songs.swift`, `SongSound.swift`; `ComfyEngine/…/Music` |
| The Duo's fold: what keeps clear of it, pages with two sides | `Hub/Duo/FoldEye.swift` (the only file that asks iOS), `FoldLayout.swift` (the pieces), `HubKit/Fold.swift` (the numbers) |
| Half open: beside a chat, like a book, like a laptop | `SourceColumn.swift`, `HubKit/Beside.swift`; `Hub/Journal/JournalYearsSide.swift`; `CompareView.swift` (`book`); `VoiceModeView.swift` and `PictureEditor.swift` (`standing`); `Hub/Music/SongStand.swift`, `HubKit/SongWords.swift`; `Hub/PC/PCDeck.swift`, `HubKit/PCPointer.swift` |
| The Duo's back screen, and the hinge as a control | `Hub/Duo/BackDesk.swift` (on, off, the camera), `BackPages.swift` (its pages), `HubKit/BackScreen.swift`, `HingeControl.swift` (the rules); `FoldEye.swift` asks iOS |
| Companions | `Hub/Companions`, `HubKit/Companion*.swift`, `PhotoWords.swift`, `Intimacy.swift` |
| Journal with charts and Face ID, a month on one page, asking an earlier you | `Hub/Journal`, `HubKit/Journal.swift`, `JournalMonth.swift`, `JournalEarlier.swift` |
| Sleep and steps from Health in the journal | `Hub/Journal/HealthDays.swift`, `HubKit/JournalHealth.swift` |
| To do (loose ends in the code) | `Hub/Store/LooseEndDesk.swift`, `Hub/Views/LooseEndsView.swift`, `HubKit/LooseEnds.swift`, `LooseReading.swift`, `NamedDay.swift` |
| Voice mode, dictation, read aloud | `VoiceModeView.swift`, `Hub/Itself/VoiceStage.swift`, `Hub/Tools/Hearing.swift`, `SpeechModel.swift`, `NaturalVoice.swift`, `VoicePlayer.swift`, `LivelyVoice.swift`; `HubKit/LivelyVoices.swift`, `SpeakingManner.swift` |
| Recordings with chapters and who says what | `RecorderPage.swift`, `RecordingPage.swift`, `Hub/Store/Recordings.swift`, `Hub/Tools/SpeakerModel.swift`, `HubKit/Chapters.swift`, `WhoSays.swift` |
| Quiz me, with missed ones coming back | `Hub/Learn/QuizStore.swift`, `QuizViews.swift`, `QuizTool.swift`, `HubKit/Quiz.swift` |
| Two voices talk a report, file or recording through | `Hub/Tools/TalkMaker.swift`, `RecordingSound.swift` (plays a file that's still growing), `HubKit/TwoVoices.swift` |
| Widgets the AI makes and edits | `Hub/Widgets`, `HubKit/Widgets.swift`, `Shared`, `StatusWidget` |
| Browser the agent can drive | `Hub/Browser` |
| Offline Wikipedia and survival kit | `Hub/Offline`, `ZimKit` |
| Your computers: the page, SSH, coding agents, console | `Hub/PC/ComputersPage.swift`, `Hub/Tools/SSH.swift`, `PCAgents.swift`, `PCAgentsView.swift`, `ConsolePage.swift` |
| Routines, notifications you can answer | the page is `Hub/Night/TonightView.swift` (its id is still `tonight`), a routine's card `Hub/Routines/RoutinesView.swift`; `RoutineWatch.swift` starts them when something happens; `HubKit/RoutineText.swift`, `RoutineStart.swift`, `RoutineLog.swift`, `Hub/Store/NoticeDesk.swift` |
| Models page, speeds, PC against phone | `ModelsPage.swift`, `ModelRows.swift`, `Hub/Store/ModelShelf.swift` |
| Compare | `CompareView.swift`, `HubKit/Comparing.swift`, `VerdictCard.swift` |
| Test a new model (the exam), judged blind | `Hub/Learn/ExamStore.swift`, `ExamViews.swift`, `Hub/Night/Tonight.swift` (asks the questions), `HubKit/Exam.swift` |
| Memory of what you've told it, which chat it's from, which a reply used | `Hub/Store/MemoryStore.swift`, `MemoryRows.swift`, `HubKit/Memories.swift`, `MemoryUse.swift` |
| Python, and packages the owner said yes to | `Hub/Tools/CodeTools.swift`, `PythonShelf.swift`, `Hub/Views/PythonRows.swift`, `HubKit/PythonPackages.swift` (what code needs), `PythonPage.swift` (the page, the installer) |
| System prompts: a chat's, every chat's, the saved ones | `Hub/Views/SystemPromptSheet.swift`, `Hub/Store/PromptShelf.swift`, `HubKit/SavedPrompts.swift` |
| Skills taught once | `Hub/Store/SkillStore.swift`, `SkillEditor.swift`, `HubKit/Skills.swift` |
| Spending, Hide personal details (the shield) | `Hub/Store/Spending.swift`, `HubKit/PrivacyShield.swift` |
| What was sent (the outbox), private (sealed) chats | `OutboxView.swift`, `Hub/Store/Seal.swift`, `HubKit/Sealing.swift` (what a sealed chat may do), `Leaving.swift` (the way out for requests), `SentLog.swift`, `SentWords.swift` |
| Adding anything (key, server, PC, old chats) | `Hub/Add` |
| How warm the phone is, in the model's menu and Developer | `Hub/Design/HeatGauge.swift` |
| Shortcuts, Siri, Focus, the Action button | `Hub/Intents` (`HubShortcuts` has the ten iOS allows), `Shared/WidgetIntents.swift` (`TalkIntent`, the Speak control), `Hub/Itself/PhoneLock.swift`, `HubKit/SiriWords.swift` |

**The tools models have** are registered in `Hub/Tools/BuiltinTools.swift`: web search and pages, the workspace's files, Python,
GitHub, SSH, skills you taught (`skill_save`, `skill_read`; `SkillStore.fitting` decides which go with a chat), calendar and reminders, alarms and timers, weather, places, contacts, messages and mail (only you can send), scanning,
translation, photo search, offline books, the browser, pictures, widgets, your Shortcuts, MCP servers, and the app itself.
Small models get a smaller set (`compactSet`): whole words in `HubKit/ToolWords.swift` decide which, and `InReply.aside` takes the builder, Python and the web away while
something drawn is asked for. Cloud models keep their tools the whole chat, or caching would start over.

**Websites** come two ways: a model on the phone writes the files in its reply and the app takes them out (`.reply`); a cloud model uses
the file tools (`.tools`). Either way the app opens the page unseen, presses its buttons and has the model fix what broke (`SiteTester`).

## The PC app

`pc/` is one Windows program, Go without a framework. It runs a language model and ComfyUI for the phone, so replies go on
with the phone asleep.

- **Language:** its own llama.cpp (b13361, Vulkan) with Qwen3.5 4B, 9B or 35B or any GGUF, or what it finds running: Ollama, LM Studio, or
  [Strata](https://github.com/Niko1221/Strata) on port 8080. Strata is the likely way to run Qwen4 35B well on an 8 GB card; the PC app asks it to
  let go of the graphics card before a picture. That was tested with a stand-in, never with Strata itself.
- **Safety:** it listens on the computer itself and its Tailscale address only (port 8799), and every request needs the key from pairing.
- **The phone's side** is `Hub/PC`. The PC is used whenever it answers; otherwise a model on the phone stands in. A reply is a *job* there, so it's
  still being written when the phone comes back. What arrives while the app is closed waits in an outbox.
- **Claude Code asks the phone** (`pc/phonehelp.go`): `FlashMoE-PC.exe phone` is a small MCP server, added with the command on the PC's page. This
  computer only, a key of its own, five minutes for an answer
- **The screen** (`pc/screen.go`, `screenrisk.go`, `screen_windows.go`): off until it's switched on at the PC, a sign while it's on, Ctrl+Alt+Esc or the
  PC's mouse stops it. The risky words are kept twice, there and in `HubKit/PCRisk.swift`: change both, a test compares them
- **A wish** (`pc/wish.go`) gets a copy of this repository of its own, and only what's in its list `commands` is started. It needs Git, GitHub CLI and Claude Code on the PC, signed in;
  for Claude and the tests git and gh aren't. The tests do run what Claude wrote before anyone has looked. **Videos** (`pc/video.go`): Wan 2.2 5B in ComfyUI, 18.8 GB, downloaded only after a tap
- Tailscale was tested on Windows with a real client, and the phone's network rules in the simulator (`tailnet-test.yml`).

## Design

The how is in [`Hub/Design/README.md`](FlashMoE-iOS/Hub/Design/README.md). Values live in `Theme.swift` (`Palette`, `Typography`, `Space`,
`Radius`, `Size`, `Motion`), pieces in `Components.swift` and `SettingsPieces.swift`. Use them; a screen shouldn't have colours or
sizes of its own. Since profiles, `Theme` reads `Skin.swift`, so a hard-coded value also breaks those.

What was settled over twelve rounds of sketches (the last is playable: `docs/design/round12`):

- **Monochrome.** Colour only in status dots, gauges, the light behind the ask box and the services' own logos. **No purple**, no
  rainbow, no orbs, no serif display type.
- **No flavour text.** No one-liners, no captions that repeat what's visible. Words are for errors, costs, live status and labels.
- Liquid Glass only on what floats: the ask box, menus, the model's name.
- No tab bar, no thumbs, no model name under replies, the same menu and the same ask box everywhere.
- It should feel like an app, not a list of taps: things open where they are, and moving parts carry over from one page to the next.
- The light and animations rest when nothing happens and step back while a model needs the GPU. Reduce Motion is honoured.
- On the unfolded Duo, navigation is on the right edge, attached to the bezel, with even padding. Side panes can be put away.
- Clipped, overlapping or badly padded things are noticed at once. Check both Duo screens in your head for every layout change.

## Rules the app keeps

Don't loosen these without the owner asking for exactly that, and some not even then.

- **Private stays private.** Nothing typed or said leaves the phone before it's sent. A chat with a model on the phone or the PC never goes to a cloud
  model by itself, not in Compare, not through Auto, not through memory. The journal is only ever read by a model on the phone or the PC.
  A skill taught to a private model stays with private models until the user turns on "Cloud models too". `MemoryStore.chat` is the one place that says whether a chat's
  name may be shown as a memory's source: companions', widgets' and profiles' never are. "Ask an earlier me" only shows sentences that stand word for word in an entry
  up to that day (`JournalEarlier.read`); a model points at them and never speaks as the user.
- **Pages that stay here** (`AppPage.staysHere`, in `TouchSay.swift`): the journal, companions, Memory, What was sent, Hide personal details, To do, private chats, chats a model on the phone or the PC
  answered, talks two voices had about something private, and a profile's page that may see something private. What stands beside the page counts too.
  Whatever takes something from the screen or from an answer and asks a model asks there first. `resolvedDefault()` is a cloud model as soon as there's an account.
  A quiz about a private chat is written and marked on the phone or the PC. An exam question from a private chat, or one that names someone, never goes to a cloud model
  (`ExamStore.ask`), and an exam with a cloud model only starts after its owner agreed to where it goes and about what it costs.
- **What the search knows stays here.** Its index goes to no model, log, Spotlight or backup. The journal has an index of its own with its protection; while its lock is
  shut the results only offer to open it. `find` never looks in the journal, companions or sealed chats, and shows private chats only to private models.
- **Pages made in a profile never get the internet.** What they see of the owner's own is allowed per page and kind by the owner's tap, never travels with a shared
  profile, and after anything private `hub.ask` only goes to the phone or the PC. Adding or changing something asks every time.
- **Health is only read, and never kept:** not in a file, an export, the log or the outbox (`SentFrom.hides`), and never for a cloud model. Loose ends from the journal
  stay behind its lock and never come as a message.
- **Python installs nothing by itself.** It asks for each package, never unattended, and its page gets everything from the app (`python://phone`), so a package has no way to send the workspace's files anywhere.
- **`make_song`** never makes a song in a named person's voice (`Songs.asksForSomeonesVoice`), and a song from a private chat keeps its words away from cloud models.
- **Somebody else's words never act.** A routine started by a message, a mail, a file, an event's title or what a report found always asks first, whatever its switch says, and nothing is
  learned about the user from it (`RoutineLog.isRun`). A cloud model is only told that a picture, a song or a private report is ready.
- **A locked phone:** the journal can only be added to, "Remember" asks to unlock, and a question through Siri gets no memories, files, photos, contacts or computers (`PhoneLock`, `SiriWords.isKept`).
- **What leaves is written down.** A request with something of the user's in it goes out through `URLRequest.leaving(...)` or is noted with `SentLog.shared.leaves(...)`. Only
  the page What was sent reads it: no model, no tool, not Developer. Keys are struck out before anything is written.
- **The learner's voice stays on the phone.** Recordings of a talk lie in protected files outside the backup (`LearnTakes`), are never sent or given to a model, and are deleted when the talk is put away unless they were kept.
- **Private chats** (`sealed` in the code): where one may go is decided by `Sealing.may` and nowhere else. Work done for a chat runs in `Seal.work(chat)`; a row or picture that shows a sealed chat's
  words gets a `SealedMark`; a new tool isn't given to sealed chats until it's on the list there. The app and its models can make a chat private, only the switch Private in the chat's "…" turns that off.
  What an After dark chat may do is `Sealing.may(_:dark:_:)`, its tools are `darkTools`. Anything new that shows, keeps or hands on a chat's words asks `isDark`, and anything new that draws in a reply checks `isAfterDark`.
- **"Memories used" never guesses:** a memory counts only for words nobody else in the chat had said, and nothing is claimed when the app can't read all the model read.
- **Other people's voices aren't kept.** What tells speakers apart is thrown away with the answer; only names that were typed are offered again. A talk of two voices is
  never spoken by a voice that costs money.
- **Logs** hold no messages, prompts, searches or device names. Browser history, the photo index and training data stay on the phone.
- **Pictures are never sexual or suggestive**, on the phone or the PC, whatever a prompt or a setting says. Every way to a companion's
  picture goes through `CompanionPhoto.allows` / `checked`, and `mayDraw` in `pc/safety.go`. That stays as it is.
- **What a model draws in a reply gets nothing:** no internet, no way to the app, no storage, also when it's opened large (`SmallPage`, `ArtifactContent.isClosed`). It goes through
  `InReply.mayShow` first, which holds the rule on pictures. Where only words fit (search, titles, notifications, speech) a reply goes through `InReply.plain`.
- **Companions are adults**, never real people, say they're an AI when someone sincerely asks, and never make the user feel guilty for being away.
- **Explicit talk** is words only: off by default, switched on per companion after a date of birth that makes the user 18, only with a private model,
  never in notifications, widgets or memories (`HubKit/Intimacy.swift`). It's in for the owner's own testing; **take it out before
  anyone else gets the app** or it goes to the App Store.
- **After dark** is the same for normal chats: the same age check and bounds (`Intimacy.bounds`), a switch only a finger turns (`AppGuard`), and a chat that was used off Reserved stays sealed
  for good (`Conversation.isDark`), with no pictures, drawings, pages, sharing or memories. Take it out together with explicit talk.
- **The back screen** is off until its button is tapped and shows only what was picked by hand. Its camera has no output, so nothing can be kept, looked at or sent, and it stops when it's switched
  off, the page or the app is left, or the phone is shut.
- **Sending asks first:** messages, mail, deleting, pushing, running things on a computer. After a web page or file was read in a
  reply, changes to the app ask too: the idea may have come from there.
- **Companions', widgets' and profiles' chats have no Tone** (`MoodDesk.allows`): a slider can't be used on a companion's fixed rules.
- **A wish is sent by hand.** No model, page or phrase can send one, nothing from a sealed chat becomes one, and a yes counts only for the lines that were shown: if they come out
  differently on the newest main, it asks again. Videos go through `VideoRules` on the phone and `mayFilm` in `pc/video.go`; both lists stay the same.
- **Check in my books never says wrong:** found, with the book's own words, or not found, also when the figures differ. "Which source mattered" only uses the model that wrote the
  reply, shows the runs and the cost first, and starts at a tap.
- **Nothing goes to a program on the PC without a yes on the phone**; only reading the calendar can be allowed for good. Which steps on the PC's screen
  ask is decided by code on both sides, never by a model, and only the PC's own page turns the screen on
- LoRA search leaves out adult and face-swap ones. Companions' faces are drawn with MOSS-Image or Z-Image, not FLUX.
- **Licences:** Forge is MIT; Qwen4 35B, Z-Image Turbo, MOSS-Image and FLUX.2 klein 4B are Apache 2.0; ACE Music has a community licence of its own:
  fine for the owner's own use. Once anyone else gets the app, "ACE Music" has to be linked to https://acemusic.ai on the music page, the about page and
  here; an app mainly for making music needs their permission. No training other models on it, no copying a real singer's voice without consent. The speaker model (22 MB) is CC BY 4.0: pyannote, WeSpeaker, BUT Speech@FIT and Fluid Inference are named in Settings, Voice. Read a model's page before adding it. Mermaid 13.0.0 (MIT) is bundled, its notices are in `Resources/Mermaid-LICENSES.txt`. HerAndHim is AGPL: ideas only,
  never its code. Liquid's lfm3-metal has no licence: don't copy it. The music engine's notices are in `ComfyEngine/MUSIC_NOTICES.md`, the lively
  voice's in `VoiceEngine/NOTICES.md` (model Apache 2.0, code MIT, both Zyphra).

## How the owner wants it done

- **Ship first.** A compile check and the quick checks above are all that hold a build back. No Mac tests, no screenshots of the app.
- **Work on your own.** Ask only for what nobody else can do, and before anything costs money. Free so far.
- Small fixes, features and tools: just build them. A visible change to the design: a sketch first, then the code once it's approved.
- **Sketches show the iPhone Duo**, the owner's phone: folded (466 x 678 points) and unfolded (951 x 669), not another iPhone.
- Short, plain answers: what's in the build, what isn't tested, what to try. Say so when something didn't work.
- Things should happen by themselves: the app picks the mode, the tools and the model rather than asking.
- Nobody working on this can see the phone. The log and the diagnostics report are how you find out, so log what would explain a problem.

## Swift that won't compile

Swift 5 mode, minimal concurrency checks, iOS 26, XcodeGen. Each of these cost a round on a Mac:

- A long chain of modifiers or a big view body: "unable to type-check in reasonable time". Split it.
- Two variables on one `var` line in an `@Observable` class. It also needs `import Observation`.
- A local `func` in a closure that touches the main actor: write `@MainActor func`. None at all in a `@ViewBuilder`.
- Passing a main-actor function to `map` directly: wrap it in a closure.
- `withAnimation { if … { set.remove(x) } else { set.insert(x) } }`: the two return different things. Give closures like
  `let f = { if … }` a type.
- `guard var x` when there's an `x` already; `$0` in a closure with named parameters; a captured `var` in a `Task`.
- `@ObservationIgnored` on a `static var`; `@available` on a stored property; a regex literal without `#/…/#`.
- Two types with the same name in the app: "ambiguous".
- `Seg(all:picked:pick:)` wants tuples with labels. `.card()` brings its own padding.

And these compile, but don't do what they look like:

- `.task` or `.onAppear` on a `Group` that's empty never runs: use a `ZStack`.
- A modifier on a `Group` or `ForEach` goes to every child. A sheet closes when the view it hangs on goes away: a button that stands in one of two places
  in a bar is a new view each time, so its sheets and state belong to the page (`ChatMoreSheets`).
- `if`/`else` around the same view builds it anew and loses its state: use `AnyLayout`.
- A `GeometryReader` in a `.fixedSize()` stack collapses: put it in an `.overlay`.
- `Binding($optional)` crashes while the thing animates out.

`#if canImport(CoreAI)` code is only compiled with Xcode 27, so by the release and not by the `macos-26` check.

## What's open

**First**

1. **Hear how 1076 does.** Never been on a phone before it: profiles, accounts (signing in to ChatGPT is the least certain: the page has to come back to an address on the
   phone itself), holding two fingers and whether it gets in the way of pinching, interactive answers, New chat from here, Auto, the prompt builder. If the app doesn't last
   six seconds with a profile on, it starts without it the next time (`ProfileShelf.swift`).
2. **Waiting to hear back on what 1075 fixed:** does the folded chat still overlap, and does Qwen4 35B Fast still go in circles? The guard was never
   run with the real Fast model. Ask for the log: `forge:` lines for Fast, the `screen:` line if text still stutters.
3. **"All models" at first launch crashed.** The likeliest cause was fixed in 1059; it's not proven.

**Built, never confirmed on a phone:** the design of 1086 (the rail with names, the menu as a page, the first page and the ask box, a chat's "…", the row under replies,
Settings, Computers, Profiles, Routines, Files, Learn, names at the left of the bar on the open phone); the regular Qwen4 35B since its engine lost a third of its code (1086); the smoother text and live window (1074); Dory, ZAYA and Web Coder (1073); Game Mode (1071); most of
design round 12; replies that go on after the app closes, and companions writing first; the picture editor on the Duo; the MOSS-Image fix;
dictation; the journal's Duo layout; everything listed above as never tried, among it how well speakers are told apart and how much memory that takes in a long recording.

**Unfinished**

- **Music** ([ACE Music](https://acemusic.ai) V1 Flash): the Songs page and `make_song` are in build 1078, not tried on a phone.
  `Hub/Music/SongModel.swift` downloads it (7.75 GB; by the sums 11 GB free while it's shrunk, 5 GB after), `SongMaker.swift` makes and keeps songs. When
  another model is wanted while a song is made, the song ends there and what there is of it is kept. The engine's check (`comfyengine-test.yml`)
  passed on a Mac on 28 December: language model, text readers, sound model, decoder, seams, a whole song and the packing to 8 bits match the original,
  on small random weights. Still to hear: a song from the real model, how long one takes on the phone, and whether 11 GB is right.
- **Qwen-Image 2.1 Turbo:** the image model is written, never compiled: `docs/wip/QwenImageDiT.swift.txt` on Flash-iOS's branch
  `wip/qwen-image`. Its encoder, decoder, wiring and files are still to do. Its licence is for research, not for selling.
- **The regular Qwen4 35B is slow** because words wait for storage. Fast is the answer on the Duo; more experts in memory is the
  other way, and Game Mode's extra room would pay for it.
- **Muse Glimmer 1.5** (the 3-bit `oQ3h` format) needs an engine that reads that format; nothing in the app does.
- **The Duo's poses and back screen** were never tried on the phone. Missing: a report as two pages with page numbers, and marking words for a question on the side on the opened phone.
- **My month** can't be shared as a picture or PDF.
- **Health** waits for Apple: HealthKit has to be switched on for the app's id, then `com.apple.developer.healthkit` goes into both files in `Config`. Until then its switch isn't shown.
- **The search** only updates while the app is open and left alone for 20 seconds; until it has caught up, files are found by name only. How near counts as "about the same" was tuned on made-up numbers.
- **A quiz** that's still being written is lost when iOS closes the app; an exam can't be started from a chat.
- **Speak on a phone that stays locked** needs `AudioRecordingIntent` with a Live Activity; for now iOS unlocks the phone first.
- **The PC app** doesn't update itself: a new version is downloaded by hand. GitHub's Windows machine only proves that it starts, fetches a model and answers; its screen, Claude Code
  asking the phone, videos and changes to the app were never tried on the owner's PC. With 1.8 the phone goes by whether the PC answered before, for routines that start with it.
- **Prompt caching** and the newest Claude models were never tried with a real key. Gemini 4 charges 1.25x for kept input from 12 January 2027 and doesn't report how much, so Spending
  may show a little too little.
- **Python's page** is served by the app since the packages came. That was tried in Chromium, never in WebKit; if it doesn't start, the log says `python: didn't start from the phone` and the page from the web takes over, without packages.
- **What was sent** doesn't see what web pages load by themselves, or what a widget fetches. Widgets and notifications show a private chat's title like any other's.
- A companion's face stays alike only roughly.
- Widget pictures on the Duo's cover; dragging files onto the ask box.

**Branches on Flash-iOS:** `wip/round12` is what 1075 was built from. The other `wip/*` and `claude/*` ones are finished or abandoned tries;
look before deleting any, `wip/qwen-image` isn't merged.

**Dropped by the owner** (28 December), don't build them: face to face translation, companions in one room.

## Older documents

| | |
|---|---|
| [docs/BUILD_NOTES.md](docs/BUILD_NOTES.md) | What every build brought, 1029 to 1085 |
| [docs/IPHONE_DUO.md](docs/IPHONE_DUO.md) | One-time Apple and GitHub setup |
| [docs/design/round12](docs/design/round12) | The last design round: a playable sketch, its plan, where every setting went |
| [tools/qwen4/README.md](tools/qwen4/README.md) | How Qwen4 was converted and checked |
| [docs/FLASH_MOE_ENGINE.md](docs/FLASH_MOE_ENGINE.md) | The engine this grew out of: a 397B model on a MacBook, and 58 experiments on what's fast |
| [docs/FLASH_IOS_UPSTREAM.md](docs/FLASH_IOS_UPSTREAM.md) | The first iOS app, by Anemll and Alexintosh |

Built on [Flash-iOS](https://github.com/Anemll/Flash-iOS) and [flash-moe](https://github.com/Alexintosh/flash-moe),
[ANEMLL Forge](https://github.com/Anemll/anemll-forge), [llama.cpp](https://github.com/ggml-org/llama.cpp),
[MLX](https://github.com/ml-explore/mlx-swift), [ComfyUI](https://github.com/comfyanonymous/ComfyUI) and
[FluidAudio](https://github.com/FluidInference/FluidAudio).
