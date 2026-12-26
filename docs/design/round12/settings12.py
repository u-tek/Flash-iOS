# Every setting in the app, once: the Swift index (HubKit/SettingsIndex.swift), settings-map.md
# and the playable boards of round 12 are all made from this table.
# id | name | page | control | words people type | where it is today
#   control: sw:key:on/off (a saved switch), sw (a switch the app looks up), pick, field, page, act
import re,json,os
T='''
model.default|Default model|models|pick|main ai which use switch change new chats qwen claude gpt gemini|Settings › Chats › Default model: shows it, can’t be tapped. Set by holding a model in the picker
model.thinking|Thinking|models|pick|reasoning effort think longer less smarter deeper slow quick fast answers|Settings › On your phone › Reasoning; Settings › Chats › Cloud reasoning; Models › Chat Settings › Qwen4 reasoning effort
model.context|Context window|models|pick|size tokens long chats remember forgets chat too long full kv|Settings › Context window (a page of its own, one menu per model)
model.phone|Models on this phone|models|page|download delete remove local offline on-device gguf mlx storage space free up manage|Settings › Models
model.find|Find a model|models|page|hugging face download new get more search browse recommended|Settings › Models › Find on Hugging Face
model.cellular|Download over cellular|models|sw:allowCellularDownload:off|mobile data 4g 5g wifi wi-fi only downloads network|Settings › Models › Downloads
model.apple|Apple Intelligence|models|page|foundation on-device small model status siri|Settings › On your phone › Apple Intelligence: a word, can’t be tapped
model.pc|Use my PC|models|sw|computer desktop windows gpu faster remote link|Settings › Computers › PC app; also in the model picker
model.pc.new|Use the PC for new chats|models|sw|computer default desktop|Settings › Computers › PC app
model.pc.off|When the PC is off|models|pick|computer fallback instead stand in unavailable asleep|Settings › Computers › PC app
model.pc.pair|Pair a PC|models|act|computer app connect unpair exe download link qr windows|Settings › Computers › PC app
model.best|Leaderboard|models|page|best fastest compare rank rating scores which model is|Settings › Model leaderboard
account.add|Add an account|models|page|api key provider openai anthropic claude chatgpt gemini google openrouter groq cloud sign in log in server lm studio ollama base url|Settings › AI providers › Add provider › a sheet
account.edit|Accounts|models|page|api key replace provider remove hide show in picker reload model list base url image model favourite star cloud|Settings › AI providers › each provider
spend|Spending|spending|page|cost money bill usage price dollars how much spent paid|Settings › Spending
spend.budget|Monthly budget|spending|field|limit cap spending money max cost|Settings › Spending
spend.prices|Model prices|spending|page|cost per token update openrouter price|Settings › Spending › a model
spend.clear|Clear spending history|spending|act|reset delete cost|Settings › Spending
answers.instructions|Instructions|answers|field|custom system prompt about me personality tone always every chat how to answer style rules|Settings › Chats › Instructions for every chat
answers.doubt|Mark unsure words|answers|sw:hub.showDoubt:on|not sure doubt confidence dotted line underline hallucination made up wrong uncertain|Settings › On your phone › Show what it wasn’t sure of
answers.ahead|Work ahead|answers|sw|start reading while i type answer follow-ups early faster prefetch battery ready|Settings › On your phone › Start reading while I type, and Answer follow-ups early (two switches)
answers.names|Name chats|answers|sw:hub.autoTitles:on|title titles rename automatic automatically|Settings › Chats › Name chats
style|Write like me|you|page|my style your model learn how i write tone sounds personal train|Settings › Your model
voice|Voice|voice|page|speak speaker read aloud talk talking sound accent phonon kokoro siri tts sample|Settings › Voice
voice.dictation|Dictation|voice|page|speech to text microphone mic parakeet transcribe type by talking|Settings › Voice
tools.on|Use tools|tools|sw:hub.localTools:on|agent abilities actions on-device functions|Settings › On your phone › Use tools
tools.each|Single tools|tools|page|calendar reminders weather maps contacts python code files widgets scan translate alarms email messages javascript|Settings › Tools: 49 switches in one list
tools.search|Search with|tools|pick|web search engine duckduckgo brave tavily key google internet|Settings › Tools › Web search
tools.paid|Paid web search|tools|sw:hub.nativeSearch:off|native provider search cost openai anthropic internet|Settings › What it can do › Paid web search
tools.ask.browser|Ask before it clicks or types|tools|sw:hub.browserAsk:on|browser permission confirm approve allow asking website|Settings › Tools › Browser
tools.ask.shortcuts|Ask before running a shortcut|tools|sw:hub.shortcutsAsk:on|permission confirm approve allow asking|Settings › Shortcuts
tools.ask.computer|Ask before each command|tools|sw:hub.sshAsk:on|permission confirm approve allow asking computer terminal ssh|Settings › Computers
tools.shortcuts.any|Allow any shortcut by name|tools|sw:hub.shortcutsAny:off|automation all|Settings › Shortcuts
memory|Memory|you|sw:hub.memoryEnabled:on|remember remembers forget facts about me knows learned|Settings › Tools › Memory
photos.search|Photo search|you|page|read my photos screenshots index words in pictures ocr find|Settings › Photo search
photos.screens|Screenshots only|you|sw:hub.photos.screenshotsOnly:off|photo search index|Settings › Photo search
privacy|Privacy shield|you|sw:hub.shield.on:off|hide personal details names email phone number card redact private secret cloud data|Settings › Privacy shield; also in the + menu
privacy.kinds|What the shield hides|you|page|names addresses numbers email phone card personal private|Settings › Privacy shield
connect.computers|Computers|connections|page|ssh server mac linux windows pc terminal remote add computer password|Settings › Computers
connect.key|This iPhone’s key|connections|act|ssh key copy let this iphone in public key command|Settings › Computers › Let this iPhone in
connect.agents|Coding agents|connections|page|claude code codex gemini cli aider programming tasks repo|Settings › Coding agents
connect.mcp|MCP servers|connections|page|plugins extensions connector tools server token add|Settings › MCP servers
connect.github|GitHub|connections|field|token code repo repository pull request personal access|Settings › Tools › GitHub
connect.shortcuts|Shortcuts|connections|page|automation siri apple lights home music|Settings › Shortcuts
connect.pictures|Picture servers|connections|page|comfyui automatic1111 image server computer draw stable diffusion|Settings › Tools › Images › Image servers
look.scheme|Light or dark|app|pick|dark mode night light mode theme appearance white black automatic day background|Settings › Appearance
look.colour|Colour|app|pick|glow color app icon light teal blue gold accent theme|Settings › Appearance › Glow and icon, and Accent
look.glow|Coloured glow|app|sw|light behind color animation turn off lights|Settings › Appearance › Glow and icon
look.size|Text size|app|pick|bigger larger smaller letters font size zoom read hard to see|Settings › Appearance › Text
look.font|Font|app|pick|typeface rounded mono letters|Settings › Appearance › Text
look.messages|Your messages|app|pick|bubble title outline plain chat style|Settings › Appearance › Chat
look.compact|Compact spacing|app|sw|dense tight space messages closer|Settings › Appearance › Chat
look.reset|Back to the default look|app|act|reset appearance undo restore|Settings › Appearance
look.opening|Play the opening|app|act|intro first launch welcome animation onboarding|Settings › Appearance
app.lock|Lock Screen status|app|sw:hub.liveActivity:on|live activity dynamic island progress notification|Settings › Chats › Lock Screen status
app.import|Import chats|app|page|chatgpt claude export history bring move transfer|Settings › Import chats
app.delete|Delete all chats|app|act|clear erase wipe remove history everything|Settings › Delete all chats
app.updates|Updates|app|page|version new build install testflight sideload latest update|Settings › Updates, and Settings › Help › Version
files.library|Offline library|files|page|wikipedia kiwix zim books survival kit without internet maps medical|Settings › Offline library
tonight.routines|Routines|tonight|page|schedule every day daily repeat automatic morning brief watch timer|Settings › Routines
tonight.jobs|Tonight|tonight|page|overnight night sleep while i sleep charging research read|Settings › Tonight; also in the menu
create.model|Make pictures with|create|pick|image model source generator playground z-image draw|Settings › Tools › Images; also Create › Options
create.models|Picture models|create|page|image download stable diffusion lora loras style|Create › Options › Get more models
create.options|Picture options|create|page|steps sampler guidance seed size shape negative prompt quality count|Create › Options: 12 controls in a sheet
create.forming|Show the picture forming|create|sw:studio.previews:on|preview image steps progress|Create › Options › More
create.comfy|ComfyUI|create|page|workflow nodes graph image|Create › Options
journal.asks|Journal reminder|journal|sw|asks at notification remind time evening diary write every day|Journal › at the foot of the page
journal.lock|Lock the journal|journal|sw|face id passcode private diary|Journal › at the foot of the page
journal.companions|Companions can read the journal|journal|sw|diary share mara private|Journal › at the foot of the page
journal.model|Journal model|journal|pick|which ai diary reads|Journal › at the foot of the page
journal.export|Export the journal|journal|act|save backup diary download share|Journal › at the foot of the page
companions|Companions’ settings|companions|page|personality photos voice portrait skills writes first messages me how often prompts|Companions › someone › their name
dev.speed|Speed test|developer|page|benchmark diagnostics tokens per second tok/s slow performance how fast heat memory battery|Settings › Diagnostics
dev.details|Measurements|developer|page|memory ram footprint address space entitlements signature storage heat diagnostics|Settings › Diagnostics › Details
dev.logs|Logs|developer|page|crash error problem report bug debug copy log something wrong|Settings › Logs
dev.io|Expert I/O fanout|developer|pick|read chunks pread flash moe split storage|Settings › Models › I/O Settings
dev.template|Chat template|developer|sw:chatTemplateEnabled:on|raw prompt format|Settings › Models › Chat Settings
dev.clear|Clear test history|developer|act|benchmark errors reset diagnostics|Settings › Diagnostics › Details
'''.strip().split('\n')
PAGES=dict(models='Models',spending='Spending',answers='Answers',you='About you',voice='Voice',tools='Tools',
 connections='Connections',app='App',files='Files',tonight='Tonight',create='Create',journal='Journal',companions='Companions',developer='Developer')
ALL=[]
for l in T:
    i,n,p,c,w,old=l.split('|'); assert p in PAGES,l
    ALL.append(dict(id=i,name=n,page=p,control=c,words=w,old=old))
assert len({a['id'] for a in ALL})==len(ALL)
