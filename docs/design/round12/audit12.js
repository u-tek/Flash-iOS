// what a finger finds on every screen: dead buttons, small targets, text cut off, things under the clock, motion that never stops, settings that can't be reached
const {chromium}=require('/opt/node-tools/node_modules/playwright');const http=require('http'),fs=require('fs'),path=require('path');
const root=path.join(__dirname,'../project');const T={'.js':'text/javascript','.jpg':'image/jpeg','.png':'image/png'};
const srv=http.createServer((q,r)=>{const f=path.join(root,decodeURIComponent(q.url.split('?')[0]));if(!fs.existsSync(f)){r.writeHead(404);return r.end()}r.writeHead(200,{'content-type':T[path.extname(f)]||'text/html'});r.end(fs.readFileSync(f))}).listen(0,async()=>{
const b=await chromium.launch();
for(const [bd,w,h] of [['App12',390,844],['App12p',466,678],['App12o',951,669]]){const p=await b.newPage({viewport:{width:w,height:h}});p.on('pageerror',e=>console.log(bd,'ERR',e.message.slice(0,200)));
await p.goto(`http://localhost:${srv.address().port}/${bd}.dc.html`);await p.waitForSelector('.app');await p.waitForTimeout(800);
const look=(name)=>p.evaluate(({name,w,h})=>{const A=app12api,out=[],vis=e=>e.checkVisibility&&e.checkVisibility({checkOpacity:true,checkVisibilityCSS:true})&&!e.closest('[hidden],.acts,[aria-hidden=true]');const R=e=>e.getBoundingClientRect();
 for(const e of document.querySelectorAll('.app button')){const k=(e.dataset.a||'').split(':')[0];if(!A.ACT[k])out.push('dead: '+e.outerHTML.slice(0,90));if(!vis(e))continue;const r=R(e);if(r.width<1||r.left<0||r.right>w||r.bottom>h||r.top<0)continue;if(e.closest('.panel')&&A.S&&document.elementFromPoint(r.x+r.width/2,r.y+r.height/2)?.closest('.panel')==null)continue;const bf=getComputedStyle(e,':before'),ins=bf.position==='absolute'?-parseFloat(bf.top||0)*2:0;if(r.height+ins<40&&!e.closest('.seg,.lens'))out.push(`small ${Math.round(r.width)}x${Math.round(r.height+ins)}: ${(e.getAttribute('aria-label')||e.textContent).slice(0,24)}`);}
 for(const e of document.querySelectorAll('.app .pl:not([hidden]) *,.app .side *,.app .askw *')){if(e.children.length||!vis(e)||!e.textContent.trim()||e.closest('.hs,svg'))continue;const r=R(e),c=getComputedStyle(e);if(r.bottom<0||r.top>h||!r.width)continue;if(e.scrollWidth>e.clientWidth+2&&c.overflow==='hidden'&&e.closest('.mp,.pill,.sr,.chip,.h1'))out.push('cut: '+e.textContent.slice(0,40));if(r.right>w+1)out.push('over the edge: '+e.textContent.slice(0,40));
  const ck=w===466?[383,78,466,150]:w===951?[867,0,951,110]:null;if(ck&&r.right>ck[0]&&r.left<ck[2]&&r.bottom>ck[1]&&r.top<ck[3])out.push('under the clock: '+e.textContent.slice(0,40));if(w===951&&r.right>887&&r.top>122&&!e.closest('.rail'))out.push('under the rail: '+e.textContent.slice(0,40));}
 return [...new Set(out)].map(x=>name+' · '+x)},{name,w,h});
const all=[];const go=async(f,n)=>{await p.evaluate(f);await p.waitForTimeout(750);all.push(...await look(n))};
for(const c of ['home','create','companions','journal','files','browser','tonight','settings'])await go(`app12api.go('${c}')`,c);
for(const c of ['mail','heat','kyoto','tides','lake','lease'])await go(`app12api.go('chat:${c}')`,c);
for(const c of ['models','spending','voice','tools','connections','you','developer'])await go(`app12api.go('settings',{force:1});app12api.ACT.set('${c}')`,'set '+c);
if(w!==951)await go("app12api.go('home');app12api.ACT.panel(1)",'panel');
[...new Set(all)].forEach(x=>console.log(bd,x));
const miss=await p.evaluate(async()=>{const A=app12api,m=[];for(const s of A.IDX){A.jump(s.id);await new Promise(r=>setTimeout(r,430));const r=[...document.querySelectorAll('[data-s="'+s.id+'"]')].find(e=>e.offsetParent&&!e.closest('[hidden]'));if(!r)m.push(s.id)}return m});
console.log(bd,'settings a search cannot lead to:',miss.join(', ')||'none');
await p.evaluate(()=>app12api.go('home'));await p.waitForTimeout(26000);
console.log(bd,'moving while idle:',await p.evaluate(()=>[document.getAnimations().filter(a=>a.playState==='running').map(a=>a.animationName||'x').join(',')||0,app12api.live.size].join(' / ')));await p.close()}
await b.close();srv.close()});
