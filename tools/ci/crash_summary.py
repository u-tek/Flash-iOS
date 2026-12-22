"""Prints why a process crashed and the top of its crashed thread: crash_summary.py <report.ips>"""
import json, sys

head, _, body = open(sys.argv[1]).read().partition("\n")
try:
    r = json.loads(body)
except ValueError:
    print(body[:1500])
    sys.exit()
print(" ", r.get("procName"), r.get("exception"), r.get("termination"))
print(" ", str(r.get("asi", ""))[:600])
images = r.get("usedImages", [])
for t in r.get("threads", []):
    if t.get("triggered"):
        for f in t.get("frames", [])[:30]:
            i = f.get("imageIndex", -1)
            name = images[i].get("name", "?") if 0 <= i < len(images) else "?"
            print("   ", name, f.get("symbol", hex(f.get("imageOffset", 0))))
