# SwiftUI names without the import; types declared twice at top level; the same function twice in a type
import re,sys,subprocess,collections
fs=[f for f in subprocess.run("git ls-files -co --exclude-standard -- '*.swift'",shell=True,capture_output=True,text=True).stdout.split('\n') if f and '/Tests/' not in f and not f.startswith(('ComfyKit/','ComfyEngine/','HubKit/'))]
import os
fs=[f for f in fs if os.path.exists(f)]
types=collections.defaultdict(list)
def strip(s):
    s=re.sub(r'""".*?"""','""',s,flags=re.S); s=re.sub(r'"(?:\\.|[^"\\\n])*"','""',s); s=re.sub(r'/\*.*?\*/','',s,flags=re.S); return re.sub(r'//.*','',s)
for f in fs:
    raw=open(f).read(); s=strip(raw)
    if not re.search(r'^\s*(@preconcurrency )?import (SwiftUI|WidgetKit|AppIntents)',s,re.M) and re.search(r'\b(Transaction|withTransaction|withAnimation|Color\.|some View|@State|@Entry|@AppStorage|Namespace\.ID|Binding<)',s): print('no SwiftUI import:',f)
    t='app' if f.split('/')[0] in ('Hub','Views','Diagnostics','Services','App','Models','Shared') else f.split('/')[0]
    for m in re.finditer(r'^(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:public|private|fileprivate|final|nonisolated|indirect)\s+)*(struct|class|enum|actor|protocol)\s+(\w+)',s,re.M): types[(t,m[2])].append(f)
    d=0; sig=collections.defaultdict(int); stack=['']; 
    for line in s.split('\n'):
        m=re.match(r'\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:\w+\s+)*?(struct|class|enum|actor|extension|protocol)\s+([\w.]+)',line)
        if m and '{' in line and line.count('{')>line.count('}'): stack+= [m[2]]+['{']*(line.count('{')-line.count('}')-1); continue
        g=re.match(r'\s*(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:private|fileprivate|public|static|nonisolated|mutating|override|final|class)\s+)*(func\s+\w+[^{]*|var\s+\w+)',line)
        if g and stack[-1] not in ('{',''):
            k=(stack[-1],re.sub(r'\s+',' ',g[1]).strip()); 
            if k[1].startswith('func'): 
                k=(k[0],re.sub(r'\b(\w+)\s+\w+:',r'\1:',k[1]))
            sig[k]+=1
        n=line.count('{')-line.count('}')
        if n>0: stack+=['{']*n
        else:
            for _ in range(-n):
                if len(stack)>1: stack.pop()
    for k,n in sig.items():
        if n>1 and '#if' not in raw: print('twice in',f,k)
for k,v in types.items():
    if len(v)>1: print('type twice',k,v)
print(len(fs),'files')
