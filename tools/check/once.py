"""once.py: static lets (set up once, on first use) whose setup can come back to themselves."""
import re,glob,sys
types={}; bodies={}   # (type,member)->(text,isStaticLet)
def block(s,i):
    d=0
    for j in range(i,len(s)):
        if s[j]=='{': d+=1
        elif s[j]=='}':
            d-=1
            if d==0: return j
    return len(s)
files=[f for f in glob.glob('**/*.swift',recursive=True) if '/.build/' not in f and 'Tests' not in f]
for f in files:
    s=re.sub(r'//[^\n]*','',open(f,errors='replace').read())
    for m in re.finditer(r'\b(?:class|struct|enum|extension|actor)\s+([A-Z]\w*)[^{\n]*\{',s):
        t=m.group(1); e=block(s,m.end()-1); body=s[m.end():e]
        types.setdefault(t,[]).append((f,body))
        for k in re.finditer(r'\b(static\s+)?(let|var|func)\s+(\w+)|\b(init)\b\s*[?(<]',body):
            name=k.group(3) or 'init'; st=bool(k.group(1)); 
            # text of this member: up to the next member at the same depth
            rest=body[k.end():]; line=rest.split('\n',1)[0]
            i=rest.find('{'); nl=rest.find('\n')
            if i!=-1 and (i<nl or name=='init' or k.group(2)=='func') : txt=rest[:block(rest,i)+1]
            else:
                txt=line
                if line.rstrip().endswith(('[','(','=')) : 
                    d=0
                    for j,c in enumerate(rest):
                        d+=c in '[({'; d-=c in '])}'
                        if d==0 and c in '])}': break
                    txt=rest[:j]
            bodies.setdefault((t,name),[]).append((txt,st and k.group(2)=='let',k.group(2),st))
known={t for t in types}
def refs(t,txt):
    out=set()
    for m in re.finditer(r'\b([A-Z]\w*)\.(\w+)',txt):
        a,b=m.groups(); a=t if a=='Self' else a
        if (a,b) in bodies: out.add((a,b))
        if b=='shared' or (a,b) in bodies and False: pass
    for m in re.finditer(r'\b([A-Z]\w*)\(',txt):
        if (m.group(1),'init') in bodies: out.add((m.group(1),'init'))
    for m in re.finditer(r'(?<![.\w])([a-z]\w*)\b',txt):
        if (t,m.group(1)) in bodies: out.add((t,m.group(1)))
    for m in re.finditer(r'\b([A-Z]\w*)\.shared\.(\w+)',txt):
        if (m.group(1),m.group(2)) in bodies: out.add((m.group(1),m.group(2)))
    return out
G={}
for (t,n),l in bodies.items():
    r=set()
    for txt,isLet,kind,st in l:
        if kind=='var' and not st and '{' not in txt and '=' not in txt: continue
        r|=refs(t,txt)
    G[(t,n)]=r
# stored property defaults run in init
for t in types:
    if (t,'init') in G or any(k[0]==t for k in bodies):
        G.setdefault((t,'init'),set())
        for f,b in types[t]:
            for m in re.finditer(r'\n    (?:@\w+(?:\([^)]*\))?\s+)*(?:private(?:\(set\))?\s+|fileprivate\s+)?(?:let|var)\s+\w+[^\n=]*=\s*([^\n]+)',b): G[(t,'init')]|=refs(t,m.group(1))
for (t,n),l in bodies.items():
    if n=='shared' : G[(t,n)]|={(t,'init')}
lets=[k for k,l in bodies.items() if any(x[1] for x in l)]
print(len(lets),'static lets')
def path(a):
    prev={}; q=[a]; seen=set()
    while q:
        x=q.pop(0)
        for y in G.get(x,()):
            if y==a:
                p=[a]; 
                while x!=a: p.append(x); x=prev[x]
                return [a]+p[1:][::-1]
            if y not in seen: seen.add(y); prev[y]=x; q.append(y)
only=sys.argv[1:] 
for a in sorted(lets):
    if only and a[0] not in only: continue
    p=path(a)
    if p and len(p)<=9: print(' -> '.join('.'.join(x) for x in p))
