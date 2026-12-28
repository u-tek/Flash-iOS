# a property wrapper's name (@State, @Namespace, @Environment...) used in another type of the same file that doesn't have it
import re,sys
def strip(s):
    s=re.sub(r'""".*?"""','""',s,flags=re.S)
    s=re.sub(r'"(?:\\\((?:[^()]|\([^()]*\))*\)|\\.|[^"\\\n])*"',lambda m:' '.join(re.findall(r'\\\(((?:[^()]|\([^()]*\))*)\)',m[0])) or '""',s)
    s=re.sub(r'/\*.*?\*/',lambda m:'\n'*m[0].count('\n'),s,flags=re.S); return re.sub(r'//.*','',s)
for f in sys.argv[1:]:
    s=strip(open(f).read()); types=[]
    for m in re.finditer(r'^(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:private|fileprivate|final)\s+)*(struct|class|enum|extension)\s+([\w.]+)[^\n{]*\{',s,re.M):
        d=0
        for i in range(m.end()-1,len(s)):
            d+= (s[i]=='{')-(s[i]=='}')
            if d==0: break
        types.append((m[2],s[m.start():i+1],s.count('\n',0,m.start())+1))
    names={}
    for n,b,_ in types:
        for x in re.findall(r'@(?:State|Namespace|Environment(?:\([^)]*\))?|AppStorage\([^)]*\)|FocusState|Binding|Bindable)\s+(?:private\s+)?var\s+(\w+)',b): names.setdefault(x,set()).add(n)
    for n,b,at in types:
        for x,own in names.items():
            if n in own: continue
            if re.search(r'\b(?:var|let|func|case)\s+(?:\w+\s*[:=][^\n]*,\s*)*'+x+r'\b|\b'+x+r'\s+in\b|(?:func\s+\w+|init)(?:<[^>]*>)?\([^{]*\b'+x+r'\s*:|[({,]\s*(?:\w+\s+)?'+x+r'\s*[,)]\s*(?:\w+\s*[,)]\s*)*in\b',b): continue
            for m in re.finditer(r'(?<![\w.\\$#])'+x+r'\b(?!\s*:)',b):
                print(f"{f}:{at+b.count(chr(10),0,m.start())} {x} in {n}"); break
