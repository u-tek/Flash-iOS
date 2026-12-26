// scenes by name for look12.js: node look12.js out.jpg App12 390 844 1 dark @create @gal
const go = (f) => `await ev(()=>{${f}});await wait(800);`;
const CR = go("app12api.go('create')");
const ED = go("app12api.go('create',{quiet:1});app12api.push('pic:edit-dawn')");
const TK = go("app12api.go('companions');if(document.querySelector('.k-open')){}else{app12api.push('talk:mara')}");
const MK = go("app12api.go('companions');app12api.ACT.newc()");
const ask = (t) => `await tap('.ain input');await type(${JSON.stringify(t)});await p.keyboard.press('Enter');`;
module.exports = {
  create: CR,
  gal: CR + "await tap('[data-a=gal]');await wait(500);",
  gal2: CR + "await tap('[data-a=gal]');await wait(500);await p.keyboard.down('Control');for(let i=0;i<9;i++){await p.mouse.move(180,380);await p.mouse.wheel(0,9);await wait(16)}await p.keyboard.up('Control');await wait(900);",
  galmid: CR + "await ev(()=>{const G=app12api;});await p.keyboard.down('Control');for(let i=0;i<4;i++){await p.mouse.move(180,380);await p.mouse.wheel(0,14);await wait(16)}",
  shape: CR + "await drag('[data-shape]',-60,60,1);",
  wide: CR + "await tap('[data-a=shape]');await tap('[data-a=shape]');await tap('[data-a=shape]');await tap('[data-a=shape]');",
  edit: ED,
  paint: ED + "await tap('[data-a=\"tl:paint\"]');await drag('.cvb',50,40);",
  painted: ED + "await tap('[data-a=\"tl:paint\"]');await drag('.cvb',50,40);await drag('.cvb',50,-60);await drag('.cvb',30,-30);await tap('[data-a=paintgo]');await wait(3600);",
  moon: ED + "await tap('[data-a=\"tl:paint\"]');const b=await p.locator('.cvb').last().boundingBox();const mv=async(x,y,X,Y)=>{await p.mouse.move(b.x+b.width*x,b.y+b.height*y);await p.mouse.down();for(let k=1;k<9;k++){await p.mouse.move(b.x+b.width*(x+(X-x)*k/8),b.y+b.height*(y+(Y-y)*k/8));await wait(16)}await p.mouse.up();await wait(200)};await mv(.14,.2,.3,.2);await mv(.14,.28,.3,.28);" + ask('a moon') + "await wait(3800);",
  frame: ED + "await tap('[data-a=\"tl:frame\"]');await tap('[data-a=\"fshape:6\"]');",
  framed: ED + "await tap('[data-a=\"tl:frame\"]');await tap('[data-a=\"fshape:6\"]');await tap('[data-a=framego]');await wait(4200);",
  crop: ED + "await tap('[data-a=\"tl:frame\"]');await drag('[data-fr=nw]',40,60);",
  style: ED + "await tap('[data-a=\"tl:style\"]');await wait(300);",
  style5: ED + "await tap('[data-a=\"tl:style\"]');await drag('[data-car]',-220,0);await drag('[data-car]',0,40);",
  styled: ED + "await tap('[data-a=\"tl:style\"]');await tap('[data-a=stygo]');await wait(4200);",
  night: ED + ask('Make it night') + "await wait(4200);await drag('[data-cmpr]',170,0);",
  people: go("app12api.go('companions')"),
  mk1: MK,
  mk3: MK + "await tap('[data-a=\"na:Woman\"]');await wait(500);" + ask('Ines') + "await wait(700);",
  mk4: MK + "await tap('[data-a=\"na:Woman\"]');await wait(500);" + ask('Ines') + "await wait(700);await drag('.rul',-60,0);await tap('[data-a=go]');await wait(700);await tap('[data-a=\"nh:3\"]');await wait(900);",
  mk7: MK + "await tap('[data-a=\"na:Woman\"]');await wait(500);" + ask('Ines') + "await wait(700);await tap('[data-a=go]');await wait(500);await tap('[data-a=go]');await wait(500);await tap('[data-a=\"na:Architect\"]');await wait(600);await tap('[data-a=\"nm:Warm\"]');await tap('[data-a=\"nm:Dry\"]');",
  mkend: MK + "await tap('[data-a=\"na:Surprise me\"]');await wait(1500);",
  mkhi: MK + "await tap('[data-a=\"na:Surprise me\"]');await wait(1500);await tap('[data-a=ndone]');await wait(2600);",
  talk: TK,
  photo: TK + ask('Send me a photo') + "await wait(3300);",
  photo2: TK + ask('Send me a photo') + "await wait(6500);",
  pask: TK + "await tap('.ain input');await type('A photo of');",
  about: TK + "await tap('[data-a=\"who:mara\"]');await wait(500);",
  about2: TK + "await tap('[data-a=\"who:mara\"]');await wait(500);await ev(()=>{const s=[...document.querySelectorAll('.pl:not([hidden]).det .sc')].pop();s.scrollTop=560});await wait(400);",
  about3: TK + "await tap('[data-a=\"who:mara\"]');await wait(500);await ev(()=>{const s=[...document.querySelectorAll('.pl:not([hidden]).det .sc')].pop();s.scrollTop=5000});await wait(400);",
  look: TK + "await tap('[data-a=\"who:mara\"]');await wait(500);await tap('[data-a=lookf]');await wait(300);await tap('[data-a=\"phair:mara:3\"]');await wait(2400);",
  tell: TK + "await tap('[data-a=\"who:mara\"]');await wait(500);" + ask('I moved to Leipzig') + "await wait(800);",
  models: "await tap('[data-a=modelpop]');await tap('[data-a=models]');",
  mopen: "await tap('[data-a=modelpop]');await tap('[data-a=models]');await tap('[data-a=\"mdopen:g12\"]');await wait(1200);",
  site: go("app12api.ACT.chat('site')"),
  build: ask('Make me a website for a bakery') + "await wait(3300);",
};
