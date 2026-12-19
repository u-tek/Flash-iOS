# Changing how the app looks

The look is in three files. Screens only arrange the pieces, so a restyle rarely
touches a screen.

- **Theme.swift**: the palette (page, raised surfaces, hairlines, text inks, the one
  accent), corner radii, spacing, fonts and sizes. Most restyling is changing a value
  here. Colours are light/dark pairs: `Color(light: 0xFBFAF6, dark: 0x191A1A)`.
- **Appearance.swift**: what the user can change in Settings → Appearance (accent,
  light/dark, text size, font, how your messages look, compact spacing). Its defaults
  are the Theme's.
- **Components.swift**: shared pieces built from Theme. Change one and every screen
  using it changes:
  - page: `screenBackground()`, `readableWidth()`, `pageRow()`, `Hairline`, `monoLabel()`
  - ask box: `askBox()` (Liquid Glass), `askBarBackdrop(glow)` (the page fade plus the
    glow behind it), `RoundIcon`, `Chip`, `ModeSwitch` (Search / Chat / Research / Image)
  - light: `GlowSpot` (one soft spot), `GlowField` (two, behind the ask box), `GlowDot`,
    `Grain` (still film grain), `StatusPill` + `GlowBar` (what the model is doing)
  - answers: `SectionLabel` ("SOURCES · 6", "ANSWER", "RELATED"), `SourcesSection` /
    `SourceCard` / `Favicon`, `StepsLine`, `RelatedSection`, `SuggestionRow`, `ActionIcon`,
    `linkSheet()`
  - readouts: `HaloGauge` (dark dial in a colour halo), `RingGauge` + `BezelRail` (rings on a black rail that meets the screen edge, placed with
    `bezelRail` + `BezelRailSpace`), `ReadoutTile`, `FitBadge`, `TagPill`
  - other: `Wordmark`, `card()`, `outlinedCard()`, `userBubble()`, `fieldStyle()`,
    `ErrorNotice`, `ProgressRow`

## The look: Aurora

Night page (#0B0B10; Polar Mist #EDF4FE in light mode), an ink accent (no colour; colour
is kept for status dots and glows, and Appearance can pick one), soft coloured light where
something is happening. The glow behind the ask box follows the model:
loading (ember), reading the prompt (rose), thinking (violet), writing (tide), error (red),
and the mode's colour at rest (`Theme.Glows`, chosen in `HubChatView.composerGlow` and
`AnswerThreadView.glow`). Glows are gradients, never blur filters, and nothing animates on
its own: a colour change cross-fades once (not at all with Reduce Motion), so the GPU stays
free for the model. Settings → Appearance → Coloured glow turns them off.

Type: system font, light weights for the greeting, solid semibold group titles in lists
(`groupTitle`), thin numerals only for figures, small
uppercase mono labels (`monoLabel()`), and Doto dot-matrix digits for live readouts
(`Theme.Typography.dots`, bundled in Resources/Fonts, OFL).

Getting around (`Hub/Views/Navigation.swift`): no tab bar. Home is the root and every
other page slides in over it (swipe or tap back). On phones the hamburger drops a glass
menu (new chat, recent chats, Create, Browser, Files, Settings). iPhone Duo unfolded
(≥ 600 pt) gets a black rail on the right edge, part of the bezel, with the model's status
on top, plus wider columns (`readableWidth`) and a bigger greeting. On phones with a
Dynamic Island a black band grows out of the island while a model works.

The ask box is the same everywhere: + | question | one button. Modes, where Search looks,
attachments and the screen's actions ("This chat") are in the + menu; the model is at the
top of the screen.

## The screens

- **Home** (`Hub/Views/HomeView.swift`): the model (tap to pick), a greeting, fresh
  suggestions (`Hub/Store/Suggestions.swift`) and the ask box.
- **Answer thread** (`AnswersView.swift`): question as a title, sources, "Answer",
  actions, related questions, follow-up box. Saved to the Library as a chat.
- **Chat** (`HubChatView.swift` + `MessageView.swift`): the model (with a state dot) in
  the bar, a one-line ask box whose + menu has Deep research, Create image, photos,
  camera, files and audio; the status pill above it while the model works.
- **Library** (`HubRootView.swift`): your threads and projects.

Screens use Theme / Components rather than literal colours or numbers, and keep layout
separate from logic (state lives in the stores under `Hub/Store`), so a screen can be
rearranged or replaced without touching how chats run. Some older screens (Settings,
Compare, parts of Create) still have literal styling; move it here when you touch them.

## Seeing a change without a phone

The **UI screenshots** workflow (`.github/workflows/ui-screens.yml`) builds for the
simulator and captures Home, a chat, an answer, the Library, Create, Files and Settings
in light and dark, from sample data (`Hub/Store/UIDemo.swift`, launch argument
`-uiDemo <scene>`). It runs on pushes that touch the design or views, and uploads the
pictures to the `ui-shots` pre-release.
