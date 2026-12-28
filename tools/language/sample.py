#!/usr/bin/env python3
"""A tiny words, parts and sentences file for HubKit's tests, in the form the real ones have: WordsSample.swift.
Its words and meanings are written here by hand.

    python3 -I sample.py > ../../FlashMoE-iOS/HubKit/Tests/HubKitTests/WordsSample.swift
"""
import base64
import math
import os
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import wordpack as pack

ZH = """的|de|of; 's|particle
我|wǒ|I; me|pronoun
你|nǐ|you|pronoun
他|tā|he; him|pronoun
她|tā|she; her|pronoun
是|shì|to be|verb
不|bù|not|adverb
了|le|(done)|particle
一|yī|one|number
在|zài|to be at; in|verb
人|rén|person|noun||个
这|zhè|this|pronoun
个|gè|(measure word)|measure word
很|hěn|very|adverb
好|hǎo|good|adjective
好|hào|to like|verb
三|sān|three|number
有|yǒu|to have|verb
去|qù|to go|verb
看|kàn|to look; to see; to read|verb
都|dōu|all; both|adverb
都|dū|capital|noun
来|lái|to come|verb
长|cháng|long|adjective|長
长|zhǎng|to grow|verb|長
还|hái|still|adverb|還
还|huán|to give back|verb|還
书|shū|book|noun|書|本
行|xíng|OK; to go|verb
行|háng|row; line|noun
和|hé|and; with|conjunction
等|děng|to wait|verb
想|xiǎng|to want; to think|verb
买|mǎi|to buy|verb|買
研究|yán jiū|to study; research|verb
研究生|yán jiū shēng|graduate student|noun
生命|shēng mìng|life|noun
起源|qǐ yuán|origin|noun
结婚|jié hūn|to marry|verb|結婚
尚未|shàng wèi|not yet|adverb
和尚|hé shang|monk|noun
高兴|gāo xìng|happy; glad|adjective|高興
愉快|yú kuài|happy; pleasant|adjective
学生|xué sheng|student|noun|學生
老师|lǎo shī|teacher|noun|老師
中文|Zhōng wén|Chinese|noun
银行|yín háng|bank|noun|銀行
大|dà|big|adjective
小|xiǎo|small|adjective
猫|māo|cat|noun|貓|只
狗|gǒu|dog|noun||只
喝|hē|to drink|verb
茶|chá|tea|noun
水|shuǐ|water|noun
咖啡|kā fēi|coffee|noun
女|nǚ|woman; female|adjective
氛围|fēn wéi|atmosphere|noun|氛圍"""
ES = """ser||to be (what something is)|verb
hablar||to speak; to talk|verb
el||the|article
gato||cat|noun
casa||house; home|noun
comer||to eat|verb
en||in; on|preposition
pan||bread|noun"""
FORMS = {"hablo": ("hablar", "I, present"), "habla": ("hablar", "he or she, present"), "gatos": ("gato", "plural"), "es": ("ser", "he or she, present"), "como": ("comer", "I, present"), "la": ("el", "feminine")}
SENTENCES = [("他有一只大猫。", "He has a big cat.", "1", "anna", "2", "bert"), ("我想买一本书。", "I want to buy a book.", "3", "anna", "4", "bert"), ("孩子长大了。", "The child has grown up.", "5", "cai", "6", "bert")]


def words(rows, language, forms):
    entries, table, how = [], {}, {}
    for r in rows.split("\n"):
        p = (r.split("|") + ["", ""])[:6]
        i = len(entries)
        first = p[0] not in [e["text"] for e in entries]
        entries.append(dict(text=p[0], reading=p[1], meanings=[m.strip() for m in p[2].split(";")], kind=p[3], also=[p[4]] if p[4] else [], sense="" if first else p[1], **{"with": p[5]}))
        for k in [p[0]] + entries[-1]["also"]:
            table.setdefault(pack.fold(k), []).append(i)
    for f, (w, t) in forms.items():
        i = next(i for i, e in enumerate(entries) if e["text"] == w)
        table.setdefault(f, []).append(i)
        how[f] = t
    keys, s = pack.keyed(table)
    s["keyCost"] = bytes(round(10 * (3 + math.log(table[k][0] + 5)) + (0 if len(k) > 1 else 6)) for k in keys)
    if forms:
        kinds = sorted(set(how.values()))
        s["keyForm"] = bytes(x for k in keys for x in (kinds.index(how[k]) + 1 if k in how else 0, 0))
        s["formAt"], s["forms"] = pack.blob([k.encode() for k in kinds])
    s["entryAt"], s["entries"] = pack.blob([pack.entry(e) for e in entries])
    s |= pack.by_meaning(entries)
    return dict(part="words", language=language, version="1", licence="ours", sources=[], licences={}, by="", counts=dict(entries=len(entries), ranked=len(entries), keys=len(keys), longest=max(map(len, keys)))), s


def parts():
    rows = [("好", "⿰女子", "女", "ideographic", "A woman with a child", "", "", "", "good"), ("妈", "⿰女马", "女", "pictophonetic", "", "女", "马", "", "mother"), ("女", "", "女", "pictographic", "A woman", "", "", "好妈", "woman")]
    keys, s = pack.keyed({r[0]: [i] for i, r in enumerate(rows)})
    s["entryAt"], s["entries"] = pack.blob([b"".join(pack.field(x) for x in r) for r in rows])
    return dict(part="parts", language="zh", version="1", licence="ours", sources=[], licences={}, by="", counts=dict(entries=len(rows))), s


def sentences():
    keys = sorted({c for r in SENTENCES for c in r[0] if c != "。"}, key=lambda c: c.encode())
    s = {}
    s["keyAt"], s["keys"] = pack.blob([k.encode() for k in keys])
    posts = []
    for k in keys:
        last, out = 0, b""
        for i, r in enumerate(SENTENCES):
            if k in r[0]:
                out += pack.varint(i - last)
                last = i
        posts.append(out)
    s["inAt"], s["in"] = pack.blob(posts)
    s["entryAt"], s["entries"] = pack.blob([b"".join(pack.field(x) for x in r) for r in SENTENCES])
    return dict(part="sentences", language="zh", version="1", licence="ours", sources=[], licences={}, by="", counts=dict(entries=len(SENTENCES))), s


print("// Made by tools/language/sample.py: small files in the form the real ones have, with words written by hand.\nimport Foundation\n\nenum WordsSample {")
for name, (head, s) in dict(zh=words(ZH, "zh", {}), es=words(ES, "es", FORMS), parts=parts(), sentences=sentences()).items():
    with tempfile.TemporaryDirectory() as d:
        pack.write(os.path.join(d, "x"), head, s)
        b = base64.b64encode(open(os.path.join(d, "x"), "rb").read()).decode()
    print(f'    static let {name} = Data(base64Encoded: "{b}")!')
print("}")
