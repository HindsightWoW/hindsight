#!/usr/bin/env python3
"""
Blueprint fetcher / API validator  -  Iteration 1

Purpose: prove (or disprove) that Warcraft Logs and Raider.IO expose the
data Blueprint needs, and report the ACTUAL shapes rather than assuming
them. Nothing is built on top of an assumption we haven't printed.

What it checks
  WCL   token exchange, rate limit budget, encounter lookup,
        top rankings by class/spec, combatantInfo (talents + gear),
        cast events for one top parse
  RIO   static data, top runs, run details, character profile w/ talents

Usage
  export WCL_CLIENT_ID=...  WCL_CLIENT_SECRET=...
  python3 blueprint_fetch.py --selftest              # offline, no network
  python3 blueprint_fetch.py --wcl --zone-list
  python3 blueprint_fetch.py --wcl --encounter 3009 --class Warlock --spec Destruction
  python3 blueprint_fetch.py --rio --dungeon-list
  python3 blueprint_fetch.py --rio --dungeon mists-of-tirna-scithe --season season-tww-4

Stdlib only - no pip install required.
"""

import argparse
import base64
import hashlib
import json
import os
import re
import sys
import time
import unicodedata
import ssl
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

CACHE = Path.home() / ".blueprint_cache"
WCL_TOKEN_URI = "https://www.warcraftlogs.com/oauth/token"
WCL_API = "https://www.warcraftlogs.com/api/v2/client"
RIO_API = "https://raider.io/api/v1"

# Blizzard challenge-mode map IDs, keyed by the dungeon's ENGLISH name
# exactly as Warcraft Logs reports it.
#
# Deliberately empty rather than pre-filled from memory. A wrong mapID
# does not raise - it makes the addon select a different dungeon's
# reference and report confident differences against the wrong fight,
# which is the exact failure this project exists to avoid. Guessed ids
# are worse than absent ones, because absent ones fall back to the old
# name matching and warn.
#
# To fill it: log into an ENGLISH client, run `/hind mapids`, and paste
# the block it prints. GetMapUIInfo returns localized names, so a dump
# from a non-English client will not match the reference data.
#
# Seasonal: the dungeon pool rotates, so re-harvest each season.
# Populated at startup from trait_data.inc when present. Empty means
# every hero decision falls back to inference, which is the behaviour
# that shipped before this file existed.
TRAIT_ENTRY_SUBTREE = {}
TRAIT_BUILD = None
# "Class:Spec" -> {"replacement": [[talent, baseline], ...],
#                  "override":    [[talent, cast id], ...]}
# Two DIFFERENT relationships, kept apart. They were one merged map
# once, and the merged size - 67 - is the number this was described by
# for months: 52 replacement pairs surviving last-write-wins plus 15
# overrides. The real counts are 60 and 15.
TRAIT_SPELL_RELATIONS = {}


def load_trait_data(path="trait_data.inc"):
    """Best effort. A missing or unreadable file must not stop a build."""
    global TRAIT_ENTRY_SUBTREE, TRAIT_BUILD, TRAIT_SPELL_RELATIONS
    try:
        import trait_data as _td
        rows, build = _td.parse_trait_data(path)
        TRAIT_ENTRY_SUBTREE = _td.hero_tree_map(rows)
        TRAIT_BUILD = build
        TRAIT_SPELL_RELATIONS = _td.spell_relations_by_spec(rows)
        nrep = sum(len(v.get("replacement", []))
                   for v in TRAIT_SPELL_RELATIONS.values())
        nov = sum(len(v.get("override", []))
                  for v in TRAIT_SPELL_RELATIONS.values())
        nch = sum(len(v.get("choice", []))
                  for v in TRAIT_SPELL_RELATIONS.values())
        log(f"  trait data: build {build}, "
            f"{len(TRAIT_ENTRY_SUBTREE)} hero entries, "
            f"{nrep} replacement, {nov} override and {nch} choice-node "
            f"entries across {len(TRAIT_SPELL_RELATIONS)} specs")
        return True
    except Exception as exc:
        log(f"  [warn] no trait data ({exc}); hero trees fall back to"
            f" inference from the parses themselves")
        TRAIT_ENTRY_SUBTREE = {}
        TRAIT_BUILD = None
        TRAIT_SPELL_RELATIONS = {}
        return False


DUNGEON_MAP_IDS = {
    # Harvested from a live English client with /hind mapids, not typed
    # from memory. Note 249/250 are the original BfA ids for the two
    # returning dungeons; the five new Midnight ones are 584-588.
    "Altar of Fangs": 588,
    "Den of Nalorakk": 586,
    "Kings' Rest": 249,
    "Murder Row": 587,
    "Ruby Life Pools": 399,
    "Temple of Sethraliss": 250,
    "The Blinding Vale": 584,
    "Voidscar Arena": 585,
}


def _dungeon_key(name):
    """Lookup key that survives apostrophe and spacing variants.

    The client and Warcraft Logs do not have to agree on which
    apostrophe they use for "Kings' Rest" - one may send U+2019 and the
    other ASCII - and a dict miss here is silent: no mapID is emitted,
    keys quietly fall back to locale-dependent name matching, and
    nothing says so. Same failure that cost every apostrophe realm its
    loadout, so it gets the same treatment.
    """
    if not name:
        return ""
    out = unicodedata.normalize("NFKC", str(name)).lower()
    for ch in ("'", "\u2019", "\u2018", "\u02bc"):
        out = out.replace(ch, "")
    return " ".join(out.split())


_DUNGEON_MAP_BY_KEY = {_dungeon_key(k): v for k, v in DUNGEON_MAP_IDS.items()}

# Localised realm name -> Raider.IO English slug.
#
# Raider.IO indexes Korean, Russian, Chinese and Taiwanese realms under
# their English names. Normalisation cannot derive "azshara" from
# "아즈샤라"; only a table can.
#
# Left EMPTY on purpose. A missing entry costs one parse's talents and
# logs a warning naming the realm, so the gaps are collectable from a
# build log. A WRONG entry that happens to match another real realm
# silently attributes a stranger's build to the reference, which is the
# failure this project exists to avoid.
#
# To fill it: take the realm names from the [warn] lines in a build
# log, resolve each on raider.io, and confirm the profile returns the
# player you expected before adding it.
REALM_NAME_OVERRIDES = {
    # "아즈샤라": "azshara",
}
UA = "Blueprint/0.1 (WoW addon data pipeline; contact via Discord)"


# ----------------------------------------------------------------------
# plumbing
# ----------------------------------------------------------------------

# Python on Windows carries its own CA bundle rather than using the OS
# store, so an expired root there breaks TLS even when the site is fine.
# Prefer the system store, fall back to certifi, then to defaults.
SSL_CTX = None
INSECURE = False


def build_ssl_context():
    global SSL_CTX
    if INSECURE:
        ctx = ssl.create_default_context()
        ctx.check_hostname = False
        ctx.verify_mode = ssl.CERT_NONE
        print("  [WARNING] TLS verification DISABLED (--insecure). "
              "Fine for reading public data on your own machine; "
              "do not ship anything that does this.", flush=True)
        SSL_CTX = ctx
        return ctx
    try:
        import truststore
        SSL_CTX = truststore.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        return SSL_CTX
    except Exception:
        pass
    try:
        import certifi
        SSL_CTX = ssl.create_default_context(cafile=certifi.where())
        return SSL_CTX
    except Exception:
        pass
    SSL_CTX = ssl.create_default_context()
    return SSL_CTX


def log(msg=""):
    """Print without ever being able to kill the build.

    Realm names, character names and Raider.IO error bodies all carry
    non-ASCII - Cyrillic, Hangul, accented Latin. On Windows, stdout is
    only UTF-8 when attached to a capable console: redirect the output
    to a file, or capture it from another process, and Python falls
    back to the ANSI codepage. Printing a Korean realm name then raises
    UnicodeEncodeError from inside the logger and takes the whole run
    down, thousands of API calls in.

    That is exactly what happened when release_gate.py ran the realm
    test through subprocess.run(capture_output=True): the test passed
    interactively and crashed under capture.

    Losing a few characters to escapes is a rounding error. Losing a
    rebuild is not.
    """
    try:
        print(msg, flush=True)
    except UnicodeEncodeError:
        enc = getattr(sys.stdout, "encoding", None) or "ascii"
        print(str(msg).encode(enc, "backslashreplace").decode(enc, "replace"),
              flush=True)


def section(title):
    log()
    log("=" * 68)
    log(title)
    log("=" * 68)


def shape(obj, depth=0, max_depth=3, max_items=12):
    """Describe a JSON value's structure. This is the whole point of the
    tool: report what the API actually returned, not what we hoped."""
    pad = "  " * depth
    if depth > max_depth:
        return f"{pad}..."
    if isinstance(obj, dict):
        out = []
        for i, (k, v) in enumerate(obj.items()):
            if i >= max_items:
                out.append(f"{pad}  ... (+{len(obj) - max_items} more keys)")
                break
            if isinstance(v, (dict, list)):
                out.append(f"{pad}  {k}:")
                out.append(shape(v, depth + 1, max_depth, max_items))
            else:
                val = repr(v)
                if len(val) > 70:
                    val = val[:70] + "..."
                out.append(f"{pad}  {k} = {val}")
        return "\n".join(out)
    if isinstance(obj, list):
        if not obj:
            return f"{pad}  (empty list)"
        out = [f"{pad}  [list of {len(obj)}], first item:"]
        out.append(shape(obj[0], depth + 1, max_depth, max_items))
        return "\n".join(out)
    return f"{pad}  {repr(obj)}"


# 1.10.3 T11: what the last http() call ended in. A caller that gets None
# back must be able to tell "the server failed" from "nothing there":
# the 2026-11-16 build logged 503s as "no rankings" and shipped.
HTTP_LAST = {"failed": False, "code": None}
RETRY_CODES = (500, 502, 503, 504)


def http(url, data=None, headers=None, method=None, retries=3):
    HTTP_LAST["failed"], HTTP_LAST["code"] = False, None
    headers = dict(headers or {})
    headers.setdefault("User-Agent", UA)
    body = None
    if data is not None:
        if isinstance(data, dict):
            body = urllib.parse.urlencode(data).encode()
            headers.setdefault("Content-Type", "application/x-www-form-urlencoded")
        else:
            body = data
    req = urllib.request.Request(url, data=body, headers=headers, method=method)

    for attempt in range(retries):
        try:
            with urllib.request.urlopen(req, timeout=30, context=SSL_CTX) as r:
                return json.loads(r.read().decode()), dict(r.headers)
        except urllib.error.HTTPError as e:
            payload = e.read().decode(errors="replace")
            # Raider.IO asks us to honour Retry-After rather than fixed backoff
            if e.code == 429:
                wait = int(e.headers.get("Retry-After", "5"))
                log(f"  [429] rate limited; sleeping {wait}s as instructed")
                time.sleep(wait)
                continue
            log(f"  [HTTP {e.code}] {url}")
            log(f"  body: {payload[:600]}")
            if e.code in RETRY_CODES and attempt < retries - 1:
                # a server error is usually brief: wait and ask again
                time.sleep(2 ** (attempt + 1))
                continue
            HTTP_LAST["failed"] = e.code >= 500
            HTTP_LAST["code"] = e.code
            return None, dict(e.headers)
        except Exception as e:  # noqa: BLE001
            msg = str(e)
            log(f"  [error] {type(e).__name__}: {msg}")
            HTTP_LAST["failed"], HTTP_LAST["code"] = True, type(e).__name__
            if "CERTIFICATE_VERIFY_FAILED" in msg:
                log("  -> This is your machine's certificate store, not the API.")
                log("     Fix:  py -m pip install --upgrade certifi truststore")
                log("     Then re-run. If it persists, add --insecure to this command.")
                return None, {}
            if attempt == retries - 1:
                return None, {}
            time.sleep(2 ** attempt)
    HTTP_LAST["failed"] = True
    return None, {}


def cached(key, producer, ttl=86400):
    """WCL's docs explicitly ask for caching; completed fights never change."""
    CACHE.mkdir(exist_ok=True)
    path = CACHE / (key.replace("/", "_") + ".json")
    if path.exists() and (time.time() - path.stat().st_mtime) < ttl:
        return json.loads(path.read_text())
    val = producer()
    if val is not None:
        path.write_text(json.dumps(val))
    return val


# ----------------------------------------------------------------------
# Warcraft Logs
# ----------------------------------------------------------------------

class WCL:
    def __init__(self, client_id, client_secret):
        self.id, self.secret = client_id, client_secret
        self.token = None
        # 1.10.3 T11: every query that FAILED (HTTP 5xx or a network error
        # after retries), as {what, encounter, spec, difficulty}. Never
        # the same thing as an empty answer.
        self.failures = []
        self.last_failed = False
        self.spec_failed = False
        self.last_encounter_name = None
        # Partition state. partition_pins is zone id -> partition id from
        # --partition; _partition_cache is what was resolved; and
        # partition_used records what each encounter was ACTUALLY built
        # from, which is the value that ships and makes the run
        # repeatable.
        self.partition_pins = {}
        self.partition_used = {}
        self.encounter_zone_ids = {}
        self._partition_cache = {}
        self._partition_warned = set()
        self._partition_names = {}     # zone id -> {partition id: name}
        # server id -> Raider.IO slug, fetched once each
        self._server_slugs = {}
        # How often the derived slug agreed with the authoritative one.
        # Latin realms are where our derivation already works, so
        # agreement there is the evidence that WCL's slug space and
        # Raider.IO's are the same one - which is the assumption this
        # whole change rests on, and it should be measured rather than
        # believed.
        self.slug_agree = 0
        self.slug_differ = []
        self.slug_failed = 0
        self.slug_first_error = None

    def authenticate(self):
        auth = base64.b64encode(f"{self.id}:{self.secret}".encode()).decode()
        res, _ = http(WCL_TOKEN_URI,
                      data={"grant_type": "client_credentials"},
                      headers={"Authorization": f"Basic {auth}"})
        if not res or "access_token" not in res:
            log("  FAILED to obtain a token. Check WCL_CLIENT_ID / WCL_CLIENT_SECRET.")
            return False
        self.token = res["access_token"]
        log(f"  token acquired (expires in {res.get('expires_in', '?')}s)")
        return True

    def gql(self, query, variables=None):
        payload = json.dumps({"query": query, "variables": variables or {}}).encode()
        res, _ = http(WCL_API, data=payload, headers={
            "Authorization": f"Bearer {self.token}",
            "Content-Type": "application/json",
        })
        self.last_failed = res is None and bool(HTTP_LAST.get("failed"))
        if res and "errors" in res:
            log("  GraphQL errors:")
            for e in res["errors"]:
                log(f"    - {e.get('message')}")
        return res

    # -- individual checks -------------------------------------------------

    def check_rate_limit(self):
        res = self.gql("{ rateLimitData { limitPerHour pointsSpentThisHour pointsResetIn } }")
        if res and res.get("data", {}).get("rateLimitData"):
            d = res["data"]["rateLimitData"]
            log(f"  budget: {d['pointsSpentThisHour']:.1f} / {d['limitPerHour']} "
                f"used this hour, resets in {d['pointsResetIn']}s")
            return True
        return False

    def list_zones(self):
        q = """{ worldData { expansions { id name
                 zones { id name encounters { id name } } } } }"""
        res = self.gql(q)
        exps = (res or {}).get("data", {}).get("worldData", {}).get("expansions", [])
        if not exps:
            log("  no expansion data returned")
            return []
        # the array is NOT in release order - MoP sits last with id 0
        log("  all expansions:")
        for e in sorted(exps, key=lambda x: -(x.get("id") or 0)):
            log(f"    id {e.get('id')}: {e.get('name')} "
                f"({len(e.get('zones') or [])} zones)")

        newest = max(exps, key=lambda x: x.get("id") or 0)
        log(f"\n  newest by id: {newest.get('name')} (id {newest.get('id')})")
        # show them all: the per-boss zones sit below the "Complete Raid"
        # aggregates, so truncating hides exactly what we need
        zones = newest.get("zones") or []
        ordered = sorted(zones, key=lambda x: -(x.get("id") or 0))
        for z in ordered:
            log(f"    zone {z['id']}: {z['name']}")
            for e in z.get("encounters", []):
                log(f"        encounter {e['id']}: {e['name']}")
        # returned so the caller can emit paste-ready config
        return ordered

    def zones_by_id(self, zone_ids, quiet=False):
        """The zones named by --zones, in the order given.

        A SEASON IS NOT "the newest N zones". Season 2 is The Venomous
        Abyss, The Tidebound Grotto and the Season 2 dungeons, and no
        value of --auto-zones selects exactly that set: 3 reaches back
        into Sporefall, a Season 1 raid, and once Tidebound is populated
        2 would pick it and the dungeons while silently dropping
        Venomous Abyss. Nothing in the Warcraft Logs data says which
        season a raid belongs to, so this does not try to infer it.

        What it does instead is let a season be stated ONCE, as zone
        ids, and expand to encounters at build time. Bosses added to a
        tier mid-season - or a zone that was announced and empty when
        the ids were written down - are picked up without re-copying
        seventeen encounter ids by hand.
        """
        zones = self.list_zones() or []
        by_id = {int(z["id"]): z for z in zones if z.get("id") is not None}
        picked, missing, empty = [], [], []
        for zid in zone_ids:
            z = by_id.get(int(zid))
            if z is None:
                missing.append(int(zid))
                continue
            if not (z.get("encounters") or []):
                # Announced but not populated. Named rather than
                # skipped: "the raid I asked for contributed nothing" is
                # something you want to read before a four-hour build,
                # not infer afterwards from a short dropdown.
                empty.append((int(zid), z.get("name") or "?"))
                continue
            picked.append(z)
        if not quiet:
            for zid in missing:
                log(f"  [warn] --zones {zid}: no such zone in the API")
            for zid, zn in empty:
                log(f"  [warn] --zones {zid} {zn!r}: no encounters yet"
                    f" - nothing to build from it")
            for z in picked:
                ids = ", ".join(str(e.get("id"))
                                for e in (z.get("encounters") or []))
                log(f"  zone {z.get('id')} {z.get('name')!r} -> {ids}")
        out = []
        for z in picked:
            out.extend(int(e["id"]) for e in (z.get("encounters") or [])
                       if e.get("id"))
        return out, picked

    def discover_raid_encounters(self, max_zones=2, quiet=False):
        # TWO, NOT THREE. Zones sort newest first, so three takes the
        # dungeon pool, the current raid, and then LAST TIER - which is
        # how Rotmire from Sporefall reappeared in the encounter list
        # after 1.0.1 had already removed the previous season's raid.
        # The changelog states the scope: "the current raid tier and the
        # Mythic+ dungeon pool".
        #
        # A count, not a rule about what kinds of zone to keep. An
        # earlier fix here counted raids and pools separately and capped
        # each at one, which broke a tier with two concurrent raids and
        # no pool - a case test_autodiscovery already protected. The
        # count is dumber and does not invent a constraint the codebase
        # never had; --auto-zones widens it deliberately.
        """Encounter ids for the newest raid tier(s), read from WCL.

        Written so a new season needs no hand-transcribed ids: the zone
        list is authoritative and always current, whereas a hardcoded
        list is stale the moment a tier ships. Encounters that are not
        live yet simply return no rankings and are skipped by the build,
        so being generous here is safe.
        """
        zones = self.list_zones() or []

        # ---- filter out everything that is not a live, per-boss zone ----
        cands = []
        for z in zones:                      # already sorted newest first
            encs = [e for e in (z.get("encounters") or []) if e.get("id")]
            if not encs:
                continue                     # tier announced but not populated
            name = (z.get("name") or "").strip()
            low = name.lower()
            # "Complete Raid" aggregates carry no per-boss rankings
            if "complete" in low or "all bosses" in low:
                continue
            # Explicit test-realm markers, matched as WORDS rather than
            # as "(ptr)". The parenthesised form was read off the zone
            # names that happened to exist at the time, and Warcraft
            # Logs does not follow it: "Mythic+ Beta" carries no
            # brackets and sailed straight through, so raising
            # --auto-zones would have built a season's reference out of
            # beta parses. Checked against the live zone list.
            if re.search(r"\b(ptr|beta|alpha)\b", low):
                continue
            # Target-dummy zones ("Dummy Dome": Sinister Single, Hazardous
            # Healer, ...). WCL ranks them like a raid, but nobody wants
            # their build compared against a dummy parse - no movement, no
            # mechanics, no damage taken.
            if "dummy" in low or "training" in low or "proving" in low:
                continue
            cands.append((name, z, encs))

        # ---- drop unmarked PTR mirrors -------------------------------
        # WCL keeps a test-realm copy of a zone under the SAME NAME, with
        # every encounter id offset by +50000 (3470 -> 53470). Those
        # mirrors carry no live rankings, and nothing in the name says so
        # - only the ids do. Where two zones share a name, keep the one
        # with the lower ids, which is always the live one.
        best = {}
        for name, z, encs in cands:
            low = name.lower()
            lowest = min(int(e["id"]) for e in encs)
            prev = best.get(low)
            if prev is None or lowest < prev[0]:
                best[low] = (lowest, z, encs)

        picked, out = [], []
        for name, z, encs in cands:
            low = name.lower()
            keep = best.get(low)
            if keep is None or keep[1] is not z:
                continue                     # a mirror of one we already kept
            best.pop(low)                    # emit each name once
            picked.append(z)
            out.extend(int(e["id"]) for e in encs)
            if len(picked) >= max_zones:
                break
        if not quiet:
            for z in picked:
                ids = ", ".join(str(e.get("id"))
                                for e in (z.get("encounters") or []))
                log(f"  discovered: {z.get('name')} -> {ids}")
            if not picked:
                log("  no zones with encounters found")
        return out, picked

    def top_rankings(self, encounter_id, class_name, spec_name, metric="dps", n=3):
        """The core question: can we get the top N parses for a spec, with
        enough to fetch their build and casts?

        PINNED THE SAME WAY spec_top is. This is a second copy of that
        query - it exists for its diagnostic logging - and an unpinned
        diagnostic is worse than none: it is the command you would run to
        check the pin, and it would answer about a different partition
        than the build fetches from. Two implementations of one question
        is how this project's bugs start.
        """
        part = self.partition_for(encounter_id)
        q = """
        query($enc: Int!, $class: String!, $spec: String!,
              $metric: CharacterRankingMetricType!, $part: Int) {
          worldData {
            encounter(id: $enc) {
              name
              characterRankings(
                className: $class
                specName: $spec
                metric: $metric
                partition: $part
                includeCombatantInfo: true
              )
            }
          }
        }"""
        res = self.gql(q, {"enc": encounter_id, "class": class_name,
                           "spec": spec_name, "metric": metric,
                           "part": part or 0})
        enc = (res or {}).get("data", {}).get("worldData", {}).get("encounter")
        if not enc:
            log("  no encounter returned - is the encounter id right?")
            return []
        log(f"  encounter: {enc.get('name')}")
        rankings = enc.get("characterRankings")
        if isinstance(rankings, str):
            rankings = json.loads(rankings)
        if not rankings:
            log("  characterRankings returned nothing")
            return []
        log("  --- characterRankings shape ---")
        log(shape(rankings, max_depth=2))
        allr = rankings.get("rankings", []) if isinstance(rankings, dict) else []
        entries = allr[:n]
        # HOW DEEP IS THIS PARTITION? The truncated count cannot answer
        # that, and it is the question that decides whether a partition
        # can fill a cohort: --per-spec 10 against a partition holding
        # four ranked parses produces a reference built from four, which
        # the profile will report honestly and which is still not worth
        # four hours of fetching.
        log(f"  partition {part if part else '0 (server default)'}:"
            f" {len(allr)} ranked parses available for"
            f" {class_name} {spec_name}")
        log(f"  usable top-{n} entries: {len(entries)}")
        return entries

    def list_specs(self):
        """Ask the API rather than hardcoding: Midnight added specs
        (Devourer, Augmentation) that no static list would have."""
        q = """{ gameData { classes { id name slug specs { id name slug } } } }"""
        res = self.gql(q)
        classes = (res or {}).get("data", {}).get("gameData", {}).get("classes")
        if not classes:
            log("  gameData.classes returned nothing - shape dump follows")
            log(shape(res, max_depth=4))
            return []
        out = []
        for c in classes:
            names = [s.get("name") for s in c.get("specs", [])]
            log(f"  {c.get('name')}: {', '.join(str(n) for n in names)}")
            for s in c.get("specs", []):
                out.append((c.get("name"), s.get("name")))
        log(f"  {len(out)} class/spec combinations")
        return out

    # WCL files three raids under one zone called "VS / DR / MQD", which
    # would put nine bosses from three different instances under a single
    # heading. Split them back out by encounter id.
    ZONE_OVERRIDES = {
        3176: "The Voidspire", 3177: "The Voidspire", 3179: "The Voidspire",
        3178: "The Voidspire", 3180: "The Voidspire", 3181: "The Voidspire",
        3306: "Dreamrift",
        3182: "March on Quel'Danas", 3183: "March on Quel'Danas",
        # PTR/beta mirrors of the same encounters
        53176: "The Voidspire", 53177: "The Voidspire", 53179: "The Voidspire",
        53178: "The Voidspire", 53180: "The Voidspire", 53181: "The Voidspire",
        53306: "Dreamrift",
        53182: "March on Quel'Danas", 53183: "March on Quel'Danas",

        # --- Season 2 ---------------------------------------------------
        # Warcraft Logs groups the whole season under ONE zone (53, "The
        # Venomous Abyss"), the same way Season 1 put three raids under
        # "VS / DR / MQD". The zone name is therefore right for most of
        # its bosses and wrong for the ones that belong to another
        # instance - and being wrong here is not cosmetic: it is the
        # heading a player navigates by.
        #
        # Nymrissa Wavecaller is The Tidebound Grotto. WCL also lists an
        # empty zone 57 by that name, which carries no rankings - the
        # parses live under 53 - so the split has to be stated here.
        # Confirmed by the person who plays it, not inferred from the
        # zone list, which says the opposite.
        #
        # No +50000 mirror entry: the PTR zone (54) has eight encounters
        # and 53379 is not among them. An override for an id the API has
        # never returned would be a guess.
        3379: "The Tidebound Grotto",
        # Kith'ix (12.1.5) is its own instance too, The Unbinding of
        # Kith'ix, while WCL lists it under zone 53 with the rest.
        # Confirmed by the person who plays it (2026-10-17); the spelling
        # is the one the live client's Encounter Journal prints.
        3513: "The Unbinding of Kith'ix",
    }

    # Grouping by boss NAME, for a tier whose encounter ids you do not
    # have yet. Names are knowable the moment the tier is announced; ids
    # are not knowable until it is live on WCL. Lowercase keys.
    ZONE_NAME_OVERRIDES = {
        # --- Season 2: fill in as bosses are confirmed -----------------
        # "boss name": "The Tidebound Grotto",
        # "boss name": "The Venomous Abyss",
    }

    # Partition pinning.
    #
    # characterRankings takes `partition: Int = 0`, and 0 does not mean
    # "no partition" - it means "whichever one Warcraft Logs currently
    # calls default". That default moves when a tier is re-partitioned
    # after a tuning pass, so two builds of the same season from the
    # same command can draw from different populations and nothing in
    # the output says which. A four-hour rebuild that is not
    # reproducible is not a measurement.
    #
    # Resolved ONCE per zone, recorded in the emitted data, and passed
    # explicitly on every rankings call. Partition ids are scoped to a
    # zone - the schema says "an integer representing a specific
    # partition within a zone" - so this is a per-zone map and never a
    # single global number.
    # Realm slug, from Warcraft Logs itself.
    #
    # characterRankings returns an untyped JSON blob, so the server
    # inside it carries only id, name and region - no slug. But the
    # TYPED api has worldData.server(id:), and Server exposes slug,
    # normalizedName and blizzardID.
    #
    # This replaces deriving the slug from a localised realm name, which
    # cannot work and was never going to: Raider.IO indexes Korean,
    # Russian, Chinese and Taiwanese realms by their ENGLISH slug, and no
    # amount of normalisation gets "azshara" from "아즈샤라". The last
    # build logged that warning hundreds of times and lost the loadout
    # every time.
    #
    # The alternative was a hand-typed table, and the comment above it
    # was right to refuse: a wrong entry that happens to match another
    # real realm silently attributes a stranger's build to the
    # reference. Asking the API removes the guess entirely.
    #
    # One query per distinct server, cached. A few hundred per build.
    def server_slug(self, server_id):
        sid = None
        try:
            sid = int(server_id)
        except (TypeError, ValueError):
            return None
        if sid in self._server_slugs:
            return self._server_slugs[sid]
        # ONLY slug. The first version also selected region, which is an
        # OBJECT type in this schema - "Field 'region' of type 'Region!'
        # must have a sub selection" - so every call errored, every
        # lookup fell back to the derived name, and a whole build ran
        # with the fix silently not working: 107 errors, 234 lost
        # loadouts, and no summary line, because the summary only spoke
        # on success. The tests never saw it because the fake client
        # overrides gql; the query string itself was the untested part,
        # and test_realm_slug now validates it against the schema dump.
        q = """query($id: Int!) { worldData { server(id: $id) {
                 slug } } }"""
        res = self.gql(q, {"id": sid})
        srv = None
        if isinstance(res, dict):
            srv = (res.get("data") or {}).get("worldData", {}).get("server")
        slug = (srv or {}).get("slug")
        if not slug:
            self.slug_failed = (self.slug_failed or 0) + 1
            errs = isinstance(res, dict) and res.get("errors")
            if errs and not self.slug_first_error:
                self.slug_first_error = str(
                    (errs[0] or {}).get("message", errs[0]))[:120]
        self._server_slugs[sid] = slug or None
        return self._server_slugs[sid]

    def zone_partitions(self, zone_id):
        q = """query($z: Int!) { worldData { zone(id: $z) {
                 name partitions { id name compactName default } } } }"""
        res = self.gql(q, {"z": zone_id})
        z = (res or {}).get("data", {}).get("worldData", {}).get("zone")
        return (z or {}).get("partitions") or []

    def partition_name(self, encounter_id, part):
        """The partition's own name ("12.1.5"), or None.

        Fetched for pinned zones too: partition_for returns before it
        reads the names when a pin is given, and the emitted __logsPatch
        must come from Warcraft Logs' own label, never from a table here.
        """
        zid = self.encounter_zone_ids.get(encounter_id)
        if zid is None or part is None:
            return None
        if zid not in self._partition_names:
            self._partition_names[zid] = {p.get("id"): p.get("name")
                                          for p in self.zone_partitions(zid)}
        return self._partition_names[zid].get(part)

    def partition_for(self, encounter_id):
        """The partition id to pass for this encounter, or None.

        None means "ask for the server default", which is the behaviour
        that shipped before this existed. It is returned only when the
        zone or its partitions could not be resolved, and it is logged,
        because an unpinned build is a build that cannot be repeated.
        """
        zid = self.encounter_zone_ids.get(encounter_id)
        if zid is None:
            # encounter_zone caches this as a side effect of a lookup
            # the build already performs. Asking again here would be a
            # second query for a fact already fetched.
            self.encounter_zone(encounter_id)
            zid = self.encounter_zone_ids.get(encounter_id)
        if zid is None:
            if encounter_id not in self._partition_warned:
                self._partition_warned.add(encounter_id)
                log(f"  [warn] no zone for encounter {encounter_id};"
                    f" rankings fall back to the server default partition"
                    f" and this build is not reproducible")
            return None
        if zid in self.partition_pins:
            return self.partition_pins[zid]
        if None in self.partition_pins:
            return self.partition_pins[None]
        if zid in self._partition_cache:
            return self._partition_cache[zid]
        parts = self.zone_partitions(zid)
        chosen = None
        for p in parts:
            if p.get("default"):
                chosen = p.get("id")
                break
        if chosen is None and parts:
            # No partition flagged default. Take the highest id rather
            # than the first: partitions are added over a tier's life,
            # so the newest is the live one. Said out loud because it is
            # a choice, not a reading.
            chosen = max((p.get("id") or 0) for p in parts)
            log(f"  [warn] zone {zid} flags no default partition;"
                f" using the highest id ({chosen})")
        if chosen is None:
            log(f"  [warn] zone {zid} returned no partitions;"
                f" rankings fall back to the server default")
        else:
            names = {p.get("id"): p.get("name") for p in parts}
            log(f"  partition for zone {zid}: {chosen}"
                f" ({names.get(chosen, '?')})"
                + (" [pinned]" if zid in self.partition_pins else ""))
        self._partition_cache[zid] = chosen
        return chosen

    def encounter_zone(self, encounter_id):
        """Which raid or dungeon set an encounter belongs to, so the addon
        can present Raids > Instance > Boss instead of a flat list."""
        q = """query($enc: Int!) { worldData { encounter(id: $enc) {
                 name zone { id name } } } }"""
        res = self.gql(q, {"enc": encounter_id})
        enc = (res or {}).get("data", {}).get("worldData", {}).get("encounter")
        if not enc:
            # This failed silently for every encounter in one build,
            # leaving raw ids in the dropdown. Say so, and try the
            # narrower query - `zone` may simply not be selectable on
            # encounter in this schema version, which would fail the
            # WHOLE query and take the name down with it.
            q2 = """query($enc: Int!) { worldData { encounter(id: $enc) {
                     name } } }"""
            failed1 = self.last_failed
            res2 = self.gql(q2, {"enc": encounter_id})
            if failed1 and self.last_failed:
                self.failures.append({"what": "encounter", "encounter": encounter_id,
                                      "spec": None, "difficulty": None})
            enc2 = (res2 or {}).get("data", {}).get("worldData", {}).get("encounter")
            if enc2 and enc2.get("name"):
                log(f"  (zone unavailable for {encounter_id}; name only)")
                return enc2.get("name"), "?", None
            log(f"  (could not resolve encounter {encounter_id})")
            return None, None, None
        zone = enc.get("zone") or {}
        # The zone id is already in this response. Caching it here means
        # partition_for never issues a second query for a fact this
        # lookup has in hand - and never disagrees with it.
        if zone.get("id") is not None:
            self.encounter_zone_ids[encounter_id] = zone.get("id")
        ename = enc.get("name") or ""
        zname = (self.ZONE_OVERRIDES.get(encounter_id)
                 or self.ZONE_NAME_OVERRIDES.get(ename.strip().lower())
                 or zone.get("name") or "?")
        kind = "dungeon" if "mythic+" in zname.lower() else "raid"
        return ename, zname, kind

    def spec_top_variants(self, encounter_id, class_name, spec_name, n=3,
                          metric="dps", difficulty=None):
        """gameData reports 'Death Knight' / 'Beast Mastery', but the
        rankings query wants them without spaces. Every spec that came
        back empty had a multi-word name, so try both forms."""
        tried = []
        for cn in dict.fromkeys([class_name, class_name.replace(" ", "")]):
            for sn in dict.fromkeys([spec_name, spec_name.replace(" ", "")]):
                if (cn, sn) in tried:
                    continue
                tried.append((cn, sn))
                entries = self.spec_top(encounter_id, cn, sn, n=n,
                                        metric=metric, difficulty=difficulty)
                if entries:
                    return entries, cn, sn
        return [], class_name, spec_name

    # WCL difficulty ids for retail raids. Named because "4" in a call
    # site tells you nothing six months later.
    DIFF = {"mythic": 5, "heroic": 4, "normal": 3, "lfr": 1}
    DIFF_NAME = {5: "mythic", 4: "heroic", 3: "normal", 1: "lfr"}

    def spec_top(self, encounter_id, class_name, spec_name, n=3, metric="dps",
                 difficulty=None):
        """Top N parses for ONE spec - the actual goal. Returns entries
        carrying report code + fightID so builds and casts can follow.

        difficulty: WCL id (5 mythic / 4 heroic / ...). None lets WCL
        pick its default, which is what this did before difficulty was
        explicit - fine for dungeons, wrong for a prog raid tier where we
        want mythic if it exists and heroic if it doesn't."""
        # Pinned here rather than at the three call sites, so no caller
        # can forget and quietly draw from a different population.
        part = self.partition_for(encounter_id)
        q = """
        query($enc: Int!, $class: String!, $spec: String!,
              $metric: CharacterRankingMetricType!, $diff: Int,
              $part: Int) {
          worldData { encounter(id: $enc) {
            name
            characterRankings(className: $class, specName: $spec,
                              metric: $metric, difficulty: $diff,
                              partition: $part,
                              includeCombatantInfo: true)
          } }
        }"""
        # 0 is the schema default and means "whatever is current". Only
        # a resolved id is sent; None sends 0, which is the old
        # behaviour and is already logged as unreproducible.
        res = self.gql(q, {"enc": encounter_id, "class": class_name,
                           "spec": spec_name, "metric": metric,
                           "diff": difficulty, "part": part or 0})
        if self.last_failed:
            self.spec_failed = True
            self.failures.append({"what": "rankings", "encounter": encounter_id,
                                  "spec": f"{class_name}:{spec_name}", "difficulty": difficulty})
            return []
        if part:
            self.partition_used[encounter_id] = part
        enc = (res or {}).get("data", {}).get("worldData", {}).get("encounter")
        if not enc:
            return []
        self.last_encounter_name = enc.get("name")
        rk = enc.get("characterRankings")
        if isinstance(rk, str):
            rk = json.loads(rk)
        entries = (rk or {}).get("rankings", [])[:n] if isinstance(rk, dict) else []
        return entries

    def combatant_info(self, code, fight_id, quiet=False):
        """Talents + gear for everyone in a fight."""
        q = """
        query($code: String!, $fight: Int!) {
          reportData { report(code: $code) {
            fights(fightIDs: [$fight]) {
              id name startTime endTime encounterID
              phaseTransitions { id startTime }
            }
            playerDetails(fightIDs: [$fight])
          } }
        }"""
        res = self.gql(q, {"code": code, "fight": fight_id})
        rep = (res or {}).get("data", {}).get("reportData", {}).get("report")
        if not rep:
            if not quiet:
                log("  report not accessible (private log?)")
            return None, None
        fights = rep.get("fights") or []
        details = rep.get("playerDetails")
        if isinstance(details, str):
            details = json.loads(details)
        if not quiet:
            log("  --- playerDetails shape (this is where talents/gear live) ---")
            log(shape(details, max_depth=3))
        return (fights[0] if fights else None), details

    def dump_player(self, code, fight_id, player_name=None):
        """Dump ONE player's full combatantInfo from a report. The site's
        'export talents' button proves the build is in the log; this shows
        whether the API hands us a ready-made string or the raw talent
        data we'd have to encode ourselves."""
        fight, details = self.combatant_info(code, fight_id, quiet=True)
        if not details:
            log("  no playerDetails returned")
            return None
        pd = details.get("data", {}).get("playerDetails", details)
        target = None
        for bucket in ("dps", "healers", "tanks"):
            for p in (pd.get(bucket) or []):
                if player_name is None or p.get("name") == player_name:
                    target = p
                    break
            if target:
                break
        if not target:
            log("  player not found in playerDetails")
            return None
        log(f"  --- full player entry: {target.get('name')} ---")
        log(shape(target, max_depth=5, max_items=60))
        keys = sorted(target.keys())
        log("  top-level keys: " + ", ".join(keys))
        ci = target.get("combatantInfo")
        if isinstance(ci, dict):
            log("  combatantInfo keys: " + ", ".join(sorted(ci.keys())))
            for k in ci:
                if "talent" in k.lower() or "loadout" in k.lower() or "import" in k.lower():
                    log(f"  >>> candidate field '{k}':")
                    log(shape(ci[k], max_depth=3, max_items=20))
        return target

    def resolve_source_id(self, details, player_name, expect_type=None):
        """Ranking entries have no sourceID; playerDetails does.

        playerDetails is NOT one shape. For a raid fight it is a dict of
        role buckets ({dps:[...], healers:[...], tanks:[...]}); for a
        Mythic+ keystone it can come back as a flat list of players, and
        it is sometimes wrapped one or two levels deeper. Assuming the
        dict shape crashed the whole build partway through the first
        dungeon - after two hours of successful fetching - with
        'list' object has no attribute 'get'.

        Walk whatever arrived and collect anything that looks like a
        player record, rather than trusting a shape.
        """
        def players(node, depth=0):
            out = []
            if depth > 8 or node is None:
                return out
            if isinstance(node, list):
                for item in node:
                    out.extend(players(item, depth + 1))
                return out
            if isinstance(node, dict):
                # a player record has an id and a name
                if "id" in node and "name" in node:
                    out.append(node)
                    return out
                for key in ("data", "playerDetails", "dps", "healers",
                            "tanks", "entries"):
                    if key in node:
                        out.extend(players(node[key], depth + 1))
                # unknown wrapper: descend into its values
                if not out:
                    for v in node.values():
                        if isinstance(v, (list, dict)):
                            out.extend(players(v, depth + 1))
            return out

        # depth 4 was not enough for a doubly-wrapped payload; the walk is
        # bounded by the data anyway, so give it room

        found = players(details)
        named = [p for p in found if p.get("name") == player_name]

        # Names are not unique. Two players from different realms can
        # share one, and a raid report lists them side by side with no
        # realm attached - so "first name match" quietly picked whoever
        # WCL happened to order first. That is how an Arcane Mage
        # profile ended up carrying Lava Burst, Earthquake, Lightning
        # Bolt and Flame Shock: a Shaman with the same name, one row
        # higher. Rarer than the anonymous-parse fallback, and exactly
        # as wrong. Ambiguity resolves to nothing.
        if len(named) > 1:
            want = (expect_type or "").lower()
            typed = [p for p in named
                     if want and str(p.get("type") or "").lower() == want]
            if len(typed) == 1:
                return typed[0].get("id")
            return None
        if named:
            if expect_type and named[0].get("type") and str(
                    named[0]["type"]).lower() != expect_type.lower():
                return None
            return named[0].get("id")

        # NO FALLBACK. This used to return the first player in the
        # report when the name did not match - which happens for
        # anonymised parses. "We cannot identify this player" is not
        # the same as "any player will do": the first record in a raid
        # report is whoever the log happens to list first, and their
        # entire cast history was merged into the sampled spec's
        # reference. Five of 680 profiles shipped that way, including a
        # Shadow Priest carrying a Devastation Evoker's Disintegrate at
        # 17 casts a minute. It looked like a plausible reference and
        # nothing downstream could tell.
        #
        # An unidentifiable parse is a parse we skip. One fewer sample
        # is visible in castSamples and honestly reported; a stranger's
        # rotation presented as the reference is not.
        return None

    @staticmethod
    def is_cast_event(e):
        """Is this event a CAST, as the build counts them?

        WCL's Casts dataType returns `begincast` alongside `cast` for
        anything with a cast time. Counting both doubles every hard-cast
        ability and leaves instants alone, which does not look like a
        bug in a rate table - it looks like a caster pressing Chaos Bolt
        twice as often as they do.

        fetch_casts_for has always filtered this. The DIAGNOSTIC did
        not, so `--encounter` printed an opener reading
        691 -> 691 -> 111400 -> 48018 -> 48018, none of which is what
        the build records. One definition now, because a diagnostic that
        disagrees with the product is worse than no diagnostic: it is
        the thing you reach for when you already suspect something.
        """
        return isinstance(e, dict) and e.get("type") in (None, "cast")

    def casts(self, code, fight, source_id, limit=40, quiet=False,
              max_pages=12):
        """Every cast in the fight, following nextPageTimestamp.

        This used to take the single first page of 300 events and stop.
        `nextPageTimestamp` was in the query and discarded. For a raid
        boss that is usually the whole fight, so nothing looked wrong -
        but a 23-minute Mythic+ run is thousands of casts, and cpm is
        computed as count * 60 / FULL RUN DURATION. Taking 300 casts and
        dividing by 1,400 seconds is how the reference ended up claiming
        a Shadow Priest casts Mind Blast 0.6 times a minute.

        Bounded by max_pages so one enormous log cannot stall a build.
        """
        q = """
        query($code: String!, $start: Float!, $end: Float!, $src: Int!) {
          reportData { report(code: $code) {
            events(dataType: Casts, sourceID: $src,
                   startTime: $start, endTime: $end, limit: 300) {
              data nextPageTimestamp
            }
          } }
        }"""
        data, start, pages = [], fight["startTime"], 0
        while pages < max_pages:
            res = self.gql(q, {"code": code, "start": start,
                               "end": fight["endTime"], "src": source_id})
            ev = (res or {}).get("data", {}).get("reportData", {}).get(
                "report", {}).get("events")
            if not ev:
                break
            page = ev.get("data")
            if isinstance(page, str):
                page = json.loads(page)
            if not page:
                break
            data.extend(page)
            pages += 1
            nxt = ev.get("nextPageTimestamp")
            if not nxt or nxt <= start:
                break
            start = nxt
        if not data:
            if not quiet:
                log("  no cast events returned")
            return []
        if not quiet and pages > 1:
            log(f"  cast events: {len(data)} across {pages} pages")
        if quiet:
            return data
        log(f"  cast events returned: {len(data)}")
        if data:
            log("  --- single cast event shape ---")
            log(shape(data[0]))
            # Same filter the build applies. The raw count above is
            # still reported, so the gap between the two is visible
            # rather than hidden.
            real = [e for e in data if self.is_cast_event(e)]
            log(f"  of those, {len(real)} are casts"
                f" ({len(data) - len(real)} begincast/other, not counted)")
            log(f"  opener (first {min(limit, len(real))} casts, ability IDs):")
            ids = [str(e.get("abilityGameID")) for e in real[:limit]]
            log("    " + " -> ".join(ids))
        return data


    def pre_casts(self, code, fight, source_id, seconds=None):
        """The player's casts in the seconds before the fight starts
        (--timelines, owner, Dec 27): a potion drunk before the pull, which
        the fight's own events never hold. One request: TIMELINE_PRE_S s
        before startTime up to it, one page (a few casts). Unverified until
        one log: whether the report holds events before a fight's start."""
        seconds = TIMELINE_PRE_S if seconds is None else seconds
        q = """
        query($code: String!, $start: Float!, $end: Float!, $src: Int!) {
          reportData { report(code: $code) {
            events(dataType: Casts, sourceID: $src,
                   startTime: $start, endTime: $end, limit: 300) {
              data
            }
          } }
        }"""
        start = fight["startTime"] - seconds * 1000
        res = self.gql(q, {"code": code, "start": max(0, start), "end": fight["startTime"], "src": source_id})
        ev = (res or {}).get("data", {}).get("reportData", {}).get("report", {}).get("events")
        page = (ev or {}).get("data") if isinstance(ev, dict) else None
        if isinstance(page, str):
            page = json.loads(page)
        return [e for e in (page or []) if isinstance(e, dict) and (e.get("timestamp") or 0) < fight["startTime"]]

    def buffs_table(self, code, fight, source_id):
        """The player's Buffs summary table for one fight (--timelines): the
        same table tank_tables reads, kept for its uptime figures."""
        return self._table(code, fight, source_id, "Buffs")

    def buff_events(self, code, fight, target_id, ids, max_pages=None):
        """The Buffs event list for the buffs ON one player (--timelines),
        only the ids asked for, following nextPageTimestamp. Its apply and
        remove times are the bars (tools/buffbars.py). The filter's syntax
        and targetID's meaning for buffs are unverified until one log."""
        if not ids:
            return []
        q = """
        query($code: String!, $start: Float!, $end: Float!, $tgt: Int!, $f: String!) {
          reportData { report(code: $code) {
            events(dataType: Buffs, targetID: $tgt, filterExpression: $f,
                   startTime: $start, endTime: $end, limit: 10000) {
              data nextPageTimestamp
            }
          } }
        }"""
        f = "ability.id in (%s)" % ",".join(str(int(i)) for i in sorted(ids))
        max_pages = max_pages or TIMELINE_BUFF_PAGES
        data, start, pages = [], fight["startTime"], 0
        while pages < max_pages:
            res = self.gql(q, {"code": code, "start": start, "end": fight["endTime"], "tgt": int(target_id), "f": f})
            ev = (res or {}).get("data", {}).get("reportData", {}).get("report", {}).get("events")
            if not ev:
                break
            page = ev.get("data")
            if isinstance(page, str):
                page = json.loads(page)
            if not page:
                break
            data.extend(page)
            pages += 1
            nxt = ev.get("nextPageTimestamp")
            if not nxt or nxt <= start:
                break
            start = nxt
        return data

    def enemy_casts(self, code, fight, max_pages=None):
        """Every enemy's casts in one fight (--timelines): the boss's own
        abilities and their times, following nextPageTimestamp."""
        q = """
        query($code: String!, $start: Float!, $end: Float!) {
          reportData { report(code: $code) {
            events(dataType: Casts, hostilityType: Enemies,
                   startTime: $start, endTime: $end, limit: 10000) {
              data nextPageTimestamp
            }
          } }
        }"""
        max_pages = max_pages or TIMELINE_BOSS_PAGES
        data, start, pages = [], fight["startTime"], 0
        while pages < max_pages:
            res = self.gql(q, {"code": code, "start": start, "end": fight["endTime"]})
            ev = (res or {}).get("data", {}).get("reportData", {}).get("report", {}).get("events")
            if not ev:
                break
            page = ev.get("data")
            if isinstance(page, str):
                page = json.loads(page)
            if not page:
                break
            data.extend(page)
            pages += 1
            nxt = ev.get("nextPageTimestamp")
            if not nxt or nxt <= start:
                break
            start = nxt
        return data

    def _table(self, code, fight, source_id, data_type, extra=""):
        """One WCL table, unwrapped. Returns the body dict or None.

        Shared because DamageTaken and Buffs differ only in dataType,
        and every table this pipeline reads has the same two quirks:
        the payload arrives as a JSON string on some schema versions,
        and is wrapped in a "data" key on most.
        """
        q = """
        query($code: String!, $start: Float!, $end: Float!, $src: Int!) {
          reportData { report(code: $code) {
            table(dataType: %s, sourceID: $src,
                  startTime: $start, endTime: $end%s)
          } }
        }""" % (data_type, extra)
        res = self.gql(q, {"code": code, "start": fight["startTime"],
                           "end": fight["endTime"], "src": source_id})
        tbl = (res or {}).get("data", {}).get("reportData", {}).get(
            "report", {}).get("table")
        if isinstance(tbl, str):
            try:
                tbl = json.loads(tbl)
            except Exception:
                return None
        if not isinstance(tbl, dict):
            return None
        return tbl.get("data") if isinstance(tbl.get("data"), dict) else tbl

    def deaths_for(self, code, fight, source_id):
        """Did THIS player die in this parse, and to what?

        The addon has always known the player's own deaths and had
        nothing to compare them against, so a death could only ever be
        reported as a fact about the reader. "11 of 15 reference parses
        also died here" turns the same death into a fact about the
        fight, which is a different and much fairer statement.

        Expect mostly zeros. These are top-ranked parses and most of
        them are clean kills - which is itself the finding when a player
        died and the field did not.

        Returns {"died": n, "byAbility": {id: n}, "firstAt": ms} or None
        when the table could not be read. None is not zero: a parse whose
        deaths could not be fetched has no opinion about whether anyone
        died, and counting it as a survivor would understate the field's
        deaths. firstAt is the earliest entry's `timestamp` (report ms,
        the events' clock), or None when no entry carries one: the
        schema types this table as bare JSON, so the field is read, not
        assumed (ruling 6.1 leaves such a log out of the gap range).
        """
        tbl = self._table(code, fight, source_id, "Deaths")
        if not isinstance(tbl, dict):
            return None
        rows = tbl.get("entries") or tbl.get("deaths") or []
        if not isinstance(rows, list):
            return None
        by = {}
        died = 0
        first = None
        each = []       # [report ms or None, killing blow id or None], for --timelines
        for r in rows:
            if not isinstance(r, dict):
                continue
            died += 1
            ts = r.get("timestamp")
            if isinstance(ts, (int, float)) and not isinstance(ts, bool):
                first = ts if first is None else min(first, ts)
            # The killing blow's ability, under whichever key this
            # schema version uses. An unnamed death still counts toward
            # `died` - losing the ability is not a reason to lose the
            # death.
            ab = r.get("killingBlow") or r.get("ability") or {}
            aid = ab.get("guid") if isinstance(ab, dict) else None
            try:
                aid = int(aid)
            except (TypeError, ValueError):
                aid = None
            if aid:
                by[str(aid)] = by.get(str(aid), 0) + 1
            each.append([ts if isinstance(ts, (int, float)) and not isinstance(ts, bool) else None, aid])
        return {"died": died, "byAbility": by, "firstAt": first, "list": each}

    def tank_tables(self, code, fight, source_id, buttons, quiet=True):
        """Damage taken and mitigation uptime for one tank parse.

        `buttons` is the spec's TANK_MITIGATION entry: each button is an
        id the player recognises plus the aura ids that count toward it.
        Uptime is reported under the BUTTON id, so the addon never has
        to know that Shield Block the cast and Shield Block the buff are
        different numbers.

        Returns None when either side is unavailable rather than a
        half-filled record: a mitigation percentage computed against an
        unknown fight length is not a smaller truth, it is a wrong one.

        Never raises. A tank table failing must cost one parse, not the
        rebuild.
        """
        try:
            dur = (float(fight["endTime"]) - float(fight["startTime"])) / 1000.0
        except (TypeError, ValueError, KeyError):
            return None
        if dur <= 0:
            return None

        try:
            dt = self._table(code, fight, source_id, "DamageTaken")
            bf = self._table(code, fight, source_id, "Buffs")
        except Exception as exc:                      # noqa: BLE001
            if not quiet:
                log(f"  tank tables failed: {exc}")
            return None
        if not isinstance(dt, dict) or not isinstance(bf, dict):
            return None

        taken = 0
        for ent in dt.get("entries") or []:
            if isinstance(ent, dict):
                try:
                    taken += float(ent.get("total") or 0)
                except (TypeError, ValueError):
                    pass

        # Uptime per BUTTON, kept SEPARATE between buttons. Summing them
        # would report >100% for a spec that runs two mitigations at
        # once, and averaging them would hide a tank who keeps one
        # perfectly and never presses the other.
        #
        # WITHIN one button, several aura ids can be the same buff under
        # different client ids (Celestial Brew). Those take the max, not
        # the sum: they are one buff, so adding them would invent uptime
        # that never happened.
        want = {}                       # aura id -> button id
        for b in _as_buttons(buttons):
            for a in b["auras"]:
                want[a] = b["id"]
        up = {}
        for ent in bf.get("auras") or bf.get("entries") or []:
            if not isinstance(ent, dict):
                continue
            gid = ent.get("guid") or ent.get("id")
            try:
                gid = int(gid)
            except (TypeError, ValueError):
                continue
            if gid not in want:
                continue
            try:
                ms = float(ent.get("totalUptime") or ent.get("uptime") or 0)
            except (TypeError, ValueError):
                continue
            if ms <= 0:
                continue
            pct = (ms / 1000.0) / dur
            # A buff cannot be up more than the fight is long. Anything
            # above 1 means the field is not what we think it is, and a
            # 340% uptime printed as fact is worse than a gap.
            if pct > 1.05:
                continue
            key = str(want[gid])
            up[key] = max(up.get(key, 0.0), round(min(pct, 1.0), 4))

        if not up and taken <= 0:
            return None
        return {
            "damageTaken": int(taken),
            "dtps": round(taken / dur, 1),
            "mitigation": up,
            "seconds": int(dur),
        }

    def healing_table(self, code, fight, source_id, quiet=False,
                      target_id=None):
        """Per-ability healing and overhealing for one player in one fight.

        Overhealing is the healer equivalent of a dead GCD: it is the
        part of the cast that did nothing. Unlike cast rate it barely
        moves with raid damage taken, which makes it one of the few
        healer numbers that compares honestly across pulls.

        `target_id` restricts to healing that LANDED on one player.
        Tanks need it: "self-healing as a fraction of damage taken" is
        only that number if healing thrown at the rest of the group is
        excluded, and a Prot Paladin's Word of Glory is regularly not
        self-cast. Passing source and target as the same id is the
        difference between measuring the tank's own sustain and
        measuring their healing done.
        """
        tid = "" if target_id is None else ", targetID: $tid"
        decl = "" if target_id is None else ", $tid: Int!"
        q = """
        query($code: String!, $start: Float!, $end: Float!, $src: Int!%s) {
          reportData { report(code: $code) {
            table(dataType: Healing, sourceID: $src%s,
                  startTime: $start, endTime: $end)
          } }
        }""" % (decl, tid)
        vars_ = {"code": code, "start": fight["startTime"],
                 "end": fight["endTime"], "src": source_id}
        if target_id is not None:
            vars_["tid"] = target_id
        res = self.gql(q, vars_)
        tbl = (res or {}).get("data", {}).get("reportData", {}).get(
            "report", {}).get("table")
        if isinstance(tbl, str):
            try:
                tbl = json.loads(tbl)
            except Exception:
                return None
        if not isinstance(tbl, dict):
            return None
        # WCL wraps the payload in "data" on most schema versions
        body = tbl.get("data") if isinstance(tbl.get("data"), dict) else tbl
        entries = body.get("entries") or []
        if not entries and not quiet:
            log("  healing table returned no entries")
        out, tot_h, tot_o = {}, 0, 0
        for ent in entries:
            # Per-ability rows live under "abilities" on the player row;
            # some shapes put them at the top level. Handle both.
            rows = ent.get("abilities") if isinstance(ent, dict) else None
            if rows is None:
                rows = [ent]
            for ab in rows:
                if not isinstance(ab, dict):
                    continue
                sid = ab.get("guid") or ab.get("abilityGameID") or ab.get("id")
                heal = ab.get("total") or 0
                over = ab.get("overheal") or ab.get("overHeal") or 0
                if not sid or (heal + over) <= 0:
                    continue
                cur = out.setdefault(int(sid), [0, 0])
                cur[0] += heal
                cur[1] += over
                tot_h += heal
                tot_o += over
        if tot_h + tot_o <= 0:
            return None
        if not quiet:
            log(f"  healing: {tot_h:,} effective, {tot_o:,} overheal "
                f"({100 * tot_o / (tot_h + tot_o):.0f}%)")
        return {"total": tot_h, "over": tot_o, "byId": out}


# ----------------------------------------------------------------------
# Raider.IO
# ----------------------------------------------------------------------

class RIO:
    # The realm slug comes from Warcraft Logs, not from Raider.IO, so
    # this needs a handle on the WCL client to ask. Optional: the
    # diagnostic paths construct a bare RIO() and must keep working.
    def __init__(self, wcl=None):
        self.wcl = wcl

    def get(self, path, **params):
        url = f"{RIO_API}{path}"
        if params:
            url += "?" + urllib.parse.urlencode(params)
        res, _ = http(url)
        return res

    def dungeon_list(self, expansion_id=11):
        res = self.get("/mythic-plus/static-data", expansion_id=expansion_id)
        if not res:
            log("  static-data failed - try a different expansion_id")
            return
        log("  --- static-data shape ---")
        log(shape(res, max_depth=2))
        # main season first; the trailing entries are leaderboard variants
        seasons = res.get("seasons", [])
        mains = [s for s in seasons if s.get("is_main_season")] or seasons[:1]
        for s in mains:
            log(f"  season: {s.get('slug')}  (main: {s.get('is_main_season')})")
            for d in s.get("dungeons", []):
                log(f"     {d.get('slug')}  ({d.get('name')})")

    def current_season(self, expansion_id=11, quiet=False):
        """The live main season slug. Hardcoding this is a guaranteed
        yearly bug: the default goes stale the day a season flips and
        the failure is silent (RIO just returns nothing useful)."""
        res = self.get("/mythic-plus/static-data", expansion_id=expansion_id)
        if not res:
            return None
        seasons = res.get("seasons", []) or []
        mains = [x for x in seasons if x.get("is_main_season")]
        pick = (mains or seasons or [{}])[0].get("slug")
        if pick and not quiet:
            log(f"  resolved current season: {pick}")
            dungeons = (mains or seasons or [{}])[0].get("dungeons") or []
            if dungeons:
                log(f"  {len(dungeons)} dungeons: "
                    + ", ".join(str(d.get("name")) for d in dungeons))
        return pick

    def top_runs(self, season, dungeon, region="us", n=3, pages=1, quiet=False):
        """Paging matters: the top page is always the same meta comp, so a
        single page yields reference data for ~5 specs and nobody else."""
        out = []
        for page in range(pages):
            res = self.get("/mythic-plus/runs", season=season, region=region,
                           dungeon=dungeon, page=page)
            if not res:
                break
            if page == 0 and not quiet:
                log("  --- runs shape ---")
                log(shape(res, max_depth=2))
            rankings = res.get("rankings", [])
            if not rankings:
                break
            out.extend(rankings)
            if len(out) >= n:
                break
            time.sleep(0.3)
        out = out[:n]
        if not quiet:
            log(f"  usable runs: {len(out)}")
        return out

    def run_details(self, season, run_id, dump=None):
        # NB: this endpoint rejects unknown params outright (HTTP 400),
        # so send only what it documents.
        res = self.get("/mythic-plus/run-details", season=season, id=run_id)
        if not res:
            return None
        log("  --- run-details: all top-level keys ---")
        log(shape({k: v for k, v in res.items() if k != "roster"},
                  max_depth=1, max_items=60))
        roster = res.get("roster") or []
        log(f"  --- roster: {len(roster)} members; first member in full ---")
        if roster:
            log(shape(roster[0], max_depth=4, max_items=40))
        if dump:
            Path(dump).write_text(json.dumps(res, indent=2))
            log(f"  raw JSON written to {dump}")
        return res

    def character(self, region, realm, name, dump=None):
        """talents came back missing on the first real run, so try every
        plausible field spelling and report which one actually works."""
        candidates = [
            "gear,talents",
            "gear,talents:categorized",
            "talents",
            "gear",
            "gear,mythic_plus_scores_by_season:current,talents",
        ]
        found = None
        for fields in candidates:
            res = self.get("/characters/profile", region=region, realm=realm,
                           name=name, fields=fields)
            if not res:
                log(f"  fields='{fields}' -> request failed")
                continue
            keys = sorted(res.keys())
            has_t = any("talent" in k.lower() for k in keys)
            log(f"  fields='{fields}' -> talents:{has_t}  keys: {', '.join(keys)}")
            if has_t and not found:
                found = res
            if not found:
                found = res
        if found:
            log("  --- full character profile (all top-level keys) ---")
            log(shape(found, max_depth=3, max_items=60))
            if dump:
                Path(dump).write_text(json.dumps(found, indent=2))
                log(f"  raw JSON written to {dump}")
        return found

    def live_loadout(self, region, realm, name, dump=None):
        """Second possible route to talents: loadout snapshots taken from
        uploaded combat logs."""
        res = self.get("/live-tracking/character/loadout",
                       region=region, realm=realm, name=name)
        if not res:
            log("  live-tracking loadout: nothing returned "
                "(needs the RIO Desktop App to have uploaded logs)")
            return None
        log("  --- live-tracking loadout shape ---")
        log(shape(res, max_depth=4, max_items=40))
        if dump:
            Path(dump).write_text(json.dumps(res, indent=2))
            log(f"  raw JSON written to {dump}")
        return res


# ----------------------------------------------------------------------
# offline self-test: proves the code paths without touching the network
# ----------------------------------------------------------------------

def selftest():
    section("SELF TEST (offline)")
    sample_details = {"data": {"playerDetails": {"dps": [{
        "name": "Somebody", "id": 12, "guid": 999, "type": "Warlock",
        "specs": ["Destruction"], "minItemLevel": 660,
        "combatantInfo": {
            "stats": {"Haste": {"min": 4000}},
            "talents": [{"name": "Conflagrate", "guid": 17962, "type": 3}],
            "talentTree": [{"id": 91091, "nodeID": 91091, "rank": 1}],
            "gear": [{"id": 212014, "slot": 0, "itemLevel": 665,
                      "permanentEnchant": 7340, "gems": [213743]}],
        }}]}}}
    log("playerDetails sample parses to:")
    log(shape(sample_details["data"]["playerDetails"], max_depth=4))

    casts = [{"timestamp": 1000, "type": "cast", "sourceID": 12, "abilityGameID": 348},
             {"timestamp": 2500, "type": "cast", "sourceID": 12, "abilityGameID": 17962}]
    log()
    log("cast event sample:")
    log(shape(casts[0]))

    specs = {}
    aggregate_member(specs, {
        "character": {
            "class": {"name": "Demon Hunter"},
            "spec": {"id": 1480, "name": "Devourer", "role": "dps"},
            "talentLoadout": {
                "specId": 1480, "heroSubTreeId": 124,
                "exportLoadoutText": "CgcBAAAAAA",
                "loadout": [{"node": {"id": 91091}, "entryIndex": 0, "rank": 1},
                            {"node": {"id": 91092}, "entryIndex": 1, "rank": 2}],
            },
        },
        "items": {"items": {
            "head": {"item_id": 250033, "enchant": 8017, "gems": [213743]},
            "mainhand": {"item_id": 260408, "enchant": 8041},
        }},
    })
    ref = consensus(specs)
    log()
    log("aggregator output:")
    log(shape(ref, max_depth=3))

    lua = emit_lua({"warlock_destruction": {
        "talents": [17962], "opener": [348, 17962, 29722],
        "enchants": {"MainHandSlot": 7340}, "source": "selftest"}})
    log()
    log("emitted Lua (first 12 lines):")
    for line in lua.splitlines()[:12]:
        log("  " + line)
    log()
    log("SELF TEST PASSED - code paths exercised without network.")


# ----------------------------------------------------------------------
# Aggregation: turn top runs into a per-spec reference profile
# ----------------------------------------------------------------------

SLOT_KEYS = ["head", "neck", "shoulder", "back", "chest", "wrist", "hands",
             "waist", "legs", "feet", "finger1", "finger2", "trinket1",
             "trinket2", "mainhand", "offhand"]


def _bump(d, key, sub):
    if key is None or sub is None:
        return
    d.setdefault(key, {})
    d[key][sub] = d[key].get(sub, 0) + 1


def aggregate_member(specs, member):
    """Fold one roster member's setup into the per-spec tally.

    Counts each CHARACTER once. The top-3 comp is the same handful of
    players across every dungeon, so counting per-run turned one team's
    gear (including a stray Legion-era shoulder) into 'the top build'.
    """
    ch = member.get("character") or {}
    spec = ch.get("spec") or {}
    spec_id = spec.get("id")
    if not spec_id:
        return
    s = specs.setdefault(spec_id, {
        "spec": spec.get("name"), "class": (ch.get("class") or {}).get("name"),
        "role": spec.get("role"), "samples": 0, "seen": set(), "runs": 0,
        "nodes": {}, "loadouts": {}, "hero": {},
        "enchants": {}, "gems": {}, "items": {},
    })
    s["runs"] += 1
    cid = ch.get("id") or ch.get("persona_id") or ch.get("name")
    if cid in s["seen"]:
        return
    s["seen"].add(cid)
    s["samples"] += 1

    tl = ch.get("talentLoadout") or {}
    text = tl.get("exportLoadoutText") or tl.get("loadoutText") or tl.get("loadout_text")
    if text:
        s["loadouts"][text] = s["loadouts"].get(text, 0) + 1
    if tl.get("heroSubTreeId"):
        s["hero"][tl["heroSubTreeId"]] = s["hero"].get(tl["heroSubTreeId"], 0) + 1
    for entry in tl.get("loadout") or []:
        node = entry.get("node") or {}
        nid = node.get("id") or entry.get("nodeID") or node.get("nodeID")
        if nid:
            key = f"{nid}:{entry.get('entryIndex', 0)}"
            s["nodes"][key] = s["nodes"].get(key, 0) + 1

    items = ((member.get("items") or {}).get("items")) or {}
    for slot in SLOT_KEYS:
        it = items.get(slot)
        if not it:
            continue
        _bump(s["items"], slot, it.get("item_id"))
        if it.get("enchant"):
            _bump(s["enchants"], slot, it["enchant"])
        for g in it.get("gems") or []:
            _bump(s["gems"], slot, g if isinstance(g, int) else g.get("id"))


MIN_SAMPLES = 3


def consensus(specs, min_share=0.5, min_samples=MIN_SAMPLES):
    meta = specs.pop("__meta", None)
    """Keep only what a majority of DISTINCT top players run. A spec with
    one or two samples has no consensus to report, so it is dropped
    rather than presented as authoritative."""
    out = {}
    thin = []
    for spec_id, s in specs.items():
        if s["samples"] < min_samples:
            thin.append(f"{s['class']} {s['spec']} ({s['samples']})")
            continue
        n = max(1, s["samples"])
        prof = {
            "spec": s["spec"], "class": s["class"], "role": s["role"],
            "samples": s["samples"], "appearances": s.get("runs", 0),
        }
        prof["nodes"] = {k: c for k, c in s["nodes"].items() if c / n >= min_share}
        if s["loadouts"]:
            prof["loadout"] = max(s["loadouts"].items(), key=lambda kv: kv[1])[0]
        if s["hero"]:
            prof["heroSubTree"] = max(s["hero"].items(), key=lambda kv: kv[1])[0]
        if s.get("heroPopulation"):
            prof["heroPopulation"] = dict(s["heroPopulation"])
        # COPIED EXPLICITLY, because this dict is rebuilt field by field
        # and anything not named here never reaches the artifact. That
        # alone accounted for castSkipped, cpmDist and cohort, each
        # computed correctly and lost between layers. test_heropop
        # asserts on the EMITTED FILE rather than on this dict, for the
        # same reason.
        rot = consensus_rotation(s)
        if rot.get("opener"):
            prof["opener"] = rot["opener"]
        if rot.get("cpm"):
            prof["cpm"] = rot["cpm"]
        if rot.get("cpmDist"):
            # Carried explicitly. This function rebuilds the profile
            # field by field, which is how castSkipped was computed
            # correctly and then lost. Third time that shape has bitten.
            prof["cpmDist"] = rot["cpmDist"]
        if rot.get("gapDist"):
            # the fourth field this rebuild would otherwise drop
            prof["gapDist"] = rot["gapDist"]
        # consensus() rebuilds field by field; an uncopied field never
        # reaches the file however well it was computed.
        if rot.get("derived"):
            prof["derived"] = rot["derived"]
        # SAME_ACTION evidence, measured from the spec-wide parse rows.
        # Shipped as data, not applied here: the reference keeps every
        # id it saw, and the consumer decides how to count them, so the
        # classification can be inspected and overruled.
        _links = classify_cast_links(s.get("parses") or [])
        if _links["echo"] or _links["triggered"] or _links.get("pair"):
            prof["castLinks"] = {
                "echo": {str(b): a for b, a in _links["echo"].items()},
                "triggered": list(_links["triggered"]),
            }
            if _links.get("pair"):
                prof["castLinks"]["pair"] = [list(x) for x in _links["pair"]]
        # EMITTED ONLY IF SOMETHING READS IT.
        #
        # firstUse is 12.7% of the artifact - about a megabyte on the
        # 8.1 MB build - and NOTHING consumes it. Not the addon: no Lua
        # file mentions it. Not the tooling: the only references are
        # comments warning about its nested `samples` field, which is
        # the trap that made verify_hero_contract read a six-parse
        # cohort size and call it the spec total.
        #
        # It is not accidental. The generator keeps it deliberately as a
        # cheaper substitute for per-phase cast rates, which would
        # multiply the largest table in the file by the phase count. But
        # the consumer was never built, so every player downloads a
        # megabyte every week for a feature that does not exist.
        #
        # This is what the roadmap box asks for in so many words: keep
        # the ADDON payload compact, Blueprint retains the full dataset.
        # The raw data stays in the build cache under __acc_, so
        # `--emit-firstuse` brings it back with a re-emit rather than a
        # refetch, the day something reads it.
        if EMIT_FIRSTUSE and rot.get("firstUse"):
            prof["firstUse"] = rot["firstUse"]
        if rot.get("deaths"):
            prof["deaths"] = rot["deaths"]
        if rot.get("phases"):
            prof["phases"] = rot["phases"]
        if rot.get("openerAgree"):
            prof["openerAgree"] = rot["openerAgree"]
            prof["openerSamples"] = rot.get("openerSamples")
        if rot.get("trans"):
            prof["trans"] = rot["trans"]
        # Hero buckets. consensus() rebuilds the profile field by field,
        # so anything not copied here never reaches the data file - the
        # same trap the difficulty rung fell into.
        if rot.get("heroes"):
            keep = []
            for b in rot["heroes"]:
                if not b.get("sig") or not b.get("cpm"):
                    continue          # a bucket with no evidence is noise
                keep.append(b)
            # ONE BUCKET IS ENOUGH WHEN ITS TREE IS GROUND TRUTH.
            #
            # `>= 2` dropped every bucket unless two survived. A field of
            # 20 Flameshaper and 5 Chronowarden split correctly, but the
            # five sat below the cast-log cutoff, their bucket had no
            # casts, and the Flameshaper bucket went with it. Nine
            # profiles in the 2026-09-14 artifact lost a valid split
            # that way, and majority_tree_split emits one bucket by
            # design.
            #
            # A lone bucket is kept only when subTree is declared - read
            # from client trait data. An inferred lone bucket is exactly
            # the "build variant wearing a hero label" this file has
            # spent a season removing, so inference still needs two.
            if len(keep) >= 2 or (len(keep) == 1 and keep[0].get("subTree")):
                prof["heroes"] = keep
                if rot.get("heroUnknown"):
                    prof["heroUnknown"] = rot["heroUnknown"]
        if s.get("castSamples"):
            prof["castSamples"] = s["castSamples"]
        # Carried deliberately. This function rebuilds the profile field
        # by field, as the comment below says, so a value that is not
        # copied here never reaches the artifact however carefully it
        # was computed upstream.
        if s.get("castSkipped"):
            prof["castSkipped"] = s["castSkipped"]
        if s.get("cohort"):
            # Fourth field to need this line. consensus() rebuilds the
            # profile field by field, so provenance computed upstream
            # reaches the artifact only if it is copied here - which is
            # why select_cohort's docstring claimed for months that the
            # report was "written into the data" while the shipped file
            # contained zero occurrences of it.
            prof["cohort"] = s["cohort"]
        durs = sorted(s.get("durs") or [])
        if durs:
            # median resists one abnormally long or short sampled run
            prof["runSeconds"] = int(durs[len(durs) // 2])
        # consensus() rebuilds the profile field by field, so anything not
        # copied here is silently dropped - the difficulty rung has to
        # survive to the addon or the fallback is invisible to the user
        if s.get("difficulty"):
            prof["difficulty"] = s["difficulty"]
        keys = sorted(s.get("keys") or [])
        if keys:
            mid = len(keys) // 2
            prof["keystone"] = {
                "min": keys[0],
                "median": keys[mid] if len(keys) % 2
                          else (keys[mid - 1] + keys[mid]) / 2.0,
                "max": keys[-1],
                "samples": len(keys),
            }
        hp = s.get("_heal")
        if hp and hp.get("n") and (hp["total"] + hp["over"]) > 0:
            denom = hp["total"] + hp["over"]
            byid = {}
            # The healing table counts EVERY heal event: Atonement,
            # Leech, trinket procs, absorbs. The aggregate pct keeps all
            # of them - the addon's own recording counts them too, so
            # the comparison is symmetric. But byId feeds the "Most
            # wasted" row, whose implied advice is "press this
            # differently" - and Leech is not a button. Only abilities
            # the sampled players actually CAST (present in the cpm
            # consensus) can carry that advice.
            cast_ids = set((prof.get("cpm") or {}).keys())
            for sid, pair in hp["byId"].items():
                d2 = pair[0] + pair[1]
                # per-spell overheal is only meaningful above a floor;
                # a 12k-total utility heal at 100% over is noise
                if d2 > denom * 0.02 and str(sid) in cast_ids:
                    byid[str(sid)] = round(pair[1] / d2, 3)
            prof["overheal"] = {
                "pct": round(hp["over"] / denom, 3),
                "samples": hp["n"],
                "byId": byid,
            }
        # consensus() rebuilds the profile field by field, so a tank
        # block that is not copied here never reaches the data file no
        # matter how well it was fetched.
        tk = tank_profile(s.get("_tank"), s["class"], s["spec"])
        if tk:
            prof["tank"] = tk
        if s.get("topBuild"):
            prof["topBuild"] = s["topBuild"]
            prof["topBuildSource"] = _anon_name(s.get("topBuildSource"))
        if s.get("loadout"):
            prof["loadout"] = s["loadout"]
            prof["loadoutSource"] = _anon_name(s.get("loadoutSource"))
            if s.get("loadoutNodes"):
                prof["loadoutNodes"] = s["loadoutNodes"]
        if s.get("externals"):
            top_ext = [k for k, c in s["externals"].items() if c / n >= min_share]
            if top_ext:
                prof["externals"] = sorted(top_ext)
        for field in ("enchants", "gems", "items"):
            picked = {}
            for slot, counts in s[field].items():
                val, c = max(counts.items(), key=lambda kv: kv[1])
                if c / n >= min_share:
                    picked[slot] = val
            if picked:
                prof[field] = picked
        out[f"{spec_id}"] = prof
    if thin:
        log(f"  dropped {len(thin)} specs with under {min_samples} distinct players:")
        log("    " + ", ".join(sorted(thin)))
    if meta:
        out["__meta"] = meta
    return out


# WCL gear is an ordered array with no slot key; position is the slot.
WCL_SLOTS = ["head", "neck", "shoulder", "shirt", "chest", "waist", "legs",
             "feet", "wrist", "hands", "finger1", "finger2", "trinket1",
             "trinket2", "back", "mainhand", "offhand", "tabard"]
SKIP_SLOTS = {"shirt", "tabard"}


def aggregate_wcl_entry(specs, class_name, spec_name, entry):
    """WCL rankings embed combatantInfo when asked, so one query per spec
    yields talents and gear for that spec's best players."""
    key = f"{class_name}:{spec_name}"
    if (class_name, spec_name) in HEALER_SPECS:
        role = "healer"
    elif (class_name, spec_name) in TANK_SPECS:
        role = "tank"
    else:
        role = "dps"
    s = specs.setdefault(key, {
        "spec": spec_name, "class": class_name, "role": role,
        "samples": 0, "seen": set(), "runs": 0,
        "nodes": {}, "loadouts": {}, "hero": {},
        "enchants": {}, "gems": {}, "items": {},
    })
    s["runs"] += 1
    # Top parses are frequently "Anonymous", so name alone would collapse
    # several different players into one sample. The report+fight pair is
    # unique per parse.
    rep = entry.get("report") or {}
    who = "{}|{}|{}".format(entry.get("name"), rep.get("code"), rep.get("fightID"))
    if who in s["seen"]:
        return
    s["seen"].add(who)
    s["samples"] += 1

    # KEYSTONE LEVEL, for dungeons. WCL reports it on the ranking entry
    # as both hardModeLevel and bracketData - confirmed live on Altar of
    # Fangs, where the top Destruction parse came from a +18.
    #
    # Recorded rather than filtered on. The dungeon path asks for no
    # difficulty and takes WCL's ordering, which is by damage or healing
    # across every key level, so "top keys" is a correlation and not
    # something the query guarantees. A reference that says which keys
    # it came from can be checked; one that is described as "top keys"
    # because high keys usually win cannot. Raids carry the difficulty
    # rung for the same reason.
    lvl = entry.get("hardModeLevel")
    if lvl in (None, 0):
        lvl = entry.get("bracketData")
    try:
        lvl = int(lvl)
    except (TypeError, ValueError):
        lvl = None
    # Raid brackets are item-level buckets in the hundreds (292, 293),
    # not keystones. A key above 50 has never existed; anything larger
    # is a different number that happens to live in the same field.
    if lvl and 0 < lvl <= 50:
        s.setdefault("keys", []).append(lvl)

    # rankings carry talents/gear inline; combatantInfo is the nested form
    ci = entry.get("combatantInfo") or {}
    if isinstance(ci, str):
        try:
            ci = json.loads(ci)
        except Exception:
            ci = {}
    talents = entry.get("talents") or ci.get("talents") or []

    # Per-parse entry sets. The aggregate node counts below cannot be
    # un-mixed later: once talents are summed into a histogram the fact
    # that THIS player took THESE entries together is gone, and that
    # co-occurrence is exactly what separates the hero trees.
    pset = parse_entry_set(entry)
    if pset:
        s.setdefault("parseSets", []).append(pset)
        s.setdefault("parseKeys", []).append(who)
        # Keep each parse's full loadout alongside its entry set. The
        # spec-wide topBuild is ONE parse's exact build, and which hero
        # tree that parse played is a coin flip - so a Voidweaver player
        # could be handed an Archon import string under a heading that
        # said the comparison was Voidweaver. Per-hero builds are chosen
        # from these once the clusters are known.
        s.setdefault("parseBuilds", []).append(
            {"talents": list(talents or []), "source": entry.get("name")})

    # The consensus tells you what to change; the top parse's exact build
    # is what an import string has to reproduce. Keep the best one whole.
    if not s.get("topBuild") and talents:
        build = []
        for t in talents:
            tid = t.get("talentID") or t.get("guid") or t.get("id")
            if tid:
                build.append({"e": tid, "r": t.get("points", 1)})
        if build:
            s["topBuild"] = build
            s["topBuildSource"] = entry.get("name")
    gear = entry.get("gear") or ci.get("gear") or []

    for t in talents:
        tid = t.get("talentID") or t.get("guid") or t.get("id")
        if tid:
            pts = t.get("points", 1)
            key = f"{tid}:{pts}" if pts and pts > 1 else str(tid)
            s["nodes"][key] = s["nodes"].get(key, 0) + 1

    for idx, g in enumerate(gear):
        slot = WCL_SLOTS[idx] if idx < len(WCL_SLOTS) else f"slot{idx}"
        if slot in SKIP_SLOTS:
            continue
        gid = g.get("id")
        # id 0 means the slot is empty (no offhand, no shirt)
        if gid and str(gid) != "0":
            _bump(s["items"], slot, int(gid) if str(gid).isdigit() else gid)
        ench = g.get("permanentEnchant")
        if ench:
            _bump(s["enchants"], slot, int(ench) if str(ench).isdigit() else ench)
        for gem in g.get("gems") or []:
            gemid = gem.get("id") if isinstance(gem, dict) else gem
            if gemid:
                _bump(s["gems"], slot, int(gemid) if str(gemid).isdigit() else gemid)

    for b in entry.get("externalBuffs") or []:
        if b.get("name"):
            s.setdefault("externals", {})
            s["externals"][b["name"]] = s["externals"].get(b["name"], 0) + 1


# Healers rank on hps, not dps - querying every spec with "dps" would
# silently return zero for a third of the game.
TANK_SPECS = {
    ("Death Knight", "Blood"), ("Druid", "Guardian"), ("Monk", "Brewmaster"),
    ("Paladin", "Protection"), ("Warrior", "Protection"),
    ("Demon Hunter", "Vengeance"),
}

HEALER_SPECS = {
    ("Druid", "Restoration"), ("Monk", "Mistweaver"), ("Paladin", "Holy"),
    ("Priest", "Holy"), ("Priest", "Discipline"), ("Shaman", "Restoration"),
    ("Evoker", "Preservation"),
}


def metric_for(class_name, spec_name, override=None):
    if override and override != "auto":
        return override
    return "hps" if (class_name, spec_name) in HEALER_SPECS else "dps"


OPENER_LEN = 20


def fetch_heal_for(w, entry):
    """Overheal profile for one top healer parse."""
    rep = entry.get("report") or {}
    code, fight_id = rep.get("code"), rep.get("fightID")
    if not code or fight_id is None:
        return None
    fight, details = w.combatant_info(code, fight_id, quiet=True)
    if not fight:
        return None
    src = w.resolve_source_id(details, entry.get("name"),
                              entry.get("class") or entry.get("type"))
    if not src:
        return None
    return w.healing_table(code, fight, src, quiet=True)


def fetch_tank_for(w, entry, buttons):
    """Mitigation, damage taken and self-healing for one tank parse.

    One combatant_info round trip serves both tables, unlike the healer
    path which resolves the source again in fetch_heal_for. At two
    tank-relevant tables per parse across six specs and every encounter,
    the duplicate lookup is minutes of a build that already takes hours.

    Returns None when tank_tables has nothing, because self-healing
    without a damage-taken denominator is not a smaller answer.
    """
    rep = entry.get("report") or {}
    code, fight_id = rep.get("code"), rep.get("fightID")
    if not code or fight_id is None:
        return None
    fight, details = w.combatant_info(code, fight_id, quiet=True)
    if not fight:
        return None
    src = w.resolve_source_id(details, entry.get("name"),
                              entry.get("class") or entry.get("type"))
    if not src:
        return None
    rec = w.tank_tables(code, fight, src, buttons, quiet=True)
    if not rec:
        return None
    # Self-healing, restricted to what landed on the tank themselves.
    # An empty result here is NOT reported as zero: every tank spec in
    # the game heals itself, so nothing coming back means the query or
    # the log failed, and a reference that says "the field self-heals
    # for 0% of damage taken" would be a confident wrong answer of
    # exactly the kind this addon exists to avoid. It is left absent and
    # counted, so the build log can say how often it happened.
    try:
        heal = w.healing_table(code, fight, src, quiet=True, target_id=src)
    except Exception:                                 # noqa: BLE001
        heal = None
    if heal and heal.get("total", 0) > 0:
        rec["selfHealing"] = heal["total"]
    return rec


def merge_tank(prof, t):
    """Accumulate tank measures across sampled parses.

    Uptime is weighted by fight length rather than averaged per parse,
    so a 90-second pull does not carry the same weight as a nine-minute
    one.

    A button contributes only to its OWN denominator, and only from
    parses where it was seen up at all. A buff table cannot tell "took
    the talent and never pressed it" apart from "did not take it", and
    folding untalented parses in would report the field pressing a
    button badly when the field simply does not run it. The per-button
    sample count travels with the number so the gap is visible.
    """
    if not t:
        return
    secs = int(t.get("seconds") or 0)
    if secs <= 0:
        return
    agg = prof.setdefault("_tank", {
        "taken": 0, "seconds": 0, "n": 0,
        "selfHeal": 0, "healTaken": 0, "healParses": 0, "mit": {},
    })
    agg["taken"] += t.get("damageTaken", 0)
    agg["seconds"] += secs
    agg["n"] += 1
    for bid, pct in (t.get("mitigation") or {}).items():
        cur = agg["mit"].setdefault(str(bid), {"up": 0.0, "secs": 0, "n": 0})
        cur["up"] += pct * secs
        cur["secs"] += secs
        cur["n"] += 1
    if t.get("selfHealing"):
        # DENOMINATOR MUST MATCH THE NUMERATOR'S PARSES. Dividing self
        # healing by damage taken across ALL parses, when the healing
        # table only came back for some of them, understates the ratio
        # by however many parses lost their heal query - the same
        # mismatch that made the hero-segmented overheal reference
        # wrong, arriving from the other direction.
        agg["selfHeal"] += t["selfHealing"]
        agg["healTaken"] += t.get("damageTaken", 0)
        agg["healParses"] += 1


def tank_profile(acc, class_name=None, spec_name=None):
    """Turn a _tank accumulator into the emitted block. ONE definition,
    called from both the spec path and the per-hero-bucket path, because
    two implementations of one comparison is how BuildDiff and Compare
    ended up reporting 23 talent differences that did not exist."""
    if not acc or not acc.get("n") or acc.get("seconds", 0) <= 0:
        return None
    out = {
        "samples": acc["n"],
        "seconds": int(acc["seconds"]),
        "dtps": round(acc["taken"] / acc["seconds"], 1),
    }
    mit = {}
    for bid, m in acc["mit"].items():
        if m["secs"] > 0:
            mit[bid] = {"pct": round(m["up"] / m["secs"], 3),
                        "samples": m["n"]}
    if mit:
        out["mitigation"] = mit
    if acc.get("healParses") and acc.get("healTaken", 0) > 0:
        out["selfHealing"] = {
            "pct": round(acc["selfHeal"] / acc["healTaken"], 3),
            "samples": acc["healParses"],
        }
    if class_name and spec_name:
        # THE BUTTON-TO-AURA MAP TRAVELS WITH THE DATA. The addon has to
        # measure the player's own uptime against the same auras this
        # was measured against; if it keeps its own copy of these ids,
        # that copy is a second source of truth for one fact and it
        # drifts on the first patch that renumbers a buff. Shipping it
        # means a rebuild fixes both sides at once.
        buttons = {str(b["id"]): b["auras"]
                   for b in tank_buttons(class_name, spec_name)}
        if buttons:
            out["buttons"] = buttons
    return out


def merge_heal(prof, h):
    """Accumulate overheal across sampled parses. Stored as ratios, not
    raw numbers: absolute healing depends on raid damage taken, the
    ratio does not."""
    if not h:
        return
    agg = prof.setdefault("_heal", {"total": 0, "over": 0, "byId": {}, "n": 0})
    agg["total"] += h.get("total", 0)
    agg["over"] += h.get("over", 0)
    agg["n"] += 1
    for sid, pair in (h.get("byId") or {}).items():
        cur = agg["byId"].setdefault(int(sid), [0, 0])
        cur[0] += pair[0]
        cur[1] += pair[1]


def fetch_casts_for(w, entry, limit=OPENER_LEN, cofire_out=None, gaps_out=None,
                    life_out=None, timelines=False, boss_out=None):
    """One top parse's cast sequence. Ranking entries have no sourceID,
    so resolve it from playerDetails first."""
    # SEVEN, NOT FOUR.
    #
    # This function used to return four values and grew to seven; the
    # early exits were never updated. The caller unpacks seven, so every
    # one of them raised
    #   ValueError: not enough values to unpack (expected 7, got 4)
    # and was caught by the caller's per-parse guard as "cast fetch
    # failed for one parse". It appeared several HUNDRED times in the
    # 2026-09-12 refresh and was carried in the handoff as an
    # undiagnosed API shape problem for weeks.
    #
    # It was never the API. These are this function's own three ways of
    # saying "nothing to fetch here", and each one cost a cast log and
    # reported a mystery instead of the reason. 66 buckets shipped
    # under five cast logs partly because of it.
    #
    # `miss(why)` keeps the arity right and returns the reason, so the
    # caller can say which of the three happened rather than printing a
    # Python exception at an operator.
    def miss(why):
        return None, None, None, None, None, None, why

    rep = entry.get("report") or {}
    code, fight_id = rep.get("code"), rep.get("fightID")
    if not code or fight_id is None:
        return miss("no report code")
    fight, details = w.combatant_info(code, fight_id, quiet=True)
    if not fight:
        return miss("fight not readable")
    src = w.resolve_source_id(details, entry.get("name"),
                              entry.get("class") or entry.get("type"))
    if not src:
        return miss("player not found in the fight")
    events = w.casts(code, fight, src, quiet=True) or []

    seq, counts, trans = [], {}, {}
    # WHEN, not just how often.
    #
    # Cast rate says an ability was used four times a minute and cannot
    # say whether the first one landed at 8 seconds or at 41. For a
    # cooldown that is the whole question, and it is the largest gap in
    # the comparison as it stands: the timestamps have been fetched all
    # along and thrown away at this line.
    #
    # Measured from the fight's own start, so it survives being compared
    # across parses of different lengths.
    start_ms = fight.get("startTime") or 0
    first_at = {}
    prev, prev_ts = None, None
    # SAME-MILLISECOND CO-FIRING, the evidence for SAME_ACTION.
    #
    # One press can log two ids: Verdant Embrace writes 360995 and then
    # 361195 in the same millisecond. A proc can ride along with several
    # different presses. Neither is a decision the player made, and a
    # rate comparison that counts them as decisions double-counts or
    # invents a button. This records, per id, how often it landed in the
    # same millisecond AFTER another id - by partner ("after") and at
    # all ("any") - so classify_cast_links can decide from the whole
    # cohort. Strictly the same millisecond: a trigger logged a few ms
    # late is not caught, which can only under-merge, never over-merge.
    # Filled only when the caller passes cofire_out; the return value
    # is unchanged (test_castfetch pins its seven-value arity).
    co_n, co_after, co_any = {}, {}, {}
    grp_ts, grp_ids = None, []
    # NEAR, NOT ONLY THE SAME MS (DE2): per id, how many of its events land
    # within LINK_NEAR_MS after the previous cast of ANOTHER id. A proc
    # logged a few ms after its trigger (Twin Flame: 5177 of 5194 within
    # 150 ms in the E1 cache, 1 in the same ms) is invisible to `any`.
    co_near = {}
    last_ev, last_other = None, None      # (ts, aid); last_other: newest event of an id != last_ev's
    # THE CLIENT'S PRESS RULE (ruling 15.3, castRule 2): a same-id event
    # within 150 ms of the last COUNTED event is one press, as Rotation.lua's
    # NoteCast keeps it. cpm, first_at, the opener seq and trans read only
    # counted events; cofire (and `life`) stay raw.
    import casts as _casts
    _cast_ev = [e for e in events if WCL.is_cast_event(e) and e.get("abilityGameID")]
    _counted = dict(zip(map(id, _cast_ev), _casts.count_presses(_cast_ev)))
    for e in events:
        if not WCL.is_cast_event(e):
            continue
        aid = e.get("abilityGameID")
        if not aid:
            continue
        # Off-GCD casts (trinkets, racials, on-use) go out alongside a GCD
        # ability and shouldn't occupy an opener slot - otherwise the
        # reference sequence lists a trinket as step 2 and every later
        # position is compared against the wrong ability.
        ts = e.get("timestamp")
        if cofire_out is not None:
            co_n[aid] = co_n.get(aid, 0) + 1
            if ts is not None and ts == grp_ts:
                partners = {x for x in grp_ids if x != aid}
                if partners:
                    co_any[aid] = co_any.get(aid, 0) + 1
                    row = co_after.setdefault(aid, {})
                    for x in partners:
                        row[x] = row.get(x, 0) + 1
                grp_ids.append(aid)
            else:
                grp_ts, grp_ids = ts, [aid]
            if ts is not None:
                ref = last_ev if (last_ev is not None and last_ev[1] != aid) else last_other
                if ref is not None and 0 <= ts - ref[0] <= LINK_NEAR_MS:
                    co_near[aid] = co_near.get(aid, 0) + 1
                if last_ev is not None and last_ev[1] != aid:
                    last_other = last_ev
                last_ev = (ts, aid)
        if not _counted.get(id(e), True):
            continue
        off_gcd = (prev_ts is not None and ts is not None
                   and (ts - prev_ts) < 300)
        if not off_gcd and len(seq) < limit:
            seq.append(aid)
        if ts is not None:
            prev_ts = ts
        counts[aid] = counts.get(aid, 0) + 1
        if ts is not None and aid not in first_at:
            first_at[aid] = max(0.0, (ts - start_ms) / 1000.0)
        # what follows what: immune to one extra filler shifting positions
        if prev is not None:
            trans.setdefault(prev, {})
            trans[prev][aid] = trans[prev].get(aid, 0) + 1
        prev = aid

    # Deaths, from the source id this call already resolved. Folded in
    # here rather than given its own fetcher because resolving the
    # player costs a combatant_info round trip, and doing it twice per
    # parse is minutes across a build of this size.
    try:
        deaths = w.deaths_for(code, fight, src)
    except Exception:                                     # noqa: BLE001
        deaths = None

    # PHASE BOUNDARIES, seconds from this fight's own start.
    #
    # Warcraft Logs defines the phase LIST per encounter, not per fight
    # (Report.phases -> EncounterPhases{encounterID, phases}), and a
    # fight's phaseTransitions reference those ids. So phase 2 means the
    # same thing in every parse of the same boss, which is what makes
    # taking a median across parses meaningful rather than an average of
    # different things.
    #
    # Boundaries only. Splitting the reference's CAST RATES by phase
    # would multiply the largest table in the file by the phase count,
    # on a file every user downloads weekly, and `firstUse` already
    # carries most of what per-phase rates would say. The boundaries are
    # a handful of numbers and they are the part the addon cannot get on
    # its own: it knows when the player cast and died, and nothing about
    # the fight's structure.
    phases = {}
    for pt in (fight.get("phaseTransitions") or []):
        if not isinstance(pt, dict):
            continue
        pid, pts = pt.get("id"), pt.get("startTime")
        if pid is None or pts is None:
            continue
        # A phase can be re-entered on some fights. The FIRST entry is
        # the boundary a reader means by "phase 2 starts at".
        key = str(int(pid))
        if key not in phases:
            phases[key] = max(0.0, (pts - (fight.get("startTime") or 0)) / 1000.0)

    dur = max(1.0, (fight.get("endTime", 0) - fight.get("startTime", 0)) / 1000.0)
    cpm = {k: round(v * 60.0 / dur, 2) for k, v in counts.items()}

    # Sanity check the RESULT, not just the inputs. Nobody casts three
    # times a second, and nobody plays a 23-minute key at four casts a
    # minute - but both are what you get when the sample window and the
    # duration disagree, and neither raises. This is the check that would
    # have caught a truncated cast list dividing by a full run.
    total_cpm = sum(cpm.values())
    if total_cpm and (total_cpm < 8 or total_cpm > 180):
        # Name the ids carrying it: 52 of these on the 10-17 build, all
        # Demon Hunter, and the line alone could not say whether that was
        # a fast spec or one press logging two ids. audit_cast_rates.py
        # reads the cache for the rest.
        top3 = ", ".join(f"{a} {r:.0f}" for a, r in
                         sorted(cpm.items(), key=lambda kv: -kv[1])[:3])
        log(f"    IMPLAUSIBLE cast rate: {total_cpm:.1f}/min over {dur:.0f}s "
            f"from {len(events)} events - sample and duration disagree"
            f" (top ids/min: {top3})")
    # Duration was computed and discarded. It matters for Mythic+: enemy
    # forces are effectively fixed, so the TOTAL casts over a run is close
    # to invariant while the clock is not - a fast group finishes in 20
    # minutes and a slow one in 30, which moves casts-per-minute without
    # anybody playing differently. Keeping the reference run length lets
    # the addon compare totals for keys instead of rates.
    if cofire_out is not None:
        cofire_out["n"] = co_n
        cofire_out["after"] = co_after
        cofire_out["any"] = co_any
        cofire_out["near"] = co_near
    # CASTING GAPS, counted the client's way (ruling 007, R3): seconds in
    # gaps over 2 s, a minute of fight, from this log's whole cast
    # lifecycle - gaps.py is the client's rule transcribed, and replaying
    # the owner's logged pulls through the addon's own code matched it.
    # Warcraft Logs has no failed casts, so they are inferred the
    # measured way (gaps.infer_failed). Filled only when asked, so the
    # seven return values stay as they are.
    if gaps_out is not None:
        gaps_out.update(log_gap_rate(events, start_ms, dur, deaths=deaths))
    # The log's compact cast lifecycle for the build cache (set B, DE8),
    # with the first death on the same clock (ms from the start, or None).
    if life_out is not None:
        life_out.update(encode_life(events, start_ms))
        first = (deaths or {}).get("firstAt") if isinstance(deaths, dict) else None
        life_out["death"] = int(round(first - start_ms)) if isinstance(first, (int, float)) else None
        # COOLDOWN TIMELINES (--timelines, spec research, Dec 25): uptime
        # from the Buffs summary table, the bars from the Buffs event list
        # (only the ids the bars need), every death's time and cause, on the
        # same clock; the boss's own casts once per kill. Cache only.
        if timelines:
            try:
                bt = w.buffs_table(code, fight, src)
            except Exception as exc:                      # noqa: BLE001
                log(f"    buffs table failed for one parse: {type(exc).__name__}: {exc}")
                bt = None
            ids = timeline_bar_ids(bt, events)
            life_out["uptime"] = encode_uptime(bt, ids)
            try:
                be = w.buff_events(code, fight, src, ids)
            except Exception as exc:                      # noqa: BLE001
                log(f"    buff events failed for one parse: {type(exc).__name__}: {exc}")
                be = None
            life_out["buffs"] = encode_bars(be, start_ms, src, ids, fight.get("endTime"))
            if not _TIMELINE_SHAPE_SAID:
                _TIMELINE_SHAPE_SAID.append(True)
                # the table's groups (defensive, movement...) and its Source
                # column are unverified: its first aura's keys say (LATER 5.5)
                rows = (bt or {}).get("auras") or (bt or {}).get("entries") if isinstance(bt, dict) else None
                first = rows[0] if isinstance(rows, list) and rows and isinstance(rows[0], dict) else None
                log("    timelines: the first Buffs table's keys: %s; an aura's keys: %s; %d buff events"
                    % (sorted(bt.keys()) if isinstance(bt, dict) else bt, sorted(first.keys()) if first else None,
                       len(be or ())))
            if isinstance(deaths, dict) and isinstance(deaths.get("list"), list):
                life_out["deaths"] = death_list(
                    [{"timestamp": t, "killingBlow": {"guid": a}} for t, a in deaths["list"]], start_ms)
            # the casts in the 10 s before the fight starts: a potion
            # before the pull (owner, Dec 27; itemburst.py's prePot)
            try:
                pre = w.pre_casts(code, fight, src) if TIMELINE_PRE and hasattr(w, "pre_casts") else None
            except Exception as exc:                      # noqa: BLE001
                log(f"    casts before the pull failed for one parse: {type(exc).__name__}: {exc}")
                pre = None
            if pre:
                life_out["pre"] = encode_life([e for e in pre if e.get("type") == "cast"], start_ms)
            collect_boss(w, code, fight, boss_out)
    return seq, cpm, trans, dur, first_at, deaths, phases



# ============================================================
# Hero talent trees
# ============================================================
# A spec has two hero trees and a player picks one. They are not a
# style difference: they add different abilities and change how the
# shared ones are used. Aggregating both into one profile produces a
# reference nobody plays - a rate halfway between two real rates - and
# on encounters where one tree dominates the sample it produces a
# reference from players who do not share the reader's build at all.
#
# We do not need a static id->tree map to separate them. Verified
# against a live 12.1.0 client across Priest, Warlock, Mage and Druid:
# the two trees' entry ids are completely DISJOINT - no build carries
# entries from both. So the split is discoverable from the parses
# themselves by co-occurrence, and the ids Warcraft Logs reports for a
# parse's talents are the same Blizzard entry ids the game client uses,
# which is what lets the addon match its own tree against what we emit.
#
# Naming is left to the client. GetSubTreeInfo knows what the player's
# tree is called, in their locale, on the current patch. A name shipped
# in a data file could only go stale.

def hero_tree_of(entry, entry_to_subtree=None):
    """The hero tree of a ranking entry, or None if it cannot be known.

    RESOLVED FROM THE PARSE'S TALENT ENTRIES, VIA parse_entry_set.
    #
    An earlier version of this read `talentLoadout.heroSubTreeId` and
    claimed the hero tree "already arrives on every ranking entry".
    It does not. That shape came from the offline self-test fixture,
    not from the API: a real ranking entry carries `talents`, a list of
    `talentID`/`points`, and no talentLoadout at all. Every parse
    therefore resolved to None, `select_stratified` kept nothing, and a
    live smoke test on encounter 3497 reported "no parse carries a hero
    tree (25 of 25 unattributable)" and aggregated zero specs.

    Two lessons, both worth keeping. A fixture is not a contract - the
    self-test proved the code paths ran, which is all it claims to do.
    And there was already a working extractor for exactly this:
    `parse_entry_set` handles `talents`, the `guid` and `id` spellings,
    and combatantInfo arriving as a JSON string. Writing a second one
    was how the shape got invented.

    SimC trait data, not WCL's own naming, because WCL mislabels at
    least one Demon Hunter tree - and this is the same signal
    `assign_hero_trees` uses to build the buckets, so stratification
    and bucketing cannot disagree.
    """
    table = (TRAIT_ENTRY_SUBTREE if entry_to_subtree is None
             else entry_to_subtree)
    if not table or not entry:
        # parse_entry_set assumes a dict, and it is used in three other
        # places that have never needed a None guard. Handling it here
        # rather than widening a proven function's contract.
        return None

    # PLURALITY, AND A TIE IS NOT EVIDENCE. Copied deliberately from
    # assign_hero_trees, which is what builds the buckets. An earlier
    # version here required unanimity, so one stray entry - a choice
    # node, slightly stale trait data - marked a parse unattributable
    # that the bucketer places without hesitation. Two rules for the
    # same question is how stratification and bucketing end up
    # disagreeing about the same parse.
    counts = {}
    for eid in parse_entry_set(entry) or ():
        sub = table.get(eid)
        if sub:
            counts[sub] = counts.get(sub, 0) + 1
    if not counts:
        return None                       # no hero talents: cannot say
    top = max(counts.values())
    winners = [k for k, v in counts.items() if v == top]
    if len(winners) != 1:
        return None                       # a tie is not evidence
    return winners[0]


def select_stratified(rankings, per_tree, max_rank=None,
                      entry_to_subtree=None):
    """Top `per_tree` of EACH hero tree, instead of top N of the field.

    Coverage has been about 15% because hero segmentation was a
    by-product: take the top 25 of a spec, and if the field converges on
    one tree you get one bucket and the comparison goes hero-blind. On
    Priest Shadow that is 1 encounter in 19. Stratifying makes two
    buckets the default rather than the exception.

    Free for BUILDS. `characterRankings` returns the whole ranked list in
    one query and the caller then does `allr[:n]`, so choosing
    differently from the same list costs no API time at all.

    NOT free for CAST LOGS. Each of those is a separate events download,
    which is where the hours go, so `per_tree` there is a real budget
    decision and halving it to keep the cost flat shrinks each field.
    A smaller field is easier to sit outside of, which raises the false
    positive rate - measure that with evaluate_holdout.py before
    adopting it rather than assuming it is fine.

    DEPTH IS THE PRICE AND IT MUST BE RECORDED. Where one tree is 95% of
    the field, the minority tree's 25th player may sit at rank 600. That
    is still the best available parse OF THAT TREE, which is a fairer
    comparison than a blend of two rotations - but it is not the same
    population as the majority bucket beside it, and a reader comparing
    the two deserves to know. `--trim-top`'s own help says a filter that
    reshapes data on a hunch is worse than none; the difference here is
    that the reshaping is reported.

    Returns (picked, report). `picked` is a flat list in ranking order,
    so downstream code that assumes the list descends the field still
    holds. `report` maps tree id -> dict(count, deepest_rank, short).
    """
    per_tree = max(0, int(per_tree or 0))
    picked_by_tree, deepest = {}, {}
    unattributed = 0
    order = []

    for i, e in enumerate(rankings or []):
        if max_rank is not None and i >= max_rank:
            break
        tree = hero_tree_of(e, entry_to_subtree)
        if tree is None:
            # A private, anonymised or combatant-info-less parse cannot
            # be attributed to a tree. It is NOT dropped silently - it is
            # counted, because "we sampled 50 and 12 had no loadout" is
            # the kind of fact that explains a thin bucket later.
            unattributed += 1
            continue
        lst = picked_by_tree.setdefault(tree, [])
        if len(lst) < per_tree:
            lst.append(e)
            deepest[tree] = i + 1
            order.append((i, e))

    order.sort(key=lambda p: p[0])
    picked = [e for _, e in order]

    report = {}
    for tree, lst in picked_by_tree.items():
        report[tree] = {
            "count": len(lst),
            "deepest_rank": deepest.get(tree, 0),
            "short": len(lst) < per_tree,
        }
    # HOW DEEP WE LOOKED, AND WHETHER ONE TREE IS THE ANSWER.
    #
    # Plenty of specs take one hero tree for raiding and one for Mythic+.
    # For those, finding a single tree is not a shortfall - it is what
    # the field does - and the emitter already handles it by emitting no
    # split, which the addon reads as hero-specific with the full sample
    # kept.
    #
    # What separates "the field plays one tree" from "we sliced too
    # shallow" is the depth searched, so it is recorded rather than
    # inferred. A second tree absent from six hundred ranked parses is a
    # statement about raiding; absent from fifty it was an artefact of
    # the truncation.
    searched = min(len(rankings or []),
                   max_rank if max_rank is not None else len(rankings or []))
    return picked, {
        "trees": report,
        "trees_found": len(report),
        "single_tree": len(report) == 1,
        "searched": searched,
        "exhausted": max_rank is None or len(rankings or []) <= max_rank,
        "unattributed": unattributed,
        "available": len(rankings or []),
        "per_tree": per_tree,
    }


# HOW DEEP A STRATIFIED REQUEST HAS TO LOOK.
#
# The ranked list arrives whole in one query and the caller then does
# `allr[:n]`, so `n` is a client-side truncation, not a request size.
# Unstratified that is fine: `per_spec * COHORT_REQUEST_MULTIPLE` is 50
# for a cohort of 25, and the top 25 of a field are in the top 50 by
# definition.
#
# Stratified it is not fine. To fill 25 of a tree that is 5% of the
# field you have to see about 500 entries. Truncating at 50 returns 2
# or 3 of that tree, the bucket ships short, the artifact reports the
# shortfall honestly, and the cause looks like "not enough logs exist"
# when it was a slice taken too shallow.
#
# Bounded, not unbounded. At some depth you stop sampling the top of a
# field and start sampling the middle of it, which is a different
# population and a Phase 4 decision - the same argument `cast_budget`
# already makes for the cast walk. The bound is explicit and the depth
# actually used is recorded per tree.
STRAT_DEPTH_MULTIPLE = 12


def strat_depth(per_tree, trees=2):
    """Client-side truncation for a stratified request."""
    per_tree = max(0, int(per_tree or 0))
    if not per_tree:
        return 0
    return per_tree * max(1, int(trees)) * STRAT_DEPTH_MULTIPLE


def trees_present(entries, min_each=1, entry_to_subtree=None):
    """How many hero trees have at least `min_each` usable parses.

    The difficulty ladder used to accept a rung on the spec's TOTAL
    count, which is the right test when the cohort is the top N of a
    field and the wrong one when it is the top N of each tree: sixty
    mythic parses that are all one tree satisfy `min_parses` and then
    stratify into a single bucket, leaving the comparison hero-blind on
    exactly the fight the stratification was meant to fix. Stepping
    down a difficulty usually finds the other tree, because the
    minority tree is minority at the top and ordinary further down.
    """
    counts = {}
    for e in entries or []:
        t = hero_tree_of(e, entry_to_subtree)
        if t is not None:
            counts[t] = counts.get(t, 0) + 1
    return sum(1 for n in counts.values() if n >= min_each)


def hero_verdict(placed, total, trees_found, searched=None,
                 exhausted=True):
    """Why this profile has the hero split it has. Three answers.

    The roadmap asks for an invariant: for any profile whose class has
    hero trees, at least one parse must belong to a known hero tree, or
    flag the profile hero-unidentifiable AT BUILD TIME. Demon Hunter
    Devourer on Ula'tek has 19 cast-rate entries and not one belongs to
    either tree - 17 of the player's absent, 33 of the other's absent -
    so hero identification can never succeed there no matter how the
    parses are sampled. Today that reaches the user as a silent "not
    scored" they have to report.

    Three outcomes, and the point is that they stop looking alike:

      "split"          two trees placed. Normal.
      "converged"      the trait data placed these parses and they play
                       ONE tree. A fact about the field, not a gap:
                       plenty of specs take one tree for raiding and
                       one for Mythic+. The emitter writes no split and
                       the addon keeps the whole sample, which is the
                       right comparison.
      "unidentifiable" the trait data could place (almost) nothing, so
                       no tree can be named for anyone. This is the one
                       worth a warning before shipping.

    `placed` is how many parses the trait data could attribute, BEFORE
    min_per_tree discards the ones that did not clear it - the number
    that says whether identification was possible, not whether it was
    useful. `searched`/`exhausted` come from the stratified report: a
    single tree found in a truncated slice is not yet a converged field.
    """
    total = int(total or 0)
    placed = int(placed or 0)
    if total <= 0:
        return "unidentifiable"
    if placed < total / 2.0:
        return "unidentifiable"
    # Half is the same bar the emitter already uses to decide that "no
    # second tree" is a finding rather than an absence of evidence.
    if trees_found >= 2:
        return "split"
    # One tree placed from a slice we know was cut short is not yet a
    # claim about the field - it is the depth talking. Kept distinct so
    # a shallow build cannot be read as a converged one.
    if searched is not None and not exhausted:
        return "unidentifiable"
    return "converged"


def cohort_keep(per_spec, per_tree):
    """How many parses the cohort filter may keep.

    Extracted because this was wrong in a way no test could see - the
    third time today a rule inside build_reference_wcl went wrong
    unobserved. select_cohort both filters and CAPS, so capping at
    per_spec before stratifying threw the deep slice away: a live run
    asked for 600 ranks and reported "1 tree(s) from 25 searched".

    Stratified, the per-tree quota is the only cap that should apply, so
    the cohort keeps the whole searched depth.
    """
    return strat_depth(per_tree) if per_tree else per_spec


def rung_acceptable(entries, min_parses):
    """Is this difficulty rung good enough to stop the ladder?

    Split out so the rule is testable, the same reason cast_budget is.
    It was briefly wrong in a way no test could see, because the
    decision lived inside a function that needs a live API.

    PARSES, NOT TREES. The wrong version required two hero trees before
    accepting a rung, so a spec that takes one tree for raiding sent the
    ladder from mythic down to heroic down to normal hunting a tree
    nobody plays - trading the best available field for a weaker one and
    finding nothing. One tree is a fact about the field, and the emitter
    already handles it by emitting no split, which the addon reads as
    hero-specific with the whole sample kept.
    """
    return bool(entries) and len(entries) >= min_parses


def cast_budget(available, want):
    """How far down the ranking the cast walk may go to reach `want`.

    Split out so the bound is testable. The walk itself needs the
    network, but the thing that can silently go wrong is this number:
    too small and private logs still cost samples, too large and the
    generator quietly stops sampling the top of the field and starts
    sampling the middle of it, which is a different reference
    population and a decision nobody made.

    Three times the request, or five extra, whichever is larger, capped
    by what actually exists.
    """
    if want <= 0:
        return 0
    return min(available, max(want * 3, want + 5))


HERO_MIN_PARSES = 5      # below this, a bucket is emitted but marked thin
MIN_HERO_SIG = 3         # unused since the 2026-08-29 revert; kept for the retry


def parse_entry_set(entry):
    """The talent entry ids for one sampled parse."""
    ci = entry.get("combatantInfo") or {}
    if isinstance(ci, str):
        try:
            ci = json.loads(ci)
        except Exception:
            ci = {}
    out = set()
    for t in (entry.get("talents") or ci.get("talents") or []):
        tid = t.get("talentID") or t.get("guid") or t.get("id")
        if tid:
            try:
                out.add(int(tid))
            except (TypeError, ValueError):
                pass
    return out


def assign_hero_trees(parse_sets, entry_to_subtree):
    """Group parses by their ACTUAL hero tree, from client data.

    cluster_hero_trees infers a split from the parses alone: take
    entries held by some-but-not-all of the field, seed on two that
    never co-occur, and grow by co-occurrence. It has no idea what a
    hero tree IS, so it splits on whatever divides the field most
    cleanly - and a cross-check against SimC's trait data showed that
    242 of 382 shipped signatures contain no hero-tree entry at all.
    Those buckets are build variants wearing a hero tree's label, and
    the addon has been matching the player's real hero tree against
    them.

    Where the inference did find hero talents it was right: 136 of 382
    mapped to exactly one tree, and the four mixed cases had a decisive
    majority. The method was sound and unanchored. This anchors it.

    Returns {sub_tree_id: [parse index, ...]} or {} when the data
    cannot say - never a guess.
    """
    if not entry_to_subtree:
        return {}
    groups = {}
    for i, ps in enumerate(parse_sets):
        counts = {}
        for e in ps:
            sub = entry_to_subtree.get(e)
            if sub:
                counts[sub] = counts.get(sub, 0) + 1
        if not counts:
            continue                      # no hero talents: cannot say
        top = max(counts.values())
        winners = [k for k, v in counts.items() if v == top]
        if len(winners) != 1:
            continue                      # a tie is not evidence
        groups.setdefault(winners[0], []).append(i)
    return groups


# THE FLOOR FOR BEING A REFERENCE AT ALL.
#
# Was 2, which is not a population - it is two people. A live fetch of
# Priest Shadow on The Lost Explorers came back 25 Archon to 2
# Voidweaver, and at a floor of 2 that emits a Voidweaver bucket whose
# p10-p90 and MAD are computed from a sample of two. A Voidweaver player
# would then be scored against it, which is worse than the hero-blind
# state stratification was meant to fix: hero-blind at least says "not
# scored".
#
# 5 because that is the number the rest of the engine already uses for
# "enough to say something": cpmDist is not emitted below five
# observations, and NS.Confidence calls anything under five samples
# "low". A floor that disagrees with the thresholds downstream would
# just move the argument somewhere harder to see.
#
# The minority tree is not thrown away by this - heroPopulation carries
# its count regardless, so the addon can say "2 of 27 reference players
# run Voidweaver" and explain why the figures use the whole field.
MIN_PARSES_PER_HERO_TREE = 5


def hero_split_from_trees(parse_sets, entry_to_subtree,
                          min_per_tree=MIN_PARSES_PER_HERO_TREE):
    """Hero groups as signature lists, shaped like cluster_hero_trees.

    Only returns a split when at least two trees clear min_per_tree. A
    field that is 14 Archon and 1 Voidweaver is not two buckets - it is
    one bucket and an outlier, and pretending otherwise produces a
    one-parse "reference" that scores nothing honestly.
    """
    groups = assign_hero_trees(parse_sets, entry_to_subtree)
    usable = {k: v for k, v in groups.items() if len(v) >= min_per_tree}
    if len(usable) < 2:
        return [], {}
    sigs, order = [], []
    for sub in sorted(usable, key=lambda k: (-len(usable[k]), k)):
        members = usable[sub]
        # the signature is the hero entries actually held by this group
        sig = set()
        for i in members:
            for e in parse_sets[i]:
                if entry_to_subtree.get(e) == sub:
                    sig.add(e)
        sigs.append(sorted(sig))
        order.append(sub)
    return sigs, {i: sub for sub, i in zip(order, range(len(order)))}


def majority_tree_split(parse_sets, entry_to_subtree,
                        min_per_tree=MIN_PARSES_PER_HERO_TREE):
    """The one bucket hero_split_from_trees describes and never emits.

    "14 Archon and 1 Voidweaver is not two buckets - it is one bucket and
    an outlier." The split correctly refuses to make the outlier a
    reference, but nothing then made the one bucket, so the outlier's
    casts and talents stayed mixed into the only numbers shipped and the
    addon had to call the profile blended. 195 profiles in the
    2026-09-14 artifact were that shape.

    Returns ([sig], {0: sub_tree}) when exactly one tree clears
    min_per_tree AND some parse is not on it (another tree, or one the
    trait data could not place). Otherwise ([], {}):
      - two or more trees clear the floor: hero_split_from_trees' case
      - every parse placed on one tree: the whole sample IS that tree,
        and heroPopulation already says so; a bucket would duplicate it
      - no trait data: ground truth or nothing, never inference

    Kept separate from hero_split_from_trees on purpose. Its empty
    result is read elsewhere as "fewer than two trees" (hero_verdict,
    the unidentifiable report), and a one-element list there would
    change those answers for no reason.
    """
    if not entry_to_subtree:
        return [], {}
    groups = assign_hero_trees(parse_sets, entry_to_subtree)
    usable = {k: v for k, v in groups.items() if len(v) >= min_per_tree}
    if len(usable) != 1:
        return [], {}
    sub, members = next(iter(usable.items()))
    if len(members) == len(parse_sets):
        return [], {}
    sig = set()
    for i in members:
        for e in parse_sets[i]:
            if entry_to_subtree.get(e) == sub:
                sig.add(e)
    if not sig:
        return [], {}
    return [sorted(sig)], {0: sub}


def cluster_hero_trees(parse_sets):
    """Split parses into the two hero trees, using nothing but the
    parses. Returns [sigA, sigB] as sorted entry-id lists, or [] when
    no clean split exists (a spec with one tree in the meta, or too few
    parses to tell). Never guesses: no split means no segmentation."""
    n = len(parse_sets)
    if n < 4:
        return []
    counts = {}
    for ps in parse_sets:
        for e in ps:
            counts[e] = counts.get(e, 0) + 1
    # A hero entry is taken by a real share of the field but never all
    # of it. Near-universal entries are the spec's core; fringe ones are
    # noise. Both would blur the boundary we are looking for.
    #
    # REVERTED, 2026-08-29. This band was widened to 1..n-1 with two
    # structural guards (a minimum signature width and a coverage
    # check), on the theory that a skewed meta put both trees outside
    # 2..n-2 and produced no candidates. The theory was reasonable and
    # the synthetic fixtures agreed with it. Production did not: a full
    # rebuild emitted 27 hero buckets where this band emits 246.
    #
    # The fixtures were the problem. They modelled every member of a
    # tree taking every node in it, so the widened band looked free.
    # Real loadouts adopt hero nodes partially, and against that the
    # guards reject nearly every real split. If this is revisited, the
    # experiment has to run against real parse sets before it ships.
    cand = sorted((e for e, c in counts.items() if 2 <= c <= n - 2),
                  key=lambda e: -counts[e])
    if not cand:
        return []

    def co(a, b):
        return sum(1 for ps in parse_sets if a in ps and b in ps)

    seed_a = cand[0]
    seed_b = next((e for e in cand if e != seed_a and co(seed_a, e) == 0), None)
    if seed_b is None:
        return []                      # everything co-occurs: one tree
    A, B = {seed_a}, {seed_b}
    for e in cand:
        if e in (seed_a, seed_b):
            continue
        ca, cb = co(seed_a, e), co(seed_b, e)
        if ca and not cb:
            A.add(e)
        elif cb and not ca:
            B.add(e)
        # co-occurring with both, or neither, is not evidence - leave it
        # out of the signature rather than forcing a side
    if not A or not B:
        return []
    assert not (A & B), "hero clusters overlap - disjointness assumption broken"
    return [sorted(A), sorted(B)]


def audit_bundle_buckets(bundle):
    """The same invariant, checked on what is about to be WRITTEN.

    hero_count_mismatches audits the computation; this audits the
    artifact, and the difference turned out to matter. A run whose
    fetched specs were all clean still emitted 176 bad buckets, because
    a profile that comes from the cache or from a splice never passes
    through the computation at all - it arrives already finished, with
    whatever numbers the run that built it produced.

    So the last thing before the file is written is a read of the file's
    own contents: for every bucket, no count in its node histogram may
    exceed the players it declares. Returns a list of
    (spec, bucket, declared, node_max).
    """
    bad = []
    for enc_key, enc in (bundle or {}).items():
        if not isinstance(enc, dict):
            continue
        for spec_key, prof in enc.items():
            if not isinstance(prof, dict):
                continue
            for i, b in enumerate(prof.get("heroes") or []):
                if not isinstance(b, dict):
                    continue
                nodes = b.get("nodes") or {}
                if not isinstance(nodes, dict) or not nodes:
                    continue
                nmax = max(nodes.values())
                declared = b.get("samples") or 0
                if nmax > declared:
                    bad.append((f"{enc_key}:{spec_key}", i, declared, nmax))
    return bad


def hero_count_mismatches(tally, hero_nodes):
    """Buckets whose node histogram outnumbers their own player tally.

    `tally[i]` counts the parses placed in bucket i; `hero_nodes[i]` is
    a histogram over those same parses, so no entry in it can be held
    by more parses than were placed. Returns (bucket, tallied, nmax)
    for every bucket where that fails - empty on a consistent run.

    Extracted from the loop that uses it so a test can watch it fail on
    purpose. A guard nobody has seen fail is a guard nobody knows works:
    this project has now shipped three that read green while switched
    off, pointed at a stale copy, or missing their tool.
    """
    out = []
    for i, d in (hero_nodes or {}).items():
        nmax = max(d.values()) if d else 0
        if nmax > (tally or {}).get(i, 0):
            out.append((i, (tally or {}).get(i, 0), nmax))
    return out


def hero_index(clusters, pset):
    """Which cluster this parse belongs to, or None if it is ambiguous.
    Ambiguous stays ambiguous: an unknown parse is excluded from the
    hero buckets rather than assigned to a coin-flip."""
    if not clusters:
        return None
    hits = [sum(1 for e in sig if e in pset) for sig in clusters]
    best = max(hits)
    if best == 0 or hits.count(best) > 1:
        return None
    return hits.index(best)


# Above this cast rate, one ability is not a button being pressed.
#
# Warcraft Logs counts anything emitting SPELL_CAST_SUCCESS as a cast,
# including spawned fragments and triggered effects - a Vengeance DH
# reference reads 145 casts/min with 52.8 of them Soul Fragment, and DH
# Devourer logs about 185/min. The addon already drops these at runtime,
# using the client's castability answer plus this same rate ceiling.
#
# The data does NOT drop them, deliberately. NS.ReferenceCasts builds
# its exclusion set by iterating prof.cpm, and applies that set to BOTH
# sides. An id removed from cpm is an id that never enters `excluded`,
# so the player's own recorded casts of it stay in the comparison with
# no reference counterpart - which is the "42.0 vs 0.0, extra" bug
# Rotation.lua records as worse than not filtering at all. Removing the
# ids at build time is the same operation as filtering one side, done
# earlier and permanently.
#
# So this MARKS instead. The id stays in cpm and the runtime filter
# behaves exactly as before; what the data adds is cohort evidence for
# the case where the client cannot answer. Fifteen parses agreeing an
# ability fires 185 times a minute is a measurement. IsPlayerSpell
# returning nil is an API answer.
#
# The number matches the addon's HUMAN_MAX_PER_ABILITY. It is emitted
# into ReferenceMeta rather than left implicit, because a threshold the
# reader cannot see is a verdict, and the counts below are only
# interpretable against it.
DERIVED_MIN_CPM = 20

# Dry-run budget. Each cast log is fight info, one or more pages of cast
# events, and deaths. The old estimate charged 2 calls per spec for all
# cast data and ignored --cast-samples, printing ~2178 for a build that
# needs tens of thousands (test_dryrun_estimate.py).
CALLS_PER_CAST_LOG = 4
# Observed on validate_logs.py runs: roughly 2 points per request. A
# guess for planning, not a promise - the budget line is the truth.
POINTS_PER_CALL_GUESS = 2


def estimate_calls(n_encounters, casts, cast_samples, specs=40):
    """Rough request count for a build: rankings per spec per encounter,
    plus CALLS_PER_CAST_LOG for every cast log when --casts is on."""
    per_spec = 1 + ((cast_samples or 0) * CALLS_PER_CAST_LOG if casts else 0)
    return n_encounters * (1 + specs * per_spec)

# Rule 1: an ability at least this share of the cast logs used enters
# the reference whatever its rate, if at least this many people used it.
PRESENCE_SHARE = 0.5
PRESENCE_MIN_USERS = 5
# a cast-rate row needs at least this share of the bucket's cast logs to
# cast the spell (owner, Dec 28)
CPM_MIN_SHARE = 0.5
# --recount-from-cache rebuilds the hero buckets too (Dec 28). A cache read
# back from JSON keys heroAcc, heroSubTrees, heroSamples and heroNodes by
# string ("0"), and the bucket loop looked them up by number, so every
# recounted bucket came back empty and the cached one shipped as fetched:
# never recounted under the press rule, nor under CPM_MIN_SHARE.
# --old-rules turns both off: the rules before Dec 28, kept only so the
# November cache can still be shown to reproduce its file byte for byte.
RECOUNT_HEROES = True


def _hero_ix(d, i):
    """d[i], or d["i"] for a bundle read back from JSON (RECOUNT_HEROES)"""
    if i in d or not RECOUNT_HEROES:
        return d.get(i)
    return d.get(str(i))

# SAME_ACTION evidence thresholds. Strict on purpose: a false echo hides
# a real decision from the comparison, which is worse than leaving a
# duplicate id in it.
LINK_EVENT_SHARE = 0.95    # of an id's events that must co-fire
LINK_PARSE_SHARE = 0.90    # of the parses casting it that must agree
LINK_MIN_PARSES = 5        # parses with evidence before anything is claimed
# DE2: a proc can be logged a few ms after the cast that triggered it.
# Measured on the E1 cache: Twin Flame 5177 of 5194 within 150 ms, 1 in
# the same ms (de_near_triggered.py). Same shares as above.
LINK_NEAR_MS = 150


def cofire_pairs(parses):
    """Pairs (a, b), a < b, that land in the same millisecond in EITHER order.

    For at least LINK_EVENT_SHARE of the rarer id's events, in at least
    LINK_PARSE_SHARE of the parses casting both (LINK_MIN_PARSES or more).
    The echo rule below reads which id came first, and that order flips
    between logs, so a 1:1 pair (Shuriken Storm 197835 + 212743) reached
    neither direction and was counted twice. Which of the two is the press
    is NOT decided here: the addon keeps the one its client can press.
    Returns [{"a", "b", "parses", "agree", "na", "nb"}] (na/nb: medians).
    """
    def ikey(d):
        out = {}
        for k, v in (d or {}).items():
            try:
                out[int(k)] = v
            except (TypeError, ValueError):
                continue
        return out
    stats = {}
    for row in parses or []:
        cf = row.get("cofire") if isinstance(row, dict) else None
        if not isinstance(cf, dict):
            continue
        n = {k: int(v) for k, v in ikey(cf.get("n")).items()}
        after = {k: {kk: int(vv) for kk, vv in ikey(v).items()}
                 for k, v in ikey(cf.get("after")).items()}
        pairs = set()
        for b, row_b in after.items():
            for a in row_b:
                if a != b:
                    pairs.add((min(a, b), max(a, b)))
        for a, b in pairs:
            na, nb = n.get(a, 0), n.get(b, 0)
            if na <= 0 or nb <= 0:
                continue
            together = after.get(b, {}).get(a, 0) + after.get(a, {}).get(b, 0)
            st = stats.setdefault((a, b), [0, 0, [], []])
            st[0] += 1
            st[2].append(na)
            st[3].append(nb)
            if together >= LINK_EVENT_SHARE * min(na, nb):
                st[1] += 1
    found = []
    for (a, b), (np_, agree, nas, nbs) in sorted(stats.items()):
        if np_ < LINK_MIN_PARSES or agree < LINK_PARSE_SHARE * np_:
            continue
        nas, nbs = sorted(nas), sorted(nbs)
        found.append({"a": a, "b": b, "parses": np_, "agree": agree,
                      "na": nas[len(nas) // 2], "nb": nbs[len(nbs) // 2]})
    return found


def classify_cast_links(parses):
    """Which ids are not decisions, from same-millisecond co-firing.

    echo       {B: A}  B lands in the same ms straight after A for at
                       least LINK_EVENT_SHARE of B's events, in at least
                       LINK_PARSE_SHARE of the parses that cast B, and B
                       never outnumbers A in those parses. One press, two
                       ids. Log order picks the press, so a 1:1 pair is
                       never an echo in both directions.
    triggered  [B]     B follows SOME other id in the same ms at those
                       rates, but no single partner explains it: a proc
                       riding on several different presses. Or (DE2) B
                       lands within LINK_NEAR_MS after another id's cast
                       at those rates ("near", measured per event): a
                       proc logged a few ms late. Rows without "near"
                       (caches before 1.10.2) add nothing to it.

    Rows without "cofire" (older caches) are skipped, not read as
    evidence of no co-firing. Keys may be int (fresh) or str (read back
    from the JSON cache); both are accepted.
    """
    def ikey(d):
        out = {}
        for k, v in (d or {}).items():
            try:
                out[int(k)] = v
            except (TypeError, ValueError):
                continue
        return out

    stats = {}                     # B -> [parses, any_ok, {A: ok}, near_ok, near_parses]
    for row in parses or []:
        cf = row.get("cofire") if isinstance(row, dict) else None
        if not isinstance(cf, dict):
            continue
        n = {k: int(v) for k, v in ikey(cf.get("n")).items()}
        after = {k: ikey(v) for k, v in ikey(cf.get("after")).items()}
        anyc = ikey(cf.get("any"))
        has_near = isinstance(cf.get("near"), dict)
        near = ikey(cf.get("near"))
        for b, nb in n.items():
            if nb <= 0:
                continue
            st = stats.setdefault(b, [0, 0, {}, 0, 0])
            st[0] += 1
            if int(anyc.get(b, 0)) >= LINK_EVENT_SHARE * nb:
                st[1] += 1
            if has_near:
                st[4] += 1
                if int(near.get(b, 0)) >= LINK_EVENT_SHARE * nb:
                    st[3] += 1
            for a, c in (after.get(b) or {}).items():
                if int(c) >= LINK_EVENT_SHARE * nb and nb <= n.get(a, 0):
                    st[2][a] = st[2].get(a, 0) + 1
    echo, triggered = {}, []
    for b, (np_, any_ok, by_a, near_ok, near_np) in stats.items():
        if np_ < LINK_MIN_PARSES:
            continue
        need = LINK_PARSE_SHARE * np_
        best = max(by_a.items(), key=lambda kv: kv[1]) if by_a else None
        if best and best[1] >= need:
            echo[b] = best[0]
        elif any_ok >= need:
            triggered.append(b)
        elif near_np >= LINK_MIN_PARSES and near_ok >= LINK_PARSE_SHARE * near_np:
            triggered.append(b)
    # Either-order pairs the echo rule did not link (12.1.5 rebuild).
    tset = set(triggered)
    pair = [[f["a"], f["b"]] for f in cofire_pairs(parses)
            if echo.get(f["b"]) != f["a"] and echo.get(f["a"]) != f["b"]
            and f["a"] not in tset and f["b"] not in tset]
    return {"echo": echo, "triggered": sorted(triggered), "pair": pair}


# COMPACT CAST LIFECYCLE, per cast log, kept on its row in the BUILD CACHE
# (DE8; judge 7.3 set B). Never emitted. One token per event:
# <code><index into ids>:<ms since the previous token> (the first from the
# fight's start), codes b begincast, c cast, f cast marked fake by Warcraft
# Logs, s empowerstart, e empowerend. Exactly the events log_gap_rate
# reads, so a rule change or a leave-one-out replay needs no refetch.
LIFE_CODES = {"begincast": "b", "cast": "c", "empowerstart": "s", "empowerend": "e"}
LIFE_TYPES = {"b": "begincast", "c": "cast", "f": "cast", "s": "empowerstart", "e": "empowerend"}


def encode_life(events, start_ms):
    """{"v": 1, "ids": [...], "ev": "c0:0 c0:1000 ..."} for one log."""
    ids, idx, toks, prev = [], {}, [], int(round(start_ms or 0))
    for e in events or ():
        if not isinstance(e, dict):
            continue
        code, ts = LIFE_CODES.get(e.get("type")), e.get("timestamp")
        if code is None or ts is None:
            continue
        if code == "c" and e.get("fake"):
            code = "f"
        aid = e.get("abilityGameID") or 0
        if aid not in idx:
            idx[aid] = len(ids)
            ids.append(aid)
        t = int(round(ts))
        toks.append("%s%d:%d" % (code, idx[aid], t - prev))
        prev = t
    return {"v": 1, "ids": ids, "ev": " ".join(toks)}


def decode_life(life, start_ms=0):
    """encode_life's events back: [{"type", "abilityGameID", "timestamp"}
    (+ "fake": True)], on the clock start_ms gives."""
    out = []
    if not isinstance(life, dict) or life.get("v") != 1:
        return out
    ids, t = life.get("ids") or [], int(round(start_ms or 0))
    for tok in (life.get("ev") or "").split():
        code, rest = tok[0], tok[1:]
        i, _, dt = rest.partition(":")
        t += int(dt)
        e = {"type": LIFE_TYPES[code], "abilityGameID": ids[int(i)] or None, "timestamp": t}
        if code == "f":
            e["fake"] = True
        out.append(e)
    return out


# ============================================================
# Cooldown timelines: the data run (spec research, Dec 25)
# ============================================================
# What the addon's cooldown timelines need that the cache doesn't hold,
# fetched only with --timelines (code only until the owner runs it):
#
#   uptime   each raid top log's Buffs summary table (one request, the
#            table tank_tables already reads): each kept aura's uptime and
#            count, for tank mitigation and personal defensive uptime
#   buffs    the Buffs event list for the buffs on the player (one request,
#            paged), filtered to the ids the bars need: when each of the
#            player's cooldowns and defensives was up, from its Apply to its
#            real Remove (tools/buffbars.py), so durations are measured, not
#            guessed; buffs other players cast on the player kept apart, as
#            externals received. The ids: a defensive or group tool on the
#            addon's lists, a mitigation button's aura, a cooldown the player
#            pressed (no two presses under TIMELINE_CD_GAP s apart), and an
#            aura in the table applied as many times as such a cooldown was
#            pressed (a cast id and its buff id differ). The whole list is
#            about 8 events a second (the owner's export), 3 GB a build:
#            never fetched whole.
#   deaths   each top player's death times and causes, from the deaths
#            table the build already reads (no new request)
#   boss     each raid boss's own casts (begincast and cast, every enemy)
#            from TIMELINE_BOSS_KILLS kills, stored once per boss under
#            "__boss_<id>" in the cache
#   pre      the player's casts in the TIMELINE_PRE_S s before the fight
#            starts (one request; owner, Dec 27): a potion before the pull,
#            stored as life["pre"] in encode_life's form, negative times
#            (tools/itemburst.py reads them: prePot). OFF (TIMELINE_PRE,
#            owner, Dec 27): on Nek'zali 8 of 800 logs held any cast before
#            the fight starts; the buff bars show a potion already up at the
#            start on 35 (LATER.md: read it from them, no new request)
#
# Damage taken and the healing table are left out. Nothing here reaches
# SpecData.lua: it lands in the build cache, for the generators to read.
TIMELINE_CD_GAP = 20.0       # s: a cast id never pressed twice closer than this is a cooldown
TIMELINE_PRE_S = 10          # s before the fight starts: the player's casts (a potion before the pull)
TIMELINE_PRE = False         # ask for them (one request a log); off: reports almost never hold them
TIMELINE_BOSS_KILLS = 20     # kills per raid boss for its own casts
TIMELINE_BOSS_PAGES = 6      # pages of 10000 enemy casts, at most
BOSS_CASTS = {}              # encounter id -> {"v", "kills"}, until the bundle is written
_TIMELINE_SHAPE_SAID = []    # the Buffs table's shape, said once a run

TIMELINE_BUFF_PAGES = 3      # pages of 10000 buff events, at most (a log has hundreds)

# Planning figures for the dry run (the cache's own press counts and an
# assumed enemy cast count; the budget line is the truth)
TIMELINE_CALLS_PER_LOG = 2          # the summary table, the event list (one page); +1 with TIMELINE_PRE
TIMELINE_BUFF_KB_PER_LOG = 20       # the Buffs summary table fetched, about
TIMELINE_EVENTS_KB_PER_LOG = 9      # the filtered event list: 7 to 290 events, 74 MB for 8,000 logs (LATER 5.1)
TIMELINE_KEPT_KB_PER_LOG = 2        # its kept bars and uptimes, and the deaths
TIMELINE_BOSS_CALLS_PER_KILL = 1
TIMELINE_BOSS_KB_PER_KILL = (60, 300)   # 400 to 2000 enemy casts at ~150 bytes


def estimate_timelines(n_raid, cast_samples, specs=40, kills=TIMELINE_BOSS_KILLS):
    """{"calls", "points", "fetch_mb", "kept_mb"} that --timelines adds to
    a build of n_raid raid bosses with cast_samples logs a spec"""
    logs = n_raid * specs * (cast_samples or 0)
    calls = logs * (TIMELINE_CALLS_PER_LOG + int(bool(TIMELINE_PRE))) + n_raid * kills * TIMELINE_BOSS_CALLS_PER_KILL
    per_log = TIMELINE_BUFF_KB_PER_LOG + TIMELINE_EVENTS_KB_PER_LOG
    lo = (logs * per_log + n_raid * kills * TIMELINE_BOSS_KB_PER_KILL[0]) / 1024.0
    hi = (logs * per_log + n_raid * kills * TIMELINE_BOSS_KB_PER_KILL[1]) / 1024.0
    kept_lo = (logs * TIMELINE_KEPT_KB_PER_LOG + n_raid * kills * 4) / 1024.0
    kept_hi = (logs * TIMELINE_KEPT_KB_PER_LOG + n_raid * kills * 20) / 1024.0
    return {"calls": calls, "points": calls * POINTS_PER_CALL_GUESS,
            "fetch_mb": (round(lo, 1), round(hi, 1)), "kept_mb": (round(kept_lo, 1), round(kept_hi, 1))}


def timeline_cooldowns(cast_events):
    """cast ids pressed in this log and never twice within TIMELINE_CD_GAP s:
    {id: [press ms, ...]}"""
    by = {}
    for e in cast_events or ():
        if not isinstance(e, dict) or e.get("type") != "cast" or e.get("fake"):
            continue
        aid, ts = e.get("abilityGameID"), e.get("timestamp")
        if aid and isinstance(ts, (int, float)):
            by.setdefault(int(aid), []).append(float(ts))
    out = {}
    for aid, ts in by.items():
        ts.sort()
        if all(b - a >= TIMELINE_CD_GAP * 1000 for a, b in zip(ts, ts[1:])):
            out[aid] = ts
    return out


def timeline_fixed_ids():
    """the defensives on the addon's lists and every mitigation button's
    ids and auras: kept whatever this log's presses look like"""
    out = set()
    try:
        import bighits
        out |= bighits.defensives()
    except Exception:                                   # noqa: BLE001
        pass
    for buttons in TANK_MITIGATION.values():
        for b in buttons or ():
            if isinstance(b, dict):
                out.add(int(b.get("id") or 0))
                out.update(int(a) for a in (b.get("auras") or ()) if a)
    out.discard(0)
    return out


def _table_auras(table):
    """[(aura id, uptime ms, uses)] from a Buffs summary table"""
    rows = (table.get("auras") or table.get("entries") or []) if isinstance(table, dict) else []
    out = []
    for ent in rows if isinstance(rows, list) else ():
        if not isinstance(ent, dict):
            continue
        try:
            gid = int(ent.get("guid") or ent.get("id"))
        except (TypeError, ValueError):
            continue
        try:
            ms = float(ent.get("totalUptime") or ent.get("uptime") or 0)
        except (TypeError, ValueError):
            ms = 0.0
        try:
            uses = int(ent.get("totalUses") or ent.get("uses") or 0)
        except (TypeError, ValueError):
            uses = 0
        out.append((gid, ms, uses))
    return out


def timeline_bar_ids(table, cast_events, fixed=None):
    """the aura ids the bars ask the event list for: the fixed lists (the
    defensives and group tools, the mitigation auras), the cooldowns this log
    pressed, and an aura in the summary table applied as many times as one
    of those cooldowns was pressed (its buff under another id)"""
    cds = timeline_cooldowns(cast_events)
    fixed = timeline_fixed_ids() if fixed is None else set(fixed)
    ids = set(fixed) | set(cds)
    counts = {len(ts) for ts in cds.values()}
    for gid, _ms, uses in _table_auras(table):
        if uses and uses in counts:
            ids.add(gid)
    return ids


def encode_uptime(table, ids):
    """{"v": 1, "auras": {aura id: [uptime ms, uses]}} from the summary
    table, the kept auras only; {"v": 1, "none": why} without one"""
    if not isinstance(table, dict):
        return {"v": 1, "none": "no table"}
    out = {str(gid): [int(round(ms)), uses] for gid, ms, uses in _table_auras(table) if gid in ids and ms > 0}
    return {"v": 1, "auras": out}


def encode_bars(events, start_ms, player, ids, end_ms=None):
    """{"v": 2, "own": {aura id: [[on ms, off ms, early], ...]},
    "ext": {aura id: [[on ms, off ms, early, source id], ...]}} from the
    buff event list (tools/buffbars.py): the player's own bars for the kept
    ids, and the externals received; {"v": 2, "none": why} without events"""
    if not events:
        return {"v": 2, "none": "no buff events"}
    import buffbars
    b = buffbars.bars(events, player, start_ms, end_ms)
    own = {str(k): v for k, v in b["own"].items() if k in ids}
    ext = {str(k): v for k, v in b["ext"].items()}
    return {"v": 2, "own": own, "ext": ext}


def death_list(rows, start_ms):
    """[[ms from the start, killing blow id or None], ...] from the deaths
    table's rows, in time order"""
    out = []
    for r in rows or ():
        if not isinstance(r, dict):
            continue
        ts = r.get("timestamp")
        if not isinstance(ts, (int, float)) or isinstance(ts, bool):
            continue
        ab = r.get("killingBlow") or r.get("ability") or {}
        aid = ab.get("guid") if isinstance(ab, dict) else None
        try:
            aid = int(aid)
        except (TypeError, ValueError):
            aid = None
        out.append([int(round(ts - (start_ms or 0))), aid])
    out.sort(key=lambda x: x[0])
    return out


def encode_boss(events, fight, code):
    """one kill's enemy casts: {"code", "fight", "dur", "v", "ids", "ev"}
    (encode_life's form: begincast and cast, ms from the start)"""
    start = fight.get("startTime") or 0
    out = encode_life([e for e in events or () if isinstance(e, dict)
                       and e.get("type") in ("begincast", "cast")], start)
    out.update({"code": code, "fight": fight.get("id"),
                "dur": round(max(0.0, ((fight.get("endTime") or 0) - start) / 1000.0), 1)})
    return out


def collect_boss(w, code, fight, boss_out):
    """add this kill's enemy casts to boss_out, up to TIMELINE_BOSS_KILLS,
    each kill once; never raises"""
    if not isinstance(boss_out, dict):
        return
    kills = boss_out.setdefault("kills", [])
    seen = {(k.get("code"), k.get("fight")) for k in kills}
    if len(kills) >= TIMELINE_BOSS_KILLS or (code, fight.get("id")) in seen:
        return
    if fight.get("kill") is False:
        return
    try:
        ev = w.enemy_casts(code, fight)
    except Exception as exc:                            # noqa: BLE001
        log(f"    boss casts failed for one kill: {type(exc).__name__}: {exc}")
        return
    if ev:
        kills.append(encode_boss(ev, fight, code))


_WHOLE_FIGHT = object()


def log_gap_rate(events, start_ms, dur, deaths=_WHOLE_FIGHT):
    """{"perMin", "deadSeconds", "rule"} for one log's Casts events:
    seconds in gaps over 2 s a minute (gaps.py, failures inferred,
    unended empowers closed). `deaths` is deaths_for's answer: the gaps
    count until the player's OWN first death, the spanning gap clipped
    there, over time to death (ruling 6.1). A log with no death time,
    an unreadable deaths table, or a death inside the client's 30 s
    minimum gets {"skip": why, "rule"} and stays out of the range.
    Called without `deaths` (offline checks): the whole fight."""
    import gaps as _gaps
    rule = {"rule": _gaps.GAP_REF_VERSION}
    until = None
    if deaths is not _WHOLE_FIGHT:
        if not isinstance(deaths, dict):
            return dict(rule, skip="deaths unreadable")
        if deaths.get("died"):
            # marked on every log with a death, left out or not, so the
            # build can tell "no death times sent" (judge 4.4, guard 2)
            rule["died"] = True
            first = deaths.get("firstAt")
            if first is None:
                return dict(rule, skip="no death time")
            until = (first - (start_ms or 0)) / 1000.0
            if until < _gaps.GAP_MIN_ALIVE:
                return dict(rule, skip="died within 30 s")
    life = []
    for e in events or ():
        typ = e.get("type") if isinstance(e, dict) else None
        if typ in ("begincast", "cast", "empowerstart", "empowerend") and e.get("timestamp") is not None:
            life.append({"type": typ, "abilityGameID": e.get("abilityGameID"),
                         "_t": (e["timestamp"] - (start_ms or 0)) / 1000.0})
    if not life or not dur or dur <= 1:
        return {}
    dead = _gaps.log_gaps(life, empower="as_cast", failed="infer", until=until)["deadSeconds"]
    span = min(until, dur) if until is not None else dur
    out = dict(rule, perMin=round(dead * 60.0 / span, 3), deadSeconds=dead)
    if until is not None:
        out["until"] = round(until, 2)
    return out


def gap_coverage_line(bundle):
    """How many emitted profiles carry a top-player gap range (R3). It
    speaks when the answer is none: a build that reuses cached logs from
    before gap rates existed has no range, and only --fresh fills it."""
    have = total = 0

    def walk(x):
        nonlocal have, total
        if isinstance(x, dict):
            # a profile or hero bucket: the only dicts that carry
            # castSamples. Counting every dict with "cpm" also counted
            # nested per-log rows (16772 "profiles" on the 10-24 build,
            # against 720 profiles and 467 buckets).
            if "castSamples" in x and isinstance(x.get("cpm"), dict):
                total += 1
                have += 1 if x.get("gapDist") else 0
            for v in x.values():
                walk(v)
        elif isinstance(x, list):
            for v in x:
                walk(v)
    walk(bundle)
    tail = "" if have else "  (none: cached logs predate gap rates; rebuild with --fresh)"
    return "casting gaps: %d of %d profiles and hero buckets carry a top-player range%s" % (have, total, tail)


def _cast_log_rows(bundle):
    """Every per-log row (one per cast log) in a build bundle's
    `__acc_<eid>` accumulators, with the encounters that have none."""
    rows, bare = [], []
    for k in (bundle or {}):
        if str(k).startswith("__"):
            continue
        acc = (bundle or {}).get("__acc_" + str(k))
        if not isinstance(acc, dict):
            bare.append(str(k))
            continue
        for spec, st in acc.items():
            if isinstance(st, dict):
                rows += [r for r in (st.get("parses") or []) if isinstance(r, dict)]
    return rows, bare


def cast_rule_of(bundle):
    """ReferenceMeta.castRule: casts.CAST_RULE only when the bundle says its
    rows were counted under it (`__castRule_<eid>` on every encounter, set by
    the fetch and by --recount-from-cache), else 1: an old cache re-emitted
    is not recounted."""
    import casts as _casts
    if not isinstance(bundle, dict):
        return 1
    encs = [k for k in bundle if not str(k).startswith("__")]
    ok = encs and all(bundle.get("__castRule_" + str(k)) == _casts.CAST_RULE for k in encs)
    return _casts.CAST_RULE if ok else 1


def gap_ref_version(bundle):
    """ReferenceMeta.gapRefVersion: gaps.GAP_REF_VERSION only when every
    per-log row was judged by it, else 1 (ruling 6.3). An encounter
    re-emitted without its accumulator cannot show its rows, so it
    counts as old."""
    import gaps as _gaps
    rows, bare = _cast_log_rows(bundle)
    if rows and not bare and all(r.get("gapRule") == _gaps.GAP_REF_VERSION for r in rows):
        return _gaps.GAP_REF_VERSION
    return 1


NO_DEATH_TIMES = "Warcraft Logs sent no death times: every top log with a death was left out"


def no_death_times(bundle):
    """JUDGE 4.4, GUARD 2: the number of top logs with a death left out for
    "no death time" when that is EVERY top log with a death in the build
    (Warcraft Logs is not delivering the field: the range would be built
    from survivors only, quietly). 0 otherwise, or when nobody died."""
    rows, _bare = _cast_log_rows(bundle)
    died = sum(1 for r in rows if r.get("gapDied"))
    nodt = sum(1 for r in rows if r.get("gapSkip") == "no death time")
    return nodt if died and nodt == died else 0


def gap_rule_line(bundle):
    """The build's last line: which gap rule the reference is on, and the
    cast logs left out of the range, by reason (ruling 6.1)."""
    import gaps as _gaps
    rows, bare = _cast_log_rows(bundle)
    new = sum(1 for r in rows if r.get("gapRule") == _gaps.GAP_REF_VERSION)
    why = {}
    for r in rows:
        if r.get("gapSkip"):
            why[r["gapSkip"]] = why.get(r["gapSkip"], 0) + 1
    v = gap_ref_version(bundle)
    left = sum(why.values())
    parts = ["casting-gap reference: %d of %d cast logs on the current rule" % (new, len(rows))]
    if bare:
        parts.append("%d encounters with no per-log rows" % len(bare))
    parts.append("%d left out (%s)" % (left, ", ".join("%s %d" % kv for kv in sorted(why.items())) or "none"))
    tail = ("" if v == _gaps.GAP_REF_VERSION
            else "  (older rows: rebuild with --fresh to reach rule %d)" % _gaps.GAP_REF_VERSION)
    warn = ("  WARNING: %s (%d)" % (NO_DEATH_TIMES, no_death_times(bundle))
            if no_death_times(bundle) else "")
    return "; ".join(parts) + " -> gap rule %d%s%s" % (v, tail, warn)


def merge_rotation(s, seq, cpm, trans, dur=None, hero=None,
                   first_at=None, deaths=None, phases=None, cofire=None,
                   gap=None, gap_rule=None, gap_skip=None, life=None, gap_died=None):
    """hero: index into s["heroClusters"], or None when the parse could
    not be attributed. The spec-wide accumulator is always fed, so the
    unsegmented profile stays available as a declared fallback."""
    # ONE ROW PER PARSE, so a cohort can be split later.
    #
    # Everything below aggregates: cpm[aid] is a list of rates from the
    # parses that used that ability, which is right for a median and
    # useless for anything that needs to know WHICH player contributed
    # what. The lists have different lengths per ability and carry no
    # identity, so "hold back five players and evaluate them" cannot be
    # reconstructed from them at all.
    #
    # Holdout validation and stratified cohorts (roadmap Phases 1 and 4)
    # both need that. Recording it costs one dict per parse in the build
    # cache and nothing in the shipped artifact, which is not emitted
    # from here.
    #
    # Deliberately NOT behind a CACHE_SCHEMA bump: the field is additive
    # and consumers must treat it as optional, because bumping the
    # schema would invalidate every existing cache including the one
    # that produced the shipped 1.0 reference.
    s.setdefault("parses", []).append({
        "cpm": dict(cpm or {}),
        "dur": dur,
        "hero": hero,
        "first": dict(first_at or {}),
        "seq": seq or None,
    })
    # Same-millisecond co-fire evidence (fetch_casts_for cofire_out).
    # Only present on rows fetched after it existed; classify_cast_links
    # skips rows without it rather than reading absence as "never".
    if cofire is not None:
        s["parses"][-1]["cofire"] = cofire
    if gap is not None:
        s["parses"][-1]["gap"] = gap
    # Which gap rule judged this log (gaps.GAP_REF_VERSION), and why a log
    # was left out of the range. ReferenceMeta.gapRefVersion is 2 only
    # when every row says 2 (ruling 6.3), so a re-emit of old rows cannot
    # turn the client's range back on.
    if gap_rule is not None:
        s["parses"][-1]["gapRule"] = gap_rule
    if gap_skip:
        s["parses"][-1]["gapSkip"] = gap_skip
    if gap_died:
        s["parses"][-1]["gapDied"] = True
    # The compact cast lifecycle (encode_life): cache only, additive like
    # the fields above, read by replays and by rule changes without a refetch.
    if life:
        s["parses"][-1]["life"] = life

    targets = [s]
    if hero is not None:
        targets.append(s.setdefault("heroAcc", {}).setdefault(hero, {}))
    for t in targets:
        # A real counter. castSamples used to be inferred from
        # len(openers), or failing that from the length of one
        # arbitrary spell's rate list - a proxy that is usually right
        # and silently wrong when a parse has cast data but no usable
        # opener. The entire confidence system rests on these counts.
        t["castSamples"] = t.get("castSamples", 0) + 1
        if seq:
            t.setdefault("openers", []).append(seq)
        if dur and dur > 1:
            t.setdefault("durs", []).append(dur)
        if gap is not None:
            t.setdefault("gapPerMin", []).append(gap)
        for aid, rate in (cpm or {}).items():
            t.setdefault("cpm", {}).setdefault(aid, []).append(rate)
        # First use, per parse, kept as a list so consensus can take a
        # median. Only parses that actually used the ability contribute:
        # a parse that never pressed it has no opinion about when it
        # should be pressed, and folding those in as zero or as the
        # fight length would both be inventions.
        for aid, sec in (first_at or {}).items():
            t.setdefault("firstAt", {}).setdefault(aid, []).append(sec)
        # DENOMINATOR ONLY GROWS WHEN THE ANSWER IS KNOWN. A parse whose
        # death table could not be read is not a parse where nobody
        # died, and counting it as a survivor would understate the
        # field - the same mismatch that made tank self-healing wrong.
        if deaths is not None:
            d = t.setdefault("deathAcc", {"parses": 0, "died": 0, "by": {}})
            d["parses"] += 1
            if deaths.get("died"):
                d["died"] += 1
            for aid, n in (deaths.get("byAbility") or {}).items():
                d["by"][aid] = d["by"].get(aid, 0) + n
        for pid, sec in (phases or {}).items():
            t.setdefault("phaseAt", {}).setdefault(pid, []).append(sec)
        tot = t.setdefault("trans", {})
        for a, nexts in (trans or {}).items():
            bucket = tot.setdefault(a, {})
            for b, n in nexts.items():
                bucket[b] = bucket.get(b, 0) + n


def cpm_medians(cpm_lists, cast_samples):
    """{aid: median rate} as consensus_rotation emits `cpm`, from one rate
    per cast log per ability and the bucket's castSamples."""
    med = {}
    for aid, rates in (cpm_lists or {}).items():
        rates = sorted(rates)
        # Conventional median. rates[len//2] is the UPPER median: for
        # [2, 4, 10, 12] it returns 10, not 7 - biased high on every
        # even-sized sample, which is most of them. These numbers are
        # the reference a player is measured against, so "technically a
        # valid statistic" is not good enough.
        mid = len(rates) // 2
        m = rates[mid] if len(rates) % 2 else (rates[mid - 1] + rates[mid]) / 2.0
        # KEEP WHAT MOST OF THE FIELD USES (2026-09-27). The 0.5-a-minute
        # floor alone dropped every cooldown used once or twice a fight:
        # 55 holdout logs across all 40 specs showed 4-13 real presses
        # missing per spec (Rewind, Time Dilation, Tip the Scales). An
        # ability used by at least PRESENCE_SHARE of the cast logs, and
        # by at least PRESENCE_MIN_USERS people, is kept at any rate.
        # One-offs a few players used (a dispel, a potion) stay out.
        logs = cast_samples or 0
        # MOST OF THE FIELD, OR NO ROW (owner, Dec 28). The rate above is
        # the median of those who cast it, so one top player in 20 who
        # took the other side of a choice node (Hammer of the Righteous
        # on Protection Paladin) shipped his own 14.8 a minute as the
        # range, and the client's unmatched-share guard then withdrew
        # casting for every Protection Paladin on five bosses. A spell
        # ships only when at least CPM_MIN_SHARE of the bucket's cast
        # logs (the boss's, or its hero tree's where split) cast it. A
        # player who took the other option isn't measured on this one:
        # the client leaves out a reference spell they don't know and
        # didn't cast (Rotation.lua's ReferenceCasts, `foreign`).
        if logs > 0 and CPM_MIN_SHARE and len(rates) < CPM_MIN_SHARE * logs:
            continue
        common = (logs > 0 and len(rates) >= PRESENCE_MIN_USERS
                  and len(rates) >= PRESENCE_SHARE * logs)
        if m >= 0.5 or common:
            med[str(aid)] = m
    return med


def cpm_dist(rates_by_id, medians):
    """{aid: [p10, p25, p50, p75, p90, mad, n]} as consensus_rotation emits
    `cpmDist`: only for an ability `medians` keeps and five or more logs
    cast. Its own function since 1.10.4 (ruling 14.17): set B rebuilds a
    bucket without the held-out log through exactly this code."""
    med = medians

    # THE DISTRIBUTION, not just its middle.
    #
    # Roadmap Phase 2. The rates are already here, one per parse; the
    # median above is the last step that throws the rest away. Keeping
    # the shape lets a finding say "below 90% of the reference field"
    # instead of "38% different from a number we invented by averaging",
    # and a percentile is something a reader can check.
    #
    # Emitted as a fixed-order array rather than a table of named keys:
    # [p10, p25, p50, p75, p90, mad, n]. Six named keys per ability
    # across 720 profiles is roughly a megabyte of the word "p50", and
    # the artifact is already 6.7 MB.
    #
    # `cpm` is left exactly as it was. This is additive, so an addon
    # that has never heard of distributions keeps working, and V1 and V2
    # can be compared on the same artifact - which is what shadow mode
    # needs.
    dist = {}
    for aid, rates in (rates_by_id or {}).items():
        rates = sorted(rates)
        n = len(rates)
        # Below five observations a percentile is theatre: p10 and p90
        # would be the same two numbers the min and max already are.
        if n < 5 or str(aid) not in med:
            continue

        def pct(q):
            # Linear interpolation between order statistics. Nearest
            # rank would make p10 and p25 identical for most n we have.
            if n == 1:
                return rates[0]
            pos = q * (n - 1)
            lo = int(pos)
            hi = min(lo + 1, n - 1)
            return rates[lo] + (rates[hi] - rates[lo]) * (pos - lo)

        p50 = pct(0.50)
        devs = sorted(abs(r - p50) for r in rates)
        mid = len(devs) // 2
        mad = (devs[mid] if len(devs) % 2
               else (devs[mid - 1] + devs[mid]) / 2.0)
        dist[str(aid)] = [round(pct(0.10), 2), round(pct(0.25), 2),
                          round(p50, 2), round(pct(0.75), 2),
                          round(pct(0.90), 2), round(mad, 3), n]
    return dist


def consensus_rotation(s, _hero_pass=False):
    """Opener: the highest-ranked parse's sequence, with a per-position
    count of how many other parses matched it (openerAgree).
    Casts-per-minute: the median, which resists one outlier parse.

    THE OPENER IS ONE LOG. This docstring used to say "the most common
    ability at each position across samples", which is what the function
    did before positional voting was abandoned - the note further down
    explains why it had to be. Nothing updated the summary, so the most
    load-bearing table in the artifact was documented as a consensus it
    had stopped being, and two defects downstream survived on the
    strength of that description: the addon headed the column
    "REFERENCE (of 20)", and it treated two-of-twenty agreement as
    settled. Measured across the shipped artifact, per-position
    agreement has a median of 0.20.

    On the top-level call this also builds the per-hero buckets, by
    running itself over each hero accumulator. Same maths, narrower
    population - which is the whole point: a rate averaged across two
    hero trees is a rate nobody actually plays."""
    out = {}
    openers = s.get("openers") or []
    if openers:
        # Positional voting produced almost all zeros: one extra filler
        # shifts every later index, so top parses rarely align index for
        # index even when playing the same way. Use the best parse's real
        # opener and report how many others matched at each position.
        best = openers[0]
        out["opener"] = best
        out["openerAgree"] = [
            sum(1 for o in openers if i < len(o) and o[i] == aid)
            for i, aid in enumerate(best)
        ]
        out["openerSamples"] = len(openers)
    med = cpm_medians(s.get("cpm") or {}, s.get("castSamples") or 0)
    if med:
        out["cpm"] = med

    # THE DISTRIBUTION, not just its middle: cpm_dist (below). Moved out of
    # this function for set B (ruling 14.17), which rebuilds a bucket
    # without one player with the generator's own code; the emitted
    # SpecData.lua is byte-identical (test_cpm_dist.py).
    dist = cpm_dist(s.get("cpm") or {}, med)
    if dist:
        out["cpmDist"] = dist

    # Top players' CASTING GAPS (ruling 007, R3): seconds in gaps over
    # 2 s a minute, p10/p50/p90 and the number of logs. Same floor of
    # five as cpmDist. Shown by the addon only for specs GapCheck.lua
    # lists (checked against the owner's own logged pulls).
    gp = sorted(s.get("gapPerMin") or [])
    if len(gp) >= 5:
        def gpct(q):
            pos = q * (len(gp) - 1)
            lo = int(pos)
            hi = min(lo + 1, len(gp) - 1)
            return gp[lo] + (gp[hi] - gp[lo]) * (pos - lo)
        out["gapDist"] = [round(gpct(0.10), 2), round(gpct(0.50), 2),
                          round(gpct(0.90), 2), len(gp)]

    # Evidence, not a verdict: how many of the parses that recorded this
    # ability had it above a human rate, out of how many recorded it at
    # all. A reader can check "15 of 15" the way they cannot check a
    # flag.
    #
    # The denominator is parses that RECORDED the ability, not
    # castSamples. An ability absent from a parse contributes nothing to
    # either side of the question, and quietly widening the denominator
    # to every sampled parse would report 15 of 20 for something that
    # was unanimous whenever it appeared.
    derived = {}
    for aid, rates in (s.get("cpm") or {}).items():
        above = sum(1 for r in rates if r > DERIVED_MIN_CPM)
        if above:
            derived[str(aid)] = {"above": above, "of": len(rates)}
    if derived:
        out["derived"] = derived

    # FIRST USE, as a median with its own sample count.
    #
    # "The field's first Incarnation lands at 8s; yours at 41s" is a
    # coaching statement that a cast rate cannot make, and the rate has
    # been the only timing signal in this data until now.
    #
    # Median, not mean: one parse that opened on a boss already pulled,
    # or that saved a cooldown for a second set, would drag an average
    # far more than it should.
    #
    # ONLY ABILITIES MOST OF THE COHORT ACTUALLY USED. An ability three
    # of fifteen pressed has a first-use time, but "the field opens with
    # this at 6s" would be a claim about three people dressed as a claim
    # about the field. The threshold is stated in the data so a reader
    # can see what it means.
    nparse = int(s.get("castSamples") or 0)
    first_use = {}
    for aid, times in (s.get("firstAt") or {}).items():
        vals = sorted(t for t in times if isinstance(t, (int, float)))
        if len(vals) >= max(2, (nparse + 1) // 2):
            mid = len(vals) // 2
            med = vals[mid] if len(vals) % 2 else (vals[mid - 1] + vals[mid]) / 2.0
            first_use[str(aid)] = {"sec": round(med, 1), "samples": len(vals)}
    if first_use:
        out["firstUse"] = first_use

    # HOW OFTEN THE FIELD DIED HERE, and to what.
    #
    # The addon knows the player's deaths and has never had anything to
    # compare them against, so a death could only be reported as a fact
    # about the reader. "11 of 15 reference parses also died here" makes
    # it a fact about the fight instead.
    #
    # Expect mostly zeros: these are top-ranked parses and most are
    # clean kills. That is not a null result - it is the finding, when a
    # player died and the field did not.
    #
    # The denominator counts only parses whose death table was actually
    # read. A parse that could not be fetched is not a survivor.
    da = s.get("deathAcc")
    if da and da.get("parses"):
        out["deaths"] = {
            "parses": da["parses"],
            "died": da["died"],
        }
        if da["by"]:
            out["deaths"]["byAbility"] = da["by"]

    # WHEN EACH PHASE STARTS, median across the sampled parses.
    #
    # Median, not mean: a parse that took three minutes longer to push a
    # phase would drag an average and describe no one. Reported with the
    # sample count so a boundary drawn from three parses is visibly
    # weaker than one drawn from fifteen.
    #
    # A phase only appears if MOST of the cohort reached it. A boundary
    # measured from the two parses that got to phase 3 is not "when
    # phase 3 starts" - it is when it started for the two fastest, and
    # drawing that on a timeline would imply the fight has a structure
    # the field mostly does not see.
    pa = s.get("phaseAt") or {}
    if pa:
        phases_out = {}
        for pid, times in pa.items():
            vals = sorted(t for t in times if isinstance(t, (int, float)))
            if len(vals) >= max(2, (nparse + 1) // 2):
                mid = len(vals) // 2
                med = (vals[mid] if len(vals) % 2
                       else (vals[mid - 1] + vals[mid]) / 2.0)
                phases_out[str(pid)] = {"sec": round(med, 1),
                                        "samples": len(vals)}
        if phases_out:
            out["phases"] = phases_out


    # Median run length. The finaliser sets this for the spec-wide
    # profile from s["durs"], but hero buckets never went through the
    # finaliser - so every bucket shipped without runSeconds, and the
    # addon's key-totals path silently reverted to comparing rates.
    # A bucket IS a profile as far as the addon is concerned; it needs
    # every field the comparison reads.
    durs = sorted(s.get("durs") or [])
    if durs:
        out["runSeconds"] = int(durs[len(durs) // 2])

    if not _hero_pass:
        clusters = s.get("heroClusters") or []
        # bucket index -> hero sub_tree id, present only when the split
        # came from client data rather than inference
        subtrees = s.get("heroSubTrees") or {}
        acc = s.get("heroAcc") or {}
        hsam = s.get("heroSamples") or {}
        hnodes = s.get("heroNodes") or {}
        buckets = []
        for i, sig in enumerate(clusters):
            sub = consensus_rotation(_hero_ix(acc, i) or {}, _hero_pass=True)
            n_build = _hero_ix(hsam, i) or 0
            n_cast = (_hero_ix(acc, i) or {}).get("castSamples", 0)
            b = {
                "sig": sig,
                # Two different sample counts on purpose. `samples`
                # is distinct PLAYERS, which is what a talent consensus
                # is made of; `castSamples` is distinct PARSES, which is
                # what the rotation evidence is made of. Collapsing them
                # into one number is how a UI ends up saying "8 logs"
                # under a figure derived from three.
                "samples": n_build,
                "castSamples": n_cast,
            }
            # THE BUCKET'S HERO TREE, AS A NUMBER.
            #
            # Without this the addon has to work out which bucket is
            # the player's by overlapping its own talent ids against
            # the bucket signature. That was viable when signatures
            # were large and full of whatever divided the field; now
            # they contain only genuine hero entries and are three to
            # five ids long, so a live client scored ZERO overlap on
            # both buckets and got the right answer only because a
            # second, unrelated fallback caught it.
            #
            # The id needs no translation: the client reports Archon as
            # 19 and so does the game data this came from.
            sub_id = _hero_ix(subtrees, i)
            if sub_id:
                b["subTree"] = int(sub_id)
            b.update(sub)
            # STRIPPED AT EMISSION, NOT AT COMPUTATION.
            #
            # An earlier version guarded this inside consensus_rotation,
            # which stopped it being COMPUTED - and test_cast_rates
            # asserts the median first-cast maths, so a correct test
            # broke for a reason that had nothing to do with what it
            # measures. A compute function should not consult an
            # emission flag.
            #
            # Here instead, where the bucket is built. This is the path
            # that was missed the first time: the profile-level copy was
            # guarded and all 238 buckets kept theirs, so the artifact
            # did not shrink by a byte.
            if not EMIT_FIRSTUSE:
                b.pop("firstUse", None)
            if _hero_ix(hnodes, i):
                b["nodes"] = _hero_ix(hnodes, i)
            hb = _hero_ix(s.get("heroBuilds") or {}, i)
            if hb and hb.get("topBuild"):
                b["topBuild"] = hb["topBuild"]
                b["topBuildSource"] = _anon_name(hb.get("topBuildSource"))
            hp = (_hero_ix(acc, i) or {}).get("_heal")
            if hp and hp.get("n") and hp.get("total"):
                # DENOMINATOR MUST MATCH THE OTHER TWO SITES. The spec
                # path divides by total + over, and the addon computes
                # the player's own figure as over / (total + over) - this
                # divided by total alone, so every hero-segmented
                # reference overstated its overheal (over = half of
                # total reads as 50% here and 33% everywhere else). The
                # player was being compared against an inflated bar,
                # which flatters exactly the number this addon exists
                # to be honest about.
                denom = hp["total"] + hp.get("over", 0)
                if denom > 0:
                    b["overheal"] = {
                        "pct": round(hp["over"] / denom, 3),
                        "samples": hp["n"],
                    }
            # Same function as the spec path uses. The bucket gets no
            # button map: it would be the same six ids repeated per
            # bucket, and the spec-level block already carries them.
            tk = tank_profile((_hero_ix(acc, i) or {}).get("_tank"))
            if tk:
                b["tank"] = tk
            buckets.append(b)
        if buckets:
            out["heroes"] = buckets
            if s.get("heroUnknown"):
                out["heroUnknown"] = s["heroUnknown"]

    # Transitions: "after A they cast B x% of the time". This is the
    # honest version of a priority list - observed behaviour, not a
    # reconstructed decision tree.
    trans = {}
    for a, nexts in (s.get("trans") or {}).items():
        total = sum(nexts.values())
        if total < 5:                 # too rare to describe a habit
            continue
        ranked = sorted(nexts.items(), key=lambda kv: -kv[1])[:2]
        picks = {}
        for b, n in ranked:
            pct = round(100.0 * n / total)
            if pct >= 25:
                picks[str(b)] = pct
        if picks:
            trans[str(a)] = picks
    if trans:
        out["trans"] = trans
    return out


# ---------------------------------------------------------------------
# TANK REFERENCE DATA
#
# Every tank spec has been fetched with metric=dps, so the "reference"
# for a Blood DK has been the fifteen Blood DKs who did the most DAMAGE.
# That is close to the opposite of a tank quality signal.
#
# The obvious fix - identify tank busters and check whether the player
# mitigated them - does not survive maintenance. WoWAnalyzer implements
# exactly that, keyed on a per-boss `softMitigationChecks` list, and
# across 61 boss files in that repository exactly one carries the data.
# A project with years of contributors cannot keep it current, and a
# stale list does not fail loudly: it coaches against the wrong
# abilities. Per-boss curation is a debt that resets every tier.
#
# So: measure what needs no boss knowledge at all.
#
#   mitigation uptime   the fraction of the fight the spec's own active
#                       mitigation was up. Curated PER SPEC - six
#                       entries - and a spec's core mitigation button is
#                       stable across tiers in a way boss abilities are
#                       not.
#   damage taken        per second, comparable between tanks on the same
#                       fight at the same difficulty.
#   self healing        as a fraction of damage taken, which gives it a
#                       denominator that means something.
#
# What this deliberately does NOT claim is "you were unmitigated during
# the buster". That needs event-level damage plus boss knowledge, and
# it is the part that does not scale.
#
# Keyed on the SAME (class, spec) tuples as TANK_SPECS, deliberately.
# The first version of this keyed on "DeathKnight:Blood" while
# TANK_SPECS says ("Death Knight", "Blood") - they never match, so
# every tank would have silently received no mitigation data at all
# while the run reported success. Two sources of truth for one fact is
# how that happens; a startup assertion below makes it impossible to
# reintroduce.
#
# BUFF IDS, NOT CAST IDS. That assertion guarantees the KEY matches and
# says nothing about whether the VALUES are in the right id space, and
# the second version got the values wrong. tank_tables reads the Buffs
# table and matches on `guid`, which is the id of the AURA; for three of
# these six specs the button and the buff it applies are different
# spells that share a name, so resolving each id's name in the client
# data - the check that was actually run - passed while the table was
# asking a buff list for cast ids it can never contain. Uptime came back
# empty, damage taken did not, the record looked valid, and Protection
# Paladin and Vengeance would have shipped with no mitigation at all.
#
# So a button is a PAIR: the id a player recognises - the one that shows
# up in the cast data and the one the addon's own tracking keys on - and
# the aura ids whose uptime counts toward it. Where the button and its
# buff are one spell, both sides say the same number, out loud, rather
# than leaving it to be assumed.
#
# Every pair is confirmed against two independent sources:
#
#   SimC 12.1.0.69497 class modules, which name the buff outright:
#     spell.shield_block_buff = find_spell( 132404 )   sc_warrior.cpp:7460
#     spells.sotr_buff        = find_spell( 132403 )   sc_paladin_protection.cpp:1086
#     spec.demon_spikes_buff  = find_spell( 203819 )   sc_demon_hunter.cpp:11243
#
#   and the shipped SpecData cast rates, which are real logs rather than
#   a table anyone maintains: 2565, 53600, 203720 and 192081 all appear
#   as casts, 132404, 132403 and 203819 never do, and Bone Shield 195181
#   appears in no cast list at all because the cast is Marrowrend
#   195182. The two sources split along exactly the same line.
TANK_MITIGATION = {
    # Bone Shield is applied by Marrowrend; the aura carries the name.
    ("Death Knight", "Blood"):     [{"id": 195181, "auras": [195181]}],
    # Ironfur's action and its stacking buff are one spell: SimC builds
    # both from talent.ironfur.
    ("Druid", "Guardian"):         [{"id": 192081, "auras": [192081]}],
    ("Paladin", "Protection"):     [{"id": 53600,  "auras": [132403]}],
    ("Demon Hunter", "Vengeance"): [{"id": 203720, "auras": [203819]}],
    # Warrior runs two, and which matters depends on the damage profile,
    # so they stay separate buttons. Ignore Pain's absorb buff is the
    # same spell as the cast (absorb_buff_t built from
    # talents.shared.ignore_pain); Shield Block's is not.
    ("Warrior", "Protection"):     [{"id": 2565,   "auras": [132404]},
                                    {"id": 190456, "auras": [190456]}],
    # Shuffle is the real uptime signal for Brewmaster - it is applied
    # by other abilities, which is why it appears in no cast list.
    # Celestial Brew resolves to two ids in the client data (the talent
    # grants 322507; 425965 carries the same name) and the ambiguity is
    # unresolved, so both are accepted for ONE button rather than
    # guessing which one a log emits. The previous version listed them
    # as separate ids and the comment claimed they were merged; they
    # were not, and a log emitting both would have shown one button
    # twice.
    ("Monk", "Brewmaster"):        [{"id": 215479, "auras": [215479]},
                                    {"id": 322507, "auras": [322507, 425965]}],
}


def _as_buttons(spec_buttons):
    """Normalise to [{"id": int, "auras": [int, ...]}, ...].

    A bare int is accepted as shorthand for a button whose aura shares
    its id. That shorthand is what the old flat config looked like, and
    a caller still passing it would otherwise match nothing and report
    a clean empty result - the failure this whole structure exists to
    stop. Coercing it here means there is one place that decides what a
    button is.
    """
    out = []
    for b in spec_buttons or []:
        if isinstance(b, int):
            out.append({"id": b, "auras": [b]})
            continue
        if not isinstance(b, dict):
            continue
        try:
            bid = int(b["id"])
        except (KeyError, TypeError, ValueError):
            continue
        auras = [int(a) for a in (b.get("auras") or [bid])]
        out.append({"id": bid, "auras": auras or [bid]})
    return out


def parse_partition_pins(spec):
    """'44=2,45=1' -> {44: 2, 45: 1}. A bare '2' -> {None: 2}, meaning
    every zone in the build.

    The zone-scoped form is the honest one. A partition id means nothing
    without its zone, so a bare number applied across a raid AND the
    dungeon pool is asking two different zones for the same integer and
    getting whatever each happens to have. It is accepted because a
    single-zone rebuild is a real case, and it is logged loudly.

    Raises on anything it cannot read, rather than silently pinning
    nothing: a --partition that was quietly ignored is exactly the
    unreproducible build this flag exists to prevent.
    """
    if spec is None or str(spec).strip() == "":
        return {}
    text = str(spec).strip()
    if "=" not in text:
        return {None: int(text)}
    out = {}
    for part in text.split(","):
        part = part.strip()
        if not part:
            continue
        zone, _, pid = part.partition("=")
        out[int(zone.strip())] = int(pid.strip())
    return out


def enc_info_entry(w, eid, ename, zone_name):
    """(name, zone, kind) for one encounter, with the SAME precedence
    encounter_zone applies.

    Pre-filling ENC_INFO from a zone listing skips encounter_zone, and
    that was the only place ZONE_OVERRIDES got consulted - so a
    per-encounter override silently did nothing. Nymrissa Wavecaller
    shipped labelled "The Venomous Abyss" with the override naming
    "The Tidebound Grotto" sitting unread two hundred lines away.

    Warcraft Logs groups a whole raid tier under one zone, so the zone
    name is right for most of its bosses and wrong for the ones that
    belong to another instance. Getting it wrong is not cosmetic: it is
    the heading a player navigates by.

    One function, called from both places that pre-fill ENC_INFO,
    because two copies of this is how the first one drifted.
    """
    zn = (w.ZONE_OVERRIDES.get(eid)
          or w.ZONE_NAME_OVERRIDES.get((ename or "").strip().lower())
          or zone_name or "?")
    return (ename or str(eid), zn,
            "dungeon" if "mythic+" in zn.lower() else "raid")


def is_tank_spec(class_name, spec_name):
    return (class_name, spec_name) in TANK_MITIGATION


def tank_buttons(class_name, spec_name):
    """The mitigation buttons for a spec, normalised."""
    return _as_buttons(TANK_MITIGATION.get((class_name, spec_name)))


def tank_buffs(class_name, spec_name):
    """Every AURA id worth asking a buff table about, for this spec.

    Derived from tank_buttons rather than stored, so it cannot drift
    from it.
    """
    seen, out = set(), []
    for b in tank_buttons(class_name, spec_name):
        for a in b["auras"]:
            if a not in seen:
                seen.add(a)
                out.append(a)
    return out


# The guarantee the comment above promised, made real. test_tank.py
# checked it, but a test only runs when someone runs it, and the cost of
# a config mismatch is four hours of fetching followed by a data file
# with a hole in it. A build with a broken tank config should not reach
# the network at all.
assert not (TANK_SPECS - set(TANK_MITIGATION)), (
    "tank specs with no mitigation config: %s"
    % sorted(TANK_SPECS - set(TANK_MITIGATION)))
assert not (set(TANK_MITIGATION) - TANK_SPECS), (
    "mitigation config for non-tank specs: %s"
    % sorted(set(TANK_MITIGATION) - TANK_SPECS))
for _spec, _buttons in TANK_MITIGATION.items():
    _norm = _as_buttons(_buttons)
    assert len(_norm) == len(_buttons), "unusable button entry in %s" % (_spec,)
    for _b in _norm:
        assert _b["id"] > 0 and all(a > 0 for a in _b["auras"]), \
            "bad ids in %s: %r" % (_spec, _b)
del _spec, _buttons, _norm, _b


# WHAT A TANK IS MEASURED ON.
#
# Not a smaller DPS report. Mitigation and self-healing are the job;
# cast mix is secondary evidence about whether the buttons were pressed
# in sensible proportion; damage is context, not a target. There is no
# opener: a tank's first seconds are dictated by what the group pulled,
# so scoring them against a fixed sequence is noise dressed as analysis.
TANK_MEASURES = {
    "mitigation": "primary",
    "selfHealing": "primary",
    "priority": "secondary",
    "damage": "context",
    "opener": None,
}


# ---------------------------------------------------------------------
# WHICH PARSES BECOME THE REFERENCE
#
# The pipeline used to take WCL's top N by metric and use all of them,
# unfiltered. That is a defensible BUILD reference and a questionable
# ROTATION one: the highest parses on a fight are disproportionately
# lust-stacked, externals-loaded, unusual-comp kills, and a rotation
# copied from one may not be reproducible by the person reading it.
#
# This selects a cohort instead. Request more than we keep, discard
# what cannot be a fair reference, keep the rest, and RECORD what was
# discarded so the data says how it was made.
#
# Deliberately conservative. Every rule here either removes a parse we
# cannot use at all, or one that is far from the field it is supposed
# to represent. Trimming the very top is NOT on by default: it is a
# plausible idea with no evidence behind it yet, and a filter that
# silently reshapes the reference on a hunch is worse than no filter.
# Turn it on with --trim-top once there is a reason to.
#
# Versioned, because cache validity has to include it: the same query
# with a different cohort policy is different data wearing the same
# shape.
COHORT_POLICY_VERSION = 3   # 2026-09-07: one parse per player

# Ask for this multiple of what we keep, so filtering has room to work
# without falling short. 2x is enough to absorb the observed rejection
# rate with margin, and costs one page of rankings, not one per parse.
COHORT_REQUEST_MULTIPLE = 2

# Set from --emit-firstuse. Module level because consensus() is called
# from several places and threading a flag through all of them to carry
# one boolean would be worse than this.
EMIT_FIRSTUSE = False

# A parse whose duration is wildly unlike the rest of the field is not
# comparable to it - the same argument the addon already makes about
# the player's own short pulls. Relative to the MEDIAN, because raid
# fight length varies by comp and key length varies by level and route,
# so no absolute bound is right for both.
COHORT_DURATION_BAND = (0.5, 2.0)

# Below this, filtering does more harm than good: with a handful of
# parses, discarding any leaves something too thin to be a reference,
# and thin-but-honest beats filtered-to-nothing.
COHORT_MIN_FOR_FILTERING = 6


def _entry_player(entry):
    """A stable identity for the player behind a ranking entry.

    Returns None when the entry does not carry enough to identify one,
    which is treated as "cannot be shown to be a duplicate" rather than
    as a distinct player: an unidentifiable parse is kept, because
    dropping every anonymous parse would thin the cohort on exactly the
    fights where anonymity is common.

    Name alone is NOT an identity. Two players on different realms
    share one, and this file already carries the scar: a Shaman named
    the same as an Arcane Mage put Lava Burst and Earthquake into the
    Mage profile. Realm or a numeric id has to be part of the key, and
    when neither is present the answer is None.
    """
    if not isinstance(entry, dict):
        return None
    for key in ("guid", "characterID", "character_id"):
        v = entry.get(key)
        if isinstance(v, (int, str)) and str(v).strip() not in ("", "0"):
            return "id:" + str(v)
    name = entry.get("name")
    server = entry.get("server") or entry.get("serverName") \
        or entry.get("realm")
    if isinstance(server, dict):
        server = server.get("name") or server.get("slug") or server.get("id")
    if name and server:
        return "ns:%s@%s" % (str(name).lower(), str(server).lower())
    return None


def _entry_duration(entry):
    """Seconds, or None when the ranking does not carry it.

    Never assume a field exists. WCL has changed ranking payloads
    before, and a filter that throws on a missing key takes the whole
    rebuild with it - a filter must be able to decline to filter.
    """
    if not isinstance(entry, dict):
        return None
    for key in ("duration", "fightDuration", "length"):
        v = entry.get(key)
        try:
            v = float(v)
        except (TypeError, ValueError):
            continue
        if v > 0:
            # milliseconds if it is implausibly large for a fight
            return v / 1000.0 if v > 10000 else v
    return None


def select_cohort(entries, keep, trim_top=0):
    """Top-N rankings -> the parses that become the reference.

    Returns (kept, report). `report` is provenance, not logging: it is
    written into the data so a reader can see what the cohort was made
    from without re-running anything.
    """
    report = {
        "policy": COHORT_POLICY_VERSION,
        "offered": len(entries or []),
        "kept": 0,
        "dropped": {},
    }

    def drop(reason, n=1):
        report["dropped"][reason] = report["dropped"].get(reason, 0) + n

    usable = []
    for e in entries or []:
        rep = (e or {}).get("report") if isinstance(e, dict) else None
        if not isinstance(rep, dict) or not rep.get("code") \
                or rep.get("fightID") is None:
            # Cannot fetch talents or casts for it, so it can never
            # contribute anything - drop before it costs an API call.
            drop("unfetchable")
            continue
        usable.append(e)

    # Filtering a thin field makes it thinner. Skip straight to the cap.
    if len(usable) >= COHORT_MIN_FOR_FILTERING:
        durs = [d for d in (_entry_duration(e) for e in usable) if d]
        # Needs most of the field to carry duration for the median to
        # mean anything; otherwise decline to filter on it.
        if len(durs) >= max(3, len(usable) // 2):
            durs_sorted = sorted(durs)
            med = durs_sorted[len(durs_sorted) // 2]
            lo, hi = COHORT_DURATION_BAND
            lo, hi = med * lo, med * hi
            filtered = []
            for e in usable:
                d = _entry_duration(e)
                if d is not None and not (lo <= d <= hi):
                    drop("duration_outlier")
                    continue
                filtered.append(e)
            # Never let a filter empty the cohort.
            if len(filtered) >= COHORT_MIN_FOR_FILTERING:
                usable = filtered
            else:
                report["dropped"].pop("duration_outlier", None)
                drop("duration_filter_skipped_thin")

        if trim_top and len(usable) > keep + trim_top:
            usable = usable[trim_top:]
            drop("trimmed_top", trim_top)

    # ONE PARSE PER PLAYER.
    #
    # Rankings list parses, not people. A guild that killed a boss
    # eleven times can occupy much of a spec's top ten, and the
    # reference then describes one player's habits with the authority
    # of ten. "25 observations" from five players is not 25
    # observations, and every confidence number downstream is computed
    # from that count.
    #
    # The best-ranked parse wins, because entries arrive in rank order
    # and the first occurrence is the one already selected for.
    seen, unique = set(), []
    for e in usable:
        pid = _entry_player(e)
        if pid is not None:
            if pid in seen:
                drop("duplicate_player")
                continue
            seen.add(pid)
        else:
            # NOT under `dropped`. These parses are KEPT; the count says
            # how much of the cohort could not be checked for
            # duplicates. Filing a kept parse under "dropped" makes the
            # provenance lie about what happened to it, and it broke an
            # existing test that asserts an unfiltered field drops
            # nothing - correctly.
            report["unidentified"] = report.get("unidentified", 0) + 1
        unique.append(e)
    # ALWAYS applied, unlike the duration filter above.
    #
    # That filter declines on a thin field because a duration outlier
    # is still a real, distinct player and dropping it loses evidence.
    # A duplicate is not evidence: the same person's second kill tells
    # us nothing new about what the field does, however thin the field
    # is. Keeping duplicates to reach a target count would inflate
    # exactly the number the confidence system is computed from.
    usable = unique

    kept = usable[:keep]
    report["kept"] = len(kept)
    report["uniquePlayers"] = len({_entry_player(e) for e in kept
                                   if _entry_player(e) is not None})
    if not report["dropped"]:
        report.pop("dropped")
    if not report.get("unidentified"):
        report.pop("unidentified", None)
    return kept, report


def realm_slug(name, quiet=False):
    """Realm name -> Raider.IO slug.

    WCL returns realm names with TYPOGRAPHIC apostrophes (U+2019), not
    the ASCII one. Stripping only ASCII left "cho’gall", which URL
    encodes to cho%E2%80%99gall and 400s with "Failed to find realm
    cho’gall in region eu" - silently losing the loadout for every
    parse on every apostrophe realm: Cho'gall, Kel'Thuzad, Mal'Ganis,
    Zul'jin, Drak'thul, Anub'arak, Al'Akir and the rest.

    Accents need the same treatment for the same reason: Raider.IO
    slugs Éonar as "eonar" and Área 52 as "area-52", so decompose and
    drop the combining marks rather than sending them through.
    """
    if not name:
        return None
    # Decompose, but strip combining marks ONLY from ASCII bases.
    #
    # Blanket Mn-removal corrupts every non-Latin script it touches.
    # Cyrillic "й" is "и" + combining breve, so stripping turned
    # "Ревущий фьорд" into "ревущии фьорд" - a realm that does not
    # exist, invented by this function. Hangul is worse: NFKD explodes
    # precomposed syllables into Jamo, so "아즈샤라" went to the wire as
    # %E1%84%8B%E1%85%A1... instead of %EC%95%84%EC%A6%88..., turning a
    # canonical name into a non-canonical one.
    #
    # Latin accents still fold, because Raider.IO slugs Éonar as
    # "eonar". Everything else is left intact and recomposed with NFC.
    res = []
    for ch in unicodedata.normalize("NFKD", str(name)):
        if unicodedata.category(ch) == "Mn" and res and res[-1].isascii():
            continue
        res.append(ch)
    s = unicodedata.normalize("NFC", "".join(res)).lower()
    # every apostrophe variant in use: ASCII, right single quote,
    # left single quote, modifier letter apostrophe, grave/acute accent
    # used as a quote by some clients.
    for ch in ("'", "\u2019", "\u2018", "\u02bc", "\u0060", "\u00b4"):
        s = s.replace(ch, "")
    s = s.replace(".", "")
    # parentheses appear in "Aggra (Portugues)" -> "aggra-portugues"
    s = s.replace("(", " ").replace(")", " ")
    s = re.sub(r"[\s_]+", "-", s.strip())
    s = re.sub(r"-{2,}", "-", s).strip("-")
    if not s:
        return None
    # Raider.IO addresses KR/RU/CN/TW realms by their ENGLISH slug, not
    # their localised name, so no amount of normalisation gets there
    # from here - it needs a lookup. Unmapped ones are returned as-is
    # and warned about, because a 400 that names the realm is
    # collectable; a guessed slug that happens to match a DIFFERENT
    # real realm silently fetches the wrong player's talents.
    mapped = REALM_NAME_OVERRIDES.get(s)
    if mapped:
        return mapped
    if not s.isascii() and not quiet:
        # Only reachable when the caller had no authoritative slug to
        # fall back FROM. The build path asks Warcraft Logs first and
        # passes quiet=True, so this fires for a realm the API itself
        # could not resolve - which is a different and much rarer
        # problem than the one this used to report.
        log(f"  [warn] realm {name!r} could not be resolved to a slug"
            f" - its loadout will be lost")
    return s


def fetch_loadout_string(rio, entry, spec_name):
    """WCL knows WHO the top parses are; Raider.IO knows their talent
    import string. Neither has both, so chain them.

    Caveat handled honestly: RIO returns the character's CURRENT build,
    which may not be what they ran in that log. We check the spec still
    matches and label the string with its source rather than implying it
    came from the parse itself.
    """
    name = entry.get("name")
    server = entry.get("server") or {}
    # ASK, DO NOT DERIVE. Warcraft Logs knows the slug; the localised
    # realm name cannot be turned into one for CJK or Cyrillic realms.
    # The derived value is still computed, but only to check the two
    # slug spaces agree where we can see both.
    derived = realm_slug(server.get("name"), quiet=True)
    realm = rio.wcl and rio.wcl.server_slug(server.get("id")) or None
    if realm and derived and rio.wcl:
        if realm == derived:
            rio.wcl.slug_agree += 1
        elif derived.isascii():
            # A Latin realm where our own derivation works is the one
            # place the two can be compared. A disagreement there means
            # the slug spaces are NOT the same and every non-Latin
            # lookup is suspect - so it is collected, not ignored.
            if len(rio.wcl.slug_differ) < 12:
                rio.wcl.slug_differ.append((server.get("name"),
                                            derived, realm))
    if not realm:
        # Warcraft Logs had no slug for this server. The derived name is
        # the only remaining option and it cannot work for a non-Latin
        # realm, so say so once, here, where both attempts are known to
        # have failed.
        realm = realm_slug(server.get("name"))
    region = (server.get("region") or "us").lower()
    if not name or name == "Anonymous" or not realm:
        return None

    prof = rio.get("/characters/profile", region=region, realm=realm,
                   name=name, fields="talents")
    if not prof:
        return None
    if prof.get("active_spec_name") != spec_name:
        return None      # respecced since the log; the string would mislead

    tl = prof.get("talentLoadout") or {}
    text = (tl.get("exportLoadoutText") or tl.get("loadout_text")
            or tl.get("importLoadoutText"))
    if not text:
        return None

    # Ship the node list alongside the string. Raider.IO returns the
    # character's CURRENT build, which after a raid night is often their
    # key build - so the addon needs a way to check whether this string
    # actually matches the build that was logged.
    nodes = []
    for entry in tl.get("loadout") or []:
        node = entry.get("node") or {}
        nid = node.get("id") or entry.get("nodeID") or node.get("nodeID")
        if nid:
            nodes.append(nid)

    return {"string": text, "nodes": nodes,
            "source": f"{name}-{server.get('name')} ({region.upper()})"}


def build_reference_wcl(w, encounter_id, combos, per_spec=3, metric="auto",
                        with_casts=False, cast_samples=3, rio=None,
                        difficulty=None, fallback=True, min_parses=2,
                        trim_top=0, per_tree=0,
                        min_per_tree=MIN_PARSES_PER_HERO_TREE, timelines=False):
    """difficulty: preferred WCL difficulty id, or None for WCL's default.
    timelines: --timelines on a raid boss (buffs, deaths, the boss's casts).

    On a fresh tier mythic rankings are thin or empty for weeks while
    heroic fills in within days. Rather than shipping one spec built on a
    single mythic parse (or nothing), each spec walks DOWN the ladder
    until it finds at least `min_parses`, and records which rung it
    landed on. The addon shows that per spec, so a heroic-derived
    reference is never passed off as a mythic one.

    A spec that finds 1 mythic parse and 8 heroic ones is better served
    by heroic: talent consensus across 8 logs beats one person's build,
    and the openers transfer between difficulties even where tuning
    doesn't.
    """
    specs = {}
    specs["__meta"] = {"encounterID": encounter_id}
    misses = []
    failed_specs = []
    # Profiles the trait data could not place in any hero tree. Not the
    # same as a converged field, and the difference has never been
    # visible before shipping.
    unidentifiable = []

    ladder = []
    if difficulty:
        ladder = [d for d in (5, 4, 3) if d <= difficulty] if fallback else [difficulty]
    else:
        ladder = [None]

    for class_name, spec_name in combos:
        if class_name is None:
            continue
        m = metric_for(class_name, spec_name, metric)

        entries, usedC, usedS, usedDiff = [], class_name, spec_name, None
        w.spec_failed = False
        # Deeper slice when stratifying; see strat_depth.
        want_n = (strat_depth(per_tree) if per_tree
                  else per_spec * COHORT_REQUEST_MULTIPLE)
        for rung in ladder:
            ents, uc, us = w.spec_top_variants(encounter_id, class_name,
                                               spec_name,
                                               n=want_n,
                                               metric=m, difficulty=rung)
            # THE RUNG IS CHOSEN ON PARSES, NOT ON TREES.
            #
            # An earlier version of this required two hero trees before
            # accepting a rung, so that sixty mythic parses which are
            # all Archon would not stratify into one bucket. That is
            # wrong, and wrong in the expensive direction: plenty of
            # specs genuinely take ONE tree for raiding, and one for
            # Mythic+, and for those the rule would walk down from
            # mythic to heroic to normal hunting a tree nobody plays -
            # trading the best field available for a weaker one and
            # finding nothing.
            #
            # A single-tree field is a FACT about the field, not a
            # failure to find data. The emitter already treats it that
            # way: where the trait data places most parses and still
            # finds no second tree, it emits no split, and the addon
            # reads an unsplit reference for a converged field as
            # hero-specific and keeps the whole sample. That is the
            # right comparison - you against the only tree anyone
            # plays - not a hero-blind one.
            #
            # What the depth buys is the difference between "one tree"
            # and "we did not look far enough": at strat_depth a second
            # tree absent from six hundred ranked parses is a statement,
            # where absent from fifty was a slice.
            enough = rung_acceptable(ents, min_parses)
            if enough:
                entries, usedC, usedS, usedDiff = ents, uc, us, rung
                break
            # keep the best thin result in case every rung is thin
            if ents and len(ents) > len(entries):
                entries, usedC, usedS, usedDiff = ents, uc, us, rung
            if rung is not None and len(ladder) > 1:
                time.sleep(0.2)

        # SELECT THE COHORT BEFORE ANYTHING COSTS AN API CALL.
        #
        # Placed here on purpose: talents, loadouts and cast logs are
        # all fetched per-parse below, so filtering afterwards would
        # mean paying for parses we then throw away - on a 4-hour
        # rebuild that is the difference between a filter being free
        # and being expensive.
        _cohort = None
        if entries:
            # THE CAP HAS TO MOVE, NOT JUST THE SELECTION.
            #
            # select_cohort both FILTERS (private, anonymised, malformed,
            # duration outliers) and CAPS at `keep`. Stratifying after it
            # with keep=per_spec threw the deep slice away before the
            # stratifier ever saw it: a live run asked for 600 ranks and
            # reported "1 tree(s) from 25 searched", because 25 is where
            # the cohort had already been cut. Voidweaver was never
            # looked for past rank 25.
            #
            # So when stratifying, the cohort keeps the whole searched
            # depth and the per-tree quota becomes the only cap. The
            # filtering still runs first, which is what stops a tree's
            # quota filling with parses that are then discarded.
            _keep = cohort_keep(per_spec, per_tree)
            entries, _cohort = select_cohort(
                entries, keep=_keep, trim_top=trim_top)
            # STRATIFY AFTER THE USABILITY FILTER, BEFORE ANY FETCH.
            #
            # select_cohort drops private, anonymised and malformed
            # parses; stratifying before it would fill a tree's quota
            # with parses that are then discarded, and the bucket would
            # come out short for a reason the report no longer explains.
            #
            # This costs no API time. characterRankings hands back the
            # whole ranked list in one query and the old rule then took
            # the top `per_spec` of the FIELD - so if the field converged
            # on one tree you got one bucket and the comparison went
            # hero-blind. On Priest Shadow that was 1 encounter in 19.
            # Choosing differently from a list already in memory is free.
            #
            # The report goes INSIDE `cohort` rather than beside it.
            # consensus() rebuilds profiles field by field, so a new
            # sibling field silently never reaches the artifact - that is
            # how castSkipped, cpmDist and cohort itself each went
            # missing once. `cohort` is already plumbed end to end, so
            # riding it means the provenance arrives without a second
            # bug to find.
            if per_tree and entries:
                entries, _strat = select_stratified(
                    entries, per_tree, max_rank=strat_depth(per_tree))
                if _cohort is not None:
                    _cohort["stratified"] = _strat
                    _cohort["kept"] = len(entries)
                # SAY IT OUT LOUD. The report was written into `cohort`
                # and nothing printed it, so a live run showed 25 players
                # and no way to tell whether that was one tree filled or
                # two half-filled - the exact question the flag exists
                # to answer. One line per spec, because this is the line
                # you read to decide whether a refetch was worth it.
                _tl = ", ".join(
                    "tree %s: %d%s to rank %d"
                    % (t, d["count"], " SHORT" if d["short"] else "",
                       d["deepest_rank"])
                    for t, d in sorted(_strat["trees"].items()))
                log(f"  {class_name} {spec_name}: "
                    f"{_strat['trees_found']} tree(s) from "
                    f"{_strat['searched']} searched"
                    + ("" if _strat["exhausted"] else " (truncated)")
                    + (f", {_strat['unattributed']} unattributable"
                       if _strat["unattributed"] else "")
                    + (" - SINGLE-TREE FIELD" if _strat["single_tree"]
                       else "")
                    + (f" [{_tl}]" if _tl else ""))
                if not entries:
                    # Every parse lacked a resolvable hero tree. Falling
                    # back to the unstratified list would be reasonable
                    # and would also hide the fact, so it is said out
                    # loud and the spec is skipped like any other miss.
                    log(f"  {class_name} {spec_name}: no parse carries a"
                        f" hero tree"
                        f" ({_strat['unattributed']} of"
                        f" {_strat['available']} unattributable)")
        if entries and not specs["__meta"].get("encounterName"):
            specs["__meta"]["encounterName"] = w.last_encounter_name or "?"
        if w.spec_failed:
            # 1.10.3 T11: a rung's query FAILED. Without data the spec is
            # missing for a server's reason, not the field's; with data it
            # may have fallen to a lower difficulty because of it. Either
            # way it is a failure (recorded in w.failures), never a miss.
            failed_specs.append(f"{class_name} {spec_name}")
        if not entries:
            # One line per spec, times forty specs, times seventeen
            # encounters, is 680 lines of identical text that buries the
            # one line worth reading. Collect and summarise instead.
            if not w.spec_failed:
                misses.append(f"{class_name} {spec_name}")
            continue
        if usedDiff is not None and ladder[0] is not None and usedDiff != ladder[0]:
            log(f"  {class_name} {spec_name}: fell back to "
                f"{w.DIFF_NAME.get(usedDiff, usedDiff)} "
                f"({len(entries)} parses)")
        if (usedC, usedS) != (class_name, spec_name):
            log(f"  (matched as {usedC}/{usedS})")
        if len(combos) == 1:
            log("  --- first ranking entry, in full ---")
            log(shape(entries[0], max_depth=4, max_items=40))
        for e in entries:
            aggregate_wcl_entry(specs, class_name, spec_name, e)
        key = f"{class_name}:{spec_name}"
        # How this cohort was made, recorded in the data rather than
        # only in a log nobody keeps. Written only when something was
        # actually discarded, so an untouched field stays clean.
        # ALWAYS, not only when something was discarded.
        #
        # Under the reference-population model the composition IS the
        # claim: the addon says "15 reference players", and a reader
        # should be able to ask how many people that actually was. A
        # clean field is the most interesting case to be able to prove,
        # not the one to stay silent about.
        if _cohort:
            specs[key]["cohort"] = _cohort
        # stamp the rung this spec actually came from; the addon surfaces
        # it so heroic-derived advice is labelled as such
        if usedDiff is not None:
            specs[key]["difficulty"] = w.DIFF_NAME.get(usedDiff, str(usedDiff))
        if rio is not None and not specs[key].get("loadout"):
            for e in entries[:4]:
                got = fetch_loadout_string(rio, e, usedS)
                if got:
                    specs[key]["loadout"] = got["string"]
                    specs[key]["loadoutSource"] = got["source"]
                    specs[key]["loadoutNodes"] = got.get("nodes") or []
                    break
                time.sleep(0.2)

        # Cluster now: rankings are all in, and the cast loop below
        # needs to know which tree each sampled parse played.
        sp = specs[key]
        # GROUND TRUTH FIRST, INFERENCE AS FALLBACK.
        #
        # Client data states which hero tree every talent entry belongs
        # to, so grouping parses is a lookup rather than a guess. The
        # inference stays behind it: if trait data is missing, stale, or
        # the field holds no hero talents at all, the old behaviour is
        # exactly what happens - no regression, just a better first try.
        _psets = sp.get("parseSets") or []
        _sigs, _order = hero_split_from_trees(_psets, TRAIT_ENTRY_SUBTREE,
                                              min_per_tree=min_per_tree)
        # NO SPLIT IS AN ANSWER, NOT A REASON TO GUESS.
        #
        # hero_split_from_trees returns nothing in two different
        # situations and the old code treated them alike: the field is
        # unanimous on one hero tree, or the trait data could not
        # classify these parses at all. Only the second is a case for
        # inference.
        #
        # Falling back on the first produced buckets that are not hero
        # buckets. Live, on Nek'zali: two Shadow Priest buckets, both
        # playing Archon, one of them 2 builds and 1 cast log behind a
        # 1-id signature. The field was unanimous - almost every raiding
        # Shadow Priest runs Archon - so cluster_hero_trees divided the
        # parses on whatever else varied, which is class talents. The
        # addon then had to notice every bucket played the player's tree
        # and use the whole sample anyway. 103 of 337 buckets in the
        # last build were that shape.
        #
        # Asking assign_hero_trees directly is what separates the two:
        # it says how many parses the trait data could place, before
        # min_per_tree throws away the ones that did not clear it.
        _placed = 0
        _heroPop = {}
        if TRAIT_ENTRY_SUBTREE:
            for _sub, _members in assign_hero_trees(
                    _psets, TRAIT_ENTRY_SUBTREE).items():
                _placed += len(_members)
                _heroPop[_sub] = len(_members)
        # HOW MANY OF THE FIELD RUN EACH TREE, REGARDLESS OF BUCKETS.
        #
        # A tree with two parses is too thin to score against - p10-p90
        # and a MAD from two people are not a reference. But "2 of 27
        # top parses run Voidweaver" is worth telling a Voidweaver
        # player, and nothing in the artifact carried it, so the only
        # two outcomes were a two-person reference or silence.
        #
        # This is the changelog's own rule one level up: a minority
        # TALENT choice is reported as a minority choice rather than an
        # error, and a minority hero tree deserves the same treatment.
        # Counts, not a verdict - the addon can say the field is 25/2
        # without telling anyone which tree to play.
        #
        # Emitted separately from heroClusters on purpose. The clusters
        # answer "can this be scored"; this answers "what is the field
        # doing", and collapsing them is what forced the choice above.
        if _heroPop:
            sp["heroPopulation"] = dict(_heroPop)
        # THE INVARIANT, SAID OUT LOUD AT BUILD TIME.
        #
        # Three states used to reach the artifact looking identical:
        # a real split, a field that converged on one tree, and a
        # profile the trait data could not place at all. Only the third
        # is a problem, and it currently surfaces as a silent "not
        # scored" that a user has to notice and report. Demon Hunter
        # Devourer on Ula'tek is the live case.
        #
        # Collected and summarised rather than logged per spec: one line
        # times forty specs times seventeen encounters is 680 lines that
        # bury the one worth reading, which is the same reason `misses`
        # exists below.
        _verdict = hero_verdict(_placed, len(_psets), 2 if _sigs else 1)
        if _verdict == "unidentifiable" and _psets:
            unidentifiable.append(
                f"{class_name} {spec_name} "
                f"({_placed}/{len(_psets)} parses placed)")
        if _sigs:
            sp["heroClusters"] = _sigs
            sp["heroSubTrees"] = _order      # bucket index -> sub_tree id
        elif _psets and _placed >= len(_psets) / 2:
            # The trait data placed most of these parses and still found
            # no second tree worth the name. That is a fact about the
            # field, and the honest emission is nothing at all - the
            # spec-level profile is the right reference.
            #
            # Unless the field is MOSTLY one tree: then the right
            # reference is that tree without its outliers, and
            # majority_tree_split says so from trait data alone. A field
            # that is entirely one tree still emits nothing here.
            _msigs, _morder = majority_tree_split(
                _psets, TRAIT_ENTRY_SUBTREE, min_per_tree=min_per_tree)
            if _msigs:
                sp["heroClusters"] = _msigs
                sp["heroSubTrees"] = _morder
            else:
                sp["heroClusters"] = []
                sp.pop("heroSubTrees", None)
        else:
            # Trait data absent, stale, or unable to place these parses.
            # The old behaviour, unchanged, for the case it was written
            # for.
            sp["heroClusters"] = cluster_hero_trees(_psets)
            sp.pop("heroSubTrees", None)
        if sp["heroClusters"]:
            tally = {}
            for ps in (sp.get("parseSets") or []):
                hi = hero_index(sp["heroClusters"], ps)
                tally[hi] = tally.get(hi, 0) + 1
            sp["heroSamples"] = {i: tally.get(i, 0)
                                 for i in range(len(sp["heroClusters"]))}
            sp["heroUnknown"] = tally.get(None, 0)
            # Per-tree talent histograms, so BUILD consensus is drawn
            # from players who made the same hero choice.
            # One exact build per hero bucket, taken from a parse that
            # actually played that tree. Without this the import string
            # came from the spec-wide pool and could be the other tree's.
            hb = {}
            for pi, ps in enumerate(sp.get("parseSets") or []):
                hi2 = hero_index(sp["heroClusters"], ps)
                if hi2 is None or hi2 in hb:
                    continue
                pb = (sp.get("parseBuilds") or [None] * (pi + 1))[pi] \
                    if pi < len(sp.get("parseBuilds") or []) else None
                if not pb or not pb.get("talents"):
                    continue
                build = []
                for t in pb["talents"]:
                    tid = t.get("talentID") or t.get("guid") or t.get("id")
                    if tid:
                        build.append({"e": int(tid),
                                      "r": int(t.get("rank") or t.get("points") or 1)})
                if build:
                    hb[hi2] = {"topBuild": build, "topBuildSource": pb.get("source")}
            sp["heroBuilds"] = hb

            hn = {}
            for ps in (sp.get("parseSets") or []):
                hi = hero_index(sp["heroClusters"], ps)
                if hi is None:
                    continue
                d = hn.setdefault(hi, {})
                for e in ps:
                    d[str(e)] = d.get(str(e), 0) + 1
            sp["heroNodes"] = hn

            # THE TWO COUNTS AUDIT EACH OTHER, HERE, WHERE BOTH EXIST.
            #
            # tally[i] is how many parses landed in bucket i; hn[i] is a
            # histogram over those same parses, so no count in it can
            # exceed tally[i]. Both come from one hero_index call over
            # one list, twenty lines apart, and cannot disagree in a
            # consistent run.
            #
            # They disagree in the shipped data. 190 of 224 buckets in
            # the 2026-09-03 build declare fewer players than their own
            # node histogram holds - Evoker:Augmentation bucket 0 says 6
            # against a node held by 11 - and 66 buckets in the build
            # before it. The addon reads `samples` as "N reference
            # players", so those buckets have been quoting a
            # denominator nothing else in the file agrees with, and it
            # shipped that way in 0.9.19.
            #
            # This cannot say which run produced it. It can make the
            # next one say so at the moment of measurement instead of
            # two hours later in a validator.
            HERO_AUDIT["buckets"] += len(hn)
            for i, tallied, nmax in hero_count_mismatches(tally, hn):
                HERO_AUDIT["bad"] += 1
                where = (f"{class_name}:{spec_name} bucket {i}: "
                         f"{tallied} players tallied, node held by {nmax}")
                if HERO_AUDIT["first"] is None:
                    HERO_AUDIT["first"] = where
                log(f"    HERO COUNT MISMATCH {where}")

        if with_casts:
            got = 0
            is_healer = (class_name, spec_name) in HEALER_SPECS
            # Tanks get the same treatment healers do, for the same
            # reason: the cast list alone cannot tell you whether the
            # job got done. For a healer that is where the heal landed;
            # for a tank it is whether the mitigation was up and whether
            # the damage that got through was healed back.
            is_tank = is_tank_spec(class_name, spec_name)
            buttons = tank_buttons(class_name, spec_name) if is_tank else None
            tank_missing = 0
            # OVER-REQUEST AND BACKFILL.
            #
            # This took exactly the first `cast_samples` ranked parses
            # and accepted whatever survived. A private report, an
            # anonymised parse or a malformed response therefore did not
            # cost a candidate, it cost a SAMPLE: ask for three, hit two
            # private logs, ship a profile built from one parse. The
            # artifact then says castSamples = 1 with no indication that
            # two were attempted, and the addon correctly reports low
            # confidence for a reason nobody can see.
            #
            # Now the loop walks further down the ranking until it has
            # the number that was asked for, or runs out of candidates.
            # The ranked list is already fetched in one query, so the
            # extra candidates cost nothing to obtain and only cost an
            # events call when one is actually needed.
            #
            # The cap keeps a spec whose reports are mostly private from
            # walking the entire ranking: at three times the request we
            # are no longer sampling the top of the field, which is a
            # different population and a Phase 4 decision, not something
            # to do by accident here.
            attempted = 0
            budget = cast_budget(len(entries), cast_samples)
            skips = {}
            for e in entries[:budget]:
                if got >= cast_samples:
                    break
                attempted += 1
                # One malformed response should cost one parse, not the
                # whole build. A shape surprise two hours in used to raise
                # and take every completed encounter with it, because the
                # cache is only written at the end of each encounter.
                _cof, _gap, _life = {}, {}, {}
                try:
                    # --timelines: the boss's own casts, collected once per boss
                    _boss = (BOSS_CASTS.setdefault(str(encounter_id), {"v": 1, "kills": []})
                             if timelines else None)
                    (seq, cpm, trans, dur, first_at,
                     rdeaths, rphases) = fetch_casts_for(w, e,
                                                         cofire_out=_cof,
                                                         gaps_out=_gap,
                                                         timelines=timelines,
                                                         boss_out=_boss,
                                                         life_out=_life)
                    # ON A MISS THE LAST SLOT IS THE REASON, NOT PHASES.
                    # fetch_casts_for returns seven values either way;
                    # when the first is None the seventh says which of
                    # its three exits ran. Overloaded deliberately and
                    # documented at both ends, because the alternative
                    # was what shipped: three exits returning four
                    # values into a seven-value unpack, so every one of
                    # them surfaced as an unexplained ValueError.
                    if seq is None and isinstance(rphases, str):
                        skips[rphases] = skips.get(rphases, 0) + 1
                        rphases = None
                except Exception as exc:
                    # A real surprise, now that the self-inflicted one is
                    # gone. Worth the noise: one malformed response
                    # should cost one parse, not the build.
                    log(f"    cast fetch failed for one parse: "
                        f"{type(exc).__name__}: {exc}")
                    seq, first_at = None, None
                    rdeaths, rphases = None, None
                if seq:
                    hi = hero_index(specs[key].get("heroClusters") or [],
                                    parse_entry_set(e))
                    merge_rotation(specs[key], seq, cpm, trans, dur,
                                   hero=hi, first_at=first_at,
                                   deaths=rdeaths, phases=rphases,
                                   cofire=_cof or None,
                                   gap=_gap.get("perMin"),
                                   gap_rule=_gap.get("rule"),
                                   gap_skip=_gap.get("skip"),
                                   gap_died=_gap.get("died"),
                                   life=_life or None)
                    got += 1
                else:
                    # usually an anonymised parse or a private report.
                    # Counted once at the end from attempted-vs-got, so
                    # this branch only needs to not stop the walk.
                    pass
                if is_healer:
                    # healers get one extra call per sampled parse; the
                    # cast list alone cannot tell you whether the heal
                    # landed on anybody who needed it
                    try:
                        # Hero-segmented, same as the cast data. A
                        # healer's hero choice changes their healing as
                        # much as a DPS's changes their rotation, so a
                        # blended overheal reference describes nobody.
                        _h = fetch_heal_for(w, e)
                        merge_heal(specs[key], _h)
                        _hi = hero_index(specs[key].get("heroClusters") or [],
                                         parse_entry_set(e))
                        if _hi is not None:
                            merge_heal(
                                specs[key].setdefault("heroAcc", {})
                                          .setdefault(_hi, {}), _h)
                    except Exception as exc:
                        log(f"    heal fetch failed for one parse: "
                            f"{type(exc).__name__}: {exc}")
                    time.sleep(0.2)
                if is_tank:
                    try:
                        # Hero-segmented for the same reason the cast
                        # data is: a Vengeance running one hero tree
                        # mitigates differently from one running the
                        # other, and a blended figure describes neither.
                        _t = fetch_tank_for(w, e, buttons)
                        if not _t:
                            tank_missing += 1
                        merge_tank(specs[key], _t)
                        _hi = hero_index(specs[key].get("heroClusters") or [],
                                         parse_entry_set(e))
                        if _hi is not None:
                            merge_tank(
                                specs[key].setdefault("heroAcc", {})
                                          .setdefault(_hi, {}), _t)
                    except Exception as exc:
                        tank_missing += 1
                        log(f"    tank fetch failed for one parse: "
                            f"{type(exc).__name__}: {exc}")
                    time.sleep(0.2)
                time.sleep(0.2)
            specs[key]["castSamples"] = got
            # Recorded, not just counted. `castSkipped` was tallied and
            # then dropped on the floor, so the artifact could not say
            # whether a thin profile was thin because the field is small
            # or because its logs were unreadable. Those need different
            # responses and they looked identical.
            if attempted > got:
                specs[key]["castSkipped"] = attempted - got
            if got < cast_samples:
                # WHY it was short, not just that it was. Before this,
                # the reason was several hundred identical ValueErrors
                # scattered through the log with no summary, and the
                # cohort line beside them said nothing about cause.
                # "ONLY N CANDIDATES" IS A REASON.
                #
                # This printed "no reason recorded" whenever nothing was
                # skipped - but a cohort of 18 from 18 candidates is not
                # a mystery, it is a small field, and saying no reason
                # was recorded implies something went unexplained. The
                # 2026-09-14 build printed that on a dozen specs where
                # nothing had gone wrong at all.
                why = ", ".join("%s x%d" % (r, n)
                                for r, n in sorted(skips.items(),
                                                   key=lambda kv: -kv[1]))
                if not why:
                    why = ("only %d parses to sample" % attempted
                           if attempted <= cast_samples
                           else "no reason recorded")
                log(f"    cast cohort short: wanted {cast_samples}, "
                    f"got {got} from {attempted} candidates  ({why})")
            if is_tank and tank_missing:
                # Said out loud, per spec. A tank block built from three
                # of ten sampled parses is still emitted - it is real
                # data - but the run should not be able to look clean
                # while two thirds of the tank evidence quietly went
                # missing.
                log(f"    tank tables unavailable for {tank_missing} of "
                    f"{len(entries[:cast_samples])} sampled parses")
        log(f"  {class_name} {spec_name}: {specs[key]['samples']} players, "
            f"{len(specs[key]['nodes'])} talent entries"
            + (f", {specs[key].get('castSamples', 0)} cast logs" if with_casts else "")
            + (", build string" if specs[key].get("loadout") else "")
            + f" (metric={m}"
            + (f", {specs[key]['difficulty']}" if specs[key].get("difficulty") else "")
            + ")")
        time.sleep(0.2)

    if misses:
        total = len([c for c in combos if c[0]])
        if len(misses) == total:
            # every single spec empty is a malformed query far more often
            # than it is uncleared content
            log(f"  NO RANKINGS FOR ANY SPEC ({total}/{total})"
                + (f" at difficulty {difficulty}" if difficulty else ""))
        else:
            log(f"  no rankings for {len(misses)} of {total} specs: "
                + ", ".join(misses[:6])
                + (f" and {len(misses) - 6} more" if len(misses) > 6 else ""))
    if failed_specs:
        log(f"  FAILED: {len(failed_specs)} spec ranking queries got a server or"
            f" network error (NOT 'no rankings'): " + ", ".join(failed_specs))
    if unidentifiable:
        # Seen BEFORE shipping, which is the whole point. A profile the
        # trait data cannot place in any hero tree can never be scored
        # on hero talents, however the parses are sampled, and until now
        # that reached the user as a silent "not scored".
        log(f"  HERO-UNIDENTIFIABLE: {len(unidentifiable)} spec(s) - no"
            f" parse belongs to a known hero tree: "
            + ", ".join(unidentifiable[:6])
            + (f" and {len(unidentifiable) - 6} more"
               if len(unidentifiable) > 6 else ""))
    return specs


def build_reference(rio, season, region, dungeons, per_dungeon=20):
    specs = {}
    pages = max(1, (per_dungeon + 19) // 20)   # 20 rankings per page
    for slug in dungeons:
        runs = rio.top_runs(season, slug, region, n=per_dungeon,
                            pages=pages, quiet=True) or []
        before = sum(len(s["seen"]) for s in specs.values())
        for entry in runs:
            run = entry.get("run", entry)
            rid = run.get("keystone_run_id") or run.get("id")
            if not rid:
                continue
            det = rio.get("/mythic-plus/run-details", season=season, id=rid)
            for member in (det or {}).get("roster") or []:
                aggregate_member(specs, member)
            time.sleep(0.4)   # their docs ask for backoff discipline
        after = sum(len(s["seen"]) for s in specs.values())
        log(f"  {slug}: {len(runs)} runs, +{after - before} new characters, "
            f"{len(specs)} specs so far")
    return specs


# encounter id -> (name, zone, kind), filled by discovery. Authoritative,
# free, and cannot fail independently of the discovery that produced the
# encounter list in the first place.
ENC_INFO = {}

# Bump when consensus() changes the SHAPE of an emitted profile - a new
# field, a renamed one, a different meaning. The cache stores finalised
# profiles, so an old bundle silently produces old-shaped data under a
# new build: that is how per-hero topBuild, segmented overheal and real
# castSamples all appeared to "not work" until someone thought to pass
# --fresh. Putting it in the cache key makes the invalidation automatic
# and narrow instead of manual and total.
#
#   1  pre-hero
#   2  hero buckets, per-hero topBuild/overheal, counted castSamples
#   3  hero overheal denominator unified with the spec path
#      (over/(total+over)); overheal byId restricted to cast abilities
#   4  tank block (mitigation uptime, dtps, self-healing, button map)
#      at spec level and per hero bucket
#   5  derived-cast marks (per-ability count of parses above a human
#      cast rate), spec level and per hero bucket
#   6  keystone level range recorded per spec for dungeon references
#   7  choice-node alternatives in spellRelations; hero buckets no
#      longer inferred when the trait data placed the parses and found
#      no second tree
#   8  first-use timing per ability (median seconds from fight start);
#      realm slug fetched from WCL rather than derived
#   9  reference deaths per spec: how many sampled parses died and to
#      what
#  10  phase boundaries: median seconds from fight start per phase id
CACHE_SCHEMA = 10

EMIT_SEASON = None      # set from --season before emitting
EMIT_DIFFICULTY = None  # set from --difficulty: "heroic" for a Heroic build (task 9b)
EMIT_PER_TREE = None    # set from --per-tree: players per hero tree, into ReferenceMeta.perTree
PER_TREE_EXPECTED = 25  # what the shipped data is built with (owner, after task 9b)


def per_tree_of(multi):
    """ReferenceMeta.perTree: players per hero tree, read from the cohorts
    themselves (cohort.stratified.per_tree), so a re-emit from a cache says
    what the cache holds whatever flags the re-emit was given. With no
    stratified cohort in the data: --per-tree's value (0 = the top of the
    whole field), else None, and the field is left out."""
    seen = set()
    for eid, bundle in (multi or {}).items():
        if str(eid).startswith("__") or not isinstance(bundle, dict):
            continue
        for k, prof in bundle.items():
            if str(k).startswith("__") or not isinstance(prof, dict):
                continue
            st = (prof.get("cohort") or {}).get("stratified") if isinstance(prof.get("cohort"), dict) else None
            if isinstance(st, dict) and st.get("per_tree"):
                seen.add(int(st["per_tree"]))
    if seen:
        return max(seen)
    return None if EMIT_PER_TREE is None else int(EMIT_PER_TREE)


def per_tree_warning(args):
    """The warning for a --build without --per-tree, else None.

    The shipped data is stratified: up to 25 players of EACH hero tree.
    Without --per-tree a build keeps the top of the whole field, which on
    a spec that converges on one tree leaves the other tree with no
    comparison at all. Loud, not fatal: an experiment may want it.
    """
    if not getattr(args, "build", False) or int(getattr(args, "per_tree", 0) or 0) > 0:
        return None
    bar = "  " + "!" * 66
    return "\n".join([
        bar,
        "  WARNING: --build without --per-tree. Players on the less popular",
        "  hero tree lose their comparison. The shipped data is built with",
        f"  --per-tree {PER_TREE_EXPECTED}. Stop now (Ctrl+C) unless this is on purpose.",
        bar,
    ])


def separate_difficulty(args):
    """The raid difficulty this build is a file of its own for, or None.

    Release 1, task 9b: Heroic top players are built apart from Mythic's -
    their own cache, their own output file, raid bosses only, and never a
    fallback to another difficulty, so a Heroic profile is always Heroic.
    Mythic (the default) and "any" keep every name and behaviour they had:
    an existing cache keeps its key.
    """
    d = str(getattr(args, "difficulty", "") or "").strip().lower()
    return d if d in ("heroic", "normal", "lfr") else None


def apply_difficulty(args):
    """Set a separate-difficulty build's rules on its arguments: no
    fallback, its own output name, and no --install (the shipped addon
    loads one data file today; the class split, task 9c, is what puts a
    second one in it). False when the build must not run."""
    sep = separate_difficulty(args)
    globals()["EMIT_DIFFICULTY"] = sep
    if not sep:
        return True
    args.no_fallback = True
    if getattr(args, "out", "SpecData.lua") == "SpecData.lua":
        args.out = f"SpecData_{sep.capitalize()}.lua"
    if getattr(args, "install", ""):
        log(f"  [fatal] --install is not for a {sep} build: it would replace"
            " SpecData.lua. Build with --out outside the addon instead.")
        return False
    return True


def wrap_difficulty(text, difficulty):
    """A Mythic file unchanged; another difficulty's kept apart from it.

    The body stays byte-for-byte the shape every tool parses
    (NS.Reference.__byEncounter[...]), but fills a table of its own and
    hands it to the addon as NS.ReferenceByDifficulty[difficulty], so
    loading it never touches Mythic's NS.Reference or NS.ReferenceMeta.
    """
    if not difficulty:
        return text
    head = "local ADDON_NAME, NS = ..."
    assert head in text, "emitted file has no namespace line"
    text = text.replace(head, "\n".join([
        "local ADDON_NAME, ROOT = ...",
        f"-- {difficulty.upper()} top players (release 1, task 9b): this file fills",
        "-- its own tables and hands them to the addon below, so Mythic's",
        "-- NS.Reference and NS.ReferenceMeta are never touched.",
        "local NS = {}",
    ]), 1)
    text = text.replace("NS.ReferenceMeta = {",
                        "NS.ReferenceMeta = {\n" f"    difficulty = {json.dumps(difficulty)},", 1)
    return text.rstrip("\n") + "\n" + "\n".join([
        "ROOT.ReferenceByDifficulty = ROOT.ReferenceByDifficulty or {}",
        f"ROOT.ReferenceByDifficulty[{json.dumps(difficulty)}] = "
        "{ meta = NS.ReferenceMeta, ref = NS.Reference }",
    ])


EMIT_ANON = "full"      # set from --anonymize before emitting

# Run-level tally of the hero-bucket self-check in build_reference_wcl.
# Module level because the check happens per spec per encounter and the
# summary has to speak once, for the whole run.
HERO_AUDIT = {"buckets": 0, "bad": 0, "first": None}


def cached_partition_stale(entry, now_part):
    """A cached encounter built from a partition other than the one in use."""
    if now_part is None:
        return False
    cached = (entry or {}).get("__partition") if isinstance(entry, dict) else None
    return cached != now_part


def logs_patch(name):
    """'12.1.5' from a partition name that IS a patch number, else None."""
    m = re.match(r"^\s*(\d+\.\d+(?:\.\d+)?)\s*$", str(name or ""))
    return m.group(1) if m else None


def cache_file(args):
    """The cache path for these arguments. ONE definition.

    cache_path.py used to recompute this formula independently and got
    a different answer, because --encounters is rewritten from "auto"
    to the discovered id list before the key is built. The helper said
    the cache existed, the build said it did not, and the guard fired
    on a cache sitting right there. Two copies of a rule are two rules.
    """
    # ONLY WHEN IT IS ON. Adding this token unconditionally changes the
    # signature for the default path too, which would invalidate every
    # existing cache and silently turn the next ordinary run into a
    # four hour refetch. The tooling has destroyed a four hour fetch
    # once already; a cache key is not the place to be tidy.
    # --per-tree changes WHICH parses are in the cohort, so a stratified
    # build and an unstratified one are different data under the same
    # name. Without it in the key, the first stratified run finds a
    # cache "hit", skips the fetch, and re-emits the old unstratified
    # population - and the only symptom is coverage staying at 15% with
    # nothing to explain it. Recompute merges rather than replaces, so
    # the two would then blend.
    #
    # Kept OUT of the expression body. test_refetch_spec reads this
    # file as text twice over: it looks for "schema" within 400
    # characters of the digest call, and it counts the digest calls to
    # prove the key is computed in exactly one place. A comment inside
    # the concatenation pushed the schema token past the window, and an
    # earlier draft of THIS comment quoted the call and counted as a
    # second one. Both checks were right; the prose was the bug.
    pertree = int(getattr(args, "per_tree", 0) or 0)
    # A pinned partition is different data under the same arguments
    # (ruling 004). Only when given: an unpinned key is unchanged, and a
    # cached encounter is checked against the partition in use when it is
    # reused (see "cached from partition" in the build loop).
    pins = str(getattr(args, "partition", None) or "")
    # Heroic is different data under the same arguments (task 9b). Only
    # when it is not Mythic, so every existing cache keeps its name.
    sep = separate_difficulty(args)
    sig = hashlib.md5((
        f"{args.season}|{args.encounters}|{args.metric}"
        f"|{int(args.loadouts)}|{args.cast_samples}"
        + (f"|pertree{pertree}" if pertree else "")
        + (f"|part{pins}" if pins else "")
        + (f"|diff{sep}" if sep else "")
        + f"|schema{CACHE_SCHEMA}").encode()).hexdigest()[:10]
    return CACHE / f"build_{args.per_spec}_{int(args.casts)}_{sig}.json"


def _anon_name(name):
    """Source-name policy. Applied in consensus() AND again at emit -
    the second is the one that matters, because it is the only point
    every path passes through, including a re-emit from a cache built
    under an older policy.

    Two fields carry player names - topBuildSource and loadoutSource -
    and the first version of this only covered one, which left 423
    character-realm strings in the shipped data. Both go through here.

    Region is kept where the source has one ("a top EU parse"): it costs
    nothing, and it is the part a reader might actually care about.
    Names are also a rendering problem, not only a privacy one - over
    half were Cyrillic or CJK, which the default western WoW font cannot
    draw at all.
    """
    if not name:
        return name
    text = str(name).strip()

    # Idempotence matters now that this runs twice - once in consensus()
    # and again at emit. Without it, re-emitting turned
    # "a parse from Ravencrest (EU)" into "a top (EU) parse", quietly
    # degrading data that was already correct.
    if text.startswith("a top ") or text.startswith("a parse from "):
        # ...but only when the existing value is already SAFE. The
        # cache stores finalised profiles, so a bundle built under an
        # older policy carries that policy's output - here, realm names
        # the game font cannot draw. Passing those through unchanged
        # meant the only way to fix them was a full refetch, for a
        # purely cosmetic defect. Idempotence should mean "do not
        # degrade a correct value", not "never touch anything that
        # looks processed".
        if text.isascii():
            return text
        m0 = re.search(r"\(([A-Z]{2})\)\s*$", text)
        return ("a top %s parse" % m0.group(1)) if m0 else "a top parse"

    m = re.search(r"\(([A-Z]{2})\)\s*$", text)
    region = m.group(1) if m else None          # "EU", not "(EU)"
    base = text[: m.start()].strip() if m else text

    if EMIT_ANON == "full":
        return ("a top %s parse" % region) if region else "a top parse"
    if EMIT_ANON == "realm":
        # "realm" means identify no further than the realm. It used to
        # mean the opposite - strip the realm, KEEP the character name -
        # which shipped real names ("Ompr", "Wazocutie") into a file
        # distributed to everyone. The name is the identifying half.
        realm = base.split("-", 1)[1].strip() if "-" in base else None
        # Only keep a realm the client can actually draw. Realm names
        # are localised - Гордунни, 冰風崗 - and WoW's default font
        # renders them as boxes, so "a parse from [][][][]" is worse
        # than saying nothing. ASCII realms are kept because they are
        # genuinely useful provenance; the rest degrade to the region,
        # which is always drawable.
        if realm and realm.isascii():
            return "a parse from %s%s" % (
                realm, (" (%s)" % region) if region else "")
        # no realm to fall back to: drop to the strictest form rather
        # than pass the bare name through
        return ("a top %s parse" % region) if region else "a top parse"
    return text


def lua_value(v):
    """Serialise any JSON-ish value to Lua.

    The emitter used to format nested containers with str(), which was
    invisible for years because the only list-of-dicts it ever saw was
    topBuild - flat scalars. The hero buckets carry dicts and lists
    inside dicts, and str() on those emits PYTHON repr:
        cpm = {'77575': 0.54, ...}
    That is a syntax error in Lua, so the whole data file fails to
    parse and the addon does not load at all. Recursing properly is the
    fix; the type switch below is exhaustive on purpose."""
    if v is None:
        return "nil"
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    if isinstance(v, str):
        return json.dumps(v)
    if isinstance(v, (list, tuple)):
        return "{ " + ", ".join(lua_value(x) for x in v) + " }"
    if isinstance(v, dict):
        parts = []
        for k, val in sorted(v.items(), key=lambda kv: str(kv[0])):
            parts.append(f'[{json.dumps(str(k))}] = {lua_value(val)}')
        return "{ " + ", ".join(parts) + " }"
    return json.dumps(str(v))



def write_lua(path, text):
    """Write a Lua data file with LF endings on every platform.

    Path.write_text uses os.linesep on Windows, so SpecData.lua shipped
    with CRLF while every hand-written file in the addon used LF. Lua does
    not care, but it made the emit-idempotence test's byte comparison
    platform-dependent - the generated file differed depending on which
    machine produced it. newline="\n" pins it.
    """
    Path(path).write_text(text, encoding="utf-8", newline="\n")

_CD_WINDOWS = {}


def cd_window_lists(multi):
    """(skip, items) for cdwindows.build (owner, Dec 27, after 804b4f4):
    skip, the spells nobody times (GameLists' notTimed and situational,
    its potions, the Bloodlust family) and the ids that are never a press
    of their own (sameCast, storedRelease, firesByItself: Odyn's Fury's
    385060 and 385062 had windows of their own); items, the ids three classes or
    more press (trinkets, racials), judged in game only for a player who
    wears or presses one"""
    import burstpairs
    import gamelists
    gl = gamelists.load()
    pots = {int(k) for k, v in (gl.get("consumables") or {}).items() if v == "potion"}
    # a raid utility or movement cooldown (byWindow, owner, Dec 27, after
    # 3b19d02) keeps its window where top players' 9 in 10 pass one, even
    # when the situational list has it (Time Spiral, Stampeding Roar)
    by_window = set(gl.get("byWindow") or {})
    skip = (set(gl.get("notTimed") or {}) | (set(gl.get("situational") or {}) - by_window) | pots
            | set(burstpairs.RAID_HASTE) | set(gl.get("sameCast") or {})
            | set(gl.get("storedRelease") or {}) | set(gl.get("firesByItself") or {}))
    return skip, burstpairs.shared_ids(multi) - skip


def cd_window_skip_for():
    """{spec: ids} with no window on that spec only (GameLists' notTimedFor,
    owner, Dec 27, after 3b19d02: Innervate on a damage or tank druid)"""
    import gamelists
    return {k: set(v) for k, v in (gamelists.load().get("notTimedFor") or {}).items()}


def cd_windows(multi):
    """{eid: {spec: {"w", "diff", "role"}}}: the cooldown windows every raid
    profile ships (cdwindows.py, task 12), from the bundle's cached cast
    logs. Worked out once per bundle state: emit runs after every
    encounter of a build."""
    import cdwindows
    accs = [k for k in multi if str(k).startswith("__acc_")]
    if not accs:
        return {}
    key = tuple((k, sum(len((st or {}).get("parses") or []) for st in (multi[k] or {}).values()
                        if isinstance(st, dict))) for k in sorted(accs))
    if key not in _CD_WINDOWS:
        skip, items = cd_window_lists(multi)
        out, fair = cdwindows.build(multi, log=log, skip=skip, items=items, skip_for=cd_window_skip_for())
        _CD_WINDOWS.clear()
        _CD_WINDOWS[key] = out
    return _CD_WINDOWS[key]


_GAP3 = {}


def gap3_dists(multi):
    """{eid: {spec: {"all": [p10, p50, p90, logs], ...}}}: top players' gaps
    over 3 s a minute (gap3.py, task 12c part 3), from the bundle's cached
    cast logs. Worked out once per bundle state, as cd_windows."""
    import gap3
    accs = [k for k in multi if str(k).startswith("__acc_")]
    if not accs:
        return {}
    key = tuple((k, sum(len((st or {}).get("parses") or []) for st in (multi[k] or {}).values()
                        if isinstance(st, dict))) for k in sorted(accs))
    if key not in _GAP3:
        out = gap3.build(multi, log=log)
        _GAP3.clear()
        _GAP3[key] = out
    return _GAP3[key]


_DEF_MOMENTS = {}


def def_moments(multi):
    """{eid: {spec: {"m": {sid: [[t, pct], ...]}, "diff"}}}: when more than
    half of top players press each defensive (bighits.py, spec research),
    from the bundle's cached cast logs. Worked out once per bundle state,
    as cd_windows."""
    import bighits
    accs = [k for k in multi if str(k).startswith("__acc_")]
    if not accs:
        return {}
    key = tuple((k, sum(len((st or {}).get("parses") or []) for st in (multi[k] or {}).values()
                        if isinstance(st, dict))) for k in sorted(accs))
    if key not in _DEF_MOMENTS:
        out = bighits.build(multi, log=log)
        _DEF_MOMENTS.clear()
        _DEF_MOMENTS[key] = out
    return _DEF_MOMENTS[key]


_CD_ROWS = {}


def cd_rows(multi):
    """{spec: [[sid, cooldown s, kind(, active s)], ...]}: the cooldown
    timeline's rows (cdrows.py, PLAN-2.0 task 12d), per spec over every
    cached raid boss. Worked out once per bundle state, as cd_windows."""
    import cdrows
    accs = [k for k in multi if str(k).startswith("__acc_")]
    if not accs:
        return {}
    key = tuple((k, sum(len((st or {}).get("parses") or []) for st in (multi[k] or {}).values()
                        if isinstance(st, dict))) for k in sorted(accs))
    if key not in _CD_ROWS:
        out = cdrows.build(multi, log=log)
        _CD_ROWS.clear()
        _CD_ROWS[key] = out
    return _CD_ROWS[key]


_TANK_UP = {}
_RATE_FAIR = {}
_USE_FAIR = {}


def use_fair(multi):
    """{eid: {spec: {sid: True}}}: where "Top players use X. You didn't."
    is said for a consumable on GameLists' consumables list on each raid
    boss (ratecheck.py, screenshot fix 13, Dec 26). Worked out once per
    bundle state, as cd_windows."""
    import ratecheck
    accs = [k for k in multi if str(k).startswith("__acc_")]
    if not accs:
        return {}
    key = tuple((k, sum(len((st or {}).get("parses") or []) for st in (multi[k] or {}).values()
                        if isinstance(st, dict))) for k in sorted(accs))
    if key not in _USE_FAIR:
        out = ratecheck.use_build(multi, log=log)
        _USE_FAIR.clear()
        _USE_FAIR[key] = out
    return _USE_FAIR[key]


def rate_fair(multi):
    """({eid: {spec: {sid: bool}}}, {eid: {spec: {subTree: {sid: bool}}}}):
    whether each cast-rate row is compared on each raid boss, by holding
    each top player's log out (ratecheck.py, screenshot fix 7 and its
    follow-up 1, Dec 26: every row, at most 2 in 10 told wrongly), over all
    of the boss's logs and per hero tree. Worked out once per bundle state,
    as cd_windows."""
    import ratecheck
    accs = [k for k in multi if str(k).startswith("__acc_")]
    if not accs:
        return {}, {}
    key = tuple((k, sum(len((st or {}).get("parses") or []) for st in (multi[k] or {}).values()
                        if isinstance(st, dict))) for k in sorted(accs))
    if key not in _RATE_FAIR:
        rows = cd_rows(multi)
        out = (ratecheck.build(multi, cpm_medians, cpm_dist, cdrows=rows),
               ratecheck.hero_build(multi, cpm_medians, cpm_dist, cdrows=rows))
        n = sum(len(v) for e in out[0].values() for v in e.values())
        m = sum(1 for e in out[0].values() for v in e.values() for x in v.values() if not x)
        log("  rate check: %d rows judged on raid bosses, %d left to the fight" % (n, m))
        _RATE_FAIR.clear()
        _RATE_FAIR[key] = out
    return _RATE_FAIR[key]


def tank_uptime(multi, rows):
    """{eid: {spec: {button: {"counted", "countedSamples"}}}}: top tanks'
    mitigation uptime counted from their presses with the timeline's
    active times, the player's way (tankup.py, task 12d follow-up 1), for
    the buttons whose count agrees with their logs' buff bars. The build
    log names the rest. Worked out once per bundle state, as cd_windows."""
    import tankup
    accs = [k for k in multi if str(k).startswith("__acc_")]
    if not accs:
        return {}
    key = tuple((k, sum(len((st or {}).get("parses") or []) for st in (multi[k] or {}).values()
                        if isinstance(st, dict))) for k in sorted(accs))
    if key not in _TANK_UP:
        out, _checked = tankup.build(multi, rows, log=log)
        _TANK_UP.clear()
        _TANK_UP[key] = out
    return _TANK_UP[key]


_BURST_PAIRS = {}


def burst_pairs(multi):
    """{eid: {spec: {"p": [[a, b, limit], ...], "diff"}}}: two cooldowns a
    damage spec's top players press together, and the limit past which a
    pull drifted (burstpairs.py, spec research), from the bundle's cached
    cast logs. Worked out once per bundle state, as cd_windows."""
    import burstpairs
    accs = [k for k in multi if str(k).startswith("__acc_")]
    if not accs:
        return {}
    key = tuple((k, sum(len((st or {}).get("parses") or []) for st in (multi[k] or {}).values()
                        if isinstance(st, dict))) for k in sorted(accs))
    if key not in _BURST_PAIRS:
        out, _report = burstpairs.build(multi, log=log)
        _BURST_PAIRS.clear()
        _BURST_PAIRS[key] = out
    return _BURST_PAIRS[key]


_ITEM_BURST = {}


def item_burst(multi):
    """{eid: {spec: {"i": [[item, cooldown, limit, kind], ...], "diff"(, "pre")}}}:
    the potions and on-use trinkets a spec's top players press with one of
    their burst or healing cooldowns on each raid boss, and whether they
    drink a potion before the pull (itemburst.py, owner, Dec 27). Worked out
    once per bundle state, as cd_windows."""
    import itemburst
    accs = [k for k in multi if str(k).startswith("__acc_")]
    if not accs:
        return {}
    key = tuple((k, sum(len((st or {}).get("parses") or []) for st in (multi[k] or {}).values()
                        if isinstance(st, dict))) for k in sorted(accs))
    if key not in _ITEM_BURST:
        out, _report = itemburst.build(multi, cd_rows(multi), log=log)
        _ITEM_BURST.clear()
        _ITEM_BURST[key] = out
    return _ITEM_BURST[key]


# NOT SHIPPED (owner's performance task, Dec 27): the reference deaths'
# per-ability counts and their parse count. The addon reads neither, the
# gate and the harnesses do not either; the cache keeps both, so a tool
# that wants them reads them there.
UNSHIPPED_DEATHS = ("byAbility", "parses")


def drop_unshipped(prof):
    """A copy of one profile without the fields the addon never reads."""
    def strip(d):
        if isinstance(d, dict) and isinstance(d.get("deaths"), dict):
            d = dict(d)
            d["deaths"] = {k: v for k, v in d["deaths"].items()
                           if k not in UNSHIPPED_DEATHS}
        return d
    prof = strip(prof)
    hs = prof.get("heroes") if isinstance(prof, dict) else None
    if isinstance(hs, list):
        prof = dict(prof)
        prof["heroes"] = [strip(h) for h in hs]
    return prof


def emit_lua(profiles, addon="Blueprint"):
    """The addon can't make HTTP calls, so the pipeline output is a Lua
    data file that ships inside the addon."""
    multi = profiles.pop("__multi", None)
    if multi:
        out = ["-- AUTO-GENERATED by blueprint_fetch.py - do not edit by hand",
               f"-- generated {time.strftime('%Y-%m-%d %H:%M:%S')}",
               "local ADDON_NAME, NS = ...",
               "-- Generated reference data for Hindsight.",
               "-- Copyright (C) 2026 Psychostep. Licensed GPL-3.0-or-later.",
               "-- Derived from public Warcraft Logs rankings and Raider.IO.",
               "-- Regenerated per season; do not hand-edit.",
               "",
               "NS.ReferenceMeta = {",
               f'    generated = "{time.strftime("%Y-%m-%d")}",',
               # stamped so a stale or mixed-tier data file is visible in
               # /ls version rather than inferred from boss names
               f'    season = {json.dumps(EMIT_SEASON or "?")},',
               # Count the encounters, not the bundle keys. The bundle
               # also carries `__acc_<eid>` accumulators for re-emitting
               # statistics, so this reported 34 for a file containing
               # 17 and the addon's version line repeated it back.
               f'    encounters = '
               f'{len([k for k in multi if not str(k).startswith("__")])},',
               # Emitted ONCE, here, rather than repeated into every
               # tank profile or restated in the addon. What a tank is
               # measured on is one fact; the addon reading it from the
               # data is how it stays one fact.
               f'    tankMeasures = {lua_value(TANK_MEASURES)},',
               f'    derivedThreshold = {DERIVED_MIN_CPM},',
               # The casting-gap rule every cast log was judged by (ruling
               # 6.3): gaps.GAP_REF_VERSION only when every per-log row
               # carries it, else 1. The client shows the Preservation
               # range only from 2, so a re-emit cannot turn it on.
               f'    gapRefVersion = {gap_ref_version(multi)},',
               # The press rule every count was made under (ruling 15.3):
               # casts.CAST_RULE; the gate blocks a reference without it.
               f'    castRule = {cast_rule_of(multi)},',
               # Only when every top log with a death was left out for
               # "no death time" (judge 4.4, guard 2): the gate advises.
               *([f'    gapNoDeathTime = {no_death_times(multi)},'] if no_death_times(multi) else []),
               # Talent spell relations, emitted ONCE. They are client
               # data, not a cohort measurement, so putting them in the
               # per-spec profiles would ship seventeen identical copies
               # - one per encounter - and make stale-versus-current
               # invisible. The build stamp is what makes it visible.
               # How many players per hero tree the cohort holds
               # (--per-tree); the addon reads it (NS.HeroSampleCap).
               *([f'    perTree = {per_tree_of(multi)},'] if per_tree_of(multi) is not None else []),
               f'    traitBuild = {json.dumps(TRAIT_BUILD or "?")},',
               f'    spellRelations = {lua_value(TRAIT_SPELL_RELATIONS)},',
               "}",
               "NS.Reference = { __byEncounter = {} }"]
        # SKIP THE CACHE-ONLY KEYS.
        #
        # The bundle carries `__acc_<eid>` entries holding the raw
        # accumulator, so a statistics change can be re-emitted without
        # refetching. They are cache state, not reference data.
        #
        # The per-encounter body already filtered `__` keys, so this
        # looked handled. It was not: the filter ran INSIDE each
        # encounter and nothing filtered the encounter list itself, so
        # every accumulator was emitted as its own fake encounter and
        # the artifact went from 6.7 MB to 97 MB. The addon would have
        # tried to load all of it.
        # ABILITIES WHOSE RATE THE FIGHT DECIDES, NOT THE PLAYER.
        #
        # A holdout run flagged Warrior Charge at 0.49 against a field
        # of 1.16, and Hunter mobility the same way. Both are correct
        # arithmetic and neither is advice: how often you Charge is set
        # by how much the boss moves, not by how well you play.
        #
        # Curating a list of "contextual" spells would be a guess
        # maintained by hand and wrong every patch. The evidence is
        # already here: an ability whose median rate swings wildly
        # ACROSS ENCOUNTERS for the same spec is responding to the
        # fight. One that holds steady is part of the rotation.
        #
        # Measured as spread over midpoint across encounters, which is
        # scale-free, so a 20/min filler and a 1/min cooldown are judged
        # the same way.
        by_spec = {}
        for eid, bundle in multi.items():
            if str(eid).startswith("__"):
                continue
            for spec, prof in bundle.items():
                if str(spec).startswith("__") or not isinstance(prof, dict):
                    continue
                for aid, rate in (prof.get("cpm") or {}).items():
                    by_spec.setdefault(spec, {}).setdefault(
                        str(aid), []).append(float(rate))
        contextual = {}
        for spec, abilities in by_spec.items():
            marked = []
            for aid, rates in abilities.items():
                # Three encounters minimum: two points can differ for
                # any reason and prove nothing about the ability.
                if len(rates) < 3:
                    continue
                lo, hi = min(rates), max(rates)
                mid = (lo + hi) / 2.0
                if mid > 0 and (hi - lo) / mid >= 1.0:
                    marked.append(aid)
            if marked:
                # A SET, not a list. The addon looks these up by id, and
                # an array would have made every lookup miss silently -
                # the feature would have shipped doing nothing at all,
                # which is this session's most repeated bug.
                contextual[spec] = {aid: True for aid in sorted(marked)}
        if contextual:
            out.append("NS.Reference.__contextual = "
                       + lua_value(contextual))

        windows = cd_windows(multi)
        gaps3 = gap3_dists(multi)
        moments = def_moments(multi)
        bursts = burst_pairs(multi)
        items_ = item_burst(multi)
        cdrows_ = cd_rows(multi)
        tankup_ = tank_uptime(multi, cdrows_)
        rfair, rfair_hero = rate_fair(multi)
        ufair = use_fair(multi)
        for encID, bundle in sorted(multi.items()):
            if str(encID).startswith("__"):
                continue
            # READ, do not pop. pop() was doing double duty here: fetching
            # the value AND keeping the __ sidecar keys out of the profile
            # body below. That was harmless while emit ran once, at the
            # end. It stopped being harmless when the incremental write
            # landed - emit_lua now runs after EVERY encounter on the same
            # dict, so the first call stripped __name and every later call
            # fell back to str(encID). Result: a complete, valid-looking
            # SpecData.lua in which every encounter but the last was named
            # by its raw WCL id, and a dropdown full of numbers. The body
            # gets an explicitly filtered copy instead.
            name = bundle.get("__name", str(encID))
            zone = bundle.get("__zone", "?")
            kind = bundle.get("__kind", "raid")
            # Challenge mapID for dungeons. The encounter id above is a
            # Warcraft Logs id; in-game death history for keys is stored
            # under C_ChallengeMode's mapID, a completely different number
            # space. Without this the addon had no way to join the two and
            # the SURVIVAL tab was empty for every dungeon.
            mapid = bundle.get("__mapID")
            mapid_field = ""
            if mapid is not None:
                mapid_field = f', __mapID = {json.dumps(mapid)}'
            # Which WCL partition this encounter's reference came from.
            # Without it, "regenerate the same data" is not a command
            # anyone can carry out.
            part = bundle.get("__partition")
            if part is not None:
                mapid_field += f', __partition = {json.dumps(part)}'
            lpatch = bundle.get("__logsPatch")
            if lpatch:
                mapid_field += f', __logsPatch = {json.dumps(lpatch)}'
            out.append(f'NS.Reference.__byEncounter["{encID}"] = '
                       f'{{ __name = {json.dumps(name)}, '
                       f'__zone = {json.dumps(zone)}, '
                       f'__kind = {json.dumps(kind)}{mapid_field} }}')
            profiles_only = {k: (drop_unshipped(v) if isinstance(v, dict) else v)
                             for k, v in bundle.items()
                             if not str(k).startswith("__")}
            # WHEN TOP PLAYERS PRESS THEIR COOLDOWNS (task 12): the windows
            # kept for this spec and boss, from the cached cast logs, with
            # the difficulty those logs came from. A copy of the profile:
            # the bundle (the cache) is never written to here.
            for spec, cw in (windows.get(str(encID)) or {}).items():
                if isinstance(profiles_only.get(spec), dict):
                    extra_ = {"cdWindows": cw["w"], "cdWindowsDiff": cw["diff"]}
                    # the windows' trinkets and racials (owner, Dec 27):
                    # judged only for a player who wears or presses one
                    if cw.get("items"):
                        extra_["cdWindowsItems"] = cw["items"]
                    profiles_only[spec] = dict(profiles_only[spec], **extra_)
            # TOP PLAYERS' GAPS OVER 3 S A MINUTE (task 12c part 3): raid
            # bosses only, as the gap reference (Quick Wins' healer block 3).
            # A copy of the profile, as above.
            if kind == "raid":
                for spec, g3 in (gaps3.get(str(encID)) or {}).items():
                    if isinstance(profiles_only.get(spec), dict):
                        profiles_only[spec] = dict(profiles_only[spec], gap3Dist=g3["all"])
            # WHEN MOST TOP PLAYERS PRESS EACH DEFENSIVE (spec research,
            # Dec 25): raid bosses only, with the logs' difficulty. A copy
            # of the profile, as above.
            if kind == "raid":
                for spec, dm in (moments.get(str(encID)) or {}).items():
                    if isinstance(profiles_only.get(spec), dict):
                        profiles_only[spec] = dict(profiles_only[spec], defMoments=dm["m"],
                                                   defMomentsDiff=dm["diff"])
            # TWO COOLDOWNS A DAMAGE SPEC'S TOP PLAYERS PRESS TOGETHER (spec
            # research, Dec 25): raid bosses only. A copy, as above.
            if kind == "raid":
                for spec, bp in (bursts.get(str(encID)) or {}).items():
                    if isinstance(profiles_only.get(spec), dict):
                        profiles_only[spec] = dict(profiles_only[spec], burstPairs=bp["p"],
                                                   burstPairsDiff=bp["diff"])
            # POTIONS AND ON-USE TRINKETS WITH A COOLDOWN, AND A POTION BEFORE
            # THE PULL (owner, Dec 27): raid bosses only, the logs' own
            # difficulty. A copy, as above.
            if kind == "raid":
                for spec, ib in (items_.get(str(encID)) or {}).items():
                    if isinstance(profiles_only.get(spec), dict):
                        extra_ = {"itemBurst": ib["i"], "itemBurstDiff": ib["diff"]}
                        if ib.get("pre"):
                            extra_["prePot"] = True
                        profiles_only[spec] = dict(profiles_only[spec], **extra_)
            # THE COOLDOWN TIMELINE'S ROWS (PLAN-2.0 task 12d): raid bosses
            # only, the spec's rows on every boss it has a profile on. A
            # copy, as above.
            if kind == "raid":
                for spec, rows in sorted(cdrows_.items()):
                    if isinstance(profiles_only.get(spec), dict):
                        profiles_only[spec] = dict(profiles_only[spec], cdRows=rows)
            # TOP TANKS' UPTIME COUNTED THE PLAYER'S WAY (task 12d follow-up
            # 1): on each judged button of the tank block. Copies, as above.
            if kind == "raid":
                for spec, by in sorted((tankup_.get(str(encID)) or {}).items()):
                    prof_ = profiles_only.get(spec)
                    tank_ = prof_.get("tank") if isinstance(prof_, dict) else None
                    mit_ = tank_.get("mitigation") if isinstance(tank_, dict) else None
                    if not isinstance(mit_, dict):
                        continue
                    mit2 = {k: (dict(v, **by[int(k)]) if isinstance(v, dict) and int(k) in by else v)
                            for k, v in mit_.items()}
                    profiles_only[spec] = dict(prof_, tank=dict(tank_, mitigation=mit2))
            # A RATE COMPARED ONLY WHERE IT'S FAIR (screenshot fix 7, Dec 26,
            # and its follow-up 1): raid bosses only, every cast-rate row,
            # true where 2 in 10 top players or fewer would be told wrongly;
            # on the profile over all the boss's logs and on each hero bucket
            # over its tree's logs (NS.CAST_FIELDS). Copies, as above.
            if kind == "raid":
                for spec, rf in sorted((rfair.get(str(encID)) or {}).items()):
                    if isinstance(profiles_only.get(spec), dict):
                        profiles_only[spec] = dict(profiles_only[spec], rateFair=dict(rf))
                for spec, by in sorted((rfair_hero.get(str(encID)) or {}).items()):
                    prof_ = profiles_only.get(spec)
                    if not (isinstance(prof_, dict) and isinstance(prof_.get("heroes"), list)):
                        continue
                    hs = [dict(b, rateFair=dict(by[b.get("subTree")]))
                          if isinstance(b, dict) and b.get("subTree") in by else b for b in prof_["heroes"]]
                    profiles_only[spec] = dict(prof_, heroes=hs)
            # A CONSUMABLE TOP PLAYERS USE (screenshot fix 13, Dec 26): raid
            # bosses only, a consumable on GameLists' consumables, true where
            # "Top players use it. You didn't." is fair to say. A copy, as above.
            if kind == "raid":
                for spec, uf in sorted((ufair.get(str(encID)) or {}).items()):
                    if isinstance(profiles_only.get(spec), dict):
                        profiles_only[spec] = dict(profiles_only[spec], useFair=dict(uf))
            body = emit_lua(profiles_only).split("NS.Reference = {", 1)[1]
            body = body.rsplit("}", 1)[0]
            out.append(f'for k, v in pairs({{{body}}}) do '
                       f'NS.Reference.__byEncounter["{encID}"][k] = v end')
        return wrap_difficulty("\n".join(out), EMIT_DIFFICULTY)

    meta = profiles.pop("__meta", {}) or {}
    out = ["-- AUTO-GENERATED by blueprint_fetch.py - do not edit by hand",
           f"-- generated {time.strftime('%Y-%m-%d %H:%M:%S')}",
           f"local ADDON_NAME, NS = ...",
           "NS.ReferenceMeta = {",
           f'    encounterID = {meta.get("encounterID", 0)},',
           f'    encounterName = {json.dumps(meta.get("encounterName", "?"))},',
           f'    generated = "{time.strftime("%Y-%m-%d")}",',
           f'    tankMeasures = {lua_value(TANK_MEASURES)},',
           f'    derivedThreshold = {DERIVED_MIN_CPM},',
           f'    traitBuild = {json.dumps(TRAIT_BUILD or "?")},',
           f'    spellRelations = {lua_value(TRAIT_SPELL_RELATIONS)},',
           "}",
           "NS.Reference = {"]
    for key, prof in sorted(profiles.items()):
        out.append(f'    ["{key}"] = {{')
        for field, val in sorted(prof.items()):
            if val is None:
                continue   # Lua has no None; omitting reads as nil
            # Anonymise HERE, at the last point before bytes hit the
            # file. consensus() already does it, but consensus() runs
            # BEFORE the cache write - so a cached bundle carries
            # whatever policy was in force when it was fetched, and a
            # re-emit under a stricter policy silently kept the old
            # values. Real character names shipped that way. Applying it
            # again at emit costs nothing (it is idempotent for anything
            # already anonymised) and means no cached artefact can carry
            # a name past a policy change.
            if field in ("loadoutSource", "topBuildSource"):
                val = _anon_name(val)
            if isinstance(val, list):
                if val and isinstance(val[0], dict):
                    # topBuild keeps its historic bare-identifier form;
                    # anything else (hero buckets) goes through the
                    # recursive serialiser, which handles nesting.
                    if field == "topBuild":
                        items = ", ".join(
                            "{ " + ", ".join(f"{k2} = {lua_value(v2)}"
                                             for k2, v2 in sorted(d.items()))
                            + " }" for d in val)
                    else:
                        items = ", ".join(lua_value(d) for d in val)
                else:
                    items = ", ".join(lua_value(v) for v in val)
                out.append(f"        {field} = {{ {items} }},")
            elif isinstance(val, dict):
                # lua_value, not a second serialiser. This branch used to
                # hand-roll two levels of nesting and interpolate the
                # third with str(), which is the exact bug lua_value was
                # written to fix - it just had not been reached yet,
                # because no dict field had ever contained a list. The
                # tank block's button map does: buttons = { ["2565"] =
                # { 132404 } }, and str() on that emits [132404], which
                # is a Lua syntax error that takes the whole addon down.
                # Byte-identical to the old branch for every field that
                # existed before it, and correct for the ones that did
                # not.
                out.append(f"        {field} = {lua_value(val)},")
            elif isinstance(val, str):
                out.append(f'        {field} = "{val}",')
            else:
                out.append(f"        {field} = {val},")
        out.append("    },")
    out.append("}")
    return "\n".join(out)


# ----------------------------------------------------------------------

def install_dest(install_arg):
    """Where SpecData.lua actually goes, given whatever the user typed.

    --install used to blindly append "Hindsight", so pointing it at the
    ADDON folder (the natural reading of "install into my addon") wrote
    to AddOns/Hindsight/Hindsight/SpecData.lua - a folder WoW never
    reads. The file lands somewhere, the log says INSTALLED, and the
    game quietly keeps loading the old data. That failure is silent and
    it has cost this project two debugging sessions.

    Both readings are now correct: if the path already IS the addon
    folder, use it; otherwise treat it as AddOns and append.
    """
    p = Path(install_arg)
    # The addon folder is the one with the .toc in it. Check that before
    # the name, so a renamed folder still resolves.
    if (p / "Hindsight.toc").exists():
        return p / "SpecData.lua"
    if (p / "Hindsight" / "Hindsight.toc").exists():
        return p / "Hindsight" / "SpecData.lua"
    # No .toc either way (fresh install, or a wrong path). Fall back to
    # the name, which at least keeps the old behaviour predictable.
    if p.name.lower() == "hindsight":
        return p / "SpecData.lua"
    return p / "Hindsight" / "SpecData.lua"


def _jsonable(obj):
    """Deep copy with sets turned into sorted lists.

    Only used for the cached raw accumulator. `seen` is the only set in
    there today, and it exists to deduplicate within a single fetch, so
    it has no meaning once the run is over - but converting rather than
    dropping keeps this honest if another set appears later.
    """
    if isinstance(obj, dict):
        return {k: _jsonable(v) for k, v in obj.items()}
    if isinstance(obj, (list, tuple)):
        return [_jsonable(v) for v in obj]
    if isinstance(obj, set):
        return sorted(obj, key=str)
    return obj


SIDECAR_LINE = re.compile(
    r'(NS\.Reference\.__byEncounter\["(\d+)"\] = \{ __name = )'
    r'"[^"]*"(, __zone = )"[^"]*"(, __kind = )"[^"]*"')


def repair_sidecars(w, text, zone_list):
    """--fix-names: rewrite each encounter's __name/__zone/__kind from a
    zone listing, with the SAME precedence the build applies
    (enc_info_entry). Returns (text, ids, fixed, missing).

    The inline version read the raw zone name, so a repair put Nymrissa
    (and Kith'ix) back under "The Venomous Abyss" - undoing
    ZONE_OVERRIDES in the one command meant to fix labels - and it
    wrote the season's zone name on dungeons, which the build files
    under "Mythic+ Dungeons". Only the
    sidecar line changes; everything after __kind (__mapID, __partition,
    __logsPatch) and every profile is left byte for byte.
    """
    ids = sorted({int(m.group(2)) for m in SIDECAR_LINE.finditer(text)})
    info = {}
    for z in zone_list or []:
        zn = z.get("name") or "?"
        for e in (z.get("encounters") or []):
            if e.get("id"):
                eid = int(e["id"])
                _, zn_, kind_ = enc_info_entry(w, eid, e.get("name"), zn)
                # the build files every dungeon under one heading
                if kind_ == "dungeon":
                    zn_ = "Mythic+ Dungeons"
                info[eid] = (e.get("name") or "", zn_, kind_)
    fixed, missing = 0, []

    def repair(m):
        nonlocal fixed
        eid = int(m.group(2))
        nm, zn, kind = info.get(eid, (None, None, None))
        if not nm:
            missing.append(eid)
            return m.group(0)
        fixed += 1
        return (m.group(1) + json.dumps(nm) + m.group(3) + json.dumps(zn)
                + m.group(4) + json.dumps(kind))

    return SIDECAR_LINE.sub(repair, text), ids, fixed, missing


def stamp_artifact(path):
    """Stamp the emitted artifact with its own checksum.

    Called on every write, so an artifact cannot leave the generator
    without an identity. See stamp_checksum.py for the canonical form:
    the digest is taken over the file with its own stamp line removed,
    which makes it verifiable by anyone in either direction.

    Failure is reported and swallowed. A missing checksum costs a
    question in a bug report; a build that dies at the final step after
    a four hour fetch costs the fetch.
    """
    here = Path(__file__).resolve().parent
    tool = here / "stamp_checksum.py"
    if not tool.exists():
        log("  note: stamp_checksum.py not found, artifact left unstamped")
        return None
    import subprocess
    r = subprocess.run([sys.executable, str(tool), str(path)],
                       capture_output=True, text=True)
    if r.returncode != 0:
        log("  note: checksum stamp failed, artifact left unstamped")
        return None
    for ln in (r.stdout or "").splitlines():
        if "sha256" in ln:
            log("  " + ln.strip())
            return ln.split()[-1]
    return None


def failure_summary(failures, names=None):
    """1.10.3 T11: the loud end-of-run account of every failed query,
    per encounter. Empty list when nothing failed."""
    if not failures:
        return []
    names = names or {}
    by = {}
    for f in failures:
        by.setdefault(f["encounter"], {"specs": [], "lookup": False})
        if f["what"] == "encounter":
            by[f["encounter"]]["lookup"] = True
        elif f["spec"] and f["spec"] not in by[f["encounter"]]["specs"]:
            by[f["encounter"]]["specs"].append(f["spec"])
    out = ["FAILED QUERIES: %d Warcraft Logs queries failed with a server or network error."
           " The specs below are MISSING or may have fallen to a lower difficulty;"
           " this is not 'no rankings'." % len(failures)]
    for eid in sorted(by, key=lambda e: str(e)):
        b = by[eid]
        nm = "%s (%s)" % (names.get(eid, "encounter"), eid)
        if b["lookup"]:
            out.append("  %s: encounter lookup failed" % nm)
        if b["specs"]:
            out.append("  %s: %d spec%s failed: %s" % (nm, len(b["specs"]), "" if len(b["specs"]) == 1 else "s",
                                                      ", ".join(b["specs"])))
    specs = sorted({f["spec"] for f in failures if f["spec"]})
    encs = sorted({str(f["encounter"]) for f in failures})
    out.append("  Repair (same arguments as this build, so it reads the same cache), for example:")
    out.append("    py blueprint_fetch.py <this build's arguments, without --fresh and --install>"
               " --refetch-encounters %s --refetch-spec \"%s\"" % (",".join(encs), ",".join(specs)))
    return out


def finish_install(install_arg, text, failures):
    """--install only when no query failed (1.10.3 T11). The file is still
    written; a degraded reference is never copied into the AddOns folder."""
    if failures:
        log("  NOT INSTALLED: %d Warcraft Logs queries failed; see FAILED QUERIES above."
            " Repair them, then install." % len(failures))
        return False
    install_specdata(install_arg, text)
    return True


def splice_refetch(cached, ref, combos, failed=()):
    """--refetch-spec's splice. A spec the refetch got is replaced; one
    that truly returned nothing is removed (the stale profile is what is
    being corrected); one whose refetch FAILED keeps its cached profile:
    a server error must not delete good data (1.10.3 T11)."""
    merged = dict(cached)
    for cls, spc in combos:
        key = f"{cls}:{spc}"
        if key in failed and key not in ref:
            continue
        merged.pop(key, None)
        if key in ref:
            merged[key] = ref[key]
    return merged


def refetch_encounter_filter(arg):
    """--refetch-encounters: the encounter ids a refetch may touch, or None
    for every cached encounter (the old behaviour)."""
    ids = {int(x) for x in str(arg or "").replace(" ", "").split(",") if x}
    return ids or None


def install_specdata(install_arg, text):
    """The one door every --install goes through.

    There used to be five install sites in this file - the full build,
    the single-encounter build, both halves of --drop, and the sidecar
    repair - and exactly one of them checked the hero audit before
    copying into the addon folder. The other four installed whatever
    they had. Installing is the step that puts a number in front of a
    player, so the audit belongs to the act of installing, not to
    whichever code path happened to remember it.

    The audit runs on the exact bytes about to be installed, via
    verify_hero_contract.py on a temp file - the same auditor the
    release gate runs, and the artifact-not-computation lesson of
    audit_bundle_buckets applied to every path: dropped, repaired and
    cached data never pass through the build loop's tallies, so only
    the text itself can vouch for the text.

    A missing auditor refuses too. Skipped is not passed; this file has
    now shipped three guards that read green while switched off.

    Returns True only when the file is audited AND written.
    """
    here = Path(__file__).resolve().parent
    auditor = here / "verify_hero_contract.py"
    if not auditor.exists():
        log("  NOT INSTALLED: verify_hero_contract.py is not beside this "
            "script, so the data cannot be audited before it reaches the "
            "addon. Put it back, or copy the file by hand if you accept "
            "unaudited data.")
        return False
    import subprocess
    import tempfile
    tmp = None
    try:
        fd, tmp = tempfile.mkstemp(suffix=".lua", prefix="specdata_install_")
        os.close(fd)
        write_lua(tmp, text)
        r = subprocess.run([sys.executable, str(auditor), tmp],
                           capture_output=True, text=True)
        if r.returncode != 0:
            tail = [ln for ln in (r.stdout or "").splitlines() if ln.strip()]
            log("  NOT INSTALLED: the hero contract audit failed on the "
                "data about to be installed; inspect it, then copy by "
                "hand if you still want it")
            for ln in tail[-4:]:
                log("    " + ln)
            return False
    finally:
        if tmp:
            try:
                os.unlink(tmp)
            except OSError:
                pass
    dest = install_dest(install_arg)
    try:
        dest.parent.mkdir(parents=True, exist_ok=True)
        write_lua(dest, text)
        log(f"  INSTALLED TO: {dest}  (audited)")
        return True
    except Exception as e:
        log(f"  install failed: {e}")
        return False


# ---------------------------------------------------------------------
# RULING 15.3: RECOUNT FROM THE CACHE, OFFLINE. Every cached cast log
# carries its `life` (encode_life), so the per-log figures that come from
# cast events - cpm, first_at, the opener seq and trans - are recomputed
# from it under casts.count_presses, the accumulators rebuilt from those
# rows, consensus re-run, and SpecData.lua re-emitted. No network call:
# nothing here builds a Warcraft Logs or Raider.io client. cofire, gaps,
# deaths and phases are kept as cached (cofire stays raw by ruling).
# ---------------------------------------------------------------------
def per_log_figures(events, dur, rule=True, limit=None):
    """(seq, cpm, trans, first_at) from one log's decoded `life` events
    (timestamps in ms from the fight's start), as fetch_casts_for computes
    them; `rule` applies casts.count_presses (castRule 2)."""
    import casts as _casts
    limit = OPENER_LEN if limit is None else limit
    cast_ev = [e for e in events if WCL.is_cast_event(e) and e.get("abilityGameID")]
    keep = _casts.count_presses(cast_ev) if rule else [True] * len(cast_ev)
    seq, counts, trans, first_at = [], {}, {}, {}
    prev, prev_ts = None, None
    for e, k in zip(cast_ev, keep):
        if not k:
            continue
        aid, ts = e["abilityGameID"], e.get("timestamp")
        off_gcd = prev_ts is not None and ts is not None and (ts - prev_ts) < 300
        if not off_gcd and len(seq) < limit:
            seq.append(aid)
        if ts is not None:
            prev_ts = ts
        counts[aid] = counts.get(aid, 0) + 1
        if ts is not None and aid not in first_at:
            first_at[aid] = max(0.0, ts / 1000.0)
        if prev is not None:
            trans.setdefault(prev, {})
            trans[prev][aid] = trans[prev].get(aid, 0) + 1
        prev = aid
    d = max(1.0, float(dur or 0))
    cpm = {k: round(v * 60.0 / d, 2) for k, v in counts.items()}
    return seq, cpm, trans, first_at


def _rebuild_acc(t, rows):
    """An accumulator's cast-event lists, from its rows (merge_rotation's
    order): cpm and firstAt lists, openers, trans. castSamples, durs, gaps,
    deaths and phases are kept."""
    t["cpm"], t["firstAt"], t["openers"], t["trans"] = {}, {}, [], {}
    for r in rows:
        if r.get("seq"):
            t["openers"].append(r["seq"])
        for aid, rate in (r.get("cpm") or {}).items():
            t["cpm"].setdefault(str(aid), []).append(rate)
        for aid, sec in (r.get("first") or {}).items():
            t["firstAt"].setdefault(str(aid), []).append(sec)
        for a, nexts in (r.get("_trans") or {}).items():
            b = t["trans"].setdefault(str(a), {})
            for x, n in nexts.items():
                b[str(x)] = b.get(str(x), 0) + n
    if not t["openers"]:
        t.pop("openers")


RECOUNT_FIELDS = ("cpm", "cpmDist", "opener", "openerAgree", "openerSamples", "trans", "derived", "firstUse")


def _recount_fields(prev, fresh):
    out = dict(prev)
    for f in RECOUNT_FIELDS:
        if f in fresh:
            out[f] = fresh[f]
        else:
            out.pop(f, None)
    return out


def recount_bundle(bundle, rule=True):
    """Recount every cached cast log of a build bundle in place. Raises
    SystemExit when a row carries no `life`."""
    for k in list(bundle):
        if not str(k).startswith("__acc_"):
            continue
        for key, st in (bundle[k] or {}).items():
            if not isinstance(st, dict):
                continue
            rows = [r for r in (st.get("parses") or []) if isinstance(r, dict)]
            for i, r in enumerate(rows):
                life = r.get("life")
                if not (isinstance(life, dict) and life.get("v") == 1):
                    raise SystemExit("--recount-from-cache: %s %s log %d carries no life; rebuild with --fresh"
                                     % (k[6:], key, i))
                seq, cpm, trans, first = per_log_figures(decode_life(life, 0), r.get("dur"), rule=rule)
                r["seq"] = seq or None
                r["cpm"] = {str(a): v for a, v in cpm.items()}
                r["first"] = {str(a): v for a, v in first.items()}
                r["_trans"] = trans
            _rebuild_acc(st, rows)
            for h, acc in (st.get("heroAcc") or {}).items():
                _rebuild_acc(acc, [r for r in rows if r.get("hero") is not None and str(r["hero"]) == str(h)])
            for r in rows:
                r.pop("_trans", None)
        if rule:
            import casts as _casts
            bundle["__castRule_" + k[6:]] = _casts.CAST_RULE
    return bundle


def recount_from_cache(args):
    path = Path(args.recount_from_cache)
    log(f"--recount-from-cache {path.name}: offline, no network call")
    bundle = json.loads(path.read_text(encoding="utf-8"))
    bundle = bundle.get("bundle", bundle)
    rule = getattr(args, "recount_rule", 2) >= 2
    recount_bundle(bundle, rule=rule)
    for eid in [k for k in bundle if not str(k).startswith("__")]:
        raw = bundle.get("__acc_" + str(eid))
        if not raw:
            continue
        fresh = consensus(raw, min_samples=2)
        merged = dict(bundle[str(eid)])
        for kk, v in fresh.items():
            prev = merged.get(kk)
            if str(kk).startswith("__") or not (isinstance(prev, dict) and isinstance(v, dict)):
                continue
            # only what cast events decide is replaced; everything else is the
            # cached profile, byte for byte (a JSON round trip would turn ints
            # into strings elsewhere)
            nb = _recount_fields(prev, v)
            if prev.get("heroes"):
                fb = {b2.get("subTree"): b2 for b2 in (v.get("heroes") or []) if isinstance(b2, dict)}
                nb["heroes"] = [_recount_fields(b2, fb[b2.get("subTree")]) if isinstance(b2, dict)
                                and b2.get("subTree") in fb else b2 for b2 in prev["heroes"]]
            merged[kk] = nb
        bundle[str(eid)] = merged
        log(f"-- encounter {eid} -- (recounted from cached lifecycle, castRule {cast_rule_of(bundle) if rule else 1})")
    globals()["EMIT_SEASON"] = args.season
    globals()["EMIT_ANON"] = args.anonymize
    outp = Path(args.out).resolve()
    text = emit_lua({"__multi": bundle})
    # the reference is dated by when its logs were fetched, not by when they
    # were recounted: --generated, else the cache file's own time
    gen = getattr(args, "generated", None) or time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(path.stat().st_mtime))
    args.generated = gen
    log(f"  dated {gen} (when the cached logs were fetched; --generated sets it)")
    if getattr(args, "generated", None):
        text = re.sub(r"^-- generated .*$", "-- generated " + args.generated, text, count=1, flags=re.M)
        text = re.sub(r'^    generated = "[^"]*",$', '    generated = "%s",' % args.generated[:10], text, count=1, flags=re.M)
    write_lua(outp, text)
    stamp_artifact(outp)
    log("\n  " + gap_coverage_line(bundle))
    log("  " + gap_rule_line(bundle))
    log(f"  wrote {outp}")

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--recount-from-cache", default=None, metavar="BUILD_JSON",
                    help="ruling 15.3: recount every cached cast log from its lifecycle under the client's press "
                         "rule (castRule 2) and re-emit --out, offline (no network call)")
    ap.add_argument("--recount-rule", type=int, default=2, help=argparse.SUPPRESS)
    ap.add_argument("--old-rules", action="store_true", help=argparse.SUPPRESS)
    ap.add_argument("--generated", default=None, metavar="YYYY-MM-DD HH:MM:SS",
                    help="with --recount-from-cache: the date the cached logs were fetched (default: the cache file's time)")
    ap.add_argument("--fresh", action="store_true",
                    help="ignore cached progress and rebuild every encounter")
    ap.add_argument("--encounters", default="",
                    help="comma-separated encounter ids, or 'auto' to discover "
                         "the newest raid tier(s) from WCL")
    ap.add_argument("--partition", default=None,
                    help="pin the Warcraft Logs partition. Partition ids "
                         "are scoped to a ZONE, so the useful form is "
                         "'--partition 44=2,45=1'. A bare number pins "
                         "every zone in the build to that id, which is "
                         "only meaningful for a single-zone run. Omitted, "
                         "the current default is resolved per zone, "
                         "logged, and recorded in the emitted data - "
                         "pass those values back to reproduce a build.")
    ap.add_argument("--zones", default="",
                    help="build these WCL zone ids, e.g. '53,55'. A season "
                         "stated as zones rather than as encounter ids: the "
                         "bosses are expanded at build time, so a tier that "
                         "gains an encounter - or a zone that was empty when "
                         "you wrote the ids down - is picked up without "
                         "re-transcribing. Beats --encounters and "
                         "--encounters auto. See --zone-list for the ids and "
                         "their partitions.")
    # TWO, NOT THREE - AND HERE, NOT IN THE FUNCTION SIGNATURE.
    # Changing discover_raid_encounters' own default was dead code:
    # main passes --auto-zones explicitly, so the signature default is
    # never reached. The build still came back with 18 encounters and
    # Rotmire in it, and the file looked patched.
    ap.add_argument("--auto-zones", type=int, default=2,
                    help="how many of the newest zones 'auto' takes (default 3)")
    ap.add_argument("--anonymize", choices=["off", "realm", "full"],
                    default="full",
                    help="how to treat the source player's name in shipped "
                         "data. off = as-is; realm = strip the realm suffix; "
                         "full = replace with 'a top parse'. Public releases "
                         "distribute this file to strangers, which is not the "
                         "same as a website showing a ranking.")
    ap.add_argument("--drop-encounters", default="",
                    help="comma-separated encounter ids to REMOVE from an "
                         "existing --out file, without refetching anything. "
                         "For encounters auto-discovery picked up but you do "
                         "not want shipped - a previous season's zone, a "
                         "test realm duplicate. Rewrites the file in place "
                         "and updates the encounter count.")
    ap.add_argument("--fix-names", action="store_true",
                    help="repair encounter names/zones in an existing "
                         "SpecData.lua without rebuilding it. Reads the ids "
                         "already in the file, resolves them from the zone "
                         "list, and rewrites only the __name/__zone lines.")
    ap.add_argument("--dry-run", action="store_true",
                    help="resolve season and encounters, print the plan, and "
                         "stop before spending the build's API calls")
    ap.add_argument("--probe-keys", action="store_true",
                    help="dump every field on a ranking entry, untruncated")
    ap.add_argument("--probe-player", action="store_true",
                    help="dump one top parse's full player entry from the report")
    ap.add_argument("--loadouts", action="store_true",
                    help="cross-reference Raider.IO for one-click talent import strings")
    ap.add_argument("--casts", action="store_true",
                    help="also fetch cast sequences (openers + casts per minute)")
    ap.add_argument("--timelines", action="store_true",
                    help="with --casts: also fetch, for raid bosses, each top log's Buffs summary "
                         "table (uptime) and Buffs events (its cooldowns' and defensives' bars, "
                         "and the externals it received), every "
                         "top player's death times and causes, and each boss's own casts from "
                         "%d kills (cooldown timelines; cache only)" % TIMELINE_BOSS_KILLS)
    ap.add_argument("--cast-samples", type=int, default=3,
                    help="how many top parses to pull cast logs from")
    ap.add_argument("--out", default="SpecData.lua",
                    help="output filename (default SpecData.lua)")
    ap.add_argument("--install", default="",
                    help=r'AddOns folder, e.g. "C:\...\_retail_\Interface\AddOns"')
    ap.add_argument("--version", action="store_true",
                    help="print the script version and exit")
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--wcl", action="store_true")
    ap.add_argument("--rio", action="store_true")
    ap.add_argument("--zone-list", action="store_true")
    ap.add_argument("--dungeon-list", action="store_true")
    ap.add_argument("--encounter", type=int)
    ap.add_argument("--class", dest="klass", default="Warlock")
    ap.add_argument("--spec", default="Destruction")
    ap.add_argument("--dungeon")
    ap.add_argument("--season", default="auto",
                    help="RIO season slug, or 'auto' to resolve the live main "
                         "season (default). A hardcoded slug goes stale the "
                         "day a season flips, and fails silently.")
    ap.add_argument("--region", default="us")
    ap.add_argument("--expansion-id", type=int, default=11)
    ap.add_argument("--build", action="store_true",
                    help="fetch top runs for every dungeon and emit Reference.lua")
    ap.add_argument("--per-dungeon", type=int, default=20,
                    help="runs to sample per dungeon; more = wider spec coverage")
    ap.add_argument("--list-specs", action="store_true",
                    help="ask WCL for every class/spec combination")
    ap.add_argument("--per-spec", type=int, default=10,
                    help="top N parses PER SPEC for BUILD data. Cheap - the "
                         "rankings arrive in one query and this only slices "
                         "how many get aggregated. Default 10 so a bare "
                         "--dry-run reports what the real build will do.")
    ap.add_argument("--no-recompute", action="store_true",
                    help="replay cached profiles as they were built "
                         "instead of re-running consensus over the cached "
                         "raw data; use to reproduce an older artifact")
    ap.add_argument("--show-cache", action="store_true",
                    help="print the cache file THIS invocation resolves to, "
                         "then exit. Run it with the exact arguments of the "
                         "build you intend, since --season and --encounters "
                         "are both rewritten before the key is computed.")
    ap.add_argument("--adopt-cache", default=None, metavar="FILE",
                    help="copy an existing cache onto this invocation's key "
                         "before building. Only when the profile shape is "
                         "unchanged since that cache was built.")
    ap.add_argument("--refetch-spec", default=None, metavar="Class:Spec",
                    help="Refetch only these specs (comma separated) across "
                         "every cached encounter, leaving all other profiles "
                         "untouched. Minutes instead of a full rebuild.")
    ap.add_argument("--refetch-encounters", default="", metavar="IDS",
                    help="with --refetch-spec: touch only these cached encounters (comma "
                         "separated ids), keeping every other encounter as cached. Same "
                         "cache key as the build, so pass that build's other arguments.")
    ap.add_argument("--only", default="",
                    help='limit specs, e.g. "Warlock:Destruction,Mage:Fire"')
    ap.add_argument("--difficulty", default="mythic",
                    help="preferred raid difficulty: mythic|heroic|normal|lfr|any "
                         "(default mythic; 'any' lets WCL choose)")
    ap.add_argument("--no-fallback", action="store_true",
                    help="do NOT drop to a lower difficulty when a spec is thin")
    ap.add_argument("--min-parses", type=int, default=2,
                    help="parses a difficulty must yield before it's accepted "
                         "(below this, fall back)")
    ap.add_argument("--metric", default="auto",
                    help="auto picks hps for healers, dps otherwise")
    ap.add_argument("--dump", action="store_true",
                    help="write raw JSON responses next to the script")
    ap.add_argument("--insecure", action="store_true",
                    help="skip TLS verification (last resort for broken cert stores)")
    ap.add_argument("--trim-top", dest="trim_top", type=int, default=0,
                    metavar="N",
                    help="discard the N highest-ranked parses per spec before"
                         " building the reference. OFF by default: the idea"
                         " that top parses make poor rotation references is"
                         " plausible and unproven, and a filter that reshapes"
                         " the data on a hunch is worse than none.")
    ap.add_argument("--per-tree", type=int, default=0,
                    help="Top N of EACH hero tree instead of top "
                         "--per-spec of the field. 0 keeps the old "
                         "behaviour. Free for builds: the ranked list "
                         "already arrives in one query and already "
                         "carries each player's tree, so this only "
                         "changes which entries are kept. Coverage has "
                         "been about 15 percent because a field that "
                         "converges on one tree yields one bucket and "
                         "the comparison goes hero-blind. Where a tree "
                         "is a small minority its Nth parse sits far "
                         "down the ranking - still the best available "
                         "parse OF THAT TREE, and the depth is recorded "
                         "in cohort.stratified so a reader can see it.")
    ap.add_argument("--emit-firstuse", action="store_true",
                    help="include firstUse in the emitted artifact. It "
                         "is about 12%% of the file and nothing reads "
                         "it - not the addon, not the tooling - so it "
                         "is omitted by default. The raw data stays in "
                         "the build cache, so this is a re-emit away "
                         "whenever a consumer exists.")
    ap.add_argument("--min-per-tree", type=int,
                    default=MIN_PARSES_PER_HERO_TREE,
                    help="Parses a hero tree needs before it becomes a "
                         "bucket of its own. Below this the tree is NOT "
                         "dropped - heroPopulation still carries its "
                         "count so the addon can say the tree is a "
                         "minority choice - but it is not made into a "
                         "reference. Was 2, which is two people, not a "
                         "population: a live field of 25 Archon to 2 "
                         "Voidweaver would have produced a Voidweaver "
                         "reference with a MAD computed from a sample "
                         "of two.")
    ap.add_argument("--trait-data", dest="trait_data", default=None,
                    help="path to SimulationCraft's generated trait_data.inc."
                         " Supplies the authoritative talent-entry to"
                         " hero-tree mapping. Without it, hero trees are"
                         " inferred from the parses as before.")
    args = ap.parse_args()
    global EMIT_FIRSTUSE
    EMIT_FIRSTUSE = bool(getattr(args, "emit_firstuse", False))
    if getattr(args, "old_rules", False):
        globals()["CPM_MIN_SHARE"] = 0
        globals()["RECOUNT_HEROES"] = False
    # A DIFFICULTY OF ITS OWN (release 1, task 9b). Heroic is built apart
    # from Mythic: its own cache (cache_file), its own output file, raid
    # bosses only, and never a fallback - a thin spec is left out rather
    # than filled with another difficulty's players. Mythic is unchanged.
    if not apply_difficulty(args):
        return 2
    globals()["EMIT_PER_TREE"] = int(getattr(args, "per_tree", 0) or 0)
    warn = per_tree_warning(args)
    if warn:
        log(warn)

    if args.version:
        log("blueprint_fetch.py 2.1 (ships loadout nodes so the addon can verify)")
        return

    # Loaded once, before any spec is built. Failure is non-fatal and
    # logged: a build without trait data is the old behaviour, and that
    # is far better than refusing to build.
    load_trait_data(getattr(args, "trait_data", None) or "trait_data.inc")

    global INSECURE
    INSECURE = args.insecure
    if getattr(args, "recount_from_cache", None):
        return recount_from_cache(args)
    build_ssl_context()

    if args.drop_encounters:
        # Purely local: no token, no API calls, no network. Runs before
        # the selftest/credential gate below because removing an
        # encounter from a file you already have should never require
        # Warcraft Logs to be reachable.
        path = Path(args.out).resolve()
        if not path.exists():
            log(f"  {path} does not exist")
            sys.exit(2)
        want = set()
        for tok in args.drop_encounters.replace(" ", "").split(","):
            if tok:
                try:
                    want.add(int(tok))
                except ValueError:
                    log(f"  not an encounter id: {tok!r}")
                    sys.exit(2)
        text = path.read_text(encoding="utf-8")
        present = {int(m) for m in
                   re.findall(r'__byEncounter\["(\d+)"\]', text)}
        missing = want - present
        if missing:
            log(f"  not in this file: {', '.join(str(i) for i in sorted(missing))}")
        drop = want & present
        if not drop:
            log("  nothing to drop")
            # Still install if asked. The common way to arrive here is a
            # re-run after the FIRST run dropped correctly but failed to
            # install (wrong path, file locked, game running). Returning
            # early made that retry impossible - the only remaining fix
            # was a manual copy, which is exactly the step --install is
            # meant to remove.
            if args.install:
                install_specdata(args.install, text)
            return

        # The emitted shape per encounter is a sidecar line followed by
        # a multi-line profile block, both keyed by the same id:
        #   NS.Reference.__byEncounter["3159"] = { __name = ... }
        #   for k, v in pairs({
        #       ["Priest:Discipline"] = { ... },        <- no id on these
        #   }) do NS.Reference.__byEncounter["3159"][k] = v end
        #
        # Only the FIRST and LAST lines of that block carry the id, so a
        # per-line filter deletes the wrapper and leaves the profile
        # bodies orphaned - valid-looking text that is not valid Lua.
        # Delete the whole span, from sidecar to terminator inclusive.
        lines = text.splitlines(keepends=True)
        sidecar = re.compile(r'^NS\.Reference\.__byEncounter\["(\d+)"\] = \{')
        closer = re.compile(
            r'^\}\) do NS\.Reference\.__byEncounter\["(\d+)"\]\[k\] = v end')
        keep, i, dropped = [], 0, 0
        while i < len(lines):
            m = sidecar.match(lines[i])
            if m and int(m.group(1)) in drop:
                eid = int(m.group(1))
                j = i
                # scan to this encounter's terminator; if there isn't
                # one, refuse rather than guessing where it ends
                while j < len(lines):
                    c = closer.match(lines[j])
                    if c and int(c.group(1)) == eid:
                        break
                    j += 1
                if j >= len(lines):
                    log(f"  could not find the end of encounter {eid}"
                        f" - file left unchanged")
                    sys.exit(2)
                dropped += (j - i + 1)
                i = j + 1
                continue
            keep.append(lines[i])
            i += 1
        out_text = "".join(keep)

        # Keep the declared count honest with the file's contents.
        left = {int(m) for m in
                re.findall(r'__byEncounter\["(\d+)"\]', out_text)}
        out_text = re.sub(r"(\n\s*encounters = )\d+(,)",
                          lambda m: f"{m.group(1)}{len(left)}{m.group(2)}",
                          out_text, count=1)

        # write_lua (LF on every platform) and a fresh stamp, as every
        # other write does; path.write_text left CRLF and a stale checksum.
        write_lua(path, out_text)
        stamp_artifact(path)
        out_text = path.read_text(encoding="utf-8")
        log(f"  dropped {', '.join(str(i) for i in sorted(drop))}"
            f"  ({dropped} lines)")
        log(f"  {len(left)} encounters remain in {path.name}")
        if args.install:
            install_specdata(args.install, out_text)
        return

    if args.selftest or not (args.wcl or args.rio):
        selftest()
        if not (args.wcl or args.rio):
            return

    if args.wcl:
        section("WARCRAFT LOGS")
        cid = os.environ.get("WCL_CLIENT_ID")
        secret = os.environ.get("WCL_CLIENT_SECRET")
        if not cid or not secret:
            log("  set WCL_CLIENT_ID and WCL_CLIENT_SECRET first")
            log("  (create a client at warcraftlogs.com/api/clients)")
        else:
            w = WCL(cid, secret)
            try:
                w.partition_pins = parse_partition_pins(
                    getattr(args, "partition", None))
            except (TypeError, ValueError):
                log(f"  [fatal] could not read --partition"
                    f" {getattr(args, 'partition', None)!r};"
                    f" expected '2' or '44=2,45=1'")
                return 2
            if None in w.partition_pins:
                log(f"  [warn] --partition {w.partition_pins[None]} applies to"
                    f" EVERY zone in this build. Partition ids are"
                    f" zone-scoped; use '44=2,45=1' unless this run"
                    f" covers one zone.")
            if w.authenticate():
                w.check_rate_limit()
                if args.zone_list:
                    log("\n-- zones / encounter ids --")
                    zl = w.list_zones()
                    # Paste-ready override block. Hand-transcribing ids
                    # from a scrolled log is where a tier's grouping
                    # quietly goes wrong.
                    if zl:
                        log("\n-- paste-ready ZONE_OVERRIDES entries --")
                        log("    # generated " + time.strftime("%Y-%m-%d"))
                        for z in zl:
                            zn = z.get("name") or "?"
                            encs = z.get("encounters") or []
                            if not encs:
                                continue
                            ids = ", ".join(
                                f'{e.get("id")}: "{zn}"' for e in encs
                                if e.get("id"))
                            if ids:
                                log(f"    {ids},")
                        # Partitions per zone, so --partition can be
                        # written from a command's output instead of
                        # guessed. This is the only place the live
                        # values can be seen without starting a build.
                        log("\n-- partitions per zone "
                            "(for --partition zone=id) --")
                        for z in zl:
                            if not (z.get("encounters") or []):
                                continue
                            zid = z.get("id")
                            if zid is None:
                                continue
                            parts = w.zone_partitions(zid)
                            if not parts:
                                log(f"    zone {zid} {z.get('name')!r}:"
                                    f" none reported")
                                continue
                            log(f"    zone {zid} {z.get('name')!r}:")
                            for p in parts:
                                log(f"        {p.get('id')}"
                                    f"  {p.get('name')!r}"
                                    + ("  <- default" if p.get("default")
                                       else ""))
                        log("\n    # and the --encounters argument for a build:")
                        for z in zl:
                            encs = [str(e.get("id")) for e in
                                    (z.get("encounters") or []) if e.get("id")]
                            if encs:
                                log(f"    # {z.get('name')}:")
                                log(f"    --encounters {','.join(encs)}")
                if args.list_specs:
                    log("\n-- class / spec list --")
                    w.list_specs()
                if args.probe_keys and args.encounter:
                    log(f"\n-- every key on a top {args.klass} {args.spec} entry --")
                    m = metric_for(args.klass, args.spec, args.metric)
                    ents, _, _ = w.spec_top_variants(args.encounter, args.klass,
                                                     args.spec, n=1, metric=m)
                    if not ents:
                        log("  no rankings")
                    else:
                        e = ents[0]
                        log("  top-level keys: " + ", ".join(sorted(e.keys())))
                        for k in sorted(e.keys()):
                            v = e[k]
                            if isinstance(v, (dict, list)):
                                log(f"  {k}: <{type(v).__name__} len={len(v)}>")
                            else:
                                s = str(v)
                                log(f"  {k} = {s[:160]}")
                        for k in e:
                            kl = k.lower()
                            if "import" in kl or "code" in kl or "loadout" in kl:
                                log(f"\n  >>> CANDIDATE {k}:")
                                log(f"      {str(e[k])[:400]}")

                if args.probe_player and args.encounter:
                    log(f"\n-- probing a top {args.klass} {args.spec} parse --")
                    m = metric_for(args.klass, args.spec, args.metric)
                    ents, uc, us = w.spec_top_variants(args.encounter, args.klass,
                                                       args.spec, n=1, metric=m)
                    if not ents:
                        log("  no rankings for that spec")
                    else:
                        e = ents[0]
                        rep = e.get("report") or {}
                        log(f"  report {rep.get('code')} fight {rep.get('fightID')}"
                            f" player {e.get('name')}")
                        w.dump_player(rep.get("code"), rep.get("fightID"), e.get("name"))

                # ---- resolve 'auto' inputs before anything spends calls ----
                if (args.zones or "").strip():
                    log("\n-- resolving --zones --")
                    try:
                        zids = [int(x) for x in
                                str(args.zones).replace(" ", "").split(",")
                                if x]
                    except ValueError:
                        log(f"  [fatal] could not read --zones"
                            f" {args.zones!r}; expected '53,55'")
                        return 2
                    zone_ids, zlist = w.zones_by_id(zids)
                    if not zone_ids:
                        log("  --zones resolved to no encounters")
                        return 2
                    args.encounters = ",".join(str(i) for i in zone_ids)
                    # Same enrichment the auto path does, from the same
                    # zone list. encounter_zone() would ask the API again
                    # per encounter and has failed for all of them at
                    # once before, leaving raw ids in the dropdown and
                    # kind=None sending dungeons to raid difficulty.
                    for z in zlist:
                        zn = z.get("name") or "?"
                        # kind comes from enc_info_entry, derived from
                        # the OVERRIDDEN name rather than the raw one.
                        for e in (z.get("encounters") or []):
                            if e.get("id"):
                                eid_ = int(e["id"])
                                info = enc_info_entry(w, eid_, e.get("name"), zn)
                                ENC_INFO[eid_] = info
                                w.ZONE_OVERRIDES.setdefault(eid_, info[1])
                    log(f"  building {len(zone_ids)} encounters across "
                        f"{len(zlist)} zones")

                if (args.encounters or "").strip().lower() == "auto":
                    log("\n-- discovering current raid encounters --")
                    auto_ids, auto_zones = w.discover_raid_encounters(
                        max_zones=args.auto_zones)
                    if not auto_ids:
                        log("  discovery found nothing; pass --encounters "
                            "explicitly")
                        return
                    args.encounters = ",".join(str(i) for i in auto_ids)
                    # Names and zones, straight from the zone list we just
                    # read. encounter_zone() asks the API again per
                    # encounter and returns (None, None, None) if that one
                    # query fails - which it did for all 17, leaving raw
                    # ids in the dropdown, "?" as every zone heading, and
                    # (worse) kind=None, which silently sent dungeons back
                    # to raid difficulty. Discovery already knows all of
                    # this and cannot fail separately.
                    for z in auto_zones:
                        zn = z.get("name") or "?"
                        # kind comes from enc_info_entry now: it is
                        # derived from the OVERRIDDEN zone name, not the
                        # raw one, so a renamed zone cannot send a
                        # dungeon down the raid difficulty ladder.
                        for e in (z.get("encounters") or []):
                            if e.get("id"):
                                eid_ = int(e["id"])
                                ENC_INFO[eid_] = enc_info_entry(
                                    w, eid_, e.get("name"), zn)
                    # group each discovered zone by name, so two raids in
                    # one season do not collapse under a single heading
                    for z in auto_zones:
                        zn = z.get("name") or "?"
                        for e in (z.get("encounters") or []):
                            if e.get("id"):
                                w.ZONE_OVERRIDES.setdefault(int(e["id"]), zn)
                    log(f"  building {len(auto_ids)} encounters across "
                        f"{len(auto_zones)} zones")

                if (args.season or "").strip().lower() == "auto":
                    log("\n-- resolving current M+ season --")
                    slug = RIO().current_season(args.expansion_id)
                    if slug:
                        args.season = slug
                    else:
                        log("  could not resolve; loadouts may be unavailable")
                        args.season = ""

                if args.fix_names:
                    # A two-hour build should never have to be repeated
                    # because the labels came out wrong. The profile data
                    # is fine; only __name and __zone are cosmetic, and
                    # both are recoverable from one zone-list call.
                    path = Path(args.out).resolve()
                    if not path.exists():
                        log(f"  {path} does not exist")
                        return
                    text = path.read_text(encoding="utf-8")
                    # the emitted shape is:
                    #   NS.Reference.__byEncounter["12993"] = { __name = "...",
                    #       __zone = "...", __kind = "..." }
                    zl = w.list_zones() or []
                    if not zl:
                        # This is the diagnostic. If the zone list comes
                        # back empty, the API is not returning names at
                        # all right now (rate limit, or a schema change) -
                        # and no amount of rebuilding will produce them.
                        log("  the zone list came back EMPTY - the API is not")
                        log("  returning encounter names right now, so a")
                        log("  rebuild would not fix the labels either.")
                        log("  Check the budget line above and try again later.")
                        return
                    text, ids, fixed, missing = repair_sidecars(w, text, zl)
                    log(f"  {len(ids)} encounters in {path.name}")

                    if fixed:
                        write_lua(path, text)
                        # Restamp: the labels are part of the artifact, and
                        # an unstamped rewrite fails the gate's checksum.
                        # Install the stamped bytes, not the pre-stamp text.
                        stamp_artifact(path)
                        text = path.read_text(encoding="utf-8")
                    log(f"  repaired {fixed} of {len(ids)} encounters")
                    if missing:
                        log(f"  could not resolve: "
                            + ", ".join(str(m) for m in missing))
                    if args.install:
                        install_specdata(args.install, text)
                    return

                if args.dry_run:
                    log("\n-- dry run: this is what a build would do --")
                    log(f"  season     : {args.season or '(none)'}")
                    log(f"  difficulty : {args.difficulty}"
                        + ("" if args.no_fallback else " (falls back when thin)"))
                    if separate_difficulty(args):
                        log(f"               {separate_difficulty(args)} on its own: raid bosses only"
                            " (dungeons are skipped), its own cache, never another difficulty")
                    log(f"  encounters : {args.encounters or '(none)'}")
                    n_enc = len([x for x in (args.encounters or '').split(',') if x])
                    log(f"  build data : {args.per_spec} parses per spec")
                    if args.casts:
                        log(f"  cast data  : {args.cast_samples} parses per spec"
                            + "  (this is what the run time scales with)")
                    log(f"  output     : {args.out}")
                    log(f"  names      : {args.anonymize}"
                        + ("  (source players anonymised)"
                           if args.anonymize != "off" else "  (real names kept)"))
                    if args.install:
                        log(f"  install to : {args.install}")
                    # rough call budget, so a surprise rate-limit is not the
                    # first sign that something was misconfigured
                    est = estimate_calls(n_enc, casts=args.casts,
                                         cast_samples=args.cast_samples)
                    log(f"  ~{est} API calls across {n_enc} encounters "
                        "(rough; fallback, healers and tanks add more)")
                    if getattr(args, "timelines", False) and args.casts:
                        tl = estimate_timelines(n_enc, args.cast_samples)
                        log(f"  timelines  : +~{tl['calls']} calls (~{tl['points']} points) if every "
                            f"encounter is a raid boss (keys add none); fetched ~{tl['fetch_mb'][0]:.0f} to "
                            f"{tl['fetch_mb'][1]:.0f} MB, kept in the cache ~{tl['kept_mb'][0]:.0f} to "
                            f"{tl['kept_mb'][1]:.0f} MB")
                        est += tl["calls"]
                    log(f"  at ~{POINTS_PER_CALL_GUESS} points a call that is "
                        f"~{est * POINTS_PER_CALL_GUESS / 18000.0:.1f} hours of an "
                        "18000-point hourly budget; the build waits at the "
                        "limit and carries on")
                    log("  measure it: note the budget line after the first "
                        "encounter and multiply by the encounter count")
                    log("\n  nothing was fetched. drop --dry-run to build.")
                    return

                if args.build and args.encounters:
                    ids = [int(x) for x in args.encounters.split(",") if x.strip()]
                    # A rate limit mid-run used to mean redoing everything.
                    # Completed encounters are cached to disk and skipped.
                    CACHE.mkdir(exist_ok=True)
                    # The cache key MUST include the encounter set. Keyed on
                    # flags alone, a new tier resumed from the previous
                    # tier's cache, skipped every "already done" encounter,
                    # and emitted a file mixing two seasons of bosses and
                    # gear - with no error, and an addon that loads it
                    # happily. Season and encounter list are part of the
                    # identity of a build.
                    # cast_samples belongs in the key. Without it, raising
                    # 5 -> 10 and re-running without --fresh resumed from
                    # the 5-sample cache and silently produced 5-sample
                    # data: the flag changed, the output did not, and
                    # nothing said so. Same class of bug as omitting the
                    # season.
                    partial = cache_file(args)
                    # Adopt an older cache onto this key, from inside the
                    # process that computes the key. Two programs deriving
                    # the same value diverged twice in a row here: first
                    # --encounters is rewritten from "auto" to the
                    # resolved ids, then --season from "auto" to the
                    # resolved slug, both BEFORE the hash. An external
                    # helper cannot see either rewrite, so it kept
                    # adopting onto a key the build never asked for.
                    # Nothing outside this function should ever need to
                    # know the formula.
                    if args.adopt_cache and not partial.exists():
                        src = CACHE / args.adopt_cache
                        if not src.exists():
                            log(f"  --adopt-cache: {args.adopt_cache} not found in {CACHE}")
                            sys.exit(2)
                        import shutil as _sh
                        _sh.copy2(src, partial)
                        log(f"  adopted {src.name} -> {partial.name}")
                        log("    its profiles predate any consensus() fix made"
                            " since it was built")
                    if args.show_cache:
                        log(f"  cache key: {partial.name}  "
                            f"(exists: {partial.exists()})")
                        for p in sorted(CACHE.glob("build_*.json")):
                            log(f"    present: {p.name}"
                                f"  {p.stat().st_size / 1024 / 1024:.1f} MB")
                        sys.exit(0)
                    done = {}
                    if partial.exists() and not args.fresh:
                        try:
                            done = json.loads(partial.read_text())
                            if done:
                                # name them: "12 encounters cached" hid the
                                # fact that they were the WRONG twelve
                                log(f"  resuming: {len(done)} encounters already "
                                    f"cached in {partial.name}")
                                log(f"    cached ids: "
                                    f"{', '.join(sorted(done.keys()))}")
                                log("    (--fresh ignores this cache)")
                        except Exception:
                            done = {}
                    combos = ([tuple(p.split(":", 1)) for p in args.only.split(",")]
                              if args.only else w.list_specs())

                    # --refetch-spec: replace ONE spec across every
                    # cached encounter and leave the rest untouched.
                    # Without it the only way to correct a single bad
                    # profile was a full --fresh rebuild - four hours of
                    # API traffic to fix four profiles out of 680, which
                    # is the kind of cost that makes people ship known
                    # defects instead.
                    refetch = [p.strip() for p in (args.refetch_spec or "").split(",")
                               if p.strip()]
                    if refetch:
                        if not done:
                            log("  --refetch-spec needs an existing cache; "
                                "nothing to patch.")
                            log(f"    looked for: {partial.name}")
                            log(f"    in: {CACHE}")
                            others = sorted(CACHE.glob("build_*.json"))
                            if others:
                                log("    caches present:")
                                for o in others:
                                    log(f"      {o.name}")
                                log("    (run cache_path.py with the SAME"
                                    " arguments to adopt one)")
                            sys.exit(2)
                        combos = [tuple(p.split(":", 1)) for p in refetch]
                        log(f"  refetching {len(combos)} spec(s) across "
                            f"{len(done)} cached encounters:")
                        for c in combos:
                            log(f"    {c[0]}:{c[1]}")

                    bundle = dict(done)
                    only_enc = refetch_encounter_filter(getattr(args, "refetch_encounters", ""))
                    for eid in ids:
                        if refetch and only_enc is not None and eid not in only_enc:
                            log(f"\n-- encounter {eid} -- (cached, not in --refetch-encounters)")
                            continue
                        # A CACHED ENCOUNTER FROM ANOTHER PARTITION IS
                        # ANOTHER PATCH'S DATA (ruling 004). The key does
                        # not move when Warcraft Logs moves its default,
                        # so a resumed build would re-emit 12.1 logs as
                        # current. Checked here, per encounter.
                        if str(eid) in bundle and not refetch:
                            if cached_partition_stale(bundle.get(str(eid)),
                                                      w.partition_for(eid)):
                                log(f"  {eid}: cached from partition "
                                    f"{(bundle.get(str(eid)) or {}).get('__partition')}, "
                                    f"now {w.partition_for(eid)} - fetching it again")
                                bundle.pop(str(eid), None)
                                bundle.pop("__acc_" + str(eid), None)
                        if str(eid) in bundle and not refetch:
                            # RECOMPUTE FROM RAW WHEN RAW IS THERE.
                            #
                            # A cached encounter used to replay the
                            # profile consensus() produced at fetch
                            # time, so any later change to the
                            # statistics was invisible until a refetch.
                            # When the raw accumulator was cached too,
                            # re-running consensus over it applies the
                            # current code to the old data - which is
                            # what makes a statistics change a re-emit
                            # rather than four hours of API calls.
                            raw = bundle.get("__acc_" + str(eid))
                            if raw and not args.no_recompute:
                                # MERGE, DO NOT REPLACE.
                                #
                                # The cached entry holds three kinds of
                                # thing: the profiles, the encounter's
                                # own metadata (__name, __zone, __kind),
                                # and per-profile results computed
                                # during the fetch that consensus() does
                                # not rebuild from the accumulator -
                                # hero buckets among them.
                                #
                                # Replacing it wholesale kept the new
                                # statistics and threw away the other
                                # two: an artifact came out with every
                                # encounter named after its own id and
                                # ZERO hero buckets, down from 258.
                                fresh = consensus(raw, min_samples=2)
                                merged = dict(bundle[str(eid)])
                                for k, v in fresh.items():
                                    if str(k).startswith("__"):
                                        continue
                                    prev = merged.get(k)
                                    if isinstance(prev, dict) \
                                            and isinstance(v, dict):
                                        # Recomputed fields win; fields
                                        # only the fetch could produce
                                        # survive underneath.
                                        combined = dict(prev)
                                        combined.update(v)
                                        # EXCEPT hero buckets.
                                        #
                                        # The fetch splits hero trees
                                        # using the trait-data mapping
                                        # from SimulationCraft, which is
                                        # not in the accumulator, so a
                                        # rebuild falls back to
                                        # inferring trees from the
                                        # parses and finds fewer: a
                                        # recompute turned 258 buckets
                                        # into 204. Hero coverage
                                        # decides which specs get scored
                                        # at all, so losing a fifth of
                                        # it to a statistics re-emit is
                                        # not a fair trade.
                                        if prev.get("heroes"):
                                            combined["heroes"] = \
                                                prev["heroes"]
                                        v = combined
                                    merged[k] = v
                                bundle[str(eid)] = merged
                                log(f"\n-- encounter {eid} -- "
                                    f"(cached, recomputed from raw)")
                            else:
                                log(f"\n-- encounter {eid} -- "
                                    f"(cached, skipping)")
                            continue
                        if refetch and str(eid) not in done:
                            # A refetch patches what exists. Building a
                            # brand-new encounter from one spec would
                            # write a 1-profile entry that looks like a
                            # complete encounter to everything
                            # downstream - a dropdown entry with almost
                            # nothing behind it.
                            log(f"\n-- encounter {eid} -- (not cached; "
                                f"--refetch-spec only patches existing "
                                f"encounters, skipping)")
                            continue
                        log(f"\n-- encounter {eid} --")

                        # Resolve the zone BEFORE querying: a Mythic+
                        # dungeon is not raid difficulty 5, so sending the
                        # raid ladder at one returns nothing for every
                        # spec - which reads exactly like "the tier isn't
                        # cleared yet" and is really a malformed query.
                        # Season 1's dungeon data worked only because
                        # difficulty was unset back then.
                        # discovery first; the per-encounter query only as
                        # a fallback for explicitly-passed ids
                        encName, zoneName, kind = ENC_INFO.get(eid, (None, None, None))
                        if not encName:
                            encName, zoneName, kind = w.encounter_zone(eid)
                        if not kind:
                            # never leave kind unknown: an unknown kind
                            # sends a dungeon to raid difficulty
                            kind = "dungeon" if "mythic+" in (zoneName or "").lower() \
                                else "raid"
                            log(f"  (zone lookup failed for {eid}; "
                                f"assuming {kind})")
                        diffId = WCL.DIFF.get((args.difficulty or "").lower())
                        if kind == "dungeon" and separate_difficulty(args):
                            # Heroic is raid bosses only (task 9b): keys
                            # have no raid difficulty, and Mythic's build
                            # already covers them
                            log(f"  skipped: a {separate_difficulty(args)} build covers raid bosses only")
                            continue
                        if kind == "dungeon":
                            diffId = None      # let WCL pick for keystones
                        try:
                            specs = build_reference_wcl(
                                w, eid, combos, args.per_spec,
                                args.metric, with_casts=args.casts,
                                cast_samples=args.cast_samples,
                                rio=RIO(w) if args.loadouts else None,
                                difficulty=diffId,
                                fallback=not args.no_fallback,
                                min_parses=args.min_parses,
                                trim_top=args.trim_top,
                                per_tree=args.per_tree,
                                min_per_tree=args.min_per_tree,
                                timelines=bool(getattr(args, "timelines", False)
                                               and args.casts and kind == "raid"))
                        except Exception as exc:
                            # Skip this encounter, keep everything already
                            # cached. Losing a two-hour run to one bad
                            # response is the worst possible failure mode
                            # for a pipeline that is rate limited.
                            log(f"  ENCOUNTER {eid} FAILED: "
                                f"{type(exc).__name__}: {exc}")
                            log("  skipping it; re-run without --fresh to retry")
                            continue
                        nm = specs.get("__meta", {}).get("encounterName", str(eid))
                        nm = encName or nm
                        if kind == "dungeon":
                            zoneName = "Mythic+ Dungeons"
                        ref = consensus(specs, min_samples=2)
                        ref.pop("__meta", None)
                        if refetch and str(eid) in done:
                            # Splice: keep every other spec's profile
                            # exactly as cached, replace only the ones
                            # asked for. A spec that returns nothing this
                            # time is REMOVED rather than left stale -
                            # the old profile is the thing being
                            # corrected, so keeping it is the one
                            # outcome that must not happen.
                            fl = {f["spec"] for f in w.failures
                                  if f["encounter"] == eid and f["spec"]}
                            merged = splice_refetch(done[str(eid)], ref, combos, failed=fl)
                            for meta_k in ("__name", "__zone", "__kind"):
                                if meta_k in done[str(eid)]:
                                    merged[meta_k] = done[str(eid)][meta_k]
                            ref = merged
                        if not ref:
                            # aggregate "Complete Raid" zones carry no
                            # rankings; shipping them creates empty
                            # dropdown entries that look like a broken addon
                            log(f"  encounter {eid} produced no specs - skipped")
                            continue
                        ref["__name"] = nm
                        ref["__zone"] = zoneName or "?"
                        ref["__kind"] = kind or "raid"
                        # What this encounter was ACTUALLY built from.
                        # Recorded rather than assumed: the resolved
                        # default can move between runs, so the only
                        # trustworthy statement is the one the run makes
                        # about itself.
                        _part = w.partition_used.get(eid)
                        if _part:
                            ref["__partition"] = _part
                            # WHICH PATCH THE LOGS ARE FROM (ruling 004).
                            # Only when the partition's own name is a
                            # patch number; a dungeon season ("Season 2")
                            # spans patches and gets none, so the addon's
                            # changed-talent rule stays on there.
                            _lp = logs_patch(w.partition_name(eid, _part))
                            if _lp:
                                ref["__logsPatch"] = _lp
                        # Challenge mapID, dungeons only. This is the
                        # ONLY locale-proof handle a key has: raids get
                        # ENCOUNTER_START's encounterID, while dungeons
                        # previously fell through to matching the
                        # client's LOCALIZED instance name against the
                        # English name below - which cannot match on a
                        # non-English client, so the addon silently kept
                        # whatever dungeon was already selected.
                        if (kind or "raid") == "dungeon":
                            mid = _DUNGEON_MAP_BY_KEY.get(_dungeon_key(nm))
                            if mid is not None:
                                ref["__mapID"] = mid
                            else:
                                log(f"  [warn] no challenge mapID known for"
                                    f" {nm!r} - keys will fall back to"
                                    f" locale-dependent name matching."
                                    f" Run /hind mapids on an English client"
                                    f" and add it to DUNGEON_MAP_IDS.")
                        # a one-line honesty check per boss: if this says
                        # mostly heroic, the tier is still young
                        mix = {}
                        for kk, vv in ref.items():
                            if isinstance(vv, dict) and vv.get("difficulty"):
                                mix[vv["difficulty"]] = mix.get(vv["difficulty"], 0) + 1
                        if mix:
                            log("  difficulty mix: "
                                + ", ".join(f"{v} {k}" for k, v in
                                            sorted(mix.items(), key=lambda x: -x[1])))
                        bundle[str(eid)] = ref
                        # AND THE RAW ACCUMULATOR BESIDE IT.
                        #
                        # `ref` is consensus() output: medians, counts,
                        # the finished profile. The per-parse rates that
                        # produced it live in `specs` and were thrown
                        # away here, so a cached encounter could never
                        # be re-emitted with anything consensus() had
                        # not already computed at fetch time.
                        #
                        # That cost a wasted re-emit: distributions were
                        # added to consensus_rotation, run against an
                        # adopted cache, and produced nothing, because
                        # the rates they need had not been kept.
                        #
                        # Stored under a "__" key, which the emitter
                        # already filters out, so the artifact is
                        # unchanged. Costs cache size and buys the
                        # ability to change the STATISTICS without
                        # refetching - which is the whole shape of
                        # roadmap Phase 2.
                        # JSON-SAFE COPY, NOT THE LIVE ACCUMULATOR.
                        #
                        # `specs` carries a `seen` set for within-run
                        # duplicate detection, and json.dumps cannot
                        # serialise a set. Storing it raw made the cache
                        # write throw for EVERY encounter, and the whole
                        # thing was caught and logged as one quiet line:
                        # "could not cache progress". A four hour fetch
                        # completed and cached nothing.
                        #
                        # The lesson is not "convert sets". It is that
                        # a cache write which fails softly is a cache
                        # that silently does not exist, and the only
                        # signal was a parenthetical.
                        bundle["__acc_" + str(eid)] = _jsonable(specs)
                        # the boss's own casts (--timelines), once per boss
                        if str(eid) in BOSS_CASTS:
                            bundle["__boss_" + str(eid)] = BOSS_CASTS.pop(str(eid))
                        # counted under the client's press rule (ruling 15.3)
                        import casts as _casts
                        bundle["__castRule_" + str(eid)] = _casts.CAST_RULE
                        if refetch:
                            # "40 specs for Ula'tek" after a one-spec
                            # refetch would describe the merged bundle,
                            # not the work done - and a log that reports
                            # the wrong thing is how a partial run gets
                            # mistaken for a full one.
                            got = [f"{c}:{s2}" for c, s2 in combos
                                   if f"{c}:{s2}" in ref]
                            log(f"  refetched {len(got)}/{len(combos)} spec(s)"
                                f" for {nm}"
                                + ("" if len(got) == len(combos)
                                   else "  (missing: " + ", ".join(
                                       f"{c}:{s2}" for c, s2 in combos
                                       if f"{c}:{s2}" not in ref) + ")"))
                        else:
                            # Count SPEC keys, not "everything minus one".
                            # The minus-one assumed a single sidecar
                            # while there were three, so 40 specs had
                            # always logged as 42 - and adding __mapID
                            # to dungeons made them log 43, which looked
                            # like a data anomaly on the run that
                            # introduced it. A miscount that moves when
                            # you change something unrelated costs more
                            # to investigate than it ever saved.
                            nspec = sum(1 for k in ref
                                        if not str(k).startswith("__"))
                            log(f"  {nspec} specs for {nm}")
                        # persist after every encounter, so an interruption
                        # costs one encounter rather than the whole run
                        try:
                            partial.write_text(json.dumps(bundle))
                        except Exception as e:
                            # LOUD, AND ONCE IS ENOUGH TO ACT ON.
                            #
                            # This was a parenthetical aside repeated
                            # after every encounter, and a four hour
                            # fetch finished having cached nothing while
                            # printing that line seventeen times. The
                            # run still produced its artifact, so the
                            # failure looked cosmetic. It was not: no
                            # cache means no re-emit and no holdout.
                            #
                            # A resumable job that cannot save progress
                            # is not resumable, and the operator has to
                            # be able to see that in a scrolling log.
                            log("")
                            log("  !!  CACHE WRITE FAILED - this run is "
                                "NOT resumable and cannot be re-emitted")
                            log(f"  !!  {type(e).__name__}: {e}")
                            log("  !!  the artifact will still be written; "
                                "progress will not be kept")
                            log("")

                        # Write the Lua file as we go, not only at the
                        # end. The cache survived the crash but
                        # SpecData.lua did not exist at all, because the
                        # single emit came after the loop - two hours of
                        # successful fetching with nothing to show for it
                        # until a re-run. The file now always reflects
                        # whatever has been gathered so far.
                        try:
                            globals()["EMIT_SEASON"] = args.season
                            globals()["EMIT_ANON"] = args.anonymize
                            write_lua(Path(args.out).resolve(),
                                      emit_lua({"__multi": bundle}))
                        except Exception as e:
                            log(f"  (could not write {args.out}: {e})")
                    globals()["EMIT_SEASON"] = args.season
                    globals()["EMIT_ANON"] = args.anonymize
                    outp = Path(args.out).resolve()
                    write_lua(outp, emit_lua({"__multi": bundle}))
                    stamp_artifact(outp)
                    log("\n  " + gap_coverage_line(bundle))
                    # The build's LAST line (finish): the gap rule the
                    # reference is on. The owner checks it reads "gap rule
                    # 2" after --fresh (ruling 6.3).
                    globals()["BUILD_LAST_LINE"] = gap_rule_line(bundle)
                    # THE ASSUMPTION, MEASURED. Every non-Latin loadout
                    # now depends on WCL's slug being the same string
                    # Raider.IO indexes by. Latin realms are the only
                    # place both values are visible, so agreement there
                    # is the evidence. A disagreement means the two slug
                    # spaces differ and every CJK and Cyrillic lookup in
                    # this build is suspect.
                    # SPEAKS ON FAILURE TOO. This line used to print
                    # only when a lookup succeeded, so a query that
                    # errored on every call produced no line at all -
                    # silence where the measurement belonged, in a build
                    # whose whole point was measuring the assumption.
                    if getattr(w, "slug_agree", 0) or getattr(
                            w, "slug_differ", None) or getattr(
                            w, "slug_failed", 0):
                        log(f"\n  realm slugs: {w.slug_agree} agreed with the"
                            f" derived name, {len(w.slug_differ)} differed,"
                            f" {w.slug_failed} lookups failed")
                        if w.slug_failed and w.slug_first_error:
                            log(f"    first failure: {w.slug_first_error}")
                        for nm, der, wcl_s in w.slug_differ:
                            log(f"    {nm!r}: derived {der!r}"
                                f" vs Warcraft Logs {wcl_s!r}")
                    # HERO BUCKET COUNTS, MEASURED. Same rule as the
                    # realm slug line above: it speaks whether or not
                    # anything went wrong, because a silent build is
                    # indistinguishable from an unchecked one.
                    if HERO_AUDIT["buckets"]:
                        log(f"\n  hero bucket counts, as computed: "
                            f"{HERO_AUDIT['buckets']} buckets, "
                            f"{HERO_AUDIT['bad']} with fewer players than "
                            f"their own node histogram")
                        if HERO_AUDIT["first"]:
                            log(f"    first: {HERO_AUDIT['first']}")
                    # AND AS WRITTEN, which is not the same population.
                    # The line above only sees specs this run actually
                    # computed; cached and spliced profiles skip it
                    # entirely, and that is where the bad buckets were
                    # hiding - a run reporting 0 wrote 176.
                    written_bad = audit_bundle_buckets(bundle)
                    log(f"  hero bucket counts, as written: "
                        f"{len(written_bad)} bad")
                    for row in written_bad[:5]:
                        log(f"    {row[0]} bucket {row[1]}: "
                            f"{row[2]} declared, node held by {row[3]}")
                    if len(written_bad) > 5:
                        log(f"    ... and {len(written_bad) - 5} more")
                    log(f"\n  WRITTEN TO: {outp}")
                    _fs = failure_summary(w.failures, {int(k): (v or {}).get("__name", k)
                                                       for k, v in bundle.items()
                                                       if str(k).isdigit() and isinstance(v, dict)})
                    if _fs:
                        log("\n" + "=" * 68)
                        for _l in _fs:
                            log("  " + _l)
                        log("=" * 68)
                    if args.install and w.failures:
                        finish_install(args.install, "", w.failures)
                    elif args.install and (HERO_AUDIT["bad"] or written_bad):
                        # The file is written either way - four hours of
                        # fetching is not thrown away over this - but it
                        # does not get copied into the addon folder
                        # unasked. Installing is the step that puts a
                        # wrong denominator in front of a player.
                        log("  NOT INSTALLED: hero bucket counts are "
                            "inconsistent; inspect the file, then copy it "
                            "by hand if you still want it")
                    elif args.install:
                        # The build-time audits above are the loud
                        # diagnostic; the door re-audits the bytes anyway,
                        # because cached and spliced profiles never pass
                        # through the tallies those audits read.
                        install_specdata(args.install,
                                         outp.read_text(encoding="utf-8"))

                elif args.build and args.encounter:
                    log(f"\n-- building TOP {args.per_spec} PER SPEC "
                        f"for encounter {args.encounter} --")
                    if args.only:
                        combos = []
                        for pair in args.only.split(","):
                            if ":" in pair:
                                c, s = pair.split(":", 1)
                                combos.append((c.strip(), s.strip()))
                    else:
                        combos = w.list_specs()
                    specs = build_reference_wcl(w, args.encounter, combos,
                                                args.per_spec, args.metric,
                                                with_casts=args.casts,
                                                cast_samples=args.cast_samples,
                                                rio=RIO(w) if args.loadouts else None,
                                                trim_top=args.trim_top,
                                                per_tree=args.per_tree,
                                                min_per_tree=args.min_per_tree)
                    ref = consensus(specs, min_samples=2)
                    outp = Path(args.out).resolve()
                    write_lua(outp, emit_lua(ref))
                    stamp_artifact(outp)
                    log(f"\n  {len(ref)} specs aggregated")
                    log(f"  WRITTEN TO: {outp}")
                    log("  Copy it to: Interface/AddOns/Hindsight/SpecData.lua")
                    log("  or re-run with --install <your AddOns path> to do it for you")
                    for _l in failure_summary(w.failures):
                        log("  " + _l)
                    if args.install:
                        finish_install(args.install, outp.read_text(encoding="utf-8"), w.failures)
                    for k, p in sorted(ref.items()):
                        log(f"    {p['class']} {p['spec']}: {p['samples']} players, "
                            f"{len(p.get('nodes', []))} consensus talents, "
                            f"{len(p.get('enchants', {}))} enchanted slots")
                if args.encounter and not args.build:
                    log(f"\n-- top parses: {args.klass} {args.spec} --")
                    tops = w.top_rankings(args.encounter, args.klass, args.spec)
                    if tops:
                        first = tops[0]
                        log("\n-- first ranking entry --")
                        log(shape(first, max_depth=2))
                        code = (first.get("report") or {}).get("code")
                        fight_id = (first.get("report") or {}).get("fightID")
                        if code and fight_id:
                            log(f"\n-- combatantInfo from report {code} fight {fight_id} --")
                            fight, details = w.combatant_info(code, fight_id)
                            if fight:
                                src_id = w.resolve_source_id(details, first.get("name"),
                                                     first.get("class") or first.get("type"))
                                log(f"\n-- casts for sourceID {src_id} --")
                                if src_id:
                                    w.casts(code, fight, src_id)
                                else:
                                    log("  could not resolve a sourceID")
                        else:
                            log("  ranking entry has no report code/fightID -"
                                " print the shape above and we adapt")

    if args.rio:
        section("RAIDER.IO")
        r = RIO()
        if args.dungeon_list:
            r.dungeon_list(args.expansion_id)
        if args.build:
            log("\n-- building reference data from top runs --")
            sd = r.get("/mythic-plus/static-data", expansion_id=args.expansion_id) or {}
            season = None
            for s in sd.get("seasons", []):
                if s.get("slug") == args.season:
                    season = s
                    break
            if not season:
                mains = [s for s in sd.get("seasons", []) if s.get("is_main_season")]
                season = mains[0] if mains else None
            if not season:
                log("  could not resolve a season; pass --season explicitly")
            else:
                slugs = [d.get("slug") for d in season.get("dungeons", []) if d.get("slug")]
                log(f"  season {season.get('slug')} with {len(slugs)} dungeons")
                specs = build_reference(r, season.get("slug"), args.region,
                                        slugs, args.per_dungeon)
                ref = consensus(specs)
                outp = Path(args.out).resolve()
                write_lua(outp, emit_lua(ref))
                stamp_artifact(outp)
                log(f"\n  {len(ref)} specs aggregated")
                log(f"  WRITTEN TO: {outp}")
                for k, p in sorted(ref.items(), key=lambda kv: -kv[1]["samples"]):
                    log(f"    {p['class']} {p['spec']}: {p['samples']} distinct "
                        f"players ({p.get('appearances', 0)} appearances), "
                        f"{len(p.get('nodes', []))} consensus nodes, "
                        f"{len(p.get('enchants', {}))} enchanted slots")
                log(f"\n  coverage: {len(ref)} specs with usable data")

        if args.dungeon:
            log(f"\n-- top runs: {args.dungeon} --")
            runs = r.top_runs(args.season, args.dungeon, args.region)
            if runs:
                run = runs[0].get("run", runs[0])
                rid = run.get("keystone_run_id") or run.get("id")
                if rid:
                    log(f"\n-- run details for {rid} --")
                    det = r.run_details(args.season, rid,
                                        dump="run_details.json" if args.dump else None)
                    roster = (det or {}).get("roster") or []
                    if roster:
                        ch = (roster[0] or {}).get("character", {})
                        nm = ch.get("name")
                        realm = (ch.get("realm") or {}).get("slug") \
                            if isinstance(ch.get("realm"), dict) else ch.get("realm")
                        if nm and realm:
                            log(f"\n-- profile: {nm}-{realm} --")
                            r.character(args.region, realm, nm,
                                        dump="character.json" if args.dump else None)
                            log(f"\n-- live-tracking loadout: {nm}-{realm} --")
                            r.live_loadout(args.region, realm, nm,
                                           dump="loadout.json" if args.dump else None)

    finish(BUILD_LAST_LINE)


BUILD_LAST_LINE = None     # set by a multi-encounter build: gap_rule_line(bundle)


def finish(last_line):
    """The end of every run. A reference build ends on its gap-rule line
    ("... -> gap rule 2"), the line the owner checks after --fresh; any
    other run ends with the probe's request for its output."""
    if last_line:
        log("\n  " + last_line)
        return
    section("WHAT TO SEND BACK")
    log("Paste the whole output. The shapes above tell us whether talents,")
    log("gear, enchants and casts are all reachable - and in what form - so")
    log("Blueprint's comparison can be built on facts instead of guesses.")


if __name__ == "__main__":
    main()
