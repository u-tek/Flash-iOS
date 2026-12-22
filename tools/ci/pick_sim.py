#!/usr/bin/env python3
"""Pick a simulator runtime and device type for the screenshot workflow.

  pick_sim.py phone   -> "<runtime-id> <devicetype-id>"  newest iPhone Pro (not Max)
  pick_sim.py wide    -> same for the unfolded layout: an iPhone Duo if Xcode has one,
                         else an iPad mini, else any iPad
  pick_sim.py pad     -> an iPad mini, else any iPad (stands in for the Duo unfolded)
  pick_sim.py list    -> every runtime and the devices it runs (for the log)

Reads `xcrun simctl list -j runtimes devicetypes` on stdin. Some runtimes run only one
device (e.g. "iOS-27-2-iPhone19-4"), so the pair is chosen from what each runtime supports.
Prints nothing when no pair fits.
"""
import json
import re
import sys

role = sys.argv[1] if len(sys.argv) > 1 else "phone"
data = json.load(sys.stdin)
runtimes = [r for r in data.get("runtimes", []) if r.get("platform") == "iOS" and r.get("isAvailable")]


def version(r):
    return tuple(int(x) for x in re.findall(r"\d+", r.get("version", "0")))


def number(name):
    m = re.search(r"(\d+)", name)
    return int(m.group(1)) if m else 0


runtimes.sort(key=version, reverse=True)

if role == "list":
    for r in runtimes:
        names = [d["name"] for d in r.get("supportedDeviceTypes", [])]
        print(f"{r['identifier']}: {', '.join(names)}")
    sys.exit(0)


def rank(d):
    """Lower is better; None = not for this role."""
    n = d["name"]
    if role == "phone":
        if n.startswith("iPhone") and "Pro" in n and "Max" not in n:
            return (0, -number(n))
        return None
    # wide, pad
    if "Duo" in n and role == "wide":
        return (0, 0)
    if n.startswith("iPad mini"):
        return (1, -number(n))
    if n.startswith("iPad"):
        return (2, -number(n))
    return None


best = None
for r in runtimes:
    for d in r.get("supportedDeviceTypes", []):
        k = rank(d)
        if k is None:
            continue
        key = (k, tuple(-v for v in version(r)))
        if best is None or key < best[0]:
            best = (key, r["identifier"], d["identifier"])

if best:
    print(best[1], best[2])
