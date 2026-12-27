"""Round 12 on the sheet: the note beside the three playable boards."""
import json, os
P = os.path.dirname(os.path.abspath(__file__)) + '/../project/canvas.json'
d = json.load(open(P))
d['notes']['try12']['text'] = '''Things to try

NEW
Errors and moments (below, left): pick one, then use the button that puts it right. Phone, cover or open, dark or light, Again.

Folding (below, right): pick what you’re in the middle of, then pull the device’s edge.

A chat’s model name, then Compare. Ask both again. Keep one.

Files: open Lease.pdf and ask “Who pays for repairs?”. Slide along its pages. Open Interview, press play, slide along the line. The microphone records.

Tonight: tap Morning news and change any underlined word. Push the time up or down. New routine: write one.

Settings: Add an account, Computers, MCP servers, Shortcuts, Picture servers, Pair, Import chats.

Unfolded: tap a source, or Lease.pdf in the lease chat. + then Files: drag one into the ask box.

FROM BEFORE
Home: “make me a website for a bakery”. All models: search “code”. Create: pull the corner of the canvas. Companions: + makes someone. Journal: the microphone on Write today. The phone below: hold Mara’s message.

People, chats, days and speeds are made up. No real model is running here.'''
def place(name, x, y, w, h, title, r=44, live=True):
    d['boards'][name + '.dc.html'] = {'x': x, 'y': y, 'w': w, 'h': h, 'title': title, 'page': 'round12', 'is_interactive': live, 'radius': r}
    if isinstance(d.get('order'), list) and name + '.dc.html' not in d['order']:
        d['order'].append(name + '.dc.html')
place('Outside12', 1320, 964, 430, 844, 'Outside the app', 0)
place('States12', 0, 1950, 1260, 884, 'Errors, empty places and moments', 32)
place('Duo12', 1320, 1950, 1064, 800, 'Folding and unfolding', 32)
open(P, 'w').write(json.dumps(d, ensure_ascii=False, separators=(',', ':')))
