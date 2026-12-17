"""Checks every Survival Kit pick against the live Kiwix catalog: the book exists,
in the flavour the app asks for, and its download link answers."""
import re, sys, urllib.request, urllib.parse, xml.etree.ElementTree as ET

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
        continue
    fl, link, size, _ = match[0]
    zim = link[:-6] if link.endswith(".meta4") else link
    try:
        req = urllib.request.Request(zim, method="HEAD")
        code = urllib.request.urlopen(req, timeout=30).status
    except Exception as ex:
        code = str(ex)
    ok = code == 200
    bad += 0 if ok else 1
    print(f"{'OK      ' if ok else 'BADLINK '} {label}: {zim} ({size/1e9:.2f} GB, flavour {fl or '-'}) -> {code}")
print(f"{len(items)} picks, {bad} problems")
sys.exit(1 if bad else 0)
