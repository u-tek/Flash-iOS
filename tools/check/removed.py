# names declared in the last good commit and gone now, but still used somewhere
import re,subprocess,sys
base=sys.argv[1]; root=subprocess.run(['git','rev-parse','--show-toplevel'],capture_output=True,text=True).stdout.strip()
def git(*a): return subprocess.run(['git','-C',root,*a],capture_output=True,text=True).stdout
D=re.compile(r'\b(?:struct|class|enum|protocol|actor|func|var|let|case|typealias)\s+`?([A-Za-z_]\w*)')
ch=[f for f in git('diff','--name-only',base,'HEAD','--','FlashMoE-iOS').split('\n') if f.endswith('.swift')]
old=set(); 
for f in ch:
    old|=set(D.findall(git('show',f'{base}:{f}')))
files=[f for f in git('ls-files','FlashMoE-iOS').split('\n') if f.endswith('.swift')]
text={}
for f in files:
    try: text[f]=open(f'{root}/{f}').read()
    except OSError: pass
now=set()
for t in text.values(): now|=set(D.findall(t))
gone=[n for n in old-now if len(n)>2]
for n in sorted(gone):
    r=re.compile(r'(?<![\w"])'+re.escape(n)+r'\b')
    for f,t in text.items():
        for i,l in enumerate(t.split('\n'),1):
            c=l.split('//')[0]
            if r.search(c): print(n,f.replace('FlashMoE-iOS/',''),i,c.strip()[:110])
print(len(ch),'files,',len(gone),'names gone')
