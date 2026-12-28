"""Reads zh_everyday.txt and es_everyday.txt: where everyday words stand and what they mean first."""
import re
import sys

import wordpack as pack


def read_everyday(path):
    """{(word, reading or None): (place, meanings, kind, measure word, share)}, {word: no sooner than}, never"""
    words, later, never, limit, mode = {}, {}, set(), 0, ""
    for n, line in enumerate(open(path, encoding="utf8"), 1):
        line = line.split("#")[0].strip()
        if not line:
            continue
        if line[0] in "=>":
            mode, limit = line[0], line[1:].strip()
            limit = None if limit == "never" else int(limit)
        elif mode == ">":
            for w in line.split():
                if limit is None:
                    never.add(w)
                else:
                    later[w] = limit
        else:
            m = re.fullmatch(r"([^\s\[]+)(?:\[([^\]]+)\])? (?:~([\d.]+) )?(.+?) ?\(([a-z ]+)\)(?: \{(.+)\})?", line)
            if not m:
                sys.exit(f"line {n} can't be read: {line}")
            key = (m[1], m[2])
            if key not in words:
                words[key] = (limit, pack.outside(m[4], ";"), m[5], m[6] or "", float(m[3]) if m[3] else None)
    return words, later, never
