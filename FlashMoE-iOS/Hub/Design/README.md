# Changing how the app looks

- **Theme.swift**: colours, corner radii, spacing, fonts and sizes. Most restyling is
  changing a value here.
- **Components.swift**: shared pieces built from those values: `card()`,
  `userBubble()`, `fieldStyle()`, `RoundIcon`, `Chip`, `TagPill`, `FitBadge`, `ErrorNotice`. Change one and every
  screen using it changes.
- Screens (`Hub/Views/*`) should use the two files above rather than literal colours or
  numbers, and keep layout separate from logic (state lives in the stores under
  `Hub/Store`), so a screen can be rearranged or replaced without touching how chats run.

Screens on the theme so far: the Hugging Face model browser (`Views/ModelBrowserView.swift`)
and the model badges. The chat screens, Compare and Settings still have literal styling;
move it here when you touch them.
