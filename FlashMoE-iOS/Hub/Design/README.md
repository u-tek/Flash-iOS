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
  - page: `screenBackground()`, `readableWidth()`, `pageRow()`, `Hairline`
  - ask box: `askBox()` (the raised box `Composer` sits in), `RoundIcon`, `Chip`
  - answers: `SectionLabel` ("Sources", "Answer", "Related"), `SourcesSection` /
    `SourceCard` / `Favicon`, `RelatedSection`, `ActionIcon` (share, copy, rewrite…),
    `linkSheet()` (opens a tapped link)
  - other: `Wordmark`, `card()`, `userBubble()`, `fieldStyle()`, `TagPill`, `FitBadge`,
    `ErrorNotice`, `ProgressRow`

## The screens

- **Home** (`Hub/Views/HomeView.swift`): wordmark, suggestions, the ask box with
  Search / Chat / Research / Image.
- **Answer thread** (`AnswersView.swift`): question as a title, sources, "Answer",
  actions, related questions, follow-up box. Saved to the Library as a chat.
- **Chat** (`HubChatView.swift` + `MessageView.swift`): same layout for chats; web
  sources found by the model's searches show above its answer.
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
