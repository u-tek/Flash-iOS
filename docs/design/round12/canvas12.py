"""Round 12 on the sheet: the note beside the three playable boards."""
import json, os
P = os.path.dirname(os.path.abspath(__file__)) + '/../project/canvas.json'
d = json.load(open(P))
d['notes']['try12']['text'] = '''Things to try

NEW
Journal: tap the microphone on Write today, then Done. Slide along the bars, answer or skip. The numbers come out of your own words.

Journal again: tap Sleep, Running, Coffee. Slide a finger over the chart. Tap the ask box and pick “Do I sleep worse after coffee?”.

Outside the app (the phone below): hold Mara’s message and answer it. Swipe up. Hold the island. Tap Write today. Swipe up from the bottom to go home. The button on the right side locks it. Wait half a minute and see it finish.

FROM BEFORE
Home: “make me a website for a bakery”. Tap its headline, say what should change.

A model’s name in a chat, then All models. Search “code”.

Create: pull the corner of the canvas, pinch the picture (on a computer: Ctrl and scroll). Open one: Paint, Frame, Style.

Companions: + makes someone. Tap a name for their page.

Drag the page right for your chats. Slide along the ask box for the next one. Pull Home down to search.

People, chats, days and speeds are made up. No real model is running here.'''
def place(name, x, y, w, h, title, r=44, live=True):
    d['boards'][name + '.dc.html'] = {'x': x, 'y': y, 'w': w, 'h': h, 'title': title, 'page': 'round12', 'is_interactive': live, 'radius': r}
    if isinstance(d.get('order'), list) and name + '.dc.html' not in d['order']:
        d['order'].append(name + '.dc.html')
place('Outside12', 1320, 964, 430, 844, 'Outside the app', 0)
open(P, 'w').write(json.dumps(d, ensure_ascii=False, separators=(',', ':')))
