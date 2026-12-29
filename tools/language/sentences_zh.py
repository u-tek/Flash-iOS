#!/usr/bin/env python3
"""Example sentences people wrote, with a translation: zh-sentences.bin, from Tatoeba (CC BY 2.0 FR).

    python3 -I sentences_zh.py RAW OUT

Each sentence keeps its number and its author, and so does its translation: that's what the licence asks for. Only
simplified writing, only short ones, and nothing coarse. Those by people who grew up with the language come first.
"""
import argparse
import collections
import html
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import wordpack as pack

SOURCES = [dict(name="Tatoeba", link="https://tatoeba.org", licence="CC BY 2.0 FR", licenceLink="https://creativecommons.org/licenses/by/2.0/fr/", credit="Tatoeba, each sentence with its author", load="https://tatoeba.org/en/downloads",
                changed="only short sentences in simplified writing that have an English translation")]
FILES = ["cmn_sentences_detailed.tsv", "cmn-eng_links.tsv", "eng_sentences_detailed.tsv", "cmn_user_languages.tsv"]
RUDE = re.compile(r"\b(fuck\w*|shit\w*|bitch\w*|whore\w*|slut\w*|cunt|cock|dick|penis|vagina|rape\w*|sex|sexy|sexual\w*|naked|nude|porn\w*|condom\w*|orgasm\w*|breasts?|boobs?|ass|asshole|bastard|suicide|kill\w*|murder\w*|nazi\w*|hitler|jews?|terroris\w*|masturbat\w*|prostitut\w*|horny|damn|hell|idiot|stupid|hang(ed)? himself|corpse|torture\w*|slaves?)\b", re.I)
RUDE_ZH = re.compile(r"操|屄|婊|妓|强奸|做爱|性交|阴茎|阴道|乳房|裸|自杀|他妈|混蛋|王八|屁股|色情|避孕|高潮|傻逼|狗屎|法轮|六四")


def main():
    a = argparse.ArgumentParser()
    a.add_argument("raw")
    a.add_argument("out")
    a = a.parse_args()
    at = [os.path.join(a.raw, "tatoeba", f) for f in FILES]
    # characters only traditional writing has
    simple, old = set(), set()
    for line in open(next(os.path.join(d, f) for d, _, fs in os.walk(os.path.join(a.raw, "cedict")) for f in fs if f.endswith((".u8", ".txt")) and "cedict" in f.lower()), encoding="utf8"):
        if line[0] != "#":
            t, s = line.split(" ", 2)[:2]
            old |= set(t)
            simple |= set(s)
    only = old - simple
    native = set()
    for line in open(at[3], encoding="utf8"):
        p = line.rstrip("\n").split("\t")
        if len(p) > 2 and p[1] == "5" and p[2] != "\\N":
            native.add(p[2])
    zh = {}
    for line in open(at[0], encoding="utf8"):
        n, _, text, by = line.rstrip("\n").split("\t")[:4]
        text = text.strip()
        han = sum("\u4e00" <= c <= "\u9fff" for c in text)
        if by != "\\N" and 3 <= han and len(text) <= 26 and han >= len(text) * 0.7 and not set(text) & only and not RUDE_ZH.search(text) and text[-1] in "。！？":
            zh[n] = (text, by)
    links = collections.defaultdict(list)
    for line in open(at[1], encoding="utf8"):
        c, e = line.split()
        if c in zh:
            links[e].append(c)
    best = {}
    for line in open(at[2], encoding="utf8"):
        n, rest = line.split("\t", 1)
        if n in links:
            _, text, by = rest.split("\t")[:3]
            if by == "\\N":
                continue
            for c in links[n]:
                # the shortest is the nearest most of the time; the oldest of those
                k = (len(text), int(n), text, by)
                if c not in best or k < best[c]:
                    best[c] = k
    had, rows = set(), []
    for n in sorted(best, key=lambda n: (zh[n][1] not in native, len(zh[n][0]), int(n))):
        text, by = zh[n]
        _, en, english, author = best[n]
        bare = re.sub(r"[\W_]", "", text)
        if RUDE.search(english) or len(english) > 110 or bare in had:
            continue
        had.add(bare)
        rows.append((text, english, n, by, str(en), author))
    table = collections.defaultdict(list)
    for i, r in enumerate(rows):
        for c in sorted(set(r[0])):
            if "\u4e00" <= c <= "\u9fff":
                table[c].append(i)
    keys = sorted(table, key=lambda k: k.encode())
    sections = {}
    sections["keyAt"], sections["keys"] = pack.blob([k.encode() for k in keys])
    posts = []
    for k in keys:
        last, out = 0, b""
        for i in table[k]:
            out += pack.varint(i - last)
            last = i
        posts.append(out)
    sections["inAt"], sections["in"] = pack.blob(posts)
    sections["entryAt"], sections["entries"] = pack.blob([b"".join(pack.field(x) for x in r) for r in rows])
    law = re.sub(r"\s*\n\s*", "\n", html.unescape(re.sub(r"<[^>]+>", "\n", re.sub(r"(?s)<(script|style|head)\b.*?</\1>", "", open(os.path.join(a.raw, "licences/by-2.0-fr.html"), encoding="utf8").read())))).strip()
    # the licence itself, without the page around it
    law = law[law.rindex("Paternité - 2.0"):law.index("\nAbout Creative Commons")].strip()
    if "Contrat" not in law or len(law) < 12000:
        sys.exit("the licence's text has another form now")
    sources = [dict(s, sha256=pack.sha(at[0])) for s in SOURCES]
    head = dict(part="sentences", language="zh", version="2026-12-28", licence="CC BY 2.0 FR", sources=sources, licences={"CC BY 2.0 FR": law}, by="Chosen for Flash-MoE by tools/language/sentences_zh.py. The sentences are as their authors wrote them.",
                counts=dict(entries=len(rows), native=sum(r[3] in native for r in rows)))
    pack.note(a.out, "zh", pack.write(os.path.join(a.out, "zh-sentences.bin"), head, sections), sources)
    print(head["counts"], len(law))
    for r in rows[::max(1, len(rows) // 12)]:
        print(*r[:2], sep=" | ")


main()
