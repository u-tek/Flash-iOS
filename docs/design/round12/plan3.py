"""Adds the later steps to build-plan.md. Each part is put in once; safe to run again."""
import os
P = os.path.dirname(os.path.abspath(__file__)) + '/../build-plan.md'
STEPS = {
'## 15. The journal': '''## 15. The journal: debrief on the page, charts made of days
What is there: `JournalWriteView`, `JournalBriefView` (four pages after writing), `JournalCharts`, `SeriesChart`, `JournalAskView`, `Compared`, `JournalMind`, `JournalAsk.plan`.
- Today card: two targets, write and talk. `JournalWriteView` gets photo left, talk right, at the bottom.
- `JournalBriefView` stops being pages. After Done the entry stays at the top of the same view and shrinks to its text; `JournalStep` drives what is under it: how it was, a question about it, tomorrow, what was found. Skip stands where Done stood. Going back at any point keeps the entry.
- How was today: one slider with five bars (`Slider` semantics for VoiceOver, five values), the word above it rolls; let go for 0.6 s and it goes on. The light rises and warms with it.
- The question: while `mind.reading` waits, the sentences brighten one after another; `JournalReading` returns which sentence the question is about (one more line in its reply), and only that one stays bright. Needs a small change in HubKit's prompt and parser, with a test.
- An answer flies out of the ask box into the entry as its own line.
- What was found: `JournalReading` already checks that numbers stand in the text; keep their ranges, mark them, and let each figure come out of its own words (`matchedGeometryEffect`).
- The “someone to talk to” page stays exactly as it is and still comes before anything else.
- Charts: one view, `DayMarks`, for all series and for comparisons. Thirty capsules, each keyed by its day, laid out by a `Layout` per kind (columns, line, two groups); changing the kind inside `withAnimation` moves the same thirty. Swift Charts can't move marks between two kinds of axis, so this one is drawn by hand; `HoursChart` can stay on Swift Charts.
- Slide along: `sensoryFeedback(.selection)` per day, the number above rolls, the other days step back to a third.
- Asking: `JournalAskView` opens at once with the marks at rest while the plan is made, they rise when the series is known, and part into the two groups when it is a comparison. `JournalMind.Asked` already has `series` and `groups`; it needs which day is in which group.
- An entry's words are edited where they stand; Delete with Undo instead of a question.

''',
'## 16. Outside the app': '''## 16. Outside the app
What is there: `HubStatusActivity`, `HubWidget` with `WidgetDoc`, `VoiceControl`, `AlarmActivity`. Missing: notifications with actions (no `UNNotificationCategory` anywhere in the project).
- Live Activity: tile, name, live line, percent; under it one mark for each page read (`HubStatusAttributes.ContentState` gets `done` and `of`; more than 30 becomes a plain bar), then Stop and Open. Stop is a `LiveActivityIntent`. When it's done the same card holds the answer's first lines, sent with an `AlertConfiguration` so the island opens by itself once.
- Island: compact is the tile and the percent; expanded is the Lock Screen's card. Numbers with `contentTransition(.numericText)`. iOS animates each update for you, up to 2 s: nothing else moves.
- Not in the island while its own chat is open: end or `stale` it on `scenePhase` active in that chat.
- Notifications: two categories. `mail` with Send and Not now (`authenticationRequired` on Send), body is the letter. `companion` with a `UNTextInputNotificationAction` “Reply” and the companion's portrait as a communication notification (`INSendMessageIntent`). The reply runs in the background through the same queue as the app; without a loaded model the answer waits for a cloud model or the next opening, so the plain notification must not promise a time.
- Widgets, four starters in `WidgetStarters`: Ask (box, camera, talk), Next (two rows, Send works in place with an `AppIntent`), Journal squares (tap opens writing), a companion's last picture. Numbers in widgets are not live: iOS decides when they refresh, so Next shows words, not percent.
- Opening from a widget or the island goes to the exact place (`WidgetLink` has most of them; add `journal/write`, `ask`).
- The phone drawn around the app is Apple's: only the parts named here are ours.
- Tests in HubKit: page marks from a run's state, links, the notification's text from a pending approval.

''',
}
ROWS = '''| Entry shrinking to the top after Done | Done | .42, .88 | one move |
| Mood | finger | .34, .76 | five fills, one word, the light's colour |
| Sentences read one after another | the reading, about 3 a second | fade .35 s | opacity of a few words; stops when the question is there |
| Answer flying into the entry | send | .5, .86 | one line, one move |
| Figures coming out of the words | the debrief's last step | .55, .84 | up to four numbers |
| Days changing chart, or parting into two groups | chip, or the answer | .46, 1, each day 9 ms later | thirty small capsules, once |
| Line under the days | after them | .46, 1 | one mask |
| Island opening when something is done | the last update, with an alert | iOS's own | none for the app |
| App growing out of a widget, going back into it | tap; finger from the bottom | iOS's own | none for the app |
'''
s = open(P).read()
for h, t in STEPS.items():
    if h not in s:
        s = s.replace('## Motion: what moves it', t + '## Motion: what moves it', 1)
if '| Entry shrinking to the top' not in s:
    a = '| Photo arriving in a talk | each step | cross-fade .36 s | one bubble |\n'
    assert a in s
    s = s.replace(a, a + ROWS)
s = s.replace('Fourteen steps, each one shippable', 'Sixteen steps, each one shippable').replace('11 to 14 build on 1, 2 and 6.', '11 to 16 build on 1, 2 and 6.')
s = s.replace('Drawn on `App12`, `App12p`, `App12o`.', 'Drawn on `App12`, `App12p`, `App12o`, and `Outside12`.')
open(P, 'w').write(s)
print('ok')
