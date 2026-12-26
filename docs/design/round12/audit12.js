// what a finger finds on every screen: dead buttons, small targets, text cut off, things under the clock, motion that never stops, settings that can't be reached
const {chromium}=require('/opt/node-tools/node_modules/playwright');const http=require('http'),fs=require('fs'),path=require('path');
const root=path.join(__dirname,'../project');const T={'.js':'text/javascript','.jpg':'image/jpeg','.png':'image/png'};
const srv=http.createServer((q,r)=>{const f=path.join(root,decodeURIComponent(q.url.split('?')[0]));if(!fs.existsSync(f)){r.writeHead(404);return r.end()}r.writeHead(200,{'content-type':T[path.extname(f)]||'text/html'});r.end(fs.readFileSync(f))}).listen(0,async()=>{
const b=await chromium.launch();
for(const [bd,w,h] of [['App12',390,844],['App12p',466,678],['App12o',951,669]].filter(x=>!process.env.ONLY||x[0]===process.env.ONLY)){const p=await b.newPage({viewport:{width:w,height:h}});p.on('pageerror',e=>console.log(bd,'ERR',e.message.slice(0,200)));
await p.goto(`http://localhost:${srv.address().port}/${bd}.dc.html`);await p.waitForSelector('.app');await p.waitForTimeout(800);
const look=(name)=>p.evaluate(({name,w,h})=>{const A=app12api,out=[],vis=e=>e.checkVisibility&&e.checkVisibility({checkOpacity:true,checkVisibilityCSS:true})&&!e.closest('[hidden],.acts,[aria-hidden=true]');const R=e=>e.getBoundingClientRect();
 for(const e of document.querySelectorAll('.app button')){const k=(e.dataset.a||'').split(':')[0];if(!A.ACT[k])out.push('dead: '+e.outerHTML.slice(0,90));if(!vis(e))continue;const r=R(e);if(r.width<1||r.left<0||r.right>w||r.bottom>h||r.top<0)continue;if(e.closest('.panel')&&A.S&&document.elementFromPoint(r.x+r.width/2,r.y+r.height/2)?.closest('.panel')==null)continue;const bf=getComputedStyle(e,':before'),ins=bf.position==='absolute'?-parseFloat(bf.top||0)*2:0;if(r.height+ins<40&&!e.closest('.seg,.lens'))out.push(`small ${Math.round(r.width)}x${Math.round(r.height+ins)}: ${(e.getAttribute('aria-label')||e.textContent).slice(0,24)}`);}
 for(const e of document.querySelectorAll('.app .pl:not([hidden]) *,.app .dock *,.app .side *,.app .askw *')){if(e.children.length||!vis(e)||!e.textContent.trim()||e.closest('.hs,svg'))continue;const r=R(e),c=getComputedStyle(e);if(r.bottom<0||r.top>h||!r.width)continue;if(e.scrollWidth>e.clientWidth+2&&c.overflow==='hidden'&&e.closest('.mp,.pill,.sr,.chip,.h1'))out.push('cut: '+e.textContent.slice(0,40));if(r.right>w+1&&!(name==='panel'&&!e.closest('.panel')))out.push('over the edge: '+e.textContent.slice(0,40));
  const ck=w===466?[383,78,466,150]:w===951?[867,0,951,110]:null;if(ck&&r.right>ck[0]&&r.left<ck[2]&&r.bottom>ck[1]&&r.top<ck[3])out.push('under the clock: '+e.textContent.slice(0,40));if(w===951&&r.right>887&&r.top>122&&!e.closest('.rail'))out.push('under the rail: '+e.textContent.slice(0,40));}
 return [...new Set(out)].map(x=>name+' · '+x)},{name,w,h});
const all=[];const go=async(f,n)=>{await p.evaluate(f);await p.waitForTimeout(750);all.push(...await look(n))};
for(const c of ['home','create','companions','journal','files','browser','tonight','settings'])await go(`app12api.go('${c}')`,c);
for(const c of ['mail','heat','kyoto','tides','lake','lease'])await go(`app12api.go('chat:${c}')`,c);
for(const c of ['models','spending','voice','tools','connections','you','developer'])await go(`app12api.go('settings',{force:1});app12api.ACT.set('${c}')`,'set '+c);
const act=(a,n,ms)=>go(`{const e=[...document.querySelectorAll('[data-a="${a}"]')].find(x=>x.offsetParent);if(e)app12api.ACT['${a.split(':')[0]}']('${a.split(':').slice(1).join(':')}',e);else console.error('no ${a}')}`,n);
p.on('console',m=>{if(m.type()==='error')console.log(bd,m.text().slice(0,160))});
await go("app12api.go('chat:site')",'site chat');if(w!==951)await act('make:site','site page');await act('el:head','site, headline picked');await act('mktab:site:1','site files');await act('mktab:site:2','site versions');
await go("app12api.go('home');app12api.push('models')",'models');await act('mdopen:q35','model open');await act('seg:md.on:1','models on the PC');await act('mdget:phi','model coming');await go("app12api.ACT.mdstop('phi')",'model stopped');
await go("app12api.go('create')",'create');await act('gal','gallery');await act('gal','one again');
await go("app12api.go('create');app12api.push('pic:edit-dawn')",'editor');for(const t of ['paint','frame','style']){await act('tl:'+t,'editor '+t);await act('tool0','editor closed')}
await go("app12api.go('companions');app12api.S.who='mara';"+(w===951?"":"app12api.push('talk:mara')"),'talk');await act('who:mara','their page');for(const y of [400,900,1500])await go(`[...document.querySelectorAll('.pl:not([hidden]).det .sc')].pop().scrollTop=${y}`,'their page '+y);
await go("app12api.go('companions');app12api.ACT.newc()",'someone new');await act('na:Woman','name');await act('na:Ines','age');await go("app12api.S.nc.age=31;[...document.querySelectorAll('[data-a=go]')].find(e=>e.offsetParent).click()",'look');await go("[...document.querySelectorAll('[data-a=go]')].find(e=>e.offsetParent).click()",'work');await act('na:Architect','like');await act('nm:Warm','like, one');await go("[...document.querySelectorAll('[data-a=go]')].find(e=>e.offsetParent).click()",'you two');await act('na:Friends','writes');await act('na:Daily','voice');await go("[...document.querySelectorAll('[data-a=go]')].find(e=>e.offsetParent).click()",'made');
if(w!==951)await go("app12api.go('home');app12api.ACT.panel(1)",'panel');
[...new Set(all)].forEach(x=>console.log(bd,x));
const miss=await p.evaluate(async()=>{const A=app12api,m=[];for(const s of A.IDX){A.jump(s.id);await new Promise(r=>setTimeout(r,430));const r=[...document.querySelectorAll('[data-s="'+s.id+'"]')].find(e=>e.offsetParent&&!e.closest('[hidden]'));if(!r)m.push(s.id)}return m});
console.log(bd,'settings a search cannot lead to:',miss.join(', ')||'none');
await p.evaluate(()=>app12api.go('home'));await p.waitForTimeout(26000);
console.log(bd,'moving while idle:',await p.evaluate(()=>[document.getAnimations().filter(a=>a.playState==='running').map(a=>a.animationName||'x').join(',')||0,app12api.live.size].join(' / ')));await p.close()}
await b.close();srv.close()});
