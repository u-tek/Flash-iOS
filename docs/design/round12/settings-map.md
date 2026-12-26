# Settings: old place to new place

78 settings, from `tools/settings12.py`, which also makes `HubKit/Sources/HubKit/SettingsIndex.swift`. Search finds every one of them; the switches can be flipped in the results.

| | Today | New |
|---|---|---|
| Rows on the Settings page | 36, and one for each account | 19 |
| Pages and sheets below it | 41 | 17: 7 pages, 10 sheets |
| Deepest | 5 | 3 |
| Rows that do nothing when tapped | 3 | 0 |
| Search | none | everything |

**The 7 pages:** Models, Spending, Voice, Tools, Connections, About you, Developer.  
**The 10 sheets:** browse models, a model on Hugging Face, an account, a computer, its console, pair a PC, an MCP server, a picture server, a shortcut, import chats.

## Every setting

| Setting | Kind | Today | New |
|---|---|---|---|
| Default model | choice | Settings › Chats › Default model: shows it, can’t be tapped. Set by holding a model in the picker | Settings, Models: unfolds on the row |
| Thinking | choice | Settings › On your phone › Reasoning; Settings › Chats › Cloud reasoning; Models › Chat Settings › Qwen4 reasoning effort | Settings, Models: on the row (one choice for phone and cloud); also under the model’s name in a chat |
| Context window | choice | Settings › Context window (a page of its own, one menu per model) | Settings › Models, inside the model; also under the model’s name in a chat |
| Models on this phone |  | Settings › Models | Settings › Models |
| Find a model |  | Settings › Models › Find on Hugging Face | Settings › Models |
| Download over cellular | switch | Settings › Models › Downloads | Settings › Models |
| Apple Intelligence |  | Settings › On your phone › Apple Intelligence: a word, can’t be tapped | Settings › Models |
| Use my PC | switch | Settings › Computers › PC app; also in the model picker | Settings › Models, Your PC |
| Use the PC for new chats | switch | Settings › Computers › PC app | Settings › Models, Your PC |
| When the PC is off | choice | Settings › Computers › PC app | Settings › Models, Your PC |
| Pair a PC | button | Settings › Computers › PC app | Settings › Models, Your PC |
| Leaderboard |  | Settings › Model leaderboard | Settings › Models |
| Add an account |  | Settings › AI providers › Add provider › a sheet | Settings › Models, Accounts |
| Accounts |  | Settings › AI providers › each provider | Settings › Models, Accounts |
| Spending |  | Settings › Spending | Settings › Spending |
| Monthly budget | text | Settings › Spending | Settings › Spending |
| Model prices |  | Settings › Spending › a model | Settings › Spending |
| Clear spending history | button | Settings › Spending | Settings › Spending |
| Instructions | text | Settings › Chats › Instructions for every chat | Settings, Answers: unfolds on the row |
| Mark unsure words | switch | Settings › On your phone › Show what it wasn’t sure of | Settings, Answers: switch on the row |
| Work ahead | switch | Settings › On your phone › Start reading while I type, and Answer follow-ups early (two switches) | Settings, Answers: one switch for both |
| Name chats | switch | Settings › Chats › Name chats | Settings, App › Chats: unfolds |
| Write like me |  | Settings › Your model | Settings › About you |
| Voice |  | Settings › Voice | Settings › Voice |
| Dictation |  | Settings › Voice | Settings › Voice |
| Use tools | switch | Settings › On your phone › Use tools | Settings › Tools |
| Single tools |  | Settings › Tools: 49 switches in one list | Settings › Tools: 16 tiles, one for each kind of thing; hold one for its single tools |
| Search with | choice | Settings › Tools › Web search | Settings › Tools |
| Paid web search | switch | Settings › What it can do › Paid web search | Settings › Tools |
| Ask before it clicks or types | switch | Settings › Tools › Browser | Settings › Tools |
| Ask before running a shortcut | switch | Settings › Shortcuts | Settings › Tools |
| Ask before each command | switch | Settings › Computers | Settings › Tools |
| Allow any shortcut by name | switch | Settings › Shortcuts | Settings › Tools |
| Memory | switch | Settings › Tools › Memory | Settings › About you |
| Photo search |  | Settings › Photo search | Settings › About you |
| Screenshots only | switch | Settings › Photo search | Settings › About you |
| Privacy shield | switch | Settings › Privacy shield; also in the + menu | Settings, Tools: switch on the row; also on About you |
| What the shield hides |  | Settings › Privacy shield | Settings › About you |
| Computers |  | Settings › Computers | Settings › Connections |
| This iPhone’s key | button | Settings › Computers › Let this iPhone in | Settings › Connections |
| Coding agents |  | Settings › Coding agents | Settings › Connections |
| MCP servers |  | Settings › MCP servers | Settings › Connections |
| GitHub | text | Settings › Tools › GitHub | Settings › Connections |
| Shortcuts |  | Settings › Shortcuts | Settings › Connections |
| Picture servers |  | Settings › Tools › Images › Image servers | Settings › Connections |
| Light or dark | choice | Settings › Appearance | Settings, App: on the row |
| Colour | choice | Settings › Appearance › Glow and icon, and Accent | Settings, App: six colours on the row, glow, icon and accent together |
| Coloured glow | switch | Settings › Appearance › Glow and icon | Settings, App › Text: unfolds |
| Text size | choice | Settings › Appearance › Text | Settings, App › Text: unfolds |
| Font | choice | Settings › Appearance › Text | Settings, App › Text: unfolds |
| Your messages | choice | Settings › Appearance › Chat | Settings, App › Text: unfolds |
| Compact spacing | switch | Settings › Appearance › Chat | Settings, App › Text: unfolds |
| Back to the default look | button | Settings › Appearance | Settings, App › Text: unfolds |
| Play the opening | button | Settings › Appearance | Settings, App › Text: unfolds |
| Lock Screen status | switch | Settings › Chats › Lock Screen status | Settings, App: switch on the row |
| Import chats |  | Settings › Import chats | Settings, App › Chats: unfolds, then a sheet |
| Delete all chats | button | Settings › Delete all chats | Settings, App › Chats: unfolds; Undo as well as the question |
| Updates |  | Settings › Updates, and Settings › Help › Version | Settings, App: version and Install on the row |
| Offline library |  | Settings › Offline library | Files › Library |
| Routines |  | Settings › Routines | Tonight, Every day |
| Tonight |  | Settings › Tonight; also in the menu | Tonight |
| Make pictures with | choice | Settings › Tools › Images; also Create › Options | Create: tap the model’s name |
| Picture models |  | Create › Options › Get more models | Create: tap the model’s name › More models |
| Picture options |  | Create › Options: 12 controls in a sheet | Create: tap the model’s name › Steps |
| Show the picture forming | switch | Create › Options › More | Create: tap the model’s name |
| ComfyUI |  | Create › Options | Create: tap the model’s name |
| Journal reminder | switch | Journal › at the foot of the page | Journal, at the foot (unchanged) |
| Lock the journal | switch | Journal › at the foot of the page | Journal, at the foot (unchanged) |
| Companions can read the journal | switch | Journal › at the foot of the page | Journal, at the foot (unchanged) |
| Journal model | choice | Journal › at the foot of the page | Journal, at the foot (unchanged) |
| Export the journal | button | Journal › at the foot of the page | Journal, at the foot (unchanged) |
| Companions’ settings |  | Companions › someone › their name | Companions › someone: tap their name |
| Speed test |  | Settings › Diagnostics | Settings › Developer |
| Measurements |  | Settings › Diagnostics › Details | Settings › Developer |
| Logs |  | Settings › Logs | Settings › Developer |
| Expert I/O fanout | choice | Settings › Models › I/O Settings | Settings › Developer |
| Chat template | switch | Settings › Models › Chat Settings | Settings › Developer |
| Clear test history | button | Settings › Diagnostics › Details | Settings › Developer |

## Not single settings

| What | Today | New |
|---|---|---|
| Version | Settings › Help: a row that does nothing | Beside Updates; Build and version in Developer › Measurements |
| Cloud reasoning and Reasoning (Qwen), and Qwen’s again under Models › Chat Settings | three places | Thinking, one place. “Model default” goes: each model keeps the last level it was used with |
| Start reading while I type, Answer follow-ups early | two switches | Work ahead: sets both saved keys |
| An account’s name, address, key, image model, favourite models, Show in model picker, Reload, Remove | Settings › AI providers › account | Settings › Models › Accounts › the account’s sheet |
| A model’s file, licence, architecture, storage, Delete | Models › a model › details | Settings › Models: unfolds inside the model |
| An MCP server’s On, Ask before each use, token, its single tools, Reconnect, Remove | Settings › MCP servers › server | Settings › Connections › MCP servers › the server’s sheet. “Ask before each use” is also listed under Tools, Ask first |
| The 49 single tool switches | Settings › Tools, one long list | Settings › Tools: 16 tiles; holding a tile lists the ones inside. Saved keys stay as they are |
| Search service’s key (Brave, Tavily) | Settings › Tools › Web search | Settings › Tools: unfolds under Search with when that service is picked |
| PC app: address, code, port, wake | Settings › Computers › PC app | Settings › Models, Your PC › Pair a PC |
| Computer: host, user, port, key or password, folder | Settings › Computers › computer | Settings › Connections › Computers › its sheet |
| Coding agents: which agent, on which computer, jobs | Settings › Coding agents | Settings › Connections; a running job is a row in the chat list like any other work |
| Accent colour, eleven to choose from, with purple, orchid and indigo | Settings › Appearance | Gone as a choice of its own: follows Colour. Purple is against the rules; anyone on it moves to the standard |
| Serif among the fonts | Settings › Appearance › Text | Gone: against the rules |
| Your chats: name, project, share, compact, instructions for this chat, compare | + › This chat, and holding a row | Tap the model’s name in the chat; hold a row in the list |
| Look in (Web, News, Academic, Reddit, YouTube, Code, Offline) | + › Look in | Tap Search again in the ask box |
| Privacy shield for one chat | + | Stays off + ; the switch on Settings, and found by typing it on Home |
| Companion: personality, photos, voice, skills, how often they write | Companions › someone › their name › pages | Same sheet, from their name; Writes first is a switch on it |

## Found on the way

- `hub.maxTokens` and `hub.toolsDefault` are read by the app but nothing sets them. Leave them out of the page; remove the reads or give them a place in Developer.
- “Default model” can only be set by holding a model in the picker today.
