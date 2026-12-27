# Round 12: one playable app, made three times from the same code (phone, Duo cover, Duo unfolded), and the map of the settings.
import base64,io,json,os,re,subprocess
from PIL import Image
from settings12 import ALL,PAGES
R=os.path.join(os.path.dirname(os.path.abspath(__file__)),'..'); P=R+'/project/'; T=os.path.dirname(os.path.abspath(__file__))+'/'
rd=lambda f:open(T+f).read()
FONT=''.join("@font-face{font-family:'Inter 12';font-weight:%d;src:url(data:font/woff;base64,%s) format('woff')}"%(w,base64.b64encode(open(T+'inter-%d.woff'%w,'rb').read()).decode()) for w in (400,500,600))
def mini(n):
    b=io.BytesIO(); Image.open(P+n+'.jpg').convert('RGB').resize((14,14)).save(b,'JPEG',quality=50); return 'data:image/jpeg;base64,'+base64.b64encode(b.getvalue()).decode()
PICS='dawn lake dunes night edit-dawn edit-night edit-plain face-mara-1 face-mara-city face-theo-1 face-june-1 face-mara-2 face-mara-new1 face-mara-new2 face-mara-new3 face-mara-red face-theo-2 face-theo-3 face-june-2'.split()
IDX=[dict(id=a['id'],n=a['name'],p=a['page'],c=[a['control'].split(':')[0]],w=a['words'],on=a['control'].endswith(':on')) for a in ALL]
FILL=re.search(r'filler: Set<String> = \[(.*?)\]',open(R+'/../wt/design/FlashMoE-iOS/HubKit/Sources/HubKit/SettingsIndex.swift').read(),re.S).group(1)
FILL=re.findall(r'"(\w+)"',FILL)
wifi='<svg width="%d" height="%d" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="M4 10a12 12 0 0 1 16 0M7.500 13.500a7 7 0 0 1 9 0"/><circle cx="12" cy="17.500" r=".8" fill="currentColor"/></svg>'
bat='<span style="width:25px;height:12px;border-radius:4px;box-shadow:inset 0 0 0 1.2px currentColor;padding:2px;display:block"><i style="display:block;height:8px;width:17px;border-radius:2px;background:#5BE38A"></i></span>'
col='<div style="position:absolute;%s;width:84px;display:flex;flex-direction:column;align-items:center;gap:10px"><b style="font-weight:600;font-size:16px">9:41</b><span style="width:38px;height:38px;border-radius:50%%;display:flex;align-items:center;justify-content:center;box-shadow:inset 0 0 0 3px #34C46B">'+wifi%(19,19)+'</span></div>'
KIND={'slab':('App12',390,844,'Phone',334,'<span style="position:absolute;left:50px;top:18px;font-size:16px">9:41</span><span style="position:absolute;left:133px;top:11px;width:124px;height:36px;border-radius:18px;background:#000"></span><span style="position:absolute;right:34px;top:20px;display:flex;gap:7px;align-items:center">'+wifi%(17,17)+bat+'</span>'),
 'cover':('App12p',466,678,'Duo cover',374,col%'right:-1px;top:78px'),'open':('App12o',951,669,'Duo unfolded',0,col%'right:0;top:22px')}
ENG=''.join(rd('app12%s.js'%c) for c in 'abefghijcd')
CSS=rd('app12.css')+rd('app12x.css')+rd('app12y.css')
def small(js):
    r=subprocess.run(['node',T+'min12.js'],input=js,capture_output=True,text=True)
    if r.returncode: raise SystemExit(r.stderr)
    return r.stdout
CSS=re.sub(r'\n+','\n',re.sub(r'/\*.*?\*/','',CSS,flags=re.S))
def board(k,th='dark',start=None,name=None):
    n,w,h,t,pw,st=KIND[k]
    data=json.dumps(dict(W=w,H=h,th=th,pw=pw,status=st,index=IDX,pages=dict(PAGES),filler=FILL,mini={p:mini(p) for p in PICS},lens={'create':True,'talk':False},**({'start':start} if start else {})),ensure_ascii=False,separators=(',',':'))
    js=ENG+'\nconst GIVEN12 = '+data+';\n'+'''
class Component extends DCLogic {
  constructor(p) { super(p); this.host = (el) => { if (el === this.el) return; if (this.api) { this.api.off(); this.api = null; } this.el = el; if (el) { el.textContent = ''; const r = document.createElement('div'); r.className = 'app k-%s'; r.style.cssText = 'width:%dpx;height:%dpx;border-radius:0;--pw:%dpx'; el.append(r); this.api = app12(r, '%s', JSON.parse(JSON.stringify({ ...DATA12, ...GIVEN12 }))); if (typeof window !== 'undefined') window.app12api = this.api; } }; }
  componentWillUnmount() { if (this.api) this.api.off(); this.api = null; }
  renderVals() { return { host: this.host }; }
}'''%(k,w,h,pw,k)
    js=small(js)
    assert '</script' not in js
    s='''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>%s</title>
<script src="./support.js"></script>
</head>
<body>
<x-dc>
<helmet>
<style>%s%s</style>
</helmet>
<div ref="{{host}}" style="position:relative;width:%dpx;height:%dpx;overflow:hidden"></div>
</x-dc>
<script type="text/x-dc" data-dc-script data-props='{"$preview":{"width":%d,"height":%d}}'>
%s
</script>
</body>
</html>
'''%(t,FONT,CSS,w,h,w,h,js)
    open(P+(name or n)+'.dc.html','w').write(s); print(name or n,len(s)//1024,'KB')
def data(k,**x):
    n,w,h,t,pw,st=KIND[k]
    return json.dumps(dict(W=w,H=h,th='dark',pw=pw,**{'status':st,**x},index=IDX,pages=dict(PAGES),filler=FILL,mini={p:mini(p) for p in PICS},lens={'create':True,'talk':False}),ensure_ascii=False,separators=(',',':'))
def page(name,title,w,h,css,js):
    js=small(js); assert '</script' not in js
    s='''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>%s</title>
<script src="./support.js"></script>
</head>
<body>
<x-dc>
<helmet>
<style>%s%s</style>
</helmet>
<div ref="{{host}}" style="position:relative;width:%dpx;height:%dpx"></div>
</x-dc>
<script type="text/x-dc" data-dc-script data-props='{"$preview":{"width":%d,"height":%d}}'>
%s
</script>
</body>
</html>
'''%(title,FONT,CSS+re.sub(r'\n+','\n',re.sub(r'/\*.*?\*/','',css,flags=re.S)),w,h,w,h,js)
    open(P+name+'.dc.html','w').write(s); print(name,len(s)//1024,'KB')
def comp(call): return '''
class Component extends DCLogic {
  constructor(p) { super(p); this.host = (el) => { if (el === this.el) return; if (this.api) { this.api.off(); this.api = null; } this.el = el; if (el) { el.textContent = ''; this.api = %s; if (typeof window !== 'undefined') window.app12api = this.api; } }; }
  componentWillUnmount() { if (this.api) this.api.off(); this.api = null; }
  renderVals() { return { host: this.host }; }
}'''%call
GIVE='JSON.parse(JSON.stringify({ ...DATA12, ...GIVEN12 }))'
def outside(): page('Outside12','Outside the app',430,844,rd('os12.css'),ENG+'\n'+rd('os12.js')+'\nconst GIVEN12 = '+data('slab',bars=wifi%(17,17)+bat,**{'status':''})+';\n'+comp('phone12(el, '+GIVE+')'))
LONG=['It moves heat instead of making it, so one kilowatt of electricity brings in three to four of warmth.',
 'Outside, a fan pulls air over a coil filled with a liquid that boils at a very low temperature. Even air at minus five is warm enough to turn it into gas.',
 'A compressor then squeezes that gas, and squeezing makes it hot, the way a bicycle pump gets warm at the end. The hot gas runs through a second coil inside and gives its heat to the water in your radiators.',
 'As it cools it turns back into a liquid, passes a narrow valve, drops in pressure and temperature, and the round starts again. In summer the same machine can run the other way and cool the rooms.',
 'What matters most is how warm the water in the radiators has to be. At 35 °C the machine works easily, at 55 °C it needs almost twice as much electricity for the same warmth.']
ENG2=lambda x: ENG.replace(rd('app12c.js'), x+rd('app12c.js'))
nowifi='<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="M4 10a12 12 0 0 1 16 0M7.500 13.500a7 7 0 0 1 9 0M4 3.500l16 17"/><circle cx="12" cy="17.500" r=".8" fill="currentColor"/></svg>'
def kin(ks): 
    o={}
    for k in ks:
        n,w,h,t,pw,st=KIND[k]; o[k]=dict(W=w,H=h,pw=pw,status=st)
        if k=='slab': o[k]['off']=st.replace(wifi%(17,17),nowifi)
        else: o[k]['off']=st.replace(wifi%(19,19),nowifi).replace('#34C46B','#7C7F8A')
    return json.dumps(o,ensure_ascii=False,separators=(',',':'))
def two(name,title,w,h,css,part,ctl,fn,ks): page(name,title,w,h,rd(css),ENG2(rd(part))+'\n'+rd(ctl)+'\nconst KIN12 = '+kin(ks)+';\nconst GIVEN12 = '+data('slab',status='',long=LONG)+';\n'+comp(fn+'(el, '+GIVE+')'))
def states(): two('States12','Errors, empty places and moments',1260,884,'states12.css','app12s.js','states12.js','states12',['slab','cover','open'])
def duo(): two('Duo12','Folding and unfolding',1064,800,'duo12.css','app12u.js','duo12.js','duo12',['cover','open'])
if __name__=='__main__':
    import sys
    want=sys.argv[1:]
    for k in KIND:
        if not want or k in want: board(k)
    if not want or 'outside' in want: outside()
    if not want or 'states' in want: states()
    if not want or 'duo' in want: duo()
