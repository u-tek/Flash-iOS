# Labels of calls against the initialisers of the app's own views (memberwise or written out).
import re,glob,sys,collections
files=[f for d in ('App','Bridge','Diagnostics','Hub','Models','Services','Shared','Views') for f in glob.glob(d+'/**/*.swift',recursive=True)]
src={f:open(f).read() for f in files}
def close(s,i,o='(',c=')'):
    d=0; q=False
    while i<len(s):
        ch=s[i]
        if ch=='"' and s[i-1]!='\\': q=not q
        if not q:
            if ch==o: d+=1
            elif ch==c:
                d-=1
                if d==0: return i
        i+=1
    return -1
types={}
for f,s in src.items():
    for m in re.finditer(r"^(?:    )?(?:private |fileprivate |final )*struct (\w+)(<[^>]*>)?[^\n{]*\{",s,re.M):
        e=close(s,m.end()-1,'{','}'); body=s[m.end():e]
        ind='    ' if not s[m.start():m.start()+4]=='    ' else '        '
        fields=[]
        for l in body.split('\n'):
            if not l.startswith(ind) or l.startswith(ind+' '): continue
            t=l.strip()
            v=re.match(r"((?:@\w+(?:\((?:[^()]|\([^()]*\))*\))? )*)((?:private\(set\) |private |fileprivate |internal )*)(let|var) (\w+)(.*)",t)
            if not v or 'static' in l: continue
            attr,acc,kind,name,rest=v.groups()
            if re.search(r"@(Environment|State|AppStorage|FocusState|GestureState|Namespace|ScaledMetric|SceneStorage)\b",attr) and ('private' in acc or 'Environment' in attr): continue
            if re.search(r"\{\s*(get|[^=]*)$|\{.*\}$",rest) and '=' not in rest.split('{')[0]: continue   # computed
            if kind=='let' and '=' in rest: continue
            opt='=' in rest or (kind=='var' and rest.rstrip().endswith('?'))
            fields.append((name,opt))
        inits=[re.findall(r"(?:^|,)\s*(\w+)",re.sub(r"\([^()]*\)|\[[^\]]*\]|<[^>]*>","",x)) for x in re.findall(r"\n\s+init\(([^{]*?)\)\s*(?:throws )?(?:where[^{]*)?\{",body)]
        types[m.group(1)]=(fields,bool(inits))
new=sys.argv[1:]
for f in new:
    s=src[f]
    for m in re.finditer(r"(?<![\w.])([A-Z]\w+)\(",s):
        n=m.group(1)
        if n not in types or types[n][1]: continue
        e=close(s,m.end()-1); a=s[m.end():e]
        # top-level labels
        lab=[];d=0;q=False;cur=''
        for ch in a+',':
            if ch=='"': q=not q
            if not q and ch in '([{': d+=1
            if not q and ch in ')]}': d-=1
            if ch==',' and d==0 and not q:
                x=re.match(r"\s*(\w+)\s*:",cur); lab.append(x.group(1) if x else '_'); cur=''
            else: cur+=ch
        if a.strip()=='' : lab=[]
        fl=types[n][0]; names=[x for x,_ in fl]
        bad=[l for l in lab if l not in names]
        order=[names.index(l) for l in lab if l in names]
        after=s[e+1:e+3].strip().startswith('{')
        need=[x for x,o in fl if not o and x not in lab]
        if bad or order!=sorted(order) or len(need)>(1 if after else 0)+(1 if after and s[close(s,s.index('{',e),'{','}')+1:].lstrip()[:12].split(':')[0] in need else 0):
            print(f"{f}:{s.count(chr(10),0,m.start())+1} {n}({', '.join(lab)}) needs {need} bad {bad} has {names}")
