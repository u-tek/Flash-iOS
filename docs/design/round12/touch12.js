// the same gestures with a finger instead of a mouse, and with Reduce Motion on
const {chromium}=require('/opt/node-tools/node_modules/playwright');const http=require('http'),fs=require('fs'),path=require('path');
const root=path.join(__dirname,'../project');const T={'.js':'text/javascript','.jpg':'image/jpeg'};
const srv=http.createServer((q,r)=>{const f=path.join(root,decodeURIComponent(q.url.split('?')[0]));if(!fs.existsSync(f)){r.writeHead(404);return r.end()}r.writeHead(200,{'content-type':T[path.extname(f)]||'text/html'});r.end(fs.readFileSync(f))}).listen(0,async()=>{
const b=await chromium.launch();for(const rm of ['no-preference','reduce']){const cx=await b.newContext({viewport:{width:390,height:844},hasTouch:true,isMobile:true,reducedMotion:rm}),p=await cx.newPage();p.on('pageerror',e=>console.log('ERR',e.message));
await p.goto(`http://localhost:${srv.address().port}/App12.dc.html`);await p.waitForSelector('.app');await p.waitForTimeout(900);const c=await cx.newCDPSession(p);
const sw=async(x,y,dx,dy,n=14)=>{await c.send('Input.dispatchTouchEvent',{type:'touchStart',touchPoints:[{x,y}]});for(let i=1;i<=n;i++){await c.send('Input.dispatchTouchEvent',{type:'touchMove',touchPoints:[{x:x+dx*i/n,y:y+dy*i/n}]});await p.waitForTimeout(12)}await c.send('Input.dispatchTouchEvent',{type:'touchEnd',touchPoints:[]});await p.waitForTimeout(800)};
const st=()=>p.evaluate(()=>({place:app12api.S.place,stack:app12api.S.stack.map(x=>x.id).join('>'),panel:document.querySelector('.page').style.transform,scroll:Math.round([...document.querySelectorAll('.pl:not([hidden]) .sc')].pop().scrollTop),list:Math.round(document.querySelector('.panel .plist').scrollTop)}));
const say=async(n)=>console.log(rm,n,JSON.stringify(await st()));
await sw(200,200,220,8);await say('page dragged right');await sw(150,600,0,-300);await say('list scrolled');await sw(360,500,-300,0);await say('page pushed back');
await sw(200,200,4,180);await say('home pulled down');await p.evaluate(()=>{document.activeElement.blur();app12api.ACT.panel(0)});await p.waitForTimeout(700);
await sw(150,790,190,0);await say('ask box slid right');await sw(150,790,190,0);await say('again');await sw(250,790,-190,0);await say('and back');
await sw(200,500,0,-260);await say('chat pulled past its end');await p.evaluate(()=>app12api.go('settings'));await p.waitForTimeout(700);await sw(200,600,0,-350);await say('settings scrolled');
await p.evaluate(()=>app12api.ACT.set('models'));await p.waitForTimeout(700);await sw(60,400,260,0);await say('models dragged back');
await p.evaluate(()=>app12api.go('create'));await p.waitForTimeout(700);await p.touchscreen.tap(195,380);await p.waitForTimeout(700);await say('picture tapped');await sw(195,300,20,300);await say('picture dragged down');await sw(300,380,-220,0);console.log(rm,'pictures slid',await p.evaluate(()=>app12api.S.pic));
console.log(rm,'running',await p.evaluate(()=>document.getAnimations().filter(a=>a.playState==='running').length));await cx.close()}await b.close();srv.close()});
