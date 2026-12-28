# `name = …` where the file (and, for members, the app) declares no such name
import re,glob
src={p:re.sub(r'"""(.*?)"""','""',re.sub(r'/\*.*?\*/','',re.sub(r'//[^\n]*','',open(p).read()),flags=re.S),flags=re.S) for d in ('Hub','Views','Models','App','Services','Diagnostics') for p in glob.glob(d+'/**/*.swift',recursive=True)}
ext={}
for p,s in src.items():
    for m in re.finditer(r'(?m)^(?:@\w+\s+)*(?:private |fileprivate |public |final )*(?:struct|class|extension|enum|actor)\s+(\w+)',s): ext.setdefault(m.group(1),set()).add(p)
def names(s): return set(re.findall(r'(?:var|let|inout)\s+`?(\w+)',s))|set(re.findall(r',\s*(\w+)\s*(?::|=)',s))|set(re.findall(r'(\w+)\s*:\s*inout',s))|set(re.findall(r'(\w+)(?:,\s*\w+)*\s+in\b',s))
own={p:names(s) for p,s in src.items()}
for p,s in src.items():
    have=set(own[p])
    for t,fs in ext.items():
        if p in fs:
            for f in fs: have|=own[f]
    for m in re.finditer(r'(?m)(?:^|[{;]|\belse)\s*([a-z]\w*)\s*(?:=|\+=|-=)\s(?!=)',s):
        if m.group(1) not in have and m.group(1) not in ('get','set','_'): print(p,s[:m.start(1)].count('\n')+1,m.group(1))
