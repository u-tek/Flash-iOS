# Changing how the app looks

The look is in five files. Screens only arrange the pieces, so a restyle rarely touches a
screen.

- **Theme.swift**: the palette, the light's colours (`Glows`), corner radii, spacing,
  fonts, sizes and motion. Most restyling is changing a value here. Colours are light/dark
  pairs: `Color(light: 0xEDF4FE, dark: 0x0B0B0C)`.
- **AskLight.swift**: the light behind the ask box. `LightState` is what it can show,
  `Pose` is what each state looks like.
- **Appearance.swift**: what the user can change in Settings → Look (the light's colour,
  light or dark, text size, font, your messages, spacing). Its defaults are the Theme's.
- **Components.swift**: shared pieces built from Theme. Change one and every screen using
  it changes:
  - page: `screenBackground()`, `softTop()` (text fades under the title), `readableWidth()`,
    `PageRow`, `pageRow()`, `Hairline`, `Heading`, `quietLabel()`
  - `pageName(_:large:)`: a page's name in its bar, instead of `.navigationTitle`. On the open phone it's at
    the left, because in the middle it would lie on the fold; `large` for a place on the cover.
    `beginsBelowTop()` is for a page whose name is in it
  - settings: `SettingsPage`, `RowGroup` and its rows `RowLine`, `GoRow`, `ActRow`, `SwitchRow`, `ToggleRow`,
    `UnfoldRow`, `SegRow`, `PickerRow`, `PickRow`, `TypedRow` (`SettingsPieces.swift`, `OwnRows.swift`);
    plain forms use `SettingsGroup`, `SettingsLabel`, `settingsPage()`
  - glass and buttons: `glassPane()`, `.wideMain`, `.wideQuiet`, `.pillMain`,
    `.pillQuiet` (buttons with a word on them), `.press`, `MoreMenu` (the one "…"), `ActionIcon`,
    `RoundIcon`, `CrossButton` (closes, or takes a row away),
    `SheetHead` (a small sheet's title and cross), `GroupTitle`, `PictureStrip`
  - Create: `CreateFrame`, `CreateThumb`, `CreateChip` (`Hub/Diffusion/CreatePieces.swift`)
  - places: `PlaceHead`, `placeBar` and `placeEdges` (a place's large name with its buttons, and its edges,
    `LibraryView.swift`), `TileGrid`, `FileTile`, `FilterRow` and `FilterPill` (`WorkspaceView.swift`)
  - status: `StatusLine`, `ProgressLine`, `GlowDot`
  - answers: `SourcesSection` / `SourceChip`, `RelatedSection`, `SuggestionRow`
  - readouts: `rolling()` (numbers roll when they change), `TagPill`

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

No tab bar. Home is the root and every other page slides in over it (swipe or tap back). Phones
and the shut Duo have a menu that is a full page: search, the places as tiles, your chats, New
chat. The unfolded Duo has your chats down the left and a black rail on the right edge, one
piece with the bezel, with a name under every icon. It scrolls when not everything fits.

The ask box (`Hub/Views/AskBar.swift`, one for the whole app, drawn over the pages) stays
put while pages change. A page fills it in through `AskStage` (`Hub/Store/AskStage.swift`):
its modes, what send and stop do, what the light shows, and its own actions for the + menu.
On the first page (`AskModel.first`) the modes stand in a row over the box, elsewhere they're in the
+ menu; what's picked holds for one message. What can be done with a thing is in its "…", and the menu
for holding is the same `@ViewBuilder`.
`AppPage.hasAskBox` says which pages have it.

## The screens

- The colour picked in Settings (`Appearance.glowColour`) is the light at rest and the app's
  icon (`AppIcon`); `tools/icons/make_icons.py` draws the icons.
- **Home** (`HomeView.swift`), **Chats** (`Panel.swift`; beside a chat on the
  unfolded Duo, `SideChats`; the rows of both, with their menu when held, are in `ChatRows.swift`, what
  they show and do in `Hub/Store/InboxState.swift` and `ChatsNow.swift`), **Chat**
  (`HubChatView.swift`, `MessageView.swift`, `ChatMenu.swift`, `ModelMenu.swift`, `MarkdownView.swift`), **Answer**
  (`AnswersView.swift`): both kinds of thread scroll with `TurnsScroll`.
- The model's button at the top left of Home (`HomeView.swift`; what a question costs and where it
  goes is in `Hub/Store/WhereItGoes.swift`), and the row that picks up where you left off
  (`Hub/Store/Resume.swift`).
- **Routines** (`Hub/Night/TonightView.swift`; a routine's card is `Hub/Routines/RoutinesView.swift`)
  with tonight's jobs, the bedside clock (`BedsideView.swift`), the
  report with its quotes (`Hub/Research/ReportView.swift`) and **Write like me**
  (`Hub/Night/StyleView.swift`).
- **Create** (`Hub/Diffusion/ImageStudioView.swift`), **Files** (`LibraryView.swift`),
  **Developer** (`Diagnostics/DiagnosticsView.swift`), **Spending**, **Settings** (`SettingsView.swift`,
  `SettingsPages.swift`), **Computers** (`Hub/PC/ComputersPage.swift`), **Profiles** (`Hub/Profiles/ProfilesView.swift`),
  **Voice** (`VoiceModeView.swift`), **Models** (`ModelsPage.swift`, its rows `ModelRows.swift`,
  what's in them `Hub/Store/ModelShelf.swift`), which is also where a chat's model is picked.

Screens use Theme / Components rather than literal colours or numbers, and state lives in
the stores under `Hub/Store`, so a screen can be rearranged or replaced without touching how
chats run. Some deeper pages (Search my photos, Get books, Survival kit, a coding
agent's new task) still use plain forms.
