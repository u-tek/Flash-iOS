#!/usr/bin/env python3
"""The word list for Mandarin: zh-words.bin, from CC-CEDICT, counts of film subtitles and of jieba, Unihan's counts of
readings, and zh_everyday.txt, which is ours.

    python3 -I words_zh.py RAW OUT        RAW holds the downloads, see SOURCES for what and from where

What it changes: entries written the same and read the same become one; variants point to the word they're a variant
of; measure words get a field; words get a place by how common they are. zh_everyday.txt corrects places and meanings.
"""
import argparse
import collections
import math
import os
import re
import sys
import zipfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import pinyin
import wordpack as pack
from everyday import read_everyday

SA = ("CC BY-SA 4.0", "https://creativecommons.org/licenses/by-sa/4.0/")
SOURCES = [
    dict(name="CC-CEDICT", link="https://www.mdbg.net/chinese/dictionary?page=cc-cedict", licence=SA[0], licenceLink=SA[1], credit="CC-CEDICT, published by MDBG",
         path="cedict/cedict_1_0_ts_utf-8_mdbg.txt", load="https://www.mdbg.net/chinese/export/cedict/cedict_1_0_ts_utf-8_mdbg.txt.gz",
         changed="entries read the same are one, measure words have a field of their own, everyday words have new meanings, places by how common a word is"),
    dict(name="FrequencyWords, Chinese", link="https://github.com/hermitdave/FrequencyWords", licence=SA[0], licenceLink=SA[1], credit="FrequencyWords by Hermit Dave, from OpenSubtitles",
         path="freq/hermitdave/zh_cn_full.txt", load="https://raw.githubusercontent.com/hermitdave/FrequencyWords/master/content/2018/zh_cn/zh_cn_full.txt",
         changed="only the order of the words is used, with everyday words moved"),
    dict(name="jieba, dict.txt", link="https://github.com/fxsjy/jieba", licence="MIT", licenceLink="https://github.com/fxsjy/jieba/blob/master/LICENSE", credit="jieba, © 2013 Sun Junyi",
         path="freq/jieba/dict.txt", load="https://raw.githubusercontent.com/fxsjy/jieba/master/jieba/dict.txt", changed="its counts and kinds of words are used"),
    dict(name="Unihan, kHanyuPinlu and kMandarin", link="https://www.unicode.org/charts/unihan.html", licence="Unicode License v3", licenceLink="https://www.unicode.org/license.txt", credit="Unihan Database, © Unicode, Inc.",
         path="unihan/Unihan.zip", load="https://www.unicode.org/Public/UCD/latest/ucd/Unihan.zip", changed="only which reading of a character is the most usual"),
]
KINDS = {"n": "noun", "v": "verb", "a": "adjective", "d": "adverb", "r": "pronoun", "p": "preposition", "c": "conjunction", "m": "number", "q": "measure word", "t": "time word", "y": "particle", "u": "particle", "i": "phrase", "l": "phrase", "f": "noun", "s": "noun", "b": "adjective", "z": "adjective"}
RUDE = re.compile(r"vulgar|prostitut|\bpenis|vagina|sexual (?:intercourse|organ)|to have sex|porn|\brape|\bslut|\bwhore|\bfuck|\bshit|\bcunt|\bdick\b|masturbat|ejaculat|orgasm|brothel|\bsemen\b|genital|erotic|\bincest|obscene|\bcock\b \(|oral sex|anal sex|\bbitch", re.I)
LAST = re.compile(r"^\((?:literary|old|archaic|dialect|classical|obsolete|bird species|historical|Buddhism|Tw|Cantonese|Taiwanese|loanword|Internet slang|slang|vulgar)|^surname |^variant of |^old variant|^abbr\. for|^used in |^Japanese variant|^\(used in|^\(coll\.\) \(Taiwan")


def usual_readings(path):
    """{character: {reading: count}}, {character: the reading Unicode gives first}"""
    out, main_ = {}, {}
    with zipfile.ZipFile(path) as z:
        for line in z.read("Unihan_Readings.txt").decode().splitlines():
            p = line.split("\t")
            if len(p) == 3 and p[1] == "kHanyuPinlu":
                out[chr(int(p[0][2:], 16))] = {r: int(n) for r, n in re.findall(r"(\S+?)\((\d+)\)", p[2])}
            elif len(p) == 3 and p[1] == "kMandarin":
                main_[chr(int(p[0][2:], 16))] = p[2].split()[0]
    return out, main_


def readable(gloss):
    """Other words in a meaning stand as 个人 (gè rén) instead of 個人|个人[ge4 ren2]."""
    gloss = re.sub(r"[^\s|\[\]()/,;\"]+\|([^\s|\[\]()/,;\"]+)", r"\1", gloss)
    gloss = re.sub(r"\[([A-Za-z:0-9 ,·]+)\]", lambda m: " (" + pinyin.marked(m[1]) + ")", gloss)
    gloss = re.sub(r"\bsb\b", "someone", re.sub(r"\bsth\b", "something", gloss))
    return re.sub(r"\((?:bound form|coll\.)\) ?", "", gloss).strip()


def meanings(raw):
    """(meanings, measure word, the word it's only a variant of)"""
    out, last, measure, same = [], [], "", None
    for g in raw.split("/"):
        # a measure word may stand by itself or behind the meaning it goes with
        c = re.search(r" ?\(CL:([^()]*)\)", g)
        if c:
            m = re.match(r"(?:[^|\[,]+\|)?([^|\[,]+)", c[1])
            measure = measure or (m[1] if m else "")
            g = g[:c.start()] + g[c.end():]
        g = g.strip()
        if not g:
            continue
        if g.startswith("CL:"):
            m = re.match(r"(?:[^|\[,]+\|)?([^|\[,]+)\[", g[3:])
            measure = measure or (m[1] if m else "")
            continue
        if re.match(r"(?:also |Taiwan |Tw |old )?pr\. \[|also (?:written|pr\.)", g):
            continue
        g = re.sub(r" ?\((?:also|Taiwan|Tw|Beijing|old|coll\.) (?:also )?pr\. [^)]*\)", "", g)
        v = re.match(r"(?:(?:old |unofficial |erhua |Japanese |archaic |nonstandard )?variant of|erhua form of|see|same as|equivalent to) (?:[^\s|\[]+\|)?([^\s|\[]+)\[([^\]]+)\]$", g)
        if v and not same:
            same = (v[1], v[2])
            continue
        for x in pack.outside(g, ";") if not g.startswith("(") or ")" in g else [g]:
            x = readable(x)
            if x:
                (last if LAST.match(g) else out).append(x)
    return out + last, measure, same


def main():
    a = argparse.ArgumentParser()
    a.add_argument("raw")
    a.add_argument("out")
    a.add_argument("--show", type=int, default=0, help="prints the first words, and those whose reading was a guess")
    a = a.parse_args()
    here = os.path.dirname(os.path.abspath(__file__))
    at = [os.path.join(a.raw, s["path"]) for s in SOURCES]

    # the dictionary, by writing and reading
    found, version = collections.OrderedDict(), ""
    for line in open(at[0], encoding="utf8"):
        if line.startswith("#! date="):
            version = line[8:18]
        m = re.match(r"(\S+) (\S+) \[([^\]]*)\] /(.*)/\s*$", line)
        if not m:
            continue
        old, new, numbers, raw = m.groups()
        mean, measure, same = meanings(raw)
        # a neutral tone or a capital makes no other word of it
        e = found.setdefault((new, numbers.lower()), dict(text=new, numbers=numbers, meanings=[], old=[], measure="", same=None, isName=True, variant=[]))
        only = not mean and same is not None
        if not numbers[:1].isupper():
            if e["isName"]:
                e["numbers"] = numbers
                # a surname comes after what the word means
                e["meanings"] = mean + e["meanings"]
                mean = []
            e["isName"] = False
        e["meanings"] = sorted(e["meanings"] + [x for x in mean if x not in e["meanings"]], key=lambda x: bool(LAST.match(x)))
        e["measure"] = e["measure"] or measure
        e["same"] = e["same"] or same
        if old != new:
            (e["variant"] if only else e["old"]).append(old)
    by = collections.defaultdict(list)
    for (w, _), e in found.items():
        by[w].append(e)

    # a variant means what the word means it's one of; 得[de2] stands for any reading there is
    def target(e, depth=0):
        w, numbers = e["same"]
        all_ = [x for x in by.get(w, []) if x is not e]
        t = next((x for x in all_ if x["numbers"].lower() == numbers.lower()), all_[0] if all_ else None)
        return target(t, depth + 1) if t and not t["meanings"] and t["same"] and depth < 4 else t
    for e in found.values():
        if e["same"] and not e["meanings"]:
            t = target(e)
            e["meanings"] = list(t["meanings"]) if t else [f"see {e['same'][0]}"]
            e["measure"] = e["measure"] or (t["measure"] if t else "")

    everyday, later, never = read_everyday(os.path.join(here, "zh_everyday.txt"))
    (usual, first), wrong, mine = usual_readings(at[3]), [], {}
    for (w, r), v in everyday.items():
        hits = [e for e in by.get(w, []) if r is None or pinyin.marked(e["numbers"]).lower() == r.lower()]
        if r is None and len(hits) > 1:
            real = [e for e in hits if not e["isName"] and not all(LAST.match(m) for m in e["meanings"])]
            hits = real if len(real) == 1 else hits
        if len(hits) != 1:
            wrong.append(f"{w}[{r}]: " + (", ".join(pinyin.marked(e["numbers"]) for e in by.get(w, [])) or "not in the dictionary"))
            continue
        mine[id(hits[0])] = v
    if wrong:
        sys.exit("zh_everyday.txt, readings to settle:\n" + "\n".join(wrong))

    # counts: how often a writing is used, films first
    film, press, kind = {}, {}, {}
    for line in open(at[1], encoding="utf8"):
        w, n = line.rsplit(" ", 1)
        if w in by:
            film[w] = int(n)
    for line in open(at[2], encoding="utf8"):
        w, n, k = line.split()
        if w in by:
            press[w], kind[w] = int(n), k
    # 碞 and 扂 thousands of times: broken text in the subtitles, not characters anybody uses
    for w in film:
        if len(w) == 1 and press.get(w, 0) < 25 and film[w] > 200 and not any(k[0] == w for k in everyday):
            film[w] = 0
    f, p = sum(film.values()), sum(press.values())
    share = {w: 0.86 * film.get(w, 0) / f + 0.14 * press.get(w, 0) / p for w in by}
    seen = {w: 0.6 * film.get(w, 0) / f + 0.4 * press.get(w, 0) / p for w in by}

    # the readings of one writing, the usual one first
    guessed = []
    for w, all_ in by.items():
        heard = usual.get(w, {})
        if not any(id(e) in mine for e in all_) and len(all_) > 1 and share[w] > 2e-6:
            guessed.append((share[w], w, all_))
        def order(e):
            m, r = mine.get(id(e)), pinyin.marked(e["numbers"])
            # 谜 is mí and 冯 is Féng, whatever the dictionary begins with
            isFirst = r.lower() == first.get(w)
            return (-(m[4] or 0.5) if m else 0, e["isName"] and not isFirst, -heard.get(r.lower(), 0), not isFirst, all(LAST.match(x) for x in e["meanings"]) , "5" not in e["numbers"] and len(w) > 1, bool(e["same"]))
        all_.sort(key=order)
        for i, e in enumerate(all_):
            m = mine.get(id(e))
            e["share"] = share[w] * ((m[4] or 1) if m else 1 if i == 0 else 0)
            e["sense"] = "" if i == 0 else pinyin.marked(e["numbers"])

    # places
    def isOffered(e):
        return e["share"] > 0 and e["text"] not in never and not any(RUDE.search(m) for m in e["meanings"]) and not (e["isName"] and id(e) not in mine) and re.search("[\u3400-\u9fff]", e["text"])
    # 大桥 is a bridge, but the dictionary only has somebody called that: it's cut into 大 and 桥 instead
    seen["大桥"] = seen["美的"] = 0
    order = sorted((e for e in found.values() if isOffered(e)), key=lambda e: (-e["share"], e["text"]))
    place = {id(e): i + 1.0 for i, e in enumerate(order)}
    before = 0
    for limit in sorted({v[0] for v in mine.values() if v[0]}):
        here_ = [e for e in order if id(e) in mine and mine[id(e)][0] == limit]
        for k, e in enumerate(here_):
            place[id(e)] = min(place[id(e)], before + (limit - before) * (k + 1) / len(here_))
        before = limit
    for e in order:
        if e["text"] in later and not (id(e) in mine and mine[id(e)][0]):
            place[id(e)] = max(place[id(e)], later[e["text"]] + place[id(e)] / 1e5)
    order.sort(key=lambda e: (place[id(e)], e["text"]))
    rest = sorted((e for e in found.values() if id(e) not in place), key=lambda e: (-share[e["text"]], len(e["text"]), e["text"], e["numbers"]))

    rows = []
    for e in order + rest:
        w, m = e["text"], mine.get(id(e))
        means = [x for x in e["meanings"] if len(x) < 200]
        k = m[2] if m else "name" if e["isName"] else KINDS.get(kind.get(w, "")[:1], "") if kind.get(w, "") not in ("nr", "ns", "nt", "nz") else ""
        if m:
            # ours first, the dictionary's after that
            had = {" ".join(pack.tokens(x)) for x in m[1]}
            means = m[1] + [x for x in means if " ".join(pack.tokens(x)) not in had and not x.startswith("(modal particle")]
        elif means and k in ("noun", "verb", "adjective") and (k == "verb") != means[0].startswith("to "):
            k = ""   # the two don't agree, so nothing is said
        read = pinyin.marked(e["numbers"])
        e["row"] = dict(text=w, reading=read.lower() if m and m[2] in ("time word", "number") else read, meanings=means[:8] or e["meanings"][:1], also=list(dict.fromkeys(e["old"] + e["variant"]))[:6], kind=k,
                        **{"with": m[3] if m and m[3] else e["measure"]}, sense=e["sense"])
        rows.append(e["row"])
    number = {id(e): i for i, e in enumerate(order + rest)}

    # every writing, with the entries it leads to and how much it costs to see that word in a text
    table = collections.defaultdict(list)
    for w, all_ in by.items():
        table[pack.fold(w)] += [number[id(e)] for e in all_]
    for e in order + rest:
        for o in e["row"]["also"]:
            if number[id(e)] not in table[pack.fold(o)]:
                table[pack.fold(o)].append(number[id(e)])
    # 於 is 于 first and only then a surname, but 后 stays what it means in simplified writing
    for k, all_ in table.items():
        most = max((seen.get(rows[i]["text"], 0) for i in all_), default=0)
        if most > 3 * seen.get(k, 0) and any(rows[i]["text"] == k for i in all_):
            all_.sort(key=lambda i: seen.get(rows[i]["text"], 0) * 3 < most)
    # writings the dictionary leaves out
    for new, old in {"甚麼": "什么", "甚么": "什么", "爲什麼": "为什么", "爲": "为", "喫": "吃", "裏": "里", "妳": "你", "祂": "他", "牠": "它"}.items():
        if new not in table or new in ("甚么", "妳", "牠", "祂", "爲", "裏"):
            table[new] = list(dict.fromkeys([number[id(e)] for e in by[old]] + table.get(new, [])))
    keys, sections = pack.keyed(table)
    def cost(k):
        s = max((seen.get(rows[i]["text"], 0) for i in table[k]), default=0)
        return min(255, max(1, round(-math.log(max(s, 3e-9)) * 10)))
    sections["keyCost"] = bytes(cost(k) for k in keys)
    sections["entryAt"], sections["entries"] = pack.blob([pack.entry(r) for r in rows])
    sections |= pack.by_meaning(rows)

    texts = {"CC BY-SA 4.0": open(os.path.join(a.raw, "licences/by-sa-4.0.txt"), encoding="utf8").read(), "MIT": open(os.path.join(a.raw, "freq/jieba/LICENSE"), encoding="utf8").read(),
             "Unicode License v3": open(os.path.join(a.raw, "unihan/license.txt"), encoding="utf8").read()}
    sources = [dict({k: v for k, v in s.items() if k != "path"}, sha256=pack.sha(p)) for s, p in zip(SOURCES, at)]
    head = dict(part="words", language="zh-Hans", version=version, licence="CC BY-SA 4.0", sources=sources, licences=texts, by="Changed for Flash-MoE by tools/language/words_zh.py. This file as a whole is under CC BY-SA 4.0.",
                counts=dict(entries=len(rows), ranked=len(order), keys=len(keys), longest=max(map(len, keys))))
    pack.note(a.out, "zh-Hans", pack.write(os.path.join(a.out, "zh-words.bin"), head, sections), sources)
    print(head["counts"])
    if a.show:
        ours = {(e["text"], e["row"]["reading"]) for e in found.values() if id(e) in mine}
        for i, r in enumerate(rows[:a.show]):
            print("*" if (r["text"], r["reading"]) in ours else "", i + 1, r["text"], r["reading"], "|", "; ".join(r["meanings"][:2]), "|", r["kind"], r["with"])
        print("--- readings nobody settled")
        for s, w, all_ in sorted(guessed, key=lambda g: -g[0])[:400]:
            print(w, " / ".join(f"{pinyin.marked(e['numbers'])} {'; '.join(e['meanings'][:2])[:50]}" for e in all_))


main()
