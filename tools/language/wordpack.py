"""What the scripts here share: the file the app reads (HubKit's WordsBox.swift), readings, meanings, the search
for a word by its meaning. A file is

    "FMWORDS1", the length of its head (4 bytes, little end first), the head as JSON, zeros up to a multiple of 8,
    then its sections, each at a multiple of 8. The head says where they are, counted from the end of the head,
    who made the data and under which licence, and holds the licences' full texts.

The same sources give the same bytes.
"""
import hashlib
import json
import os
import re
import struct
import unicodedata


def fold(s):
    return unicodedata.normalize("NFC", s).lower()


def varint(n):
    out = bytearray()
    while n > 127:
        out.append(n & 127 | 128)
        n >>= 7
    out.append(n)
    return bytes(out)


def field(s):
    b = s.encode()
    return varint(len(b)) + b


def u32(numbers):
    return struct.pack("<%dI" % len(numbers), *numbers)


def blob(rows):
    """Rows one after another, and where each begins."""
    at, n = [0], 0
    for r in rows:
        n += len(r)
        at.append(n)
    return u32(at), b"".join(rows)


def lists(rows):
    """A number for each row: the row's only member, or with the top bit set the place of a longer row."""
    first, more = [], []
    for r in rows:
        if len(r) == 1:
            first.append(r[0])
        else:
            first.append(1 << 31 | len(more))
            more += [len(r)] + r
    return u32(first), u32(more)


def keyed(table):
    """Sections for keys that are searched for: {key: [numbers]}"""
    keys = sorted(table, key=lambda k: k.encode())
    at, text = blob([k.encode() for k in keys])
    first, more = lists([table[k] for k in keys])
    return keys, {"keyAt": at, "keys": text, "keyTo": first, "keyMore": more}


def write(path, head, sections):
    where, body = {}, bytearray()
    for name in sorted(sections):
        body += b"\0" * (-len(body) % 8)
        where[name] = [len(body), len(sections[name])]
        body += sections[name]
    head = dict(head, form=1, sections=where)
    h = json.dumps(head, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()
    h += b" " * (-(12 + len(h)) % 8)
    data = b"FMWORDS1" + struct.pack("<I", len(h)) + h + bytes(body)
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    with open(path, "wb") as f:
        f.write(data)
    return {"file": os.path.basename(path), "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()}


def sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while b := f.read(1 << 20):
            h.update(b)
    return h.hexdigest()


def note(out, language, made, sources):
    """Adds a file to pack-words.json: what has to be uploaded and what the app's pack says about it."""
    path = os.path.join(out, "pack-words.json")
    old = json.load(open(path)) if os.path.exists(path) else {"files": []}
    row = dict(made, language=language, sources=[{k: v for k, v in s.items()} for s in sources])
    old["files"] = sorted([f for f in old["files"] if f["file"] != made["file"]] + [row], key=lambda f: f["file"])
    with open(path, "w") as f:
        json.dump(old, f, ensure_ascii=False, indent=1, sort_keys=True)
        f.write("\n")
    print(made["file"], made["bytes"], made["sha256"])


# --- meanings

LITTLE = {"to", "a", "an", "the", "be", "of", "sth", "sb", "someone", "something", "somebody", "one", "s"}


def tokens(s):
    """The words of a meaning that carry it, as LanguageTasks.tokens has them: "to eat (a meal)" is eat."""
    s = re.sub(r"\([^)]*\)", "", s).lower()
    every = re.findall(r"[^\W_]+", s)
    return [t for t in every if t not in LITTLE] or every


def by_meaning(entries):
    """For finding a word by what it means: each word of a meaning with the entries it's in, the most common first.
    An entry's number is doubled, and one more when the word is all of a meaning, or of what stands between its commas."""
    table = {}
    for i, e in enumerate(entries):
        seen = {}
        for m in e["meanings"][:6]:
            t = tokens(m)
            just = {p[0] for p in map(tokens, m.split(", ")) if len(p) == 1}
            for w in t[:8]:
                seen[w] = seen.get(w, 0) | (len(t) == 1 or w in just)
        for w, whole in seen.items():
            table.setdefault(w, []).append(i * 2 + whole)
    keys = sorted(table, key=lambda k: k.encode())
    at, text = blob([k.encode() for k in keys])
    rows = []
    for k in keys:
        last, row = 0, bytearray()
        for n in table[k]:
            row += varint(n - last)
            last = n
        rows.append(bytes(row))
    to, posts = blob(rows)
    return {"saidAt": at, "said": text, "saidTo": to, "saidIn": posts}


def outside(s, by):
    """Splits at a sign that isn't inside brackets."""
    out, depth, last = [], 0, 0
    for i, c in enumerate(s):
        depth += c in "([" and 1 or c in ")]" and -1 or 0
        if c == by and depth <= 0:
            out.append(s[last:i])
            last = i + 1
    return [x.strip() for x in out + [s[last:]] if x.strip()]


# --- entries

def entry(e):
    """text, reading, meanings, other writings, kind, what goes with it, sense"""
    return b"".join(field(x) for x in [e["text"], e.get("reading", ""), "\n".join(e["meanings"]), "\n".join(e.get("also", [])),
                                        e.get("kind", ""), e.get("with", ""), e.get("sense", "")])
