# What was in each build

The notes testers saw with every build that went out from u-tek/Flash-iOS, newest first (taken from
`ci/whats_new.txt` as it was at each build's commit). Builds that only repeated the notes of the
one before are left out. "Not tried on a phone" means just that: nobody has reported back on it.

## Build 1086 (2026-12-30, `ec48e57`)

The simpler design the owner approved, and four things taken out: about 31,800 lines fewer than 1085.

- **Gone:** the old Mac files (19,700 lines: scripts, a paper, trials), Apple's Stable Diffusion code (4,300), what the engine only had for the Qwen 3.5
  35B models or never used (4,500), and in the app those models, the speed test, Measurements, the show at the first start and the Kokoro voice (2,000).
  Folders of old models are still listed, to be deleted. What was saved with a removed model or voice goes on with one on the phone.
- **The open phone:** names under every icon of the rail, New chat at the head of the chats, two halves on Routines, Profiles, Settings and Files,
  nothing on the fold also when it's flat. **The shut one:** the menu is a page.
- **The first page is a new chat** and starts in Chat, with Search, Chat, Research and Image as words over the ask box. The + is one menu.
- **In a chat:** the model's name opens models, "…" opens what's done with the chat, a row under every reply, a pencil at the newest message.
- **Settings:** fifteen rows with a page each; Computers, Profiles, Memory, Hide personal details and What was sent have their own.
- **32 names** say what the thing does (Routines, Private, Tone, Rewrite, Check in my books, To do …). Ids and saved data stayed, the old words still work.
- **Found by three reviewers and repaired before it went out:** the picture in Create could grow under the ask box, a cloud voice could read a private
  chat's answers aloud in Compare, deletes without a question, prompts lost while being written, editing without a sign or a way out.

Tested: 1,336 logic tests on Linux, three compiles. Nothing on a phone. The regular Qwen4 35B's engine was compared by its compiled code only.

## Build 1085 (2026-12-29, `d9931fb`)

A cleanup: 385 files, 2,041 lines added and 6,443 deleted, so 4,402 fewer.

- **Gone, and nobody could reach or use it:** the screenshot mode with its samples, workflow and scripts; the app's own updater from GitHub;
  views nothing opened; branches for phones before iOS 26; the switches Paid web search and Chat template; two settings nothing ever set.
- **Gone, and it worked:** the JavaScript tool for models (Python does the same) and the old Tones exercise (Ear for tones replaced it).
- **Written once instead of several times:** starting a reply on the phone, reading a reply, downloads that fail, calls and headphones and the
  lock screen for sound (`PhoneSound.swift`), Create's pages, and 18 stores with one file each (`KeptFile.swift`).
- **Fixed on the way:** most stores took a file that couldn't be opened yet for an empty list and then wrote over it. Pictures asked for in a
  chat used the first installed picture model, not the one picked in Create. A LoRA for Qwen-Image was copied and never shown.
- **Easier to use without a new look:** one word per action everywhere, larger tap areas, darker colours in light mode, names for VoiceOver,
  everything a long press did on Models is in the opened row, and explaining texts are gone.

Tested: 1,330 logic tests on Linux, one compile. Nothing on a phone.

## Build 1084 (2026-12-29, `5d2b6ad`)

Try first

- Learn: ask Diǎn for "ear for tones". Hear a word, tap its curve, then listen to both again
- Ask her to take a character apart, then open and shut the phone slowly: its pieces should follow the hinge
- Talk in the café with the microphone, then tap "Hear the talk": all of it, with your own voice in it. It's deleted afterwards unless you keep it
- Say "let me listen" for an audio lesson, and lock the phone while it plays
- Word rain: one minute with the words you're forgetting. She offers it when there are enough
- Say "I can't talk right now": nothing asks for your voice for the rest of the visit

New

- Sentences by hand: put a word in, take one out, build one, and "right or wrong?" about your own

Still to hear about

- Mood with After dark on: it froze the app up to 1082
- Learning from the start: which words you know, stories, writing, photos of signs
- System prompts of your own, opening the Duo in a chat, the back screen
- The new voice, songs, ChatGPT sign-in, profiles after reopening the app

Not tried on a phone yet.

## Build 1083 (2026-12-29, `4480079`)

Fixed

- Tapping Mood froze the app when After dark was on
- Saying "After dark" in a chat brings out its slider. The model no longer takes it for dark mode

The rest of its notes are 1082's. Not tried on a phone yet.

## Build 1082 (2026-12-29, `6445527`)

Try first

- Learn, on Home (the red drop): pick Chinese, download the words, then tap which words you know
- Do what Diǎn offers, then ask her something, typed or spoken
- Say a word and look at your curve over hers. This needs a second download, about 220 MB
- Write a character with your finger, read a story and tap its words, talk in the café, take a photo of a menu
- Pull the page down: your days, and every word you know, fading as you forget it. Tap a faint one
- Open and close the Duo while you're in there

Still to hear about

- System prompts of your own
- Opening the Duo in a chat, half open like a laptop or a book, the back screen, closing the phone over a song, After dark
- The new voice, drawings in replies, search by meaning, quizzes, mood sliders
- Songs, installing for Python, ChatGPT sign-in, profiles after reopening the app

Not tried on a phone yet.

Mood froze the app in 1080 to 1082 as soon as After dark was on.

## Build 1081 (2026-12-29, `2cde2fc`)

Try first

- In a chat, tap the model's name, then System prompt: write one, or save it under a name and pick it in other chats. Settings, Answers has the one for every chat
- Replace the app's own: only what you wrote is sent, with how the tools work if they're on

Still to hear about

- Opening the Duo in a chat, half open like a laptop or a book, the back screen, closing the phone over a song, After dark
- The new voice, drawings in replies, search by meaning, quizzes, mood sliders
- Songs, installing for Python, ChatGPT sign-in, profiles after reopening the app

Not tried on a phone yet.

## Build 1080 (2026-12-28, `ebbcbca`)

Try first

- Open the phone in a chat that made a page: the page comes up on the right half. Shut it, and the chat is alone again. Files, sources and side questions do the same
- Stand the phone half open like a laptop: voice mode, a song, the PC's screen and the picture editor have their controls on the lower half
- Half open like a book: last year beside today in the journal, two models' answers side by side, a song beside its lines
- Fully open, plus, Back screen: large words, a picture or a code for somebody opposite. A quiz can be asked there too

New

- Closing the phone over a song muffles it like a lid. In the picture editor it goes back through the versions
- After dark: a switch in Settings, Answers, off at first. With it on, Mood has a slider from Reserved to Flirty, in words only

Still to hear about

- The new voice, drawings in replies, search by meaning, quizzes, mood sliders
- Songs, installing for Python, ChatGPT sign-in, profiles after reopening the app

Not tried on a phone yet.

## Build 1079 (2026-12-28, `215cb8c`)

Try first

- Settings, Voice: ZONOS3-Mini is a new voice for talking (1.12 GB). It pauses, hesitates and changes its tone with what's said. Phonon stays until you switch
- Ask for a drawing, a graph or a diagram: it appears right in the reply. Tap it to see it large, hold it to copy, save or share
- Search in Chats finds everything by meaning: chats, files, recordings, pictures and the journal
- Under a reply, a file or a recording: "Quiz me on this". The ones you miss come back
- In a reply's menu: "What made it say that" and "Second opinion"

New

- Mood sliders for GGUF models, in the chat's menu: Blunt to Kind, Calm to Lively, Serious to Playful. The first time, a model needs some minutes
- Models, Your exam: your own questions, two models, judged without knowing whose answer is whose
- Settings, About you: loose ends, the things you said you'd do. One reminder a day if you switch it on
- Pages in a profile can show your calendar, reminders, mood and songs. Each one asks first
- Long chats with cloud models cost less, and the newest Claude models work

With PC app 1.9 (download it again on the PC)

- Say "I wish the app could ...": Claude Code on your PC makes the change, you look at it, and your yes builds it
- Claude Code can ask your phone for a photo, a calendar entry, a contact or an answer
- See and steer your PC's screen
- Create makes short videos on your PC

Still to hear about

- Songs, installing for Python, keeping clear of the fold, tapping a word, the Action button
- ChatGPT sign-in, and a profile after closing and reopening the app

Not tried on a phone yet.

## Build 1078 (2026-12-28, `5ba5cf7`)

Try first

- Create, Songs: download it (7.75 GB, 11 GB free while it unpacks), describe a song and press play while it's still being made
- Ask for a QR code or a Word file: it asks "Install qrcode for Python?" once and keeps it. The list is in Settings, Tools
- Fold the phone halfway in a chat, in Files and in Create: nothing you tap should lie on the fold
- Tap a word with a dotted line in a reply written on the phone, pick another one, and it goes on that way
- Settings, Action Button, Controls: put Speak on it. Press it from another app

New

- Songs: up to ten minutes, with singing or without. Ask for one in a chat too
- Python works without the internet after the first time, and starts again by itself when iOS closed it
- Routines start when something happens: "when I plug in", "when my PC is on", "10 minutes before every meeting"
- Siri can ask a model you pick, open pages, add to your journal, record and draw
- Chats that Qwen4 writes on the phone get a picture of their own. Tap it to see it large

Still to hear about

- Accounts: sign in to ChatGPT. The page has to come back to the app by itself
- Profiles: make one, then close and reopen the app
- Record two people talking: does each line say who?

Not tried on a phone yet.

## Build 1077 (2026-12-28, `6f5fab0`)

Try first

- Hold a reply: "Memories used" shows what it remembered about you, and from which chat
- Record two people talking: each line should say who. Tap "Speaker 1" to type a name
- Hold a PDF, a report or a recording and pick "Talk it through": two voices discuss it
- Seal a chat in its menu. Nothing from it leaves the phone any more, except to your own PC

New

- Teach it once: "remember how to do this: ..." or "learn this". Skills are in Settings, About you
- Journal: My month puts a month on one page. Ask an earlier me answers only in your own sentences, from up to the day you pick
- Outbox: Settings, About you. Everything that left the phone, word for word

Still to hear about from 1076

- Accounts: sign in to ChatGPT. The page has to come back to the app by itself
- Profiles: make one by saying how the app should be, then close and reopen the app
- Hold two fingers on something and say what about it. Does it get in the way of pinching?
- Sliders in a reply about a loan, a chat split from an earlier question, Auto under the model's name

Not tried on a phone yet.

## Build 1076 (2026-12-28, `1d46bd4`)

Try first

- Accounts: sign in to ChatGPT. The page has to come back to the app by itself
- Profiles: make one by saying how the app should be, then close and reopen the app
- Hold two fingers on something and say what about it. Does it get in the way of pinching?
- Ask for something to work out, like a loan: the reply can have sliders. Split a chat from an earlier question. Turn on Auto under the model's name

New

- Profiles: ask for a change and the app changes: colours, type, shapes, Home, places, buttons, rules, whole pages and tools. Every change can be taken back
- The app does what you say, typed or spoken: "turn on dark mode", "open my journal". "Watch this" keeps what you do by hand as a command
- Accounts: one page for every service
- Sliders, charts, timers and lists inside replies, side questions, a verdict after Compare
- Auto picks the smallest model that will do
- Create: "Help me" asks a few questions and writes the prompt
- Siri and Focus can switch profiles

Private stays private

- What two fingers are held on in the journal, with companions and in private chats only goes to a model on the phone or your PC

Not tried on a phone yet.

## Build 1075 (2026-12-28, `4e6fa1a`)

Folded Duo

- Nothing shows through the model's name any more: the chat fades out before it gets there
- The marks for jumping between questions moved out of the clock's column, and only show while you scroll
- The number in the corner only shows when the chat's own status line isn't on screen
- The thermometer has more room around its words

Models that go round in circles

- Qwen4 35B Fast no longer always picks the likeliest word, which is what sent it in circles
- Every model on the phone or PC is stopped when it only says the same again. In circles while thinking: it answers without thinking. In the answer: the repeats are taken off, and Go on carries on. A site carries on by itself

Not tried on a phone yet.

## Build 1074 (2026-12-28, `11d7a09`)

Smoother while a big model runs

- Words now flow in at the model's own pace, in the thinking and in the answer, instead of jumping in one by one.
- The thinking's lines stay put. They used to break differently with every word.
- The light behind the ask box takes about a fifth of the work while the model thinks, so more of the graphics chip is left for the model.
- The log has a new "screen:" line after each reply. If it still stutters, copy the log: it shows whether the app or the graphics chip was late.

See what the model is doing

- Tap "Thinking" or "Writing" in a chat to open a window on it, live. For a site, tap "Writing index.html" on its card to watch the code come in. Files show up the same way.
- It stays open or closed the way you left it. Scroll up to read back; go to the end and it follows again.
- The thinking stays with a finished site, behind "Thought for 40 s".
- A finished "Wrote notes.md" step opens to the file's text instead of raw data.

Three new models, under Code in the recommended list

- Dory 2.0 4B (2.8 GB), by NVIDIA: has an Effort slider from 1 to 4. Low is faster, high is smarter. It starts at 2. The slider is in the model menu at the top of a chat and in the model's details.
- ZAYA1.5 8B (5.0 GB), by Zyphra: quick for its size, good at fixing code and using tools.
- Web Coder 4B (2.7 GB), by CCORE: made for websites, slides and infographics. It writes a page its own way and thinks first, so give it time.

Fixes

- ZAYA's tools work and its code is indented properly.
- A web page sent without a code block now opens as a site.

Not tried on a phone yet: the smoother text, the live window and all three models.

## Build 1073 (2026-12-28, `b87f710`)

Three new models, under Code in the recommended list

- Dory 2.0 4B (2.8 GB), by NVIDIA: has an Effort slider from 1 to 4. Low is faster, high is smarter. It starts at 2. The slider is in the model menu at the top of a chat and in the model's details.
- ZAYA1.5 8B (5.0 GB), by Zyphra: quick for its size, good at fixing code and using tools.
- Web Coder 4B (2.7 GB), by CCORE: made for websites, slides and infographics. It writes a page its own way and thinks first, so give it time.

Fixes

- ZAYA's tools work and its code is indented properly.
- A web page sent without a code block now opens as a site.

Not tried on a phone yet: all three models.

## Build 1072 (2026-12-28, `a21ec3e`)

More from "Let models use more than 6 GB"

- With the switch on (under Models), MiniCPM5 15B and Mellum 2.1 12B are now offered. Both are about 7 GB and quick for their size: only a small part of the model works on each word.
- They fill most of the phone's memory, so other apps will close sooner. If the app closes while one loads, turn the switch off again.

Logs

- Fewer repeated memory lines, so a copied log covers more.

Not tried on a phone yet: both models with the switch on.

## Build 1071 (2026-12-28, `6379e6e`)

Qwen4 35B Fast

- A second way to run Qwen4 35B, built on Anemll's open engine. The graphics chip and the Neural Engine share the work, most of the model stays in memory, and a small helper guesses the next words.
- Its makers measured 29 to 46 tokens a second on an iPhone Duo. It can also read photos.
- Get it under Models. It's a 28.8 GB download. The first start prepares it for your phone and takes a few minutes.
- The model is packed smaller than the one you have (2.75 bits instead of 4), so its answers can be a little weaker. Both can stay on the phone.

A thermometer on the Duo

- On the right edge, folded and unfolded: Cool, Warm, Hot, Too hot. iPhones don't tell apps the degrees.

Game Mode

- iOS now treats the app as a game, which raises its memory limit from 6 to 8 GB. iOS turns Game Mode on by itself. To turn it off, open Control Center while the app is open.
- New switch under Models: "Let models use more than 6 GB". It's off to start with. Bigger models and longer chats then fit.
- The line under it shows whether Game Mode is on and the limit you have now.
- The phone may get hotter and slow down sooner in Game Mode, and iPhone Mirroring may not work.

Not tried on a phone yet: all three.

## Build 1068 (2026-12-27, `71ff409`)

Websites with Qwen4, and a shorter wait

Fixed

- Asking Qwen4 for a website or app ended with "Nothing to answer" and nothing was made. It happened whenever it said something before it started building

Qwen4 35B

- It keeps what it has read of the instructions when the app is updated. Before, the first message after every update meant reading them again, about 25 seconds. The first message on this build still does, once
- Fewer stops to wait for the GPU while it writes
- It keeps up to 2 GB of experts in memory instead of 3. With 3, iOS ran short and took it back, and it was no faster
- The log has a [speed] line after each reply: where the time for a word goes. That line is what to send me

Also

- The log no longer says the app died when iOS had only started it in the background

Not tried on a phone yet: all of the above. How much faster Qwen4 writes isn't measured.

## Build 1067 (2026-12-27, `7c4f0bc`)

Qwen4 uses the memory it has, and the design problems from the cover screenshot

Qwen4 35B

- The experts it uses most now stay in memory, up to 3 GB of them, instead of being read from storage for every word. Expect the app to use around 4 GB while it writes
- It gives memory back when the phone runs short, and when you leave the app
- Memory no longer creeps up during a long reply
- The log has a new line after each reply: how many experts were in memory, and how long it waited for storage. That line is what to send me

Fixed

- The log no longer contains the words of a reply. It did for the first reply after loading Qwen4
- The ring round a working chat fits its tile
- The speed number on the cover sits at the bottom right, clear of the buttons
- The cover stays the cover while the keyboard is up
- Greys are plain grey, no purple in them
- Chat list: one left and right edge for everything, even space round the selected chat, times under Yesterday instead of the day again
- Chats are named after what they're about. No more "Hello! How can I help you today?", and old ones are renamed a few at a time. Names you chose stay
- A chat that never got an answer says "No reply" instead of repeating its title
- Create's own chat is no longer in the chat list

Not tried on a phone yet: all of the above. How much faster Qwen4 gets isn't measured.

## Build 1066 (2026-12-27, `4c7e5de`)

Chats remember you, and fixes from reading through the newest code

Memory

- Chats now pick up what matters by themselves: people, work, plans, how you like answers
- It's read on this phone by Apple's model, or by the chat's own model if that runs on your phone or PC. Never by a cloud model
- What you say to a model on your phone or PC is never shown to a cloud model
- "Forget that..." works in a chat. Everything it knows is in Settings > About you, where you can remove it or switch memory off
- Without Apple Intelligence, only chats with a model on your phone or PC are read

Fixed

- Companions and Journal now say so when notifications are off for the app. That line could never show before, so if companions never write to you, look there first
- Replies about a file show the page they come from. That button never appeared
- Pairing: a code that fails no longer retries in a loop
- Adding a computer: closing the sheet before Done no longer leaves the password behind
- Compare: when one model can't start, the next one still gets its turn
- Console: a computer you removed no longer spins forever

Not tried on a phone yet: all of the above.

## Build 1065 (2026-12-27, `7ce6a57`)

One sheet for everything you add, a console, routines in a sentence, and five small moments

Adding things

- Paste a key and it finds out whose it is. Paste an address and it finds the models
- MCP servers: pick which tools are on. Ones that change things start switched off
- Computers near you are listed by themselves, with the Ollama, LM Studio or ComfyUI they run
- Pair with your PC by pointing the camera at the code
- ChatGPT and Claude chats count in as they arrive
- Everything you add can be undone for a few seconds

Console

- Settings > Connections > a computer > Console
- Type a command, or ask a question. A question becomes a command that waits until you tap Run

Routines

- Write one as a sentence: "Every weekday at 7, my calendar and the weather"
- Drag the time to change it. The separate edit page is gone

Settings

- Accounts and computers open in place

Moments, each shown once

- A model that finishes downloading lands in its square on the Models page
- Research shows a mark for each page as it's read. When it's done, the marks run into the sources and the answer comes in
- A companion's first picture is laid down like a print
- In the journal, the days in a row answer when today's square fills in
- The first launch: the button turns into the ask box
- None of them play in Low Power Mode, on a hot phone or with Reduce Motion

Not tried on a phone yet: all of the above.

## Build 1061 (2026-12-27, `e636ee5`)

Outside the app

- When it asks to do something and you're elsewhere, the notification has the button: Send, Add, or whatever it asks for, and Not now. It needs the phone unlocked. Long details open the chat instead
- Companions: hold their notification to write back. Your PC or a cloud model answers right away; a model on the phone answers when you next open the app
- Lock Screen and Dynamic Island: what the chat is doing, one mark per page read, Stop and Open. The answer's first lines stand there when it's done, and the island opens by itself
- New widgets: Next (chats that want something), Journal (days written, never what's in it), Companion (their last photo). The ask widget has a camera button
- A widget or notification for a companion opens their chat

Folding and unfolding

- The paragraph you're reading stays at the top. A long reply you're in the middle of isn't cut short when you fold
- The cursor stays in the box, and what you typed goes along

Compare

- Opens straight on your last question. Each answer shows its time and what it cost; Keep puts one into the chat, with Undo
- The ask box asks all of them. Two models on the phone take turns
- A chat on the phone goes to a cloud model only when you pick one

Files and recordings

- A PDF or text file opens on its own page. Ask about it: the answer lies over the ask box, and the file turns to the page with the sentence marked yellow. Slide along the marks at the edge to turn pages
- In a chat, tap an attached file to open it. Replies about a file have a button with the page they come from
- A recording has a line to slide along, speeds, and chapters with the words inside. Tap a sentence to go there, tap the name to change it, or ask the recording. Names and chapters come from a model on your phone or PC, never the cloud
- Recording shows the words as you speak, once dictation's model is on the phone
- Unfolded, files and recordings open beside Files or your chat

Not tried on a phone yet: all of the above

## Build 1060 (2026-12-27, `304a169`)

Outside the app

- When it asks to do something and you're elsewhere, the notification has the button: Send, Add, or whatever it asks for, and Not now. It needs the phone unlocked. Long details open the chat instead
- Companions: hold their notification to write back. Your PC or a cloud model answers right away; a model on the phone answers when you next open the app
- Lock Screen and Dynamic Island: what the chat is doing, one mark per page read, Stop and Open. The answer's first lines stand there when it's done, and the island opens by itself
- New widgets: Next (chats that want something), Journal (days written, never what's in it), Companion (their last photo). The ask widget has a camera button
- A widget or notification for a companion opens their chat

Folding and unfolding

- The paragraph you're reading stays at the top. A long reply you're in the middle of isn't cut short when you fold
- The cursor stays in the box, and what you typed goes along

Not tried on a phone yet: all of the above

## Build 1059 (2026-12-27, `a23d4f7`)

All models

- The page no longer works everything out again for every row, which held the app up, most of all with a paired PC that's off
- Long lists show ten first, then "All"
- If it still closes: Settings, Developer, Logs, Previous run, Copy, and paste that in our chat

Websites

- A site draws itself in the chat while it's being written, file by file
- It opens on its own page: Page, Files, Versions. Unfolded it's beside the chat; drag the edge between them
- Tap a headline, a button or a picture on the page and say what should change. "Try it" makes the links and buttons work
- Versions are a stack: slide through them, "Bring back" the one you want. Undo right after a change
- Files unfold where they are. Share sends the whole folder

Pictures

- Editor: the picture stays put and the tools change in one bar under it: Paint, Frame, Style, Cut out, Sharpen
- Style: slide through nine styles and your LoRAs. Up and down sets how strong a LoRA is
- The version before is under the picture's left edge: pull it over to compare
- Create: pull the corner of the picture for another shape
- Create: pinch, or tap the grid, for all pictures, three or five across (six unfolded)

Journal

- After Done the entry stays, and one question at a time comes up under it. How was today is one slide across five bars, and the light changes with it
- The question marks the sentence it's about. Your answer goes into the entry
- What was noted comes out of the words it was read from
- Charts: every day is one mark. Pick another subject and they move; a comparison sorts them into two groups. Slide along to read a day
- Change an entry by tapping its words. Delete has Undo
- Tap the box for questions your journal can answer

Not tried on a phone yet: all of the above

## Build 1058 (2026-12-27, `d1c7061`)

Websites

- A site draws itself in the chat while it's being written, file by file
- It opens on its own page: Page, Files, Versions. Unfolded it's beside the chat; drag the edge between them
- Tap a headline, a button or a picture on the page and say what should change. "Try it" makes the links and buttons work
- Versions are a stack: slide through them, "Bring back" the one you want. Undo right after a change
- Files unfold where they are. Share sends the whole folder

Pictures

- Editor: the picture stays put and the tools change in one bar under it: Paint, Frame, Style, Cut out, Sharpen
- Style: slide through nine styles and your LoRAs. Up and down sets how strong a LoRA is
- The version before is under the picture's left edge: pull it over to compare
- Create: pull the corner of the picture for another shape
- Create: pinch, or tap the grid, for all pictures, three or five across (six unfolded)

Journal

- After Done the entry stays, and one question at a time comes up under it. How was today is one slide across five bars, and the light changes with it
- The question marks the sentence it's about. Your answer goes into the entry
- What was noted comes out of the words it was read from
- Charts: every day is one mark. Pick another subject and they move; a comparison sorts them into two groups. Slide along to read a day
- Change an entry by tapping its words. Delete has Undo
- Tap the box for questions your journal can answer

Not tried on a phone yet: all of the above

## Build 1056 (2026-12-27, `27c3f35`)

Companions

- Making someone is one question at a time: tap an answer or type your own. A sentence builds up under their picture; tap any part of it to change it. "Surprise me" does it all
- Their portrait is drawn while you answer, and gets sharper as you go
- "Say hi" takes the portrait into their chat, they write first, and a first photo comes without asking
- Tap their name: everything about them is on one page. Portrait and look, what they remember (tap to change, x to forget, Undo), when they write first, voices you can hear, personality, photos and the prompt, which you can edit right there
- Tell them something to remember in the box on that page. Dates are picked up
- With the cursor in the box: "Send me a photo", then what kind. Type that you want a photo and you can pick the kind and place before sending
- Photos appear in their bubble while they're being made
- "Now and then" is called "Sometimes"

Models

- One page for what's on the phone, what to get, and Hugging Face, with search, size, speed and fit for this phone
- The leaderboard is now a sort order: Smartest
- The model's name fills up while it loads

Not tried on a phone yet: all of the above

## Build 1054 (2026-12-27, `734e9a9`)

When something goes wrong

- Every problem is one line with the button that fixes it, in the chat, in its row in Chats and on Home
- A reply that got cut off (too long, connection gone, PC switched off, app closed) goes on from its last word: "Go on"
- PC goes off halfway through a reply: the phone's model finishes it by itself
- Not enough memory: shows what it needs and what's free, with the context size that fits
- Chat too long for the model: one tap for a bigger context
- Search without internet: use the offline library, or answer without searching
- Download stopped by a lost connection: goes on by itself when the internet is back

Starting out

- Ask a question before you have a model: it's kept, you get a model right there, and it's answered when the download is done
- Home, Chats, Files and Create have something to tap when they're still empty

Not tried on a phone yet: all of the above

## Build 1053 (2026-12-27, `a98ddb7`)

Home

- What needs you or is still running is at the top: answer an approval, open a finished reply, watch progress
- Under it, things to do next, taken from your own day: a link or screenshot you copied, your next event, a page you left halfway
- Type and it finds your chats, places and settings as well

The ask box

- Search, Chat, Research and Picture are in the box itself: tap, or slide along them
- + opens a tray with your newest photos, the camera, files and scans
- With nothing typed, slide along the box to go to the next chat; pull it up for the tray
- When a model wants to do something, you get a plain question and one button

Chats

- Tap the model's name: models with their speed or price, thinking, context, share, copy, compare
- Pull past the end of a chat for a new one
- Sources and words come in one after the other; a source opens out of its chip

Create, pictures

- One menu under the model's name instead of the options page, with how long each model takes
- Shape, look and LoRAs over the box
- Pictures open out of the small one you tap; pull down to put them back

Companions, journal

- A companion's card grows into your chat, and today's page out of its card
- Your entry is counted and today's square fills in when you come back

Files, browser, Tonight, voice

- Files is one grid: pictures, pages, files, recordings and books, with buttons to narrow it down
- The browser has a start page with the sites you use most and what you read today, kept on this phone
- Routines are on Tonight with a switch each
- Voice opens out of its button; drag it down to end

Duo unfolded

- Slide along the rail to see each name, let go to go there
- Drag the edge of the list to resize it, or far left to put it away

Everywhere else

- Accounts, computers, routines, offline library, survival kit, projects, shortcuts and model pages now look like the rest of the app
- Downloads show how much is in and how fast, with Pause and Cancel, the same on every page

## Build 1052 (2026-12-27, `81a8d66`)

Home

- What needs you or is still running is at the top: answer an approval, open a finished reply, watch progress
- Under it, things to do next, taken from your own day: a link or screenshot you copied, your next event, a page you left halfway
- Type and it finds your chats, places and settings as well

The ask box

- Search, Chat, Research and Picture are in the box itself: tap, or slide along them
- + opens a tray with your newest photos, the camera, files and scans
- With nothing typed, slide along the box to go to the next chat; pull it up for the tray
- When a model wants to do something, you get a plain question and one button

Chats

- Tap the model's name: models with their speed or price, thinking, context, share, copy, compare
- Pull past the end of a chat for a new one
- Sources and words come in one after the other; a source opens out of its chip

Create, pictures

- One menu under the model's name instead of the options page, with how long each model takes
- Shape, look and LoRAs over the box
- Pictures open out of the small one you tap; pull down to put them back

Companions, journal

- A companion's card grows into your chat, and today's page out of its card
- Your entry is counted and today's square fills in when you come back

Files, browser, Tonight, voice

- Files is one grid: pictures, pages, files, recordings and books, with buttons to narrow it down
- The browser has a start page with the sites you use most and what you read today, kept on this phone
- Routines are on Tonight with a switch each
- Voice opens out of its button; drag it down to end

Duo unfolded

- Slide along the rail to see each name, let go to go there
- Drag the edge of the list to resize it, or far left to put it away

## Build 1050 (2026-12-27, `7f044af`)

Home

- What needs you or is still running is at the top: answer an approval, open a finished reply, watch progress
- Under it, things to do next, taken from your own day: a link or screenshot you copied, your next event, a page you left halfway
- Type and it finds your chats, places and settings as well

The ask box

- Search, Chat, Research and Picture are in the box itself: tap, or slide along them
- + opens a tray with your newest photos, the camera, files and scans
- With nothing typed, slide along the box to go to the next chat; pull it up for the tray
- When a model wants to do something, you get a plain question and one button

Chats

- Tap the model's name: models with their speed or price, thinking, context, share, copy, compare
- Pull past the end of a chat for a new one
- Sources and words come in one after the other; a source opens out of its chip

Create, pictures

- One menu under the model's name instead of the options page, with how long each model takes
- Shape, look and LoRAs over the box
- Pictures open out of the small one you tap; pull down to put them back

Companions, journal

- A companion's card grows into your chat, and today's page out of its card
- Your entry is counted and today's square fills in when you come back

## Build 1049 (2026-12-26, `91db798`)

Getting around

- Drag any page to the right: your chats and every place are underneath
- Chats show what they're about, a ring while they work, and are sorted by what needs you first
- Answer a chat's question right on its row; swipe for Archive, Delete and Pin, all with Undo
- One search for chats, places and settings

Settings

- Search every setting, and flip switches right in the results
- Seven pages instead of a maze of menus; most things change on the row itself
- Tools are tiles: tap to turn a kind on or off, hold for single tools
- On the unfolded Duo, the list stays beside the page
- Offline library is in Files, Routines are in Tonight

Look

- Springy movement throughout, no purple, no serif font

## Build 1046 (2026-12-26, `f880464`)

Speed

- Long replies no longer slow the app down: only the paragraph being written is redrawn
- Chats open and save away from the screen's work, and all load at once when the app starts
- Models on the phone load as soon as you tap the ask box, before you type
- Searching Chats no longer holds up typing
- Pictures in chats, companions and Create scroll smoothly
- Drawing pictures takes fewer trips through memory
- Journal charts: bigger labels when unfolded

PC app 1.7 (download it again on your PC)

- Rewriting text or code that's already in the chat is much faster

## Build 1044 (2026-12-24, `8d0ef60`)

Fixed

- iPhone Duo: the journal fits the screen on both sides of the phone.
- iPhone Duo unfolded: every page gets the empty strip beside the rail back, and the rail starts under the clock.
- Closing the app no longer loses what it was writing. Chats and searches go on when you open it again, and with your PC the reply arrives while the app is closed.
- "Spent its whole reply thinking": searches answered by your PC now skip the thinking and answer.
- Companions write first much more: a few minutes after a chat goes quiet, later the same day, and 2 times a day on Daily or 4 on Often. Their page shows when the next one comes.
- Replies from your PC appear word by word.

Journal (new, in the menu and on the Duo's rail)

- Opens with a question. Write or talk, and add photos.
- Afterwards it asks how the day was, something about what you wrote, and what to carry into tomorrow. Skip any of them. Tomorrow's page asks about it.
- Counts your entries, days in a row, longest run and times a week, with a square for every day.
- Makes its own charts of whatever keeps coming up: mood, sleep, coffee, runs, and the time of day you write. Slide over a chart to read a day.
- What you write about, with a bar for each. Tap one to see only those entries.
- Remembers things. Untick what it shouldn't keep, or remove it later.
- Ask it: "Do I sleep worse after coffee?" It answers from your entries, with a chart when there's enough to compare.
- Only read by the model on this phone or on your PC, never a cloud model.
- In its settings: a daily reminder, Face ID, whether companions can read it (off), the model, and Export.
- The number to call shows up if an entry sounds like you need someone.

PC and phone, side by side (since 1040)

- How fast each one writes, in tokens a second, in the model picker and in Settings → Computers. Needs the newest PC app.

Your PC when it's on, your phone when it isn't (since 1039)

- One switch: "Use my PC when it's on".

## Build 1042 (2026-12-24, `c9f2464`)

Fixed

- Closing the app no longer loses what it was writing. Chats and searches go on when you open it again, and with your PC the reply arrives while the app is closed.
- "Spent its whole reply thinking": searches answered by your PC now skip the thinking and answer.
- Companions write first much more: a few minutes after a chat goes quiet, later the same day, and 2 times a day on Daily or 4 on Often. Their page shows when the next one comes.
- Replies from your PC appear word by word.

Journal (new, in the menu and on the Duo's rail)

- Opens with a question. Write or talk, and add photos.
- Afterwards it asks how the day was, something about what you wrote, and what to carry into tomorrow. Skip any of them. Tomorrow's page asks about it.
- Counts your entries, days in a row, longest run and times a week, with a square for every day.
- Makes its own charts of whatever keeps coming up: mood, sleep, coffee, runs, and the time of day you write. Slide over a chart to read a day.
- What you write about, with a bar for each. Tap one to see only those entries.
- Remembers things. Untick what it shouldn't keep, or remove it later.
- Ask it: "Do I sleep worse after coffee?" It answers from your entries, with a chart when there's enough to compare.
- Only read by the model on this phone or on your PC, never a cloud model.
- In its settings: a daily reminder, Face ID, whether companions can read it (off), the model, and Export.
- The number to call shows up if an entry sounds like you need someone.

PC and phone, side by side (since 1040)

- How fast each one writes, in tokens a second, in the model picker and in Settings → Computers. Needs the newest PC app.

Your PC when it's on, your phone when it isn't (since 1039)

- One switch: "Use my PC when it's on".

## Build 1041 (2026-12-24, `045b255`)

Journal (new, in the menu and on the Duo's rail)

- Opens with a question. Write or talk, and add photos.
- Afterwards it asks how the day was, something about what you wrote, and what to carry into tomorrow. Skip any of them. Tomorrow's page asks about it.
- Counts your entries, days in a row, longest run and times a week, with a square for every day.
- Makes its own charts of whatever keeps coming up: mood, sleep, coffee, runs, and the time of day you write. Slide over a chart to read a day.
- What you write about, with a bar for each. Tap one to see only those entries.
- Remembers things. Untick what it shouldn't keep, or remove it later.
- Ask it: "Do I sleep worse after coffee?" It answers from your entries, with a chart when there's enough to compare.
- Only read by the model on this phone or on your PC, never a cloud model.
- In its settings: a daily reminder, Face ID, whether companions can read it (off), the model, and Export.
- The number to call shows up if an entry sounds like you need someone.

PC and phone, side by side (since 1040)

- How fast each one writes, in tokens a second, in the model picker and in Settings → Computers. Needs the newest PC app.

Your PC when it's on, your phone when it isn't (since 1039)

- One switch: "Use my PC when it's on".

## Build 1040 (2026-12-24, `7035565`)

PC and phone, side by side

- How fast each one writes, in tokens a second, with bars and how many times faster the PC is. In the model picker and in Settings → Computers.
- The PC measures its model when it starts, and again with every reply. The phone's number comes from your own replies too; "About" means it's still an estimate.
- Replies from the PC show their speed while they're written and afterwards, like the phone's.
- Needs the newest PC app.

Your PC when it's on, your phone when it isn't (since 1039)

- One switch: "Use my PC when it's on". It's at the top of the model picker, and in Settings → Computers.
- PC on: it answers. PC off, asleep or out of reach: a model on your phone answers in the same chat. When the PC is back, it takes over again by itself.
- If the PC goes away in the middle of a reply, the phone starts that reply again.
- Photos do the same: the PC makes them when it's there, MOSS-Image on the phone when it isn't.
- Settings → Computers: pick which phone model stands in, and whether new chats use the PC.
- Explicit talk stays on your PC or your phone. The phone never hands a chat to a cloud model for this.

Companion photos (new since 1036)

- Type your own for taken as, wearing, where, mood and light, and keep what you like. Hold one to remove it.
- Random button.
- Edit the whole prompt before it's sent. Prompts are written in full sentences and vary.
- Pick the image model.
- The sidebar can be closed in every chat, companions too.

PC app

- Answers the phone right away, also when ComfyUI is off.
- "Allow in Windows Firewall" button, for when the phone can't reach it.

## Build 1039 (2026-12-24, `a9aad69`)

Your PC when it's on, your phone when it isn't

- One switch: "Use my PC when it's on". It's at the top of the model picker, and in Settings → Computers.
- PC on: it answers. PC off, asleep or out of reach: a model on your phone answers in the same chat. When the PC is back, it takes over again by itself.
- If the PC goes away in the middle of a reply, the phone starts that reply again.
- Photos do the same: the PC makes them when it's there, MOSS-Image on the phone when it isn't.
- Settings → Computers: pick which phone model stands in, and whether new chats use the PC.
- Explicit talk stays on your PC or your phone. The phone never hands a chat to a cloud model for this.

Companion photos (new since 1036)

- Type your own for taken as, wearing, where, mood and light, and keep what you like. Hold one to remove it.
- Random button.
- Edit the whole prompt before it's sent. Prompts are written in full sentences and vary.
- Pick the image model.
- The sidebar can be closed in every chat, companions too.

PC app

- Answers the phone right away, also when ComfyUI is off.
- "Allow in Windows Firewall" button, for when the phone can't reach it.

## Build 1038 (2026-12-24, `8cc6416`)

Companion photos, and a sidebar you can put away

- Photos are described in full sentences: who took it, what they're doing, the outfit, the place, the light
- Every photo is taken another way: by a friend, candid, across the table, full length, mirror, self-timer, selfie
- A box for your own words under Taken as, Wearing, Where, Mood and Light. What you type stays as an option; hold it to remove it
- Random fills in the whole photo
- Tap Prompt to change the whole prompt. Reset brings the picks back
- Pick the image model: MOSS-Image, Z-Image Turbo, or your PC
- Your own words for a portrait's clothes, place and style too
- The person is described from the portrait that's shown, also when you wrote its prompt yourself
- Unfolded: a sidebar button puts the list away in every chat, companions too, and brings it back
- From 1036: the Windows app for your PC. Settings > Computers > Send the PC app to your PC

## Build 1036 (2026-12-24, `adfc7f7`)

Your PC, for companions and every chat

- New Windows app: runs a small or large language model and uses ComfyUI on your PC. Get it from Settings > Computers > Send the PC app to your PC
- Pair with the code on its page, over Tailscale. Companions switch to it by themselves
- Replies go on when you close the app and arrive as notifications
- Companions' messages for later are written on the PC, and their photos are made there with MOSS-Image
- Explicit talk works with the PC's model too. Words only, and never on the Lock Screen

## Build 1034 (2026-12-24, `39cf78d`)

Companions, fixed

- They no longer go round in circles: fuller personalities, something new to say each time, and phone models are kept from reusing words and lines
- Ask for a photo in your own words ("show me what you're wearing") and it's understood; they can also send one by themselves, with any model
- Explicit switch: the model is now clearly told it's on, with every message, and old refusals no longer drag it back. An 18+ mark shows by the name
- New page under it, Intimacy: pace, who leads, tone, how much they write, scenes or your own, what you like, what never happens
- Words only, with a model on the phone; the page says why when the switch has no effect. Intimate talk isn't kept in memories or shown on the Lock Screen
- They write first: iOS is now asked for permission (say Allow), messages are ready seconds after you stop talking, also later the same day, and for every companion

## Build 1032 (2026-12-24, `ba408cd`)

New: Companions

- In the menu (the heart on the unfolded Duo): make people to talk to, with their own portrait, voice, personality, job, city and prompts
- "Surprise me" fills someone in for you
- They remember what matters, write first, and can send photos and voice notes; tap the phone icon to call them
- Ask for a photo and a checklist opens: how it's taken, clothes, place, mood, light
- The portrait can be changed piece by piece: hair, face, eyes, skin, clothes, place, style
- Portraits and photos are drawn on the phone by MOSS-Image (10 GB). Same face each time
- Explicit switch on each companion's page: words only, 18 and over, with a model on the phone

## Build 1030 (2026-12-24, `38eda33`)

New since build 1029

Picture editor: open any picture and tap Edit. Say what to change, paint over something to remove or replace it, drag the frame in or out, cut out what's in front, or sharpen it. Every change is a version you can go back to and compare. Changes that draw something need FLUX.2 klein (5 GB); cropping, cutting out and sharpening don't.

The model knows its tools: it's told what it has and when to use each, and starts the website builder by itself, in any chat and in voice mode.

Websites and games: better instructions for the look, for games and for apps, and more checks before you see them. The app now fixes common mistakes itself: screens that show at the wrong time, boards wider than the phone, broken styles, and games that only had arrow keys (swipes work now).

Not tried on a real phone yet: the picture editor. Making a picture wider is new and the least tested part. If something goes wrong, Settings, Logs has the details.

## Build 1029 (2026-12-23, `b937e73`)

New since build 1022

Voice mode: the microphone comes back by itself if iOS stops it, instead of ending with "The microphone isn't available".

Websites: ask for one on Home or in any chat. It writes the HTML, CSS and scripts as real files, gets photos from the internet, opens the page, fixes what's broken and shows it in its own window. No code in the chat.

Home: things to make or do ("make a website", "wake me at 7", "draw a fox") go to the model and its tools instead of a web search.

Create: any picture shape, zoom, delete, and LoRAs from Hugging Face or Files.

MOSS-Image: a likely fix for the broken pictures, and the makers' own settings.

Qwen4: reads a prompt many tokens at a time instead of one by one.

Other models on the phone: they keep what they've already read, read while you type, and GGUF models guess ahead from the chat.

Leaving the app during a reply: a reply that gets cut off starts again.

Speed readout: counted by the engine. Logs: fewer memory lines.

Not tried on a real phone yet: the microphone fix, websites, the MOSS-Image fix and the new speeds. If one goes wrong, Settings, Logs has the details.

