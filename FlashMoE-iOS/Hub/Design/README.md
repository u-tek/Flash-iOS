# Changing how the app looks

The look is in five files. Screens only arrange the pieces, so a restyle rarely touches a
screen.

- **Theme.swift**: the palette, the light's colours (`Glows`), corner radii, spacing,
  fonts, sizes and motion. Most restyling is changing a value here. Colours are light/dark
  pairs: `Color(light: 0xEDF4FE, dark: 0x0B0B0C)`.
- **AskLight.swift**: the light behind the ask box. `LightState` is what it can show,
  `Pose` is what each state looks like.
- **Appearance.swift**: what the user can change in Settings → Appearance (accent,
  light/dark, text size, font, message style, spacing). Its defaults are the Theme's.
- **Components.swift**: shared pieces built from Theme. Change one and every screen using
  it changes:
  - page: `screenBackground()`, `softTop()` (text fades under the title), `readableWidth()`,
    `PageColumns` (two halves, side by side when there's room), `PageRow`, `pageRow()`,
    `Hairline`, `Heading`, `quietLabel()`
  - settings: `SettingsGroup`, `SettingsLabel`, `settingsPage()`
  - glass and buttons: `glassPane()`, `.wideMain`, `.wideQuiet`, `.pillMain`,
    `.pillQuiet` (behind a swiped row), `.press`, `ActionIcon`,
    `CopyIcon`, `RoundIcon`, `Chip`
  - status: `StatusLine`, `ProgressLine`, `GlowDot`
  - answers: `SourcesSection` / `SourceChip`, `RelatedSection`, `SuggestionRow`
  - readouts: `HaloGauge`, `RingGauge`, `BezelRail` (placed with `bezelRail` +
    `BezelRailSpace`), `Figure`, `rolling()` (numbers roll when they change), `FitBadge`,
    `TagPill`

- **ReplyParts.swift**: what replies are made of: the short answer in large type
  (`LeadText`), tables and bars, the panel under a doubted word, the question marks at the
  edge.

## The rules

- Night page (#0B0B10; Polar Mist #EDF4FE in light mode) and ink. Colour is only for the
  light, status dots and gauges. No purple accent.
- The light is still whenever nothing is happening. It moves only while a model loads,
  reads, thinks, writes or makes a picture, while you type, and with your voice. With Reduce
  Motion, in Low Power Mode or on a hot phone it only changes colour. It is gradients that
  move and fade, never a blur, so the GPU stays free for the model.
- Glass is for things that float over content: the ask box, the menus, the model pill,
  search in Chats. Content itself sits on the page, with hairlines rather than boxes.
- System font. Light weights for the greeting and voice, thin for the one headline number,
  semibold for group names. Few words: no captions that repeat what's visible.

## Getting around (`Hub/Views/Navigation.swift`)

No tab bar. Home is the root and every other page slides in over it (swipe or tap back). On
phones the hamburger opens a glass menu. iPhone Duo unfolded has your chats down the left
and a black rail on the right edge, part of the bezel, with the model's status on top. While
a model works, the Dynamic Island (or the Duo cover's right-hand column) shows it.

The ask box (`Hub/Views/AskBar.swift`, one for the whole app, drawn over the pages) stays
put while pages change. A page fills it in through `AskStage` (`Hub/Store/AskStage.swift`):
its modes, what send and stop do, what the light shows, and its own actions for the + menu.
`AppPage.hasAskBox` says which pages have it.

## The screens

- **The opening** (`StartView.swift`, shown once by `FirstLaunch`): places and sizes are in
  its `Plan`, the timing in `play()`. The colour picked there (`Appearance.glowColour`) is the
  light at rest and the app's icon; `tools/icons/make_icons.py` draws the icons.
- **Home** (`HomeView.swift`), **Chats** (`HubRootView.swift`; beside a chat on the
  unfolded Duo, `SideChats`; the rows, swipes and search bar of both are in `ChatRows.swift`, what
  they show and do in `Hub/Store/InboxState.swift` and `ChatsNow.swift`), **Chat**
  (`HubChatView.swift`, `MessageView.swift`, `MarkdownView.swift`), **Answer**
  (`AnswersView.swift`): both kinds of thread scroll with `TurnsScroll`.
- The line above Home's greeting and its sheet (`WhereItGoesView.swift`; the choices are in
  `Hub/Store/WhereItGoes.swift`), and the row that picks up where you left off
  (`Hub/Store/Resume.swift`).
- **Tonight** (`Hub/Night/TonightView.swift`), its bedside clock (`BedsideView.swift`), the
  report with its quotes (`Hub/Research/ReportView.swift`) and **Your model**
  (`Hub/Night/StyleView.swift`).
- **Interpreter** (`Hub/Interpreter/InterpreterView.swift`): two halves along the fold, laid out standing up and
  turned with the window.
- **Create** (`Hub/Diffusion/ImageStudioView.swift`), **Files** (`LibraryView.swift`),
  **Diagnostics** (`Diagnostics/DiagnosticsView.swift`), **Spending**, **Settings**,
  **Voice** (`VoiceModeView.swift`), **Models** (`ModelsPage.swift`, its rows `ModelRows.swift`,
  what's in them `Hub/Store/ModelShelf.swift`), which is also where a chat's model is picked.

Screens use Theme / Components rather than literal colours or numbers, and state lives in
the stores under `Hub/Store`, so a screen can be rearranged or replaced without touching how
chats run. Some deeper pages (Tools, MCP servers, Compare, Computers) still use plain forms.

## Seeing a change without a phone

The **UI screenshots** workflow (`.github/workflows/ui-screens.yml`) builds for the
simulator once and captures every screen and state from sample data
(`Hub/Store/UIDemo.swift`, launch argument `-uiDemo <scene>`): an iPhone in dark and light,
the Duo's cover, and the Duo's inner screen (an iPad cut to its size). The pictures go to
the `ui-shots` pre-release.
