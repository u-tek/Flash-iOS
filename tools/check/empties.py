# Group { only an if without else } or EmptyView() with .task/.onAppear/.onChange/.onReceive/.onDisappear/.sheet: it never runs while it's empty
import re,glob
def close(s,i):
    d=0
    while i<len(s):
        c=s[i]
        if c=='{': d+=1
        elif c=='}':
            d-=1
            if d==0: return i
        i+=1
    return -1
def chain(s,i):
    """names of the modifiers after i"""
    out=[]
    while True:
        m=re.match(r'\s*(?://[^\n]*\n\s*)*\.(\w+)',s[i:])
        if not m: return out
        name=m.group(1); i+=m.end(); out.append(name)
        while True:
            m=re.match(r'[ ]*([({])',s[i:])
            if not m: break
            o=s[i+m.start(1)]; c={'(':')','{':'}'}[o]; j=i+m.start(1); d=0
            while j<len(s):
                if s[j]==o: d+=1
                elif s[j]==c:
                    d-=1
                    if d==0: break
                j+=1
            i=j+1
RUN={'task','onAppear','onChange','onReceive','onDisappear','sheet','alert','confirmationDialog','fullScreenCover','popover','fileImporter','photosPicker','onOpenURL'}
def solid(body):
    """has something besides ifs without else"""
    b=body; i=0; n=len(b)
    while i<n:
        m=re.match(r'\s+|//[^\n]*',b[i:])
        if m: i+=m.end(); continue
        m=re.match(r'let [^\n]*\n',b[i:])
        if m: i+=m.end(); continue
        m=re.match(r'(if|switch|ForEach)\b',b[i:])
        if not m: return True
        if m.group(1)!='if': return m.group(1)=='switch'
        j=b.find('{',i); e=close(b,j); i=e+1; has=False
        while True:
            m=re.match(r'\s*else\s*(if\b)?',b[i:])
            if not m: break
            if not m.group(1): has=True
            j=b.find('{',i); e=close(b,j); i=e+1
        if has: return True
    return False
n=0
for f in sorted(glob.glob('Hub/**/*.swift',recursive=True)+glob.glob('Views/*.swift')+glob.glob('App/*.swift')):
    s=open(f).read()
    for m in re.finditer(r'\bGroup \{',s):
        o=m.end()-1; e=close(s,o)
        if e<0 or solid(s[o+1:e]): continue
        r=RUN&set(chain(s,e+1))
        if r: print(f, s.count('\n',0,m.start())+1, 'Group', sorted(r)); n+=1
    for m in re.finditer(r'\bEmptyView\(\)',s):
        r=RUN&set(chain(s,m.end()))
        if r: print(f, s.count('\n',0,m.start())+1, 'EmptyView', sorted(r)); n+=1
    # an if at the end of a body with the modifier inside is fine; a ViewBuilder property with only ifs, used with .task
    for m in re.finditer(r'@ViewBuilder\s+(?:private )?(?:var|func) (\w+)[^{\n]*\{',s):
        o=m.end()-1; e=close(s,o)
        if e<0 or solid(s[o+1:e]): continue
        for u in re.finditer(r'(?<![\w.])'+m.group(1)+r'(\([^()\n]*\))?(?=\s*\.)',s):
            r=RUN&set(chain(s,u.end()))
            if r: print(f, s.count('\n',0,u.start())+1, m.group(1), sorted(r)); n+=1
print('empties:',n)
