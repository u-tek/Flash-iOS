"""Pinyin as the dictionary writes it (lu:4 xing2) made into pinyin as people read it (lǜ xíng)."""
import re

MARKS = {"a": "āáǎà", "e": "ēéěè", "i": "īíǐì", "o": "ōóǒò", "u": "ūúǔù", "ü": "ǖǘǚǜ"}


def syllable(s):
    m = re.fullmatch(r"([A-Za-zü:]+)([1-5])", s)
    if not m:
        return s
    letters, tone = m[1].replace("u:", "ü").replace("U:", "Ü"), int(m[2])
    if tone == 5:
        return letters
    low = letters.lower()
    # a and e take it, in ou the o does, otherwise the last vowel
    at = next((low.index(v) for v in "ae" if v in low), low.find("ou"))
    if at < 0:
        at = max((low.rfind(v) for v in "iouü"), default=-1)
    if at < 0:
        return {"m": {1: "m̄", 2: "ḿ", 3: "m̌", 4: "m̀"}, "n": {2: "ń", 3: "ň", 4: "ǹ"}, "ng": {2: "ńg", 3: "ňg", 4: "ǹg"}, "hm": {5: "hm"}, "hng": {5: "hng"}}.get(low, {}).get(tone, letters)
    v = MARKS[low[at]][tone - 1]
    return letters[:at] + (v.upper() if letters[at].isupper() else v) + letters[at + 1:]


def marked(numbers):
    """"na3 r5" is nǎr: the r belongs to the syllable before it."""
    out = []
    for s in numbers.split():
        if s in ("r5", "R5") and out:
            out[-1] += "r"
        elif s not in "·,-" and s != "xx5":
            out.append(syllable(s))
    return " ".join(out)
