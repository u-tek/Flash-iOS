"""Checks every Survival Kit pick against the live Kiwix catalog: the book exists,
in the flavour the app asks for, and its download link answers."""
import re, sys, urllib.request, urllib.parse, xml.etree.ElementTree as ET

import os
NS0 = {"a": "http://www.w3.org/2005/Atom"}
for word in filter(None, os.environ.get("SEARCH", "").split(",")):   # manual runs: look books up by word
    q = "https://library.kiwix.org/catalog/v2/entries?" + urllib.parse.urlencode({"q": word.strip(), "count": 30, "lang": "eng"})
    for e in ET.fromstring(urllib.request.urlopen(q, timeout=30).read()).findall("a:entry", NS0):
        print(f"FOUND [{word}] name={e.findtext('a:name', '', NS0)} flavour={e.findtext('a:flavour', '', NS0)} "
              f"title={e.findtext('a:title', '', NS0)} | {e.findtext('a:summary', '', NS0)[:90]}")
src = open(sys.argv[1]).read()
items = re.findall(r'\.init\(name: "([^"]+)"(?:, flavour: "([^"]*)")?, label: "([^"]+)"', src)
NS = {"a": "http://www.w3.org/2005/Atom"}
bad = 0
for name, flavour, label in items:
    url = "https://library.kiwix.org/catalog/v2/entries?" + urllib.parse.urlencode({"name": name, "count": 50})
    feed = ET.fromstring(urllib.request.urlopen(url, timeout=30).read())
    books = []
    for e in feed.findall("a:entry", NS):
        fl = (e.findtext("a:flavour", "", NS) or "").strip()
        z = next((l for l in e.findall("a:link", NS)
                  if l.get("rel") == "http://opds-spec.org/acquisition/open-access"), None)   # what the app reads
        link = z.get("href") if z is not None else ""
        books.append((fl, link, int((z.get("length") if z is not None else 0) or 0), e.findtext("a:updated", "", NS)))
    # the app's rule (SurvivalKit.lookup): this flavour, newest first
    match = sorted([b for b in books if not flavour or b[0] == flavour or f"_{flavour}_" in b[1].rsplit("/", 1)[-1]],
                   key=lambda b: b[3], reverse=True)
    if not match:
        bad += 1
        print(f"MISSING  {label}: name={name} flavour={flavour or '-'}; catalog has flavours {sorted({b[0] for b in books})}")
        word = name.split("_")[0].split(".")[0]
        q = "https://library.kiwix.org/catalog/v2/entries?" + urllib.parse.urlencode({"q": word, "count": 20})
        for e in ET.fromstring(urllib.request.urlopen(q, timeout=30).read()).findall("a:entry", NS):
            print(f"         did you mean: name={e.findtext('a:name', '', NS)} flavour={e.findtext('a:flavour', '', NS)} title={e.findtext('a:title', '', NS)}")
        continue
    fl, link, size, _ = match[0]
    zim = link[:-6] if link.endswith(".meta4") else link
    code = None
    for attempt in range(3):   # the mirror redirector refuses now and then; a ranged GET is what downloads do
        try:
            req = urllib.request.Request(zim, headers={"Range": "bytes=0-1023", "User-Agent": "survival-kit-check"})
            code = urllib.request.urlopen(req, timeout=30).status
            code = 200 if code in (200, 206) else code
            break
        except Exception as ex:
            code = str(ex)
    ok = code == 200
    bad += 0 if ok else 1
    print(f"{'OK      ' if ok else 'BADLINK '} {label}: {zim} ({size/1e9:.2f} GB, flavour {fl or '-'}) -> {code}")
print(f"{len(items)} picks, {bad} problems")
sys.exit(1 if bad else 0)
