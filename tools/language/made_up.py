#!/usr/bin/env python3
"""made_up.py LANGUAGE HOW_MANY WORDS...: makes words that look real and aren't, for the start of a language.

The start shows a few of them among real words, to notice guessing (HubKit/LanguageStart.swift). Each is put
together from parts of common words and thrown away when any of the word lists has it. The lists are read, never
copied: a line's first word counts, for CC-CEDICT also the second. The first list has to be sorted by how common
the words are. Look through what comes out by hand before it goes into a pack: a list doesn't know every word.

    python3 -I tools/language/made_up.py zh 60 zh_cn_50k.txt cedict.txt jieba_dict.txt
    python3 -I tools/language/made_up.py es 60 es_full.txt
"""
import random, re, sys

def words(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            if line.startswith("#"): continue
            for w in line.split()[:2]:
                if not w[0].isdigit() and w[0] != "[": yield w.lower()

def main():
    lang, count, first, rest = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4:]
    common = list(dict.fromkeys(words(first)))
    real = set(common).union(*(words(p) for p in rest))
    dice = random.Random(7)
    if lang in ("zh", "ja"):
        han = re.compile(r"^[\u4e00-\u9fff]{2}$")
        base = [w for w in common[:6000] if han.match(w)]
        make = lambda: dice.choice(base)[0] + dice.choice(base)[1]
    else:
        base = [w for w in common[:4000] if len(w) >= 5 and w.isalpha()]
        def make():
            a, b = dice.choice(base), dice.choice(base)
            return a[:(len(a) + 1) // 2] + b[len(b) // 2:]
    out = []
    while len(out) < count:
        w = make()
        if w not in real and w not in out and w[::-1] not in real: out.append(w)
    print(" ".join(out))

main()
