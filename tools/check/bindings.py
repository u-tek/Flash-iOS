# every `$name` in a type must be a var, let, parameter or closure name declared in the same top-level type
import re,sys,glob
files=sys.argv[1:] or glob.glob('Hub/**/*.swift',recursive=True)+glob.glob('Views/*.swift')
bad=0
for p in files:
    s=open(p).read()
    s=re.sub(r'//[^\n]*','',s); s=re.sub(r'/\*.*?\*/','',s,flags=re.S)
    parts=re.split(r'(?m)^(?=(?:@\w+(?:\([^)]*\))?\s+)*(?:private |fileprivate |public |final )*(?:struct|class|extension|enum|actor|func)\b)',s)
    for t in parts:
        names=set(re.findall(r'(?:var|let)\s+`?(\w+)',t))|set(re.findall(r'[(,]\s*(?:\w+\s+)?\$?(\w+)\s*:',t))|set(re.findall(r'\$(\w+)\s+in\b',t))
        head=re.search(r'(?:struct|class|extension|enum|actor)\s+(\w+)',t); 
        for m in re.finditer(r'(?<![\w\\"])\$([A-Za-z_]\w*)',t):
            if m.group(1) not in names:
                # an extension may use what the type declares elsewhere
                h=head.group(1) if head else '?'
                print(p,h,'$'+m.group(1)); bad+=1
print('bindings:',bad,len(files),'files')
