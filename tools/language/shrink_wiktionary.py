#!/usr/bin/env python3
"""Reads a Wiktionary extract from kaikki.org (JSON lines, over a gigabyte) from its input and writes what a word
list needs of it, about thirty times smaller:

    curl -s https://kaikki.org/dictionary/Spanish/kaikki.org-dictionary-Spanish.jsonl | python3 -I shrink_wiktionary.py > es.jsonl

One line a word: w word, p kind, h its headline, s its senses (gloss, tags, the word it's a form of), f its other
forms (not of verbs: those have lines of their own).
"""
import json
import sys


def small(d):
    senses = []
    for s in d.get("senses", []):
        gloss = s.get("glosses") or s.get("raw_glosses") or []
        if gloss:
            senses.append([gloss[-1] if len(gloss) == 1 else " > ".join(gloss), s.get("tags", []), [f.get("word") for f in s.get("form_of", []) + s.get("alt_of", [])]])
    out = {"w": d.get("word"), "p": d.get("pos"), "h": [h.get("expansion", "") for h in d.get("head_templates", [])], "s": senses}
    if d.get("pos") != "verb":
        out["f"] = [[f.get("form"), f.get("tags", [])] for f in d.get("forms", []) if f.get("form")]
    return out


for line in sys.stdin.buffer:
    try:
        d = json.loads(line)
    except ValueError:
        sys.exit("a line is cut off: load it again")
    print(json.dumps(small(d), ensure_ascii=False, separators=(",", ":")))
