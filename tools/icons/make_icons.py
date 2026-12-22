# The app icon in each light colour: the light along the bottom, the ask box in white.
# usage: python3 -I make.py <AssetCatalog dir>
import json, os, sys
import numpy as np
from PIL import Image
OUT = sys.argv[1]
S, SS = 1024, 2
COL = {'Teal': (0x2ED3C6, 0x2E6BFF), 'Ice': (0x8CCBF5, 0x4A86DC), 'Green': (0x5BE38A, 0x12A89C),
       'Gold': (0xFFC24D, 0xFF7A3D), 'Coral': (0xFF8A5C, 0xFF4FA3), 'Silver': (0xA9AEBD, 0x666D80)}
rgb = lambda h: np.array([(h >> 16) & 255, (h >> 8) & 255, h & 255], float)
n = S * SS
y, x = np.mgrid[0:n, 0:n]
x = (x + .5) / n; y = (y + .5) / n
def spot(cx, cy, w, h, k=1.0):
    r = np.hypot((x - cx) / (w / 2), (y - cy) / (h / 2))
    return np.interp(r, [0, .28, .52, .76, 1], [.95 * k, .72 * k, .36 * k, .1 * k, 0])
A = [('b', spot(.5, 1.02, 1.90, 1.20, .8)), ('a', spot(.125, .925, 1.25, 1.15)), ('b', spot(.875, .945, 1.25, 1.15))]
# the pill: 54% wide, 13% high, 24% up from the bottom
hw, hh, cy = .27, .065, 1 - .24 - .065
d = np.hypot(np.maximum(np.abs(x - .5) - (hw - hh), 0), y - cy) - hh
pill = np.clip(.5 - d * n, 0, 1)
def draw(a, b, base=0x0B0B10):
    img = np.empty((n, n, 3)); img[:] = rgb(base)
    for which, alpha in A:
        c = rgb(a if which == 'a' else b); al = alpha[..., None]
        img = img * (1 - al) + c * al
    img = img * (1 - pill[..., None]) + 255 * pill[..., None]
    small = img.reshape(S, SS, S, SS, 3).mean((1, 3))
    return Image.fromarray(np.clip(small + .5, 0, 255).astype('uint8'))
for name, (a, b) in COL.items():
    set_ = 'AppIcon' if name == 'Teal' else 'AppIcon-' + name
    p = os.path.join(OUT, set_ + '.appiconset'); os.makedirs(p, exist_ok=True)
    im = draw(a, b)
    im.save(os.path.join(p, 'icon.png'), optimize=True)
    im.convert('L').save(os.path.join(p, 'tinted.png'), optimize=True)
    base = {'idiom': 'universal', 'platform': 'ios', 'size': '1024x1024'}
    look = lambda v: [{'appearance': 'luminosity', 'value': v}]
    json.dump({'images': [dict(base, filename='icon.png'),
                          dict(base, filename='icon.png', appearances=look('dark')),
                          dict(base, filename='tinted.png', appearances=look('tinted'))],
               'info': {'author': 'xcode', 'version': 1}}, open(os.path.join(p, 'Contents.json'), 'w'), indent=2)
    print(set_, os.path.getsize(os.path.join(p, 'icon.png')) // 1024, 'KB')
