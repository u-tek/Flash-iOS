#!/usr/bin/env python3
"""
App Store Connect API helper for CI (no Mac, no Xcode GUI).

Auth: an App Store Connect *Team* API key with the Admin role, passed through
environment variables (GitHub Actions secrets):
  ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 (contents of AuthKey_XXXX.p8, raw or base64)

Workflow logs of a public repo are public: this script never prints e-mail
addresses, device UDIDs or key material — only counts, ids and states.

Subcommands:
  preflight      --bundle-id ID                 check key, bundle id, capabilities, app record
  identify       --base ID --env-file FILE      find the team and the app's bundle id
  ensure-bundle  --bundle-id ID --name NAME     register the bundle id + memory capabilities
  register-device --udid-env VAR --name NAME    register a device for ad hoc builds
  testflight     --bundle-id ID --build N       wait for processing, give internal testers access
"""

import argparse
import base64
import json
import os
import pathlib
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

import jwt  # PyJWT (with cryptography)

API = "https://api.appstoreconnect.apple.com"

# Capability type names are not all documented; we try these and report what happens.
MEMORY_CAPABILITIES = [
    "INCREASED_MEMORY_LIMIT",
    "EXTENDED_VIRTUAL_ADDRESSING",
]


def die(msg: str, code: int = 1):
    print(f"::error::{msg}")
    sys.exit(code)


def load_key() -> tuple[str, str, str]:
    kid = os.environ.get("ASC_KEY_ID", "").strip()
    iss = os.environ.get("ASC_ISSUER_ID", "").strip()
    raw = os.environ.get("ASC_KEY_P8", "").strip()
    missing = [n for n, v in (("ASC_KEY_ID", kid), ("ASC_ISSUER_ID", iss), ("ASC_KEY_P8", raw)) if not v]
    if missing:
        die("Missing GitHub secrets: " + ", ".join(missing))
    if "BEGIN PRIVATE KEY" not in raw:
        try:
            raw = base64.b64decode(raw).decode()
        except Exception:
            die("ASC_KEY_P8 is neither a PEM key nor base64 of one")
    return kid, iss, raw


class ASC:
    def __init__(self):
        self.kid, self.iss, self.key = load_key()
        self._token = None
        self._token_exp = 0

    def token(self) -> str:
        now = int(time.time())
        if not self._token or now > self._token_exp - 60:
            exp = now + 15 * 60
            self._token = jwt.encode(
                {"iss": self.iss, "iat": now, "exp": exp, "aud": "appstoreconnect-v1"},
                self.key, algorithm="ES256", headers={"kid": self.kid, "typ": "JWT"})
            self._token_exp = exp
        return self._token

    def call(self, method: str, path: str, params=None, body=None, ok=(200, 201, 204)):
        url = API + path
        if params:
            url += "?" + urllib.parse.urlencode(params)
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(url, data=data, method=method)
        req.add_header("Authorization", "Bearer " + self.token())
        if data is not None:
            req.add_header("Content-Type", "application/json")
        for attempt in range(4):
            try:
                with urllib.request.urlopen(req, timeout=60) as r:
                    status, text = r.status, r.read().decode()
                break
            except urllib.error.HTTPError as e:
                status, text = e.code, e.read().decode()
                if status in (429, 500, 502, 503, 504) and attempt < 3:
                    time.sleep(5 * (attempt + 1))
                    continue
                break
            except (urllib.error.URLError, TimeoutError, OSError) as e:
                if attempt == 3:
                    raise RuntimeError(f"{method} {path} -> network error: {e}")
                time.sleep(5 * (attempt + 1))
        payload = json.loads(text) if text.strip() else {}
        if status not in ok:
            errs = payload.get("errors", [])
            detail = "; ".join(f"{e.get('status')} {e.get('code')}: {e.get('detail') or e.get('title')}" for e in errs) or text[:300]
            detail = re.sub(r"\S+@\S+", "(e-mail)", detail)   # the logs are public
            raise RuntimeError(f"{method} {path} -> HTTP {status}: {detail}")
        return payload

    def get_all(self, path, params=None):
        out, params = [], dict(params or {})
        try:
            payload = self.call("GET", path, {"limit": 200, **params})
        except RuntimeError as e:
            if "'limit'" not in str(e):
                raise
            payload = self.call("GET", path, params)   # some lists don't take a page size
        out += payload.get("data", [])
        nxt = payload.get("links", {}).get("next")
        while nxt:
            req_path = nxt.replace(API, "")
            payload = self.call("GET", req_path)
            out += payload.get("data", [])
            nxt = payload.get("links", {}).get("next")
        return out

    # --- lookups ---
    def bundle_id(self, identifier):
        items = self.get_all("/v1/bundleIds", {"filter[identifier]": identifier})
        return next((b for b in items if b["attributes"]["identifier"] == identifier), None)

    def app(self, identifier):
        items = self.get_all("/v1/apps", {"filter[bundleId]": identifier})
        return next((a for a in items if a["attributes"]["bundleId"] == identifier), None)


def capabilities(asc: ASC, bid) -> list[str]:
    caps = asc.get_all(f"/v1/bundleIds/{bid['id']}/bundleIdCapabilities")
    return sorted(c["attributes"].get("capabilityType", "?") for c in caps)


def cmd_preflight(args):
    asc = ASC()
    try:
        asc.call("GET", "/v1/apps", {"limit": 1})
        print("API key: OK (authenticated)")
    except RuntimeError as e:
        die(f"API key rejected: {e}. Check ASC_KEY_ID / ASC_ISSUER_ID / ASC_KEY_P8 and that it is a Team key.")
    try:
        users = asc.get_all("/v1/users")
        print(f"Key can list users: yes ({len(users)} user(s)) — Admin role likely")
    except RuntimeError as e:
        print(f"::warning::Key cannot list users ({e}). Cloud signing needs an Admin-role key.")

    bid = asc.bundle_id(args.bundle_id)
    if bid:
        print(f"Bundle id {args.bundle_id}: registered")
        print("  capabilities: " + (", ".join(capabilities(asc, bid)) or "(none listed by the API)"))
    else:
        print(f"::warning::Bundle id {args.bundle_id} is not registered yet (export with -allowProvisioningUpdates or `ensure-bundle` registers it)")

    app = asc.app(args.bundle_id)
    if app:
        print("App record: found")
    else:
        print(f"::warning::No App Store Connect app record for {args.bundle_id}. "
              "Create it at appstoreconnect.apple.com → Apps → + → New App (the public API cannot).")
        if args.require_app:
            sys.exit(2)


def cmd_ensure_bundle(args):
    asc = ASC()
    bid = asc.bundle_id(args.bundle_id)
    if not bid:
        bid = asc.call("POST", "/v1/bundleIds", body={"data": {"type": "bundleIds", "attributes": {
            "identifier": args.bundle_id, "name": args.name, "platform": "IOS"}}})["data"]
        print(f"Registered bundle id {args.bundle_id}")
    else:
        print(f"Bundle id {args.bundle_id} already registered")
    have = set(capabilities(asc, bid))
    for cap in MEMORY_CAPABILITIES:
        if cap in have:
            print(f"  {cap}: already enabled")
            continue
        try:
            asc.call("POST", "/v1/bundleIdCapabilities", body={"data": {
                "type": "bundleIdCapabilities", "attributes": {"capabilityType": cap},
                "relationships": {"bundleId": {"data": {"type": "bundleIds", "id": bid["id"]}}}}})
            print(f"  {cap}: enabled via API")
        except RuntimeError as e:
            print(f"::warning::{cap}: API refused ({e}). Xcode's automatic signing or the developer portal must enable it.")
    print("  capabilities now: " + (", ".join(capabilities(asc, bid)) or "(none listed)"))


def cmd_identify(args):
    """The team id, and the bundle id the app already has on the phone: iloader installs it as
    BASE.TEAM, so a build with that id updates it in place and keeps its chats and models."""
    team = os.environ.get("TEAM_ID", "").strip()
    if not team:
        items = ASC().get_all("/v1/bundleIds")
        seeds = [b["attributes"].get("seedId") for b in items if b["attributes"].get("seedId")]
        # app ids made long ago can carry another prefix: take the one of this app, else the commonest
        mine = [b["attributes"]["seedId"] for b in items
                if b["attributes"].get("seedId") and b["attributes"]["identifier"].startswith(args.base)]
        pool = mine or seeds
        if not pool:
            die("The Apple team id isn't known yet: add it as the APPLE_TEAM_ID secret (developer.apple.com/account, Membership details)")
        team = max(set(pool), key=pool.count)
    print(f"::add-mask::{team}")
    bundle = args.bundle or f"{args.base}.{team}"
    with open(args.env_file, "a") as f:
        f.write(f"TEAM_ID={team}\nBUNDLE_ID={bundle}\n")
    print("Team and bundle id found")


def cmd_register_device(args):
    asc = ASC()
    udid = os.environ.get(args.udid_env, "").strip()
    if not udid:
        die(f"Secret {args.udid_env} is empty — add your iPhone's UDID as a GitHub secret for ad hoc builds")
    devices = asc.get_all("/v1/devices", {"filter[udid]": udid})
    if devices:
        d = devices[0]
        print(f"Device already registered (status {d['attributes'].get('status')})")
        return
    asc.call("POST", "/v1/devices", body={"data": {"type": "devices", "attributes": {
        "name": args.name, "udid": udid, "platform": "IOS"}}})
    print("Device registered")


def cmd_testflight(args):
    asc = ASC()
    app = asc.app(args.bundle_id)
    if not app:
        die(f"No app record for {args.bundle_id}")
    app_id = app["id"]

    # 1. Wait for the build to appear and finish processing.
    build = None
    deadline = time.time() + args.timeout
    state = None
    while time.time() < deadline:
        builds = asc.call("GET", "/v1/builds", {"filter[app]": app_id, "filter[version]": args.build,
                                                "limit": 5})["data"]
        if builds:
            build = builds[0]
            state = build["attributes"].get("processingState")
            if state == "VALID":
                break
            if state in ("FAILED", "INVALID"):
                die(f"Build {args.build} processing state {state}")
        print(f"waiting for build {args.build}: {state or 'not visible yet'}")
        time.sleep(30)
    if not build or state != "VALID":
        print(f"::warning::Build {args.build} not processed within {args.timeout}s (state {state}). "
              "It will still appear in TestFlight once processing finishes.")
        if not build:
            return
    print(f"Build {args.build}: {state}")

    # 2. Encryption declaration (Info.plist already says ITSAppUsesNonExemptEncryption = NO).
    try:
        asc.call("PATCH", f"/v1/builds/{build['id']}", body={"data": {
            "type": "builds", "id": build["id"], "attributes": {"usesNonExemptEncryption": False}}})
    except RuntimeError as e:
        print(f"(encryption flag: {e})")

    # TestFlight's "What to Test". A build without it still installs, so a failure is only noted.
    note = pathlib.Path(__file__).with_name("whats_new.txt")
    if note.exists():
        text = note.read_text().strip()[:4000]
        try:
            there = asc.call("GET", f"/v1/builds/{build['id']}/betaBuildLocalizations")["data"]
            for loc in there:
                asc.call("PATCH", f"/v1/betaBuildLocalizations/{loc['id']}", body={"data": {
                    "type": "betaBuildLocalizations", "id": loc["id"], "attributes": {"whatsNew": text}}})
            if not there:
                asc.call("POST", "/v1/betaBuildLocalizations", body={"data": {"type": "betaBuildLocalizations",
                    "attributes": {"locale": app["attributes"].get("primaryLocale") or "en-US", "whatsNew": text},
                    "relationships": {"build": {"data": {"type": "builds", "id": build["id"]}}}}})
            print("What to Test: written")
        except RuntimeError as e:
            print(f"::warning::What to Test not written ({e})")

    # 3. Internal group with access to all builds, containing the account's users.
    groups = asc.get_all(f"/v1/apps/{app_id}/betaGroups")
    group = next((g for g in groups if g["attributes"].get("isInternalGroup")), None)
    if not group:
        group = asc.call("POST", "/v1/betaGroups", body={"data": {"type": "betaGroups", "attributes": {
            "name": "Internal", "isInternalGroup": True, "hasAccessToAllBuilds": True},
            "relationships": {"app": {"data": {"type": "apps", "id": app_id}}}}})["data"]
        print("Created internal TestFlight group 'Internal' (all builds)")
    else:
        print(f"Internal group: '{group['attributes'].get('name')}' "
              f"(all builds: {group['attributes'].get('hasAccessToAllBuilds')})")

    existing = asc.get_all(f"/v1/betaGroups/{group['id']}/betaTesters")
    if existing:
        print(f"Internal group has {len(existing)} tester(s)")
    else:
        try:
            users = asc.get_all("/v1/users")
        except RuntimeError as e:
            users = []
            print(f"::warning::cannot list users ({e})")
        added = 0
        for u in users:
            a = u["attributes"]
            if not ({"ACCOUNT_HOLDER", "ADMIN"} & set(a.get("roles", []))):
                continue
            try:
                asc.call("POST", "/v1/betaTesters", body={"data": {"type": "betaTesters", "attributes": {
                    "email": a.get("username"), "firstName": a.get("firstName") or "", "lastName": a.get("lastName") or ""},
                    "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": group["id"]}]}}}})
                added += 1
            except RuntimeError as e:
                print(f"::warning::could not add a user as internal tester: {e}")
        print(f"Added {added} account holder/admin user(s) as internal testers")

    try:
        asc.call("POST", f"/v1/betaGroups/{group['id']}/relationships/builds",
                 body={"data": [{"type": "builds", "id": build["id"]}]})
        print("Build added to the internal group")
    except RuntimeError as e:
        print(f"(add build to group: {e})")
    print("TestFlight: open the TestFlight app on the iPhone to install.")


def cmd_status(args):
    """What testers can install right now. Prints no names or addresses."""
    asc = ASC()
    apps = asc.call("GET", "/v1/apps", {"filter[bundleId]": args.bundle_id})["data"]
    if not apps:
        die("no app record for this bundle id")
    app = apps[0]["id"]
    r = asc.call("GET", "/v1/builds", {"filter[app]": app, "sort": "-uploadedDate", "limit": 5, "include": "buildBetaDetail"})
    beta = {x["id"]: x["attributes"] for x in r.get("included", [])}
    for b in r["data"]:
        d = ((b.get("relationships", {}).get("buildBetaDetail") or {}).get("data") or {}).get("id")
        a = b["attributes"]
        print(f"CHECK build {a['version']}: {a['processingState']}, expired={a['expired']}, internal: {beta.get(d, {}).get('internalBuildState')}")
    for g in asc.call("GET", "/v1/betaGroups", {"filter[app]": app})["data"]:
        a = g["attributes"]
        states = [t["attributes"].get("state") for t in asc.call("GET", f"/v1/betaGroups/{g['id']}/betaTesters")["data"]]
        print(f"CHECK group {a['name']}: internal={a.get('isInternalGroup')}, all builds={a.get('hasAccessToAllBuilds')}, testers: {states}")


def crash_lines(text: str) -> list[str]:
    """Why it stopped and the thread it stopped in; nothing about the phone or its owner."""
    try:
        r = json.loads(text.split("\n", 1)[1])
        images = r.get("usedImages", [])
        out = [f"exception: {r.get('exception', {}).get('type')} {r.get('exception', {}).get('signal')} {r.get('exception', {}).get('subtype', '')}",
               f"termination: {r.get('termination', {}).get('namespace')} {r.get('termination', {}).get('indicator')}"]
        for f in r["threads"][r.get("faultingThread", 0)]["frames"][:90]:
            image = images[f["imageIndex"]].get("name", "?")
            out.append(f"{image} +{f['imageOffset']:#x} {f.get('symbol', '')}")
        return out
    except (ValueError, IndexError, KeyError):
        pass
    out, inside = [], False
    for line in text.splitlines():
        if re.match(r"(Exception|Termination|Triggered by|Application Specific)", line):
            out.append(line)
        if re.match(r"Thread \d+.*Crashed", line):
            inside = True
        elif inside and not line.strip():
            break
        if inside:
            out.append(line)
    return out[:110]


def cmd_crashes(args):
    """The crashes testers sent from TestFlight, newest first."""
    asc = ASC()
    apps = asc.call("GET", "/v1/apps", {"filter[bundleId]": args.bundle_id})["data"]
    if not apps:
        die("no app record for this bundle id")
    r = asc.call("GET", f"/v1/apps/{apps[0]['id']}/betaFeedbackCrashSubmissions", {"sort": "-createdDate", "limit": args.last, "include": "build"})
    builds = {x["id"]: x["attributes"].get("version") for x in r.get("included", []) if x["type"] == "builds"}
    print(f"CHECK {len(r['data'])} crashes sent")
    for c in r["data"]:
        b = ((c.get("relationships", {}).get("build") or {}).get("data") or {}).get("id")
        print(f"CHECK crash {c['attributes'].get('createdDate')} build {builds.get(b)}")
        log = asc.call("GET", f"/v1/betaFeedbackCrashSubmissions/{c['id']}/crashLog").get("data") or {}
        for line in crash_lines((log.get("attributes") or {}).get("logText") or ""):
            print("  " + re.sub(r"\S+@\S+|/(?:Users|private|var)/\S+", "(left out)", line)[:220])


def main():
    p = argparse.ArgumentParser()
    sub = p.add_subparsers(dest="cmd", required=True)
    a = sub.add_parser("preflight"); a.add_argument("--bundle-id", required=True)
    a.add_argument("--require-app", action="store_true"); a.set_defaults(fn=cmd_preflight)
    a = sub.add_parser("identify"); a.add_argument("--base", required=True)
    a.add_argument("--bundle", default=""); a.add_argument("--env-file", required=True); a.set_defaults(fn=cmd_identify)
    a = sub.add_parser("ensure-bundle"); a.add_argument("--bundle-id", required=True)
    a.add_argument("--name", default="Flash-MoE"); a.set_defaults(fn=cmd_ensure_bundle)
    a = sub.add_parser("status"); a.add_argument("--bundle-id", required=True); a.set_defaults(fn=cmd_status)
    a = sub.add_parser("crashes"); a.add_argument("--bundle-id", required=True)
    a.add_argument("--last", type=int, default=5); a.set_defaults(fn=cmd_crashes)
    a = sub.add_parser("register-device"); a.add_argument("--udid-env", default="DEVICE_UDID")
    a.add_argument("--name", default="iPhone Duo"); a.set_defaults(fn=cmd_register_device)
    a = sub.add_parser("testflight"); a.add_argument("--bundle-id", required=True)
    a.add_argument("--build", required=True); a.add_argument("--timeout", type=int, default=1800)
    a.set_defaults(fn=cmd_testflight)
    args = p.parse_args()
    try:
        args.fn(args)
    except RuntimeError as e:
        die(str(e))


if __name__ == "__main__":
    main()
