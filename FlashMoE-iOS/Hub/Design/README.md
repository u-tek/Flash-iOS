# Changing how the app looks

- **Theme.swift**: colours, corner radii, spacing, fonts and sizes. Most restyling is
  changing a value here.
- **Components.swift**: shared pieces built from those values: `card()`,
  `userBubble()`, `fieldStyle()`, `RoundIcon`, `Chip`, `ErrorNotice`. Change one and every
  screen using it changes.
- Screens (`Hub/Views/*`) should use the two files above rather than literal colours or
  numbers, and keep layout separate from logic (state lives in the stores under
  `Hub/Store`), so a screen can be rearranged or replaced without touching how chats run.

Screens already on the theme: chat composer, message bubbles and errors, Answers (search),
Compare. Older screens still have some literal styling; move it here when you touch them.
