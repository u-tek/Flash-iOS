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

Night page (#0B0B10; Polar Mist #EDF4FE in light mode), one Orchid accent, soft coloured
light where something is happening. The glow behind the ask box follows the model:
loading (ember), reading the prompt (rose), thinking (violet), writing (tide), error (red),
and the mode's colour at rest (`Theme.Glows`, chosen in `HubChatView.composerGlow` and
`AnswerThreadView.glow`). Glows are gradients, never blur filters, and nothing animates on
its own: a colour change cross-fades once (not at all with Reduce Motion), so the GPU stays
free for the model. Settings → Appearance → Coloured glow turns them off.

Type: system font, light weights for big titles and thin numerals for figures, small
uppercase mono labels (`monoLabel()`), and Doto dot-matrix digits for live readouts
(`Theme.Typography.dots`, bundled in Resources/Fonts, OFL).

iPhone Duo: unfolded (≥ 600 pt) gets the sidebar and split views, wider columns
(`readableWidth`) and a bigger greeting; folded or small screens get the mode switch
without names, fewer suggestions and a tab bar that tucks away while scrolling.

## The screens

- **Home** (`Hub/Views/HomeView.swift`): where the model runs, a greeting, the mode
  switch, suggestions and the ask box.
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
