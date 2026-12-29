#!/usr/bin/env python3
"""Characters and what they're made of: zh-parts.bin, from Make Me a Hanzi's dictionary.txt.

    python3 -I parts_zh.py RAW OUT

This is data under the LGPL, so it's a file of its own. The characters a part stands in are ordered by how often jieba's
word list (MIT) has them.
"""
import argparse
import collections
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pinyin
import wordpack as pack

SOURCES = [
    dict(name="Make Me a Hanzi, dictionary.txt", link="https://github.com/skishore/makemeahanzi", licence="LGPL 3.0 or later", licenceLink="https://www.gnu.org/licenses/lgpl-3.0.html", credit="Make Me a Hanzi, from Unihan and cjklib",
         path="mmah/dictionary.txt", load="https://raw.githubusercontent.com/skishore/makemeahanzi/master/dictionary.txt", changed="another file format; each part knows the characters it stands in"),
    dict(name="jieba, dict.txt", link="https://github.com/fxsjy/jieba", licence="MIT", licenceLink="https://github.com/fxsjy/jieba/blob/master/LICENSE", credit="jieba, Sun Junyi",
         path="freq/jieba/dict.txt", load="https://raw.githubusercontent.com/fxsjy/jieba/master/jieba/dict.txt", changed="only the order of the characters is used"),
]


def main():
    a = argparse.ArgumentParser()
    a.add_argument("raw")
    a.add_argument("out")
    a = a.parse_args()
    at = [os.path.join(a.raw, s["path"]) for s in SOURCES]
    for k, p in enumerate(at):
        if not os.path.exists(p):
            found = [os.path.join(d, f) for d, _, fs in os.walk(os.path.join(a.raw, "freq")) for f in fs if f == "dict.txt"]
            at[k] = found[0]
    often = collections.Counter()
    for line in open(at[1], encoding="utf8"):
        w, n = line.split(" ")[:2]
        for c in w:
            often[c] += int(n)
    rows = {}
    for line in open(at[0], encoding="utf8"):
        d = json.loads(line)
        rows[d["character"]] = d
    order = sorted(rows, key=lambda c: (-often[c], c))
    direct = {c: [x for x in rows[c]["decomposition"] if not 0x2FF0 <= ord(x) <= 0x2FFF and x not in "？?" and x != c] for c in rows}
    inside = collections.defaultdict(list)
    for c in order:
        seen, todo = set(), list(direct[c])
        while todo:
            p = todo.pop()
            if p not in seen:
                seen.add(p)
                todo += direct.get(p, [])
        for p in seen:
            inside[p].append(c)
    for p in inside:
        if p not in rows:
            order.append(p)
    made, table = [], {}
    for i, c in enumerate(order):
        d = rows.get(c, {})
        e = d.get("etymology") or {}
        shape = d.get("decomposition", "")
        fields = [c, "" if "？" in shape and len(shape) < 2 else shape, d.get("radical", ""), e.get("type", ""), e.get("hint", ""), e.get("semantic", ""), e.get("phonetic", ""), "".join(x for x in inside[c][:80] if often[x] > 20), d.get("definition") or ""]
        made.append(b"".join(pack.field(x) for x in fields))
        table[c] = [i]
    keys, sections = pack.keyed(table)
    sections["entryAt"], sections["entries"] = pack.blob(made)
    texts = {"LGPL 3.0 or later": open("/usr/share/common-licenses/LGPL-3", encoding="utf8").read(), "GPL 3.0": open("/usr/share/common-licenses/GPL-3", encoding="utf8").read(),
             "MIT": "Copyright (c) 2013 Sun Junyi\n\n" + MIT, "Make Me a Hanzi": open(os.path.join(a.raw, "mmah/COPYING"), encoding="utf8").read() + "\n\n" + open(os.path.join(a.raw, "mmah/LGPL"), encoding="utf8").read()}
    sources = [dict({k: v for k, v in s.items() if k != "path"}, sha256=pack.sha(p)) for s, p in zip(SOURCES, at)]
    head = dict(part="parts", language="zh", version="2026-12-28", licence="LGPL 3.0 or later", sources=sources, licences=texts, by="Changed for Flash-MoE by tools/language/parts_zh.py. This file as a whole is under the LGPL 3.0 or later.",
                counts=dict(entries=len(made)))
    pack.note(a.out, "zh", pack.write(os.path.join(a.out, "zh-parts.bin"), head, sections), sources)
    print(head["counts"])


MIT = """Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
"""

main()
