# The one still board of round 12: what Settings is today, what it becomes, and how many taps things take.
from round12 import FONT,P
OLD=[('AI providers',[('Each account','p',['Account']),('Add provider','p',['Set up']),('Spending','p',['Prices']),('Model leaderboard','p',[])]),
 ('On your phone',[('Models','p',['Hugging Face','A model','Its details']),('Offline library','p',['Survival kit','Catalogue']),('Context window','p',[]),('Reasoning','c',[]),('Apple Intelligence','x',[]),('Use tools','s',[]),('Show what it wasn’t sure of','s',[]),('Start reading while I type','s',[]),('Answer follow-ups early','s',[]),('Tonight','p',[]),('Your model','p',[])]),
 ('What it can do',[('Tools','p',['Image servers','Edit server']),('MCP servers','p',['Server','Add server']),('Computers','p',['Computer','Console','PC app','Job']),('Coding agents','p',['New job']),('Shortcuts','p',['Edit']),('Routines','p',['Edit']),('Voice','p',[]),('Photo search','p',[]),('Privacy shield','p',[]),('Paid web search','s',[])]),
 ('Chats',[('Default model','x',[]),('Cloud reasoning','c',[]),('Instructions','c',[]),('Name chats','s',[]),('Lock Screen status','s',[])]),
 ('App',[('Appearance','p',[]),('Import chats','p',[]),('Updates','p',[]),('Delete all chats','c',[])]),
 ('Help',[('Diagnostics','p',['Details']),('Logs','p',[]),('Version','x',[])])]
NEW=[('Models',[('Default model','c'),('Thinking','c'),('Models','p'),('Spending','p')]),('Answers',[('Instructions','c'),('Voice','p'),('Mark unsure words','s'),('Work ahead','s')]),
 ('Tools',[('Tools','p'),('Connections','p'),('About you','p'),('Privacy shield','s')]),('App',[('Light or dark','c'),('Colour','c'),('Text','c'),('Lock Screen status','s'),('Chats','c'),('Updates','c')]),('',[('Developer','p')])]
TAPS=[('Go from one chat to the next','3','swipe'),('Send a waiting email','3','1'),('Get to Create from a chat','3','2'),('Share a chat','3','2'),('Change the context size','5','2'),('Turn on dark mode','5 and a scroll','type, 1'),('Stop it asking before it clicks','4, past 49 switches','type, 1')]
n=sum(len(r) for _,r in OLD); assert n==37   # 36 fixed ones, and a row for each account
mark={'p':'<i class="pg"></i>','s':'<i class="tg"></i>','c':'<i class="ct"></i>','x':'<i class="no"></i>'}
def old(gs): return ''.join('<h3>%s</h3>'%g+''.join('<div class="r">%s<span>%s</span></div>'%(mark[k],t)+(('<div class="u">'+''.join('<b>%s</b>'%x for x in sub)+'</div>') if sub else '') for t,k,sub in rs) for g,rs in gs)
NEW[0][1].insert(0,('Search','c'))
def new(gs): return ''.join(('<h3>%s</h3>'%g if g else '<h3 style="margin:0;height:14px"></h3>')+''.join('<div class="r n">%s<span>%s</span></div>'%(mark[k],t) for t,k in rs) for g,rs in gs)
CSS='''body{margin:0;background:transparent}.m{width:1240px;height:884px;box-sizing:border-box;background:#0B0B10;color:#F4F2F8;font:400 15px/1.3 'Inter 12',Inter,system-ui,sans-serif;padding:34px 38px;position:relative;-webkit-font-smoothing:antialiased}
.m h2{margin:0 0 4px;font-size:26px;font-weight:600;letter-spacing:-.02em}.m .k{display:flex;gap:26px;margin:0 0 8px;color:#B4B1C2}.m .k b{color:#F4F2F8;font-weight:600;font-size:22px;margin-right:7px;font-variant-numeric:tabular-nums}
.m h3{margin:15px 0 5px;font-size:15px;font-weight:600}.c{display:grid;gap:0 22px}.r{display:flex;align-items:center;gap:10px;min-height:27px;color:#D9D6E2}.r.n{min-height:33px;font-size:17px;color:#F4F2F8}.r span{white-space:nowrap}
.u{display:flex;flex-wrap:wrap;gap:4px;margin:0 0 5px 26px}.u b{font-weight:400;font-size:13px;color:#B4B1C2;border:1px solid rgba(255,255,255,.16);border-radius:7px;padding:1px 7px}
.m i{flex:none;width:16px;height:16px;box-sizing:border-box;border-radius:5px;display:block}.pg{border:1.6px solid #7CC4FF}.ct{background:rgba(255,255,255,.3)}.m .tg{border-radius:8px;height:11px;margin:2.5px 0;background:#F4F2F8}.no{border:1.6px solid #FF6A6A;border-radius:50%!important}
.kk{display:flex;gap:20px;color:#B4B1C2;position:absolute;left:38px;bottom:26px}.kk span{display:flex;align-items:center;gap:8px}
.t{border-top:1px solid rgba(255,255,255,.12);display:grid;grid-template-columns:1fr 150px 60px;min-height:34px;align-items:center}.t b{font-weight:600}.t .o{color:#B4B1C2}'''
s='''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Settings, today and new</title>
<script src="./support.js"></script>
</head>
<body>
<x-dc>
<helmet>
<style>%s%s</style>
</helmet>
<div class="m"><div style="display:grid;grid-template-columns:680px 1fr;gap:0 48px"><div><h2>Today</h2><div class="k"><span><b>36</b>rows</span><span><b>41</b>pages and sheets below</span><span><b>5</b>deep</span></div><div class="c" style="grid-template-columns:1fr 1fr 1fr"><div>%s</div><div>%s</div><div>%s</div></div></div>
<div><h2>New</h2><div class="k"><span><b>19</b>rows</span><span><b>17</b>pages and sheets below</span><span><b>3</b>deep</span></div><div class="c" style="grid-template-columns:1fr 1fr"><div>%s</div><div>%s</div></div>
<div style="margin-top:18px"><div class="t" style="border:0"><b>Taps</b><span class="o">today</span><b>new</b></div>%s</div></div></div>
<div class="kk"><span><i class="pg"></i>opens a page</span><span><i class="tg"></i>switch</span><span><i class="ct"></i>works on the row</span><span><i class="no"></i>does nothing</span></div></div>
</x-dc>
<script type="text/x-dc" data-dc-script data-props='{"$preview":{"width":1240,"height":884}}'>
class Component extends DCLogic { renderVals() { return {}; } }
</script>
</body>
</html>
'''%(FONT,CSS,old(OLD[:1]+OLD[4:]),old(OLD[1:2]+OLD[3:4]),old(OLD[2:3]),new([('',NEW[0][1][:1])]+[(NEW[0][0],NEW[0][1][1:])]+NEW[1:2]),new(NEW[2:]),''.join('<div class="t"><span>%s</span><span class="o">%s</span><b>%s</b></div>'%t for t in TAPS))
open(P+'Map12.dc.html','w').write(s)
