"""map.py [folder …]: every file, with what it says about itself at its top. From the repo's root:
   python3 tools/check/map.py FlashMoE-iOS/Hub/Companions pc"""
import os,re,subprocess,sys
root=subprocess.run(['git','rev-parse','--show-toplevel'],capture_output=True,text=True).stdout.strip()
where=sys.argv[1:] or ['FlashMoE-iOS/App','FlashMoE-iOS/Hub','FlashMoE-iOS/HubKit/Sources','FlashMoE-iOS/Models','FlashMoE-iOS/Services','FlashMoE-iOS/Views','FlashMoE-iOS/Diagnostics','FlashMoE-iOS/Shared']
for f in subprocess.run(['git','-C',root,'ls-files','--',*where],capture_output=True,text=True).stdout.split('\n'):
    if not f or 'xcassets' in f: continue
    try: t=open(os.path.join(root,f),errors='replace').read(3000)
    except OSError: continue
    if t.lstrip().startswith('/*'): s=re.sub(r'\n\s*\*?\s?',' ',t.lstrip()[2:].split('*/')[0])
    else:
        L=[]
        for l in t.split('\n'):
            k=l.strip()
            if k.startswith('// swift-tools'): continue
            if re.match(r'//|#(?!import|include|!|if|define|pragma)',k): L.append(k.lstrip('/# ').strip())
            elif L or k: break
        s=' '.join(L)
        if not s and t.lstrip().startswith('"""'): s=t.lstrip()[3:].split('"""')[0]
    s=re.sub(r'\s+',' ',s).strip(); s=re.sub(r'^'+re.escape(os.path.basename(f))+r'\s*[—:-]+\s*','',s)
    print(f, '|', s[:int(os.environ.get('N','220'))])
