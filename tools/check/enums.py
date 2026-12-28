# switches over the app's own enums: labels that don't exist, and cases left out without a default
import re,glob,sys
dirs=('Hub','Views','App','Diagnostics','Services','Shared','Models','HubKit/Sources','ComfyKit/Sources')
files=[f for d in dirs for f in glob.glob(d+'/**/*.swift',recursive=True)]
src={f:open(f).read() for f in files}
def block(s,i):
    d=1; j=i
    while d and j<len(s):
        d+=(s[j]=='{')-(s[j]=='}'); j+=1
    return s[i:j-1]
def split0(t):
    out=[];d=0;cur=''
    for c in t:
        if c in '([': d+=1
        if c in ')]': d-=1
        if c==',' and d==0: out.append(cur);cur=''
        else: cur+=c
    return out+[cur]
enums=[]
for f,s in src.items():
    for m in re.finditer(r'\benum (\w+)([^{\n]*)\{',s):
        body=block(s,m.end()); names=set(); d=0
        for ln in body.split('\n'):
            if d==0:
                mm=re.match(r'\s*(?:indirect )?case (.+)',ln.split('//')[0])
                if mm:
                    for p in split0(mm[1]):
                        w=re.match(r'\s*`?(\w+)',p)
                        if w: names.add(w[1])
            d+=ln.count('{')-ln.count('}')
        if len(names)>1: enums.append((m[1],f,names))
for f,s in src.items():
    for m in re.finditer(r'\bswitch ([^{\n]+)\{',s):
        body=block(s,m.end()); labels=set(); hasdef=False; tup=False; partial=False; d=0
        for ln in body.split('\n'):
            if d==0:
                if re.match(r'\s*(@unknown )?default',ln) or re.match(r'\s*case (_|let \w+)( where.*)?:',ln): hasdef=True
                mm=re.match(r'\s*case (.+)',ln)
                if mm:
                    t=mm[1]
                    if t.startswith('('): tup=True
                    for p in split0(t):
                        w=re.match(r'\s*(?:let |var )?\.(\w+)',p)
                        if w: labels.add(w[1])
                        w=re.search(r'\bnil\b',p)
                elif re.match(r'\s+\.\w+',ln) and not re.search(r'\{',ln):
                    for p in split0(ln):
                        w=re.match(r'\s*(?:let |var )?\.(\w+)',p)
                        if w: labels.add(w[1])
            d+=ln.count('{')-ln.count('}')
        if tup or len(labels)<2: continue
        ok=[e for e in enums if labels<=e[2]]
        line=s[:m.start()].count('\n')+1
        if not ok:
            best=max(enums,key=lambda e:len(labels&e[2]))
            if len(labels&best[2])>=max(2,len(labels)*.5): print(f'{f}:{line} [{m[1].strip()}] not in {best[0]}:',sorted(labels-best[2]))
        elif not hasdef and not any(labels==e[2] or labels|{'none','some'}>=e[2] for e in ok):
            b=min(ok,key=lambda e:len(e[2]-labels)); print(f'{f}:{line} [{m[1].strip()}] {b[0]} left out:',sorted(b[2]-labels)[:8])
