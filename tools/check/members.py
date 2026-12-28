# Members used on the app's own types, against what those types declare. One pass over every file.
import re,glob,sys,collections
app=[f for d in ('App','Bridge','Diagnostics','Hub','Models','Services','Views','Shared') for f in glob.glob(d+'/**/*.swift',recursive=True)]
kit=[f for d in ('HubKit','LocalEngines','ComfyKit','ComfyEngine','VoiceEngine') for f in glob.glob(d+'/Sources/**/*.swift',recursive=True)]
src={f:open(f).read() for f in app+kit}
has=collections.defaultdict(set); types=set(); nested=collections.defaultdict(set)
decl=re.compile(r"\b(class|struct|enum|extension|actor|protocol|var|let|func|case|typealias)\s+`?([\w.]+)`?([^\n]*)")
for f,s in src.items():
    s=re.sub(r'"""[\s\S]*?"""','""',s); s=re.sub(r'"(?:\\.|[^"\\\n])*"','""',s); s=re.sub(r"//[^\n]*","",s); s=re.sub(r"/\*[\s\S]*?\*/","",s)
    stack=[]; depth=0; pend=None
    for line in s.split('\n'):
        for m in decl.finditer(line):
            k,n,rest=m.groups()
            if k in('class','struct','enum','extension','actor','protocol') and n not in('func','var','let'):
                n=n.split('.')[-1]
                if k=='class' and rest.lstrip().startswith(('func','var')): continue
                types.add(n)
                if stack: has[stack[-1][0]].add(n)
                pend=n
            elif stack:
                has[stack[-1][0]].add(n)
                if k in('var','let','case'):
                    for x in re.findall(r"[,(]\s*(\w+)",rest): has[stack[-1][0]].add(x)
        for ch in line:
            if ch=='{':
                depth+=1
                if pend: stack.append((pend,depth)); pend=None
            elif ch=='}':
                if stack and stack[-1][1]==depth: stack.pop()
                depth-=1
own={'providers':'ProviderStore','tools':'ToolRegistry','router':'AppRouter','runner':'ChatRunner','mcp':'MCPStore','desk':'SettingsDesk','look':'Appearance','updater':'AppUpdater','downloads':'DownloadManager','downloadManager':'DownloadManager','link':'PCLink','panel':'PanelState','list':'InboxState','projects':'ProjectStore','engine':'FlashMoEEngine','photos':'PhotoIndexer','shield':'PrivacyShieldStatus','pack':'ModelPack','stage':'AskStage','now':'ChatsNow','diag':'DiagnosticsCenter','store':'ConversationStore'}
bad=set()
for f in sys.argv[1:]:
    s=re.sub(r"//[^\n]*","",src[f])
    def no(t,n): return t in types and n not in has[t] and n not in('self','init','allCases','Type','shared','rawValue','ID')
    for m in re.finditer(r"\b([A-Z]\w+)\.shared\.(\w+)",s):
        if no(*m.groups()): bad.add((f,m.group(0)))
    for m in re.finditer(r"(?<![\w.$])([A-Z]\w+)\.(\w+)",s):
        if no(*m.groups()): bad.add((f,m.group(0)))
    for m in re.finditer(r"(?<![\w.])\$?(%s)\.(\w+)"%'|'.join(own),s):
        if no(own[m.group(1)],m.group(2)): bad.add((f,m.group(0),own[m.group(1)]))
for b in sorted(bad): print(*b)
print(len(types),'types,',len(sys.argv)-1,'files')
