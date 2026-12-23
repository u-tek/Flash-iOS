#!/usr/bin/env python3
"""Why `xcodebuild -exportArchive` failed, from its log and Apple's answers in the distribution
logs it names. The repo's logs are public: only request paths, status codes and error texts are
printed, with e-mails, device ids and team names taken out.
"""
import glob
import os
import re
import sys


def clean(s: str) -> str:
    s = re.sub(r"\S+@\S+", "(e-mail)", s)
    s = re.sub(r"\b[0-9A-Fa-f]{8}-?[0-9A-Fa-f]{16}\b|\b[0-9a-f]{40}\b", "(id)", s)
    s = re.sub(r"(?i)(team|person|name)( is|:)? [\"“'‘][^\"”'’]*[\"”'’]", r"\1 (hidden)", s)
    team = os.environ.get("TEAM_ID", "")
    return s.replace(team, "TEAM") if team else s


def main():
    text = open(sys.argv[1], errors="replace").read()
    for m in re.findall(r"^error: .*(?:\n[ \t]+\S.*)*", text, re.M):
        print("  " + clean(re.sub(r"\s*\n\s*", " | ", m))[:400])
    seen = []
    for folder in sorted(set(re.findall(r'/[^\s"]*\.xcdistributionlogs', text))):
        for f in sorted(glob.glob(folder + "/*.log")):
            for line in open(f, errors="replace"):
                if '"related"' in line or '"self"' in line:
                    continue
                out = None
                if m := re.search(r"\b(GET|POST|PATCH|DELETE|PUT)\b\s+https?://[^/\s]+(/[^\s?\"]*)", line):
                    out = f"{m[1]} {m[2]}"
                elif m := re.search(r"(?i)(?:status code|statusCode|http status|HTTP/[\d.]+)\D{0,4}(\d{3})\b", line):
                    out = f"status {m[1]}"
                elif m := re.search(r'"(status|code|title|detail|resultCode|resultString|userString|httpCode)"\s*:\s*(".*"|\d+)', line):
                    out = f"{m[1]}: {m[2]}"
                elif re.search(r"(?i)\b(error domain|not (?:allowed|permitted|authori[sz]ed)|forbidden|unauthori[sz]ed|denied)\b", line):
                    out = line.strip()
                if out and (not seen or seen[-1] != out):
                    seen.append(out)
    # the end is where it went wrong
    for s in seen[-60:]:
        print("    " + clean(s)[:300])


if __name__ == "__main__":
    main()
