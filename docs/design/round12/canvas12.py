"""Round 12 on the sheet: the note beside the three playable boards."""
import json, os
P = os.path.dirname(os.path.abspath(__file__)) + '/../project/canvas.json'
d = json.load(open(P))
d['notes']['try12']['text'] = '''Things to try

NEW
Home: type “make me a website for a bakery” and send. When it’s up, tap it. Tap its headline, then say what should change. Slide along Versions.

Tap the model’s name in a chat, then All models. Switch to Studio PC. Search “code”. Get one and look at your chats while it loads.

Create: pull the corner of the canvas. Pinch the picture to see them all (on a computer: Ctrl and scroll). Open one, then Paint, Frame and Style. Drag the line for before and after.

Companions: + makes someone. Tap Mara’s name for Mara’s page. Back in the talk: Send me a photo.

Unfolded: open the bakery from the chats. Talk left, page right.

FROM BEFORE
Drag the page right: your chats are under it. Slide along the ask box for the next chat. Pull a chat up past its end for a new one. Pull Home down to search.

In the list: slide a chat, or hold it.

In Settings, search “wifi only”.

People, chats and speeds are made up. No real model is running here.'''
open(P, 'w').write(json.dumps(d, ensure_ascii=False, separators=(',', ':')))
