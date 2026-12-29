#!/usr/bin/env python3
"""strokes.py GRAPHICS LICENCE FREQUENCIES OUT [HOW_MANY]: the file the app draws and checks characters with.

    python3 -I tools/language/strokes/strokes.py graphics.txt ARPHICPL.TXT zh_cn_full.txt out

GRAPHICS and LICENCE are graphics.txt and the Arphic Public License from Make Me a Hanzi
(https://github.com/skishore/makemeahanzi), whose shapes come from two fonts by Arphic Technology. FREQUENCIES is
FrequencyWords' list (https://github.com/hermitdave/FrequencyWords), only used to pick the characters that are met
most: none of it ends up in the file. Makes OUT/zh-strokes.bin and OUT/pack-strokes.json with its size and SHA-256.

The licence is part of the file, unaltered, and so is a note saying how and when the shapes were changed. The file is:
  "STRK", one byte 1, four bytes n (little end first), n bytes of JSON: name, made, changed, credit, licence, count
  the index: for each character, sorted, its code point and where its strokes begin after the index, four bytes each
  for each character: how many strokes; for each stroke
    a byte that is 1 for a dot, how many runs its outline has, and for each run (length * 8 + kind) and its points;
    kinds are 0 move, 1 line, 2 curve with one handle, 3 curve with two, 4 close
    how many points its middle line has, and those
  numbers of any size are written seven bits a byte, lowest first; points as steps from the one before, 0 1 -1 2 -2 as
  0 2 1 4 3. The square is 1024 wide and high, down is more.
"""
import collections, datetime, hashlib, json, math, os, re, struct, sys

BASE = "https://raw.githubusercontent.com/u-tek/Flash-iOS/<commit>/language-data/"   # the commit that brings the file
NEEDS = {"M": 1, "L": 1, "Q": 2, "C": 3, "Z": 0}
KIND = {"M": 0, "L": 1, "Q": 2, "C": 3, "Z": 4}

def number(n):
    out = bytearray()
    while True:
        out.append(n & 127 | (128 if n > 127 else 0)); n >>= 7
        if not n: return bytes(out)

class Points:
    """Points as steps, each from the one before it in the same stroke."""
    def __init__(self): self.x = self.y = 0
    def add(self, x, y):
        x, y = round(x), 900 - round(y); a, b = x - self.x, y - self.y; self.x, self.y = x, y
        return b"".join(number(2 * v if v >= 0 else -2 * v - 1) for v in (a, b))

# long dots, which look like the falling strokes of others: written by hand, for the characters met most
LONG = {"不": [4], "只": [5], "兴": [6], "网": [4, 6], "戏": [2], "难": [2], "观": [2], "对": [2], "欢": [2], "双": [2], "买": [6], "卖": [8], "食": [9], "区": [3], "驱": [6],
        "风": [4], "这": [4], "达": [3], "退": [6], "希": [2], "杀": [2], "赵": [9], "凶": [2], "州": [3, 5]}

def is_dot(outline, middle):
    """A dot goes down to the right and is short: the ones to the left can't be told from a short falling stroke, so they
    aren't called dots. Compared with the kinds KanjiVG gives: hardly anything else passes (short vertical lines don't)."""
    long = sum(math.dist(a, b) for a, b in zip(middle, middle[1:]))
    dx, dy = middle[-1][0] - middle[0][0], middle[0][1] - middle[-1][1]
    return 0 < long < 330 and 12 < math.degrees(math.atan2(dy, dx)) <= 58 and math.hypot(dx, dy) / long > 0.85

def packed(d):
    out = [number(len(d["strokes"]))]
    for i, (path, middle) in enumerate(zip(d["strokes"], d["medians"]), 1):
        steps = [(k, [float(v) for v in re.findall(r"-?\d+(?:\.\d+)?", rest)]) for k, rest in re.findall(r"([A-Za-z])([^A-Za-z]*)", path)]
        assert steps and steps[0][0] == "M" and all(k in NEEDS and len(v) == 2 * NEEDS[k] for k, v in steps), d["character"]
        runs = []
        for k, v in steps:
            if runs and runs[-1][0] == k: runs[-1][1].append(v)
            else: runs.append((k, [v]))
        at = Points(); out += [bytes([is_dot(path, middle) or i in LONG.get(d["character"], ())]), number(len(runs))]
        for k, all_ in runs: out += [number(len(all_) * 8 + KIND[k])] + [at.add(*v[i:i + 2]) for v in all_ for i in range(0, len(v), 2)]
        at = Points(); out += [number(len(middle))] + [at.add(*p) for p in middle]
    return b"".join(out)

def main():
    graphics, licence, frequencies, out = sys.argv[1:5]; most = int(sys.argv[5]) if len(sys.argv) > 5 else 4500
    shapes = {}
    for line in open(graphics, encoding="utf-8"):
        d = json.loads(line)
        if len(d["strokes"]) == len(d["medians"]) > 0 and all(len(m) > 1 for m in d["medians"]): shapes[d["character"]] = d
    count = collections.Counter()
    for line in open(frequencies, encoding="utf-8", errors="replace"):
        p = line.split()
        if len(p) == 2:
            for c in p[0]:
                if "\u4e00" <= c <= "\u9fff": count[c] += int(p[1])
    kept = sorted(c for c, _ in count.most_common(most) if c in shapes)
    index, body = b"", b""
    for c in kept: index += struct.pack("<II", ord(c), len(body)); body += packed(shapes[c])
    today = datetime.date.today().isoformat()
    head = json.dumps({
        "name": "Strokes of Chinese characters", "made": today, "count": len(kept),
        "changed": f"Changed on {today}: of the 9,574 characters in graphics.txt the {len(kept)} most common ones were kept, their outlines and middle lines were rounded to whole numbers, turned so that down is more, and packed into this form by tools/language/strokes/strokes.py. No shape was drawn anew.",
        "credit": "Make Me a Hanzi, from the fonts AR PL KaitiM GB and AR PL UKai by Arphic Technology Co., Ltd.",
        "source": "https://github.com/skishore/makemeahanzi", "licenceName": "Arphic Public License",
        "licence": open(licence, encoding="latin-1", newline="").read(),
    }, ensure_ascii=False).encode()
    data = b"STRK\x01" + struct.pack("<I", len(head)) + head + index + body
    os.makedirs(out, exist_ok=True); path = os.path.join(out, "zh-strokes.bin")
    open(path, "wb").write(data)
    source = {"name": "Make Me a Hanzi, graphics.txt", "link": "https://github.com/skishore/makemeahanzi", "licence": "Arphic Public License",
              "licenceLink": "https://www.freedesktop.org/wiki/Arphic_Public_License/", "credit": "Make Me a Hanzi, from fonts by Arphic Technology",
              "changed": f"the {len(kept)} most common characters, packed; the file says how, and has the licence in it", "sha256": hashlib.sha256(open(graphics, "rb").read()).hexdigest()}
    files = [{"part": "strokes", "language": "zh", "file": "zh-strokes.bin", "url": BASE + "zh-strokes.bin", "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest(), "made": today, "sources": [source]}]
    json.dump({"files": files}, open(os.path.join(out, "pack-strokes.json"), "w"), ensure_ascii=False, indent=1)
    dots = sum(is_dot(s, m) or i in LONG.get(c, ()) for c in kept for i, (s, m) in enumerate(zip(shapes[c]["strokes"], shapes[c]["medians"]), 1))
    print(len(kept), "characters,", sum(len(shapes[c]["strokes"]) for c in kept), "strokes,", dots, "of them dots;", len(data), "bytes")
    common = [c for c, _ in count.most_common(3000) if c not in shapes]
    print("of the 3,000 most common ones these have no strokes:", "".join(common))

if __name__ == "__main__": main()
