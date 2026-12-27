// node look12.js out board w h scale th "js;js" "js" ... : one picture per scene, side by side. In a scene: tap(sel), drag(sel,dx,dy), type(text), wait(ms), api
const {chromium}=require('/opt/node-tools/node_modules/playwright');const http=require('http'),fs=require('fs'),path=require('path'),cp=require('child_process');
const root=path.join(__dirname,'../project');const T={'.js':'text/javascript','.jpg':'image/jpeg','.png':'image/png'};
const srv=http.createServer((q,r)=>{const f=path.join(root,decodeURIComponent(q.url.split('?')[0]));if(!f.startsWith(root)||!fs.existsSync(f)){r.writeHead(404);return r.end()}r.writeHead(200,{'content-type':T[path.extname(f)]||'text/html'});r.end(fs.readFileSync(f))}).listen(0,async()=>{
const [,,out,bd,w,h,sc,th,...sn0]=process.argv,SC=require('./scenes.js'),sn=sn0.map(s=>s[0]==='@'?SC[s.slice(1)]:s),port=srv.address().port,b=await chromium.launch(),fl=[];
for(let i=0;i<sn.length;i++){const p=await b.newPage({viewport:{width:+w,height:+h},deviceScaleFactor:+sc,reducedMotion:process.env.RM?'reduce':'no-preference'});
p.on('pageerror',e=>console.log('ERR',i,e.message.slice(0,300)));p.on('console',m=>{if(m.type()==='error')console.log('LOG',i,m.text().slice(0,300))});
await p.goto(`http://localhost:${port}/${bd}.dc.html`);await p.waitForSelector('.app:not([inert])',{timeout:15000});await p.waitForTimeout(700);
if(th==='light')await p.evaluate(()=>{document.querySelectorAll('.app').forEach(e=>{e.dataset.th='light'})});
const loc=async(s)=>{for(const l of await p.locator(s).all()){if(await l.isVisible()){const r=await l.boundingBox();if(r&&r.x+r.width/2>0&&r.x+r.width/2<+w&&r.y+r.height/2>0&&r.y+r.height/2<+h)return r}}throw new Error('not on screen: '+s)};
const tap=async(s)=>{const r=await loc(s);await p.mouse.click(r.x+r.width/2,r.y+r.height/2);await p.waitForTimeout(620)};
const drag=async(s,dx,dy,hold)=>{const r=await loc(s);const x=r.x+r.width/2,y=r.y+r.height/2;await p.mouse.move(x,y);await p.mouse.down();for(let k=1;k<=12;k++){await p.mouse.move(x+dx*k/12,y+(dy||0)*k/12);await p.waitForTimeout(16)}if(!hold){await p.mouse.up();await p.waitForTimeout(700)}};
const press=async(s)=>{const r=await loc(s);await p.mouse.move(r.x+r.width/2,r.y+r.height/2);await p.mouse.down();await p.waitForTimeout(460);await p.mouse.up();await p.waitForTimeout(600)};
const type=async(t)=>{await p.keyboard.type(t,{delay:12});await p.waitForTimeout(500)};const wait=(m)=>p.waitForTimeout(m),ev=(f)=>p.evaluate(f);
try{await (new Function('p','tap','drag','press','type','wait','ev',`return (async()=>{${sn[i]}})()`))(p,tap,drag,press,type,wait,ev)}catch(e){console.log('SCENE',i,e.message.slice(0,200))}
const f=path.join(__dirname,`../looks/_${i}.png`);await p.screenshot({path:f});fl.push(f);await p.close()}
await b.close();srv.close();cp.execFileSync('python3',['-c',`
import sys
from PIL import Image
a=[Image.open(f).convert('RGB') for f in sys.argv[2:]];w=sum(i.width+8 for i in a)-8;o=Image.new('RGB',(w,a[0].height),(120,120,120));x=0
for i in a: o.paste(i,(x,0));x+=i.width+8
o.save(sys.argv[1],quality=82)`,path.join(__dirname,'../looks',out),...fl]);fl.forEach(f=>fs.unlinkSync(f))});
