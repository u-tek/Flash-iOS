# settings-map.md: where every setting is today and where it goes, from the same table as the index
from settings12 import ALL,PAGES
MAIN={'model.default':'Settings, Models: unfolds on the row','model.thinking':'Settings, Models: on the row (one choice for phone and cloud); also under the model’s name in a chat',
'model.context':'Settings › Models, inside the model; also under the model’s name in a chat','answers.instructions':'Settings, Answers: unfolds on the row','answers.doubt':'Settings, Answers: switch on the row','answers.ahead':'Settings, Answers: one switch for both',
'answers.names':'Settings, App › Chats: unfolds','app.import':'Settings, App › Chats: unfolds, then a sheet','app.delete':'Settings, App › Chats: unfolds; Undo as well as the question','app.lock':'Settings, App: switch on the row','app.updates':'Settings, App: version and Install on the row',
'look.scheme':'Settings, App: on the row','look.colour':'Settings, App: six colours on the row, glow, icon and accent together','privacy':'Settings, Tools: switch on the row; also on About you',
'files.library':'Files › Library','tonight.routines':'Tonight, Every day','tonight.jobs':'Tonight','create.model':'Create: tap the model’s name','create.models':'Create: tap the model’s name › More models','create.options':'Create: tap the model’s name › Steps','create.forming':'Create: tap the model’s name','create.comfy':'Create: tap the model’s name',
'companions':'Companions › someone: tap their name','voice':'Settings › Voice','spend':'Settings › Spending','memory':'Settings › About you','style':'Settings › About you','tools.each':'Settings › Tools: 16 tiles, one for each kind of thing; hold one for its single tools'}
KIND={'sw':'switch','pick':'choice','field':'text','page':'','act':'button'}
def new(a):
    i=a['id']
    if i in MAIN: return MAIN[i]
    if i.startswith('look.'): return 'Settings, App › Text: unfolds'
    if i.startswith('journal.'): return 'Journal, at the foot (unchanged)'
    if i.startswith('account.'): return 'Settings › Models, Accounts'
    if i.startswith('model.pc'): return 'Settings › Models, Your PC'
    return 'Settings › '+PAGES[a['page']]
o=['# Settings: old place to new place','','%d settings, from `tools/settings12.py`, which also makes `HubKit/Sources/HubKit/SettingsIndex.swift`. Search finds every one of them; the switches can be flipped in the results.'%len(ALL),'',
'| | Today | New |','|---|---|---|','| Rows on the Settings page | 36, and one for each account | 19 |','| Pages and sheets below it | 41 | 17: 7 pages, 10 sheets |','| Deepest | 5 | 3 |','| Rows that do nothing when tapped | 3 | 0 |','| Search | none | everything |','',
'**The 7 pages:** Models, Spending, Voice, Tools, Connections, About you, Developer.  ','**The 10 sheets:** browse models, a model on Hugging Face, an account, a computer, its console, pair a PC, an MCP server, a picture server, a shortcut, import chats.','','## Every setting','','| Setting | Kind | Today | New |','|---|---|---|---|']
o+=['| %s | %s | %s | %s |'%(a['name'],KIND[a['control'].split(':')[0]],a['old'],new(a)) for a in ALL]
X=[('Version','Settings › Help: a row that does nothing','Beside Updates; Build and version in Developer › Measurements'),('Cloud reasoning and Reasoning (Qwen), and Qwen’s again under Models › Chat Settings','three places','Thinking, one place. “Model default” goes: each model keeps the last level it was used with'),
('Start reading while I type, Answer follow-ups early','two switches','Work ahead: sets both saved keys'),('An account’s name, address, key, image model, favourite models, Show in model picker, Reload, Remove','Settings › AI providers › account','Settings › Models › Accounts › the account’s sheet'),
('A model’s file, licence, architecture, storage, Delete','Models › a model › details','Settings › Models: unfolds inside the model'),('An MCP server’s On, Ask before each use, token, its single tools, Reconnect, Remove','Settings › MCP servers › server','Settings › Connections › MCP servers › the server’s sheet. “Ask before each use” is also listed under Tools, Ask first'),
('The 49 single tool switches','Settings › Tools, one long list','Settings › Tools: 16 tiles; holding a tile lists the ones inside. Saved keys stay as they are'),('Search service’s key (Brave, Tavily)','Settings › Tools › Web search','Settings › Tools: unfolds under Search with when that service is picked'),
('PC app: address, code, port, wake','Settings › Computers › PC app','Settings › Models, Your PC › Pair a PC'),('Computer: host, user, port, key or password, folder','Settings › Computers › computer','Settings › Connections › Computers › its sheet'),('Coding agents: which agent, on which computer, jobs','Settings › Coding agents','Settings › Connections; a running job is a row in the chat list like any other work'),
('Accent colour, eleven to choose from, with purple, orchid and indigo','Settings › Appearance','Gone as a choice of its own: follows Colour. Purple is against the rules; anyone on it moves to the standard'),('Serif among the fonts','Settings › Appearance › Text','Gone: against the rules'),
('Your chats: name, project, share, compact, instructions for this chat, compare','+ › This chat, and holding a row','Tap the model’s name in the chat; hold a row in the list'),('Look in (Web, News, Academic, Reddit, YouTube, Code, Offline)','+ › Look in','Tap Search again in the ask box'),('Privacy shield for one chat','+','Stays off + ; the switch on Settings, and found by typing it on Home'),
('Companion: personality, photos, voice, skills, how often they write','Companions › someone › their name › pages','Same sheet, from their name; Writes first is a switch on it')]
o+=['','## Not single settings','','| What | Today | New |','|---|---|---|']+['| %s | %s | %s |'%x for x in X]
o+=['','## Found on the way','','- `hub.maxTokens` and `hub.toolsDefault` are read by the app but nothing sets them. Leave them out of the page; remove the reads or give them a place in Developer.','- “Default model” can only be set by holding a model in the picker today.','']
open('/tmp/claude-0/s/696021781949/scratchpad/r12/settings-map.md','w').write('\n'.join(o))
