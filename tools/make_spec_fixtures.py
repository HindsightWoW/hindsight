#!/usr/bin/env python3
"""Per-spec simulation fixtures (roadmap 1.14, ruling 7.3 set A).

A raid log records every member's casts, so each member's own cast
lifecycle on each boss pull becomes one fixture "as that player":

    spec        COMBATANT_INFO field 25
    hero tree   from that player's talent list, through trait_data
    difficulty  ENCOUNTER_START
    outcome     ENCOUNTER_END (kill or wipe)
    deaths      that player's UNIT_DIED (unconscious-on-death 0 only),
                and the first res after each (SPELL_RESURRECT on them,
                or their own next cast event, whichever comes first)
    events      the cast lifecycle in combatlog.py's vocabulary
                (combatlog.LIFE_TYPE: begincast, cast, castfailed,
                empowerstart, empowerend; SPELL_EMPOWER_INTERRUPT is an
                empowerend marked "interrupted"), which specsim.lua maps
                to client events exactly as replay_gaps.lua does
    pre-pull    the player's cast events in the 10 s before
                ENCOUNTER_START (the client's own pre-pull ring), as
                negative times
    failures    the combat log records SPELL_CAST_FAILED only for the
                player who wrote it (judge 3f): that player's fixtures
                keep the logged failures ("failures logged"); every other
                player's are inferred exactly as the reference infers
                them (gaps.infer_failed), each marked "predicted"
                ("failures predicted"), and the replay sends the client a
                STOP there

NAMES ARE NEVER WRITTEN. A player is read by GUID and written as an
ordinal; no character name, realm or GUID reaches a fixture, the
manifest or stdout (test_make_spec_fixtures.py checks every byte).

CASTABILITY (ruling 7.3). The harness stub's IsPlayerSpell answers from
`nocast`, written per fixture:
  * every spec: a spell trait_data ties to a talent entry of the class
    (id_spell, id_override_spell) is castable only if the fixture took
    that entry, and a baseline spell a taken talent replaces
    (id_replace_spell) is not - game data, labelled "predicted";
  * Preservation also: every id the owner's client set aside on a saved
    pull (p.filtered in the character SavedVariables) - a file the game
    wrote, labelled "file".
Rows that depend on castability (otherTree, filtered procs) are
therefore predicted for every spec but Preservation's p.filtered ids.

OUTPUT (all text, sorted, no clock, so a regeneration is byte-identical):
    <out>/A/<fixture id>.fix      one fixture
    <out>/trees/<spec id>.tree    that spec's talent tree, from trait_data
    <out>/MANIFEST.txt            coverage per spec and sha256 per file

    py make_spec_fixtures.py --logs "<dir>/WoWCombatLog-*.txt" \
        --out spec_fixtures [--sv "<character Hindsight.lua>"] [--per-spec 3] \
        [--specdata "<addon>/SpecData.lua"]
"""
import argparse
import csv
import glob
import hashlib
import os
import re
import subprocess
import sys
from collections import deque
from datetime import datetime, timedelta, timezone

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import combatlog  # noqa: E402
import gaps  # noqa: E402
import trait_data  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
RAID_DIFFICULTIES = {14: "Normal", 15: "Heroic", 16: "Mythic", 17: "Raid Finder"}
RAID_SIZE = 6        # ENCOUNTER_START's group size: a raid boss has more than a party of 5
PRE_PULL = 10.0                      # the client's ring buffer (Rotation.lua NotePre)
COMBATANT_WINDOW = 2.0               # COMBATANT_INFO sits beside ENCOUNTER_START
LIFE_EVENTS = tuple(combatlog.LIFE_TYPE)
SPEC_FIELD = 25                      # COMBATANT_INFO field 25 (ruling 7.3)
FORMAT = 2      # 2: "failures logged|predicted", and castfailed events marked predicted


# ---------------------------------------------------------------- time
_TCACHE = {}


def stamp_seconds(stamp):
    """'10/16/2026 10:02:04.603-4' -> epoch seconds (UTC), cached per second."""
    stamp = stamp.strip()
    dot = stamp.rfind(".")
    head = stamp[:dot]
    tail = stamp[dot + 1:]
    i = 0
    while i < len(tail) and tail[i].isdigit():
        i += 1
    frac = float("0." + tail[:i]) if i else 0.0
    off = tail[i:]
    key = (head, off)
    base = _TCACHE.get(key)
    if base is None:
        dt = datetime.strptime(head, "%m/%d/%Y %H:%M:%S")
        hours = float(off) if off else 0.0
        base = (dt - timedelta(hours=hours)).replace(tzinfo=timezone.utc).timestamp()
        _TCACHE[key] = base
    return base + frac


def log_label(path):
    """WoWCombatLog-101626_094938.txt -> 2026-10-16_0949 (date and start, no name)."""
    m = re.search(r"(\d{2})(\d{2})(\d{2})_(\d{4})", os.path.basename(path))
    if not m:
        return re.sub(r"[^A-Za-z0-9]", "", os.path.basename(path))[:20]
    mm, dd, yy, hm = m.groups()
    return "20%s-%s-%s_%s" % (yy, mm, dd, hm)


# ------------------------------------------------------------- parsing
def parse_talents(rest):
    """COMBATANT_INFO's first [...] group: [(node, entry, rank), ...]."""
    i = rest.find("[")
    j = rest.find("]", i)
    if i < 0 or j < 0:
        return []
    out = []
    for m in re.finditer(r"\((\d+),(\d+),(\d+)\)", rest[i:j + 1]):
        out.append((int(m.group(1)), int(m.group(2)), int(m.group(3))))
    return out


def read_pulls(path):
    """Every boss encounter in one log, with every player's own events.

    Returns a list of pulls; each pull holds `players` keyed by GUID
    (in memory only - GUIDs and names are never written).
    """
    pulls, cur = [], None
    names = {}                           # spell id -> spell name (game data)
    recent_ci = {}                       # guid -> (t, spec, talents), latest
    pre = deque()                        # (t, guid, type, spell, interrupted)
    writers = set()                      # GUIDs with a SPELL_CAST_FAILED: who wrote the log
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            stamp, sep, rest = line.partition("  ")
            if not sep:
                continue
            comma = rest.find(",")
            ev = rest[:comma] if comma > 0 else rest.strip()
            if ev == "COMBATANT_INFO":
                f = rest.split(",", SPEC_FIELD + 1)
                if len(f) <= SPEC_FIELD + 1:
                    continue
                t = stamp_seconds(stamp)
                try:
                    spec = int(f[SPEC_FIELD])
                except ValueError:
                    continue
                info = (t, spec, parse_talents(rest))
                recent_ci[f[1]] = info
                if cur is not None and t - cur["t0"] <= COMBATANT_WINDOW:
                    cur["ci"][f[1]] = info
                continue
            if ev == "ENCOUNTER_START":
                f = next(csv.reader([rest]))
                t0 = stamp_seconds(stamp)
                cur = {"encounterID": int(f[1]), "name": f[2], "difficulty": int(f[3]),
                       "size": int(f[4]) if len(f) > 4 and f[4].isdigit() else 0,
                       "t0": t0, "t1": None, "kill": None, "ci": {}, "ev": {},
                       "deaths": {}, "res": {}, "pre": {}}
                for g, info in recent_ci.items():
                    if t0 - info[0] <= COMBATANT_WINDOW:
                        cur["ci"][g] = info
                for (t, g, typ, sid, intr) in pre:
                    if t0 - t <= PRE_PULL:
                        cur["pre"].setdefault(g, []).append((round(t - t0, 3), typ, sid, intr))
                pre.clear()
                pulls.append(cur)
                continue
            if ev == "ENCOUNTER_END":
                if cur is not None:
                    f = next(csv.reader([rest]))
                    cur["t1"] = stamp_seconds(stamp)
                    cur["kill"] = len(f) > 5 and f[5].strip() == "1"
                cur = None
                continue
            if ev in LIFE_EVENTS:
                if not rest.startswith(ev + ",Player-"):
                    continue
                f = rest.split(",", 11)
                if len(f) < 11:
                    continue
                g = f[1]
                try:
                    sid = int(f[9])
                except ValueError:
                    continue
                if sid not in names:
                    names[sid] = f[10].strip().strip('"')
                typ = combatlog.LIFE_TYPE[ev]
                intr = ev == "SPELL_EMPOWER_INTERRUPT"
                if ev == "SPELL_CAST_FAILED":
                    writers.add(g)
                t = stamp_seconds(stamp)
                if cur is None:
                    pre.append((t, g, typ, sid, intr))
                    while pre and t - pre[0][0] > PRE_PULL:
                        pre.popleft()
                    continue
                cur["ev"].setdefault(g, []).append((round(t - cur["t0"], 3), typ, sid, intr))
                continue
            if cur is None:
                continue
            if ev == "UNIT_DIED":
                f = rest.split(",")
                if len(f) < 9 or not f[5].startswith("Player-"):
                    continue
                if len(f) > 9 and f[9].strip() not in ("", "0"):
                    continue                 # unconscious, not dead
                t = round(stamp_seconds(stamp) - cur["t0"], 3)
                cur["deaths"].setdefault(f[5], []).append(t)
            elif ev == "SPELL_RESURRECT":
                f = rest.split(",", 9)
                if len(f) < 9 or not f[5].startswith("Player-"):
                    continue
                t = round(stamp_seconds(stamp) - cur["t0"], 3)
                cur["res"].setdefault(f[5], []).append(t)
    for p in pulls:
        p["names"] = names
        p["writers"] = writers
    return pulls


def unended_starts(events):
    """Cast starts with no cast or failure of the same spell before the
    player's next start: the counter reads the idle before each twice
    (judge 3f). A last start with no start after it in the pull doubles
    nothing and is not counted. events: (t, type, spell, ...)."""
    ev = sorted(events, key=lambda e: (e[0], e[1] != "begincast"))
    n = 0
    for i, e in enumerate(ev):
        if e[1] != "begincast":
            continue
        ended, nxt = False, False
        for x in ev[i + 1:]:
            if x[1] in ("cast", "castfailed") and x[2] == e[2]:
                ended = True
                break
            if x[1] in ("begincast", "empowerstart"):
                nxt = True
                break
        n += nxt and not ended
    return n


def within_pull(events, dur):
    """An inferred failure after ENCOUNTER_END is dropped: the log ends
    the pull there, and the replay would otherwise run the pull past it."""
    return [e for e in events if not (e[3] == "predicted" and e[0] > dur)]


def predict_failures(events, deaths=()):
    """(events with inferred failures, how many): gaps.infer_failed, the
    reference's own rule, on a player whose failures the log cannot hold.
    Each inferred failure is marked "predicted". A cast still open at a
    death fails at the death: the owner's own log writes SPELL_CAST_FAILED
    "Interrupted" 15 ms before UNIT_DIED (10-18 14:33:04.979, a game file),
    so the failure is put just before it."""
    life = [{"_t": t, "type": typ, "abilityGameID": sid, "_tag": tag} for t, typ, sid, tag in events]
    got = gaps.infer_failed(life)
    for e in got:
        if "_tag" in e:
            continue
        start = max((x["_t"] for x in life if x["type"] == "begincast"
                     and x["abilityGameID"] == e["abilityGameID"] and x["_t"] < e["_t"]), default=None)
        cut = [d for d in deaths if start is not None and start < d < e["_t"]]
        if cut:
            e["_t"] = max(start, min(cut) - 0.001)
    out = [(e["_t"], e["type"], e["abilityGameID"], e["_tag"]) if "_tag" in e
           else (round(e["_t"], 3), "castfailed", e["abilityGameID"], "predicted") for e in got]
    return sorted(out, key=lambda e: (e[0], e[1] != "begincast")), sum(1 for e in got if "_tag" not in e)


def predict_empower_ends(events):
    """(events with inferred empower ends, how many): gaps.close_unended,
    the reference's own rule (DE1). Warcraft Logs drops an empower's release
    when it is cut short, but the game still sends the client its
    UNIT_SPELLCAST_EMPOWER_STOP; without it the replay held the empower
    open until the next one, and the client counted the casts between as
    idle time (owner, Dec 29: set B's Devastation and Preservation on
    3379, 9.9 s and 2.7 s of gap the recount doesn't have). Each inferred
    end is marked "predicted"."""
    life = [{"_t": t, "type": typ, "abilityGameID": sid, "_tag": tag} for t, typ, sid, tag in events]
    got = gaps.close_unended(life)
    out = [(e["_t"], e["type"], e["abilityGameID"], e["_tag"]) if "_tag" in e
           else (round(e["_t"], 3), "empowerend", e["abilityGameID"], "predicted") for e in got]
    return sorted(out, key=lambda e: (e[0], e[1] != "begincast")), sum(1 for e in got if "_tag" not in e)


# ------------------------------------------------------------ game data
class Talents:
    """trait_data, per spec: the tree, hero trees, and castability."""

    def __init__(self, path):
        self.rows, self.build = trait_data.parse_trait_data(path)
        self.by_entry = {r["id_trait_node_entry"]: r for r in self.rows}
        self.class_of = {}
        for r in self.rows:
            for s in r["id_spec"]:
                self.class_of.setdefault(s, r["id_class"])

    def rows_for(self, spec):
        cls = self.class_of.get(spec)
        out = []
        for r in self.rows:
            if r["id_class"] != cls:
                continue
            if r["id_spec"] and spec not in r["id_spec"]:
                continue
            out.append(r)
        return out

    def hero_tree(self, talents):
        """(sub tree id, name) the talent list's hero entries belong to, or (0, '')."""
        votes = {}
        for _node, entry, _rank in talents:
            r = self.by_entry.get(entry)
            if r and r["id_sub_tree"] and r["tree_index"] == 3:
                votes[r["id_sub_tree"]] = votes.get(r["id_sub_tree"], 0) + 1
        if not votes:
            return 0, ""
        sub = sorted(votes.items(), key=lambda kv: (-kv[1], kv[0]))[0][0]
        return sub, trait_data.HERO_TREE_NAMES.get(sub, "hero tree %d" % sub)

    def nocast(self, spec, talents):
        """Spell ids the stub's IsPlayerSpell denies (predicted from game data)."""
        taken = {e for _n, e, rank in talents if rank > 0}
        grant_taken, grant_other, replaced = set(), set(), set()
        for r in self.rows_for(spec):
            if r["tree_index"] not in (1, 2, 3):
                continue
            ids = [x for x in (r["id_spell"], r["id_override_spell"]) if x]
            if r["id_trait_node_entry"] in taken:
                grant_taken.update(ids)
                if r["id_replace_spell"]:
                    replaced.add(r["id_replace_spell"])
            else:
                grant_other.update(ids)
        return sorted((grant_other - grant_taken) | (replaced - grant_taken))

    def tree_text(self, spec):
        rows = [r for r in self.rows_for(spec) if r["tree_index"] in (1, 2, 3)]
        nodes = {}
        for r in rows:
            n = nodes.setdefault(r["id_node"], {"sub": r["id_sub_tree"], "max": r["max_ranks"],
                                                "row": r["row"], "col": r["col"],
                                                "tree": r["tree_index"], "entries": []})
            n["entries"].append(r)
        lines = ["# talent tree for spec %d from trait_data %s (game data)" % (spec, self.build)]
        for sub in sorted({r["id_sub_tree"] for r in rows if r["id_sub_tree"]}):
            lines.append("subtree %d %s" % (sub, trait_data.HERO_TREE_NAMES.get(sub, "hero tree %d" % sub)))
        for nid in sorted(nodes):
            n = nodes[nid]
            ents = sorted(n["entries"], key=lambda r: (r["selection_index"], r["id_trait_node_entry"]))
            lines.append("node %d %d %s %s %s %d %s" % (
                nid, n["sub"], n["max"], n["row"], n["col"], n["tree"],
                ",".join(str(r["id_trait_node_entry"]) for r in ents)))
            for r in ents:
                lines.append("entry %d %d %s" % (r["id_trait_node_entry"], r["id_spell"],
                                                 (r["name"] or "").replace("\n", " ")))
        return "\n".join(lines) + "\n"


def sv_filtered(sv_path, lua=None):
    """(p.filtered union over the Preservation pulls, item-use spell ids
    the client recorded in itemID) from the character file."""
    if not sv_path:
        return [], []
    from luafind import find_lua
    lua = lua or find_lua(prefer="5.1", extra_dirs=[HERE])[0]
    if not lua:
        raise SystemExit("no Lua interpreter found to read %s" % sv_path)
    script = (
        "dofile(SV); local out, items, seen = {}, {}, {} "
        "local function walk(t, d) if d > 8 or seen[t] then return end; seen[t] = true "
        " if t.specKey == 'Evoker:Preservation' and type(t.filtered) == 'table' then "
        "  for id in pairs(t.filtered) do out[tonumber(id) or 0] = true end end "
        " if type(t.itemID) == 'table' then for _, id in ipairs(t.itemID) do "
        "  items[tonumber(id) or 0] = true end end "
        " for _, v in pairs(t) do if type(v) == 'table' then walk(v, d + 1) end end end "
        "walk(HindsightCharDB or {}, 0); for id in pairs(out) do print('F', id) end "
        "for id in pairs(items) do print('I', id) end")
    r = subprocess.run([lua, "-e", "SV=[==[%s]==]" % sv_path, "-e", script],
                       capture_output=True, text=True)
    if r.returncode != 0:
        raise SystemExit("could not read %s: %s" % (sv_path, r.stderr.strip()[:200]))
    got = {"F": set(), "I": set()}
    for line in r.stdout.splitlines():
        f = line.split()
        if len(f) == 2 and f[0] in got and f[1].isdigit() and int(f[1]) > 0:
            got[f[0]].add(int(f[1]))
    return sorted(got["F"]), sorted(got["I"])


# ----------------------------------------------------------- fixtures
def player_fixture(pull, guid, talents_db, pres_filtered):
    t_spec = pull["ci"][guid][1]
    tal = sorted(pull["ci"][guid][2])
    dur = round((pull["t1"] or pull["t0"]) - pull["t0"], 3)
    ev = sorted(pull["ev"].get(guid, []), key=lambda e: (e[0], e[1] != "begincast"))
    pre = sorted(pull["pre"].get(guid, []), key=lambda e: (e[0], e[1] != "begincast"))
    writer = guid in pull.get("writers", ())
    npred = 0
    if not writer:
        both, npred = predict_failures(pre + ev, sorted(t for t in pull["deaths"].get(guid, []) if 0 <= t <= dur))
        pre = [e for e in both if e[0] < 0]
        ev = within_pull([e for e in both if e[0] >= 0], dur)
        npred = sum(1 for e in pre + ev if e[3] == "predicted")      # as written
    deaths = sorted(t for t in pull["deaths"].get(guid, []) if 0 <= t <= dur)
    resd = sorted(pull["res"].get(guid, []))
    res = []
    for i, d in enumerate(deaths):
        nxt = deaths[i + 1] if i + 1 < len(deaths) else dur + 1
        cands = [t for t in resd if d < t < nxt]
        # the player's own next event, never an inferred failure (a cast the
        # death cut short is not a sign of life)
        cands += [e[0] for e in ev if d < e[0] < nxt and e[3] != "predicted"][:1]
        res.append((min(cands), "resurrect" if cands and min(cands) in resd else "cast")
                   if cands else None)
    sub, hero = talents_db.hero_tree(tal)
    nocast = set(talents_db.nocast(t_spec, tal))
    src = "predicted"
    if t_spec == 1468 and pres_filtered:
        nocast |= set(pres_filtered)
        src = "predicted+file"
    return {"spec": t_spec, "key": trait_data.spec_key(t_spec) or "unknown:%d" % t_spec,
            "sub": sub, "hero": hero, "talents": tal, "dur": dur, "events": ev, "pre": pre,
            "deaths": deaths, "res": res, "nocast": sorted(nocast), "castsrc": src,
            "encounterID": pull["encounterID"], "encName": pull["name"],
            "difficulty": pull["difficulty"], "size": pull["size"],
            "kill": bool(pull["kill"]), "names": pull.get("names", {}),
            "failures": "logged" if writer else "predicted", "npred": npred}


def _tag(i):
    """An event's marker: True = an interrupted empower, "predicted" = an
    inferred failure (judge 3f), else none."""
    return " predicted" if i == "predicted" else (" interrupted" if i else "")


def fixture_text(fid, fx, label):
    L = ["FIXTURE %s" % fid, "format %d" % FORMAT, "set A",
         "source %s" % label,
         "spec %d %s" % (fx["spec"], fx["key"].replace(" ", "_")),
         "hero %d %s" % (fx["sub"], fx["hero"].replace(" ", "_") or "-"),
         "enc %d %d %d" % (fx["encounterID"], fx["difficulty"], fx["size"]),
         "encname %s" % fx["encName"],
         "outcome %s" % ("kill" if fx["kill"] else "wipe"),
         "dur %.3f" % fx["dur"],
         "castsrc %s" % fx["castsrc"],
         "failures %s" % fx.get("failures", "logged"),
         "nocast %s" % (" ".join(str(x) for x in fx["nocast"]) or "-")]
    for node, entry, rank in fx["talents"]:
        L.append("talent %d %d %d" % (node, entry, rank))
    for i, d in enumerate(fx["deaths"]):
        L.append("death %.3f" % d)
        r = fx["res"][i]
        if r:
            L.append("res %.3f %s" % r)
    for sid in sorted({e[2] for e in fx["pre"] + fx["events"]}):
        nm = fx["names"].get(sid)
        if nm:
            L.append("spell %d %s" % (sid, nm))
    for t, typ, sid, intr in fx["pre"] + fx["events"]:
        L.append("ev %.3f %s %d%s" % (t, typ, sid, _tag(intr)))
    L.append("end")
    return "\n".join(L) + "\n"


def features(fx):
    f = {"kill" if fx["kill"] else "wipe"}
    if fx["deaths"]:
        f.add("death")
        if any(fx["res"]):
            f.add("res")
    if any(e[1] == "empowerend" and e[3] for e in fx["events"]):
        f.add("interrupt")
    if fx["pre"]:
        f.add("prepull")
    return f


WANT = ("kill", "death", "res", "wipe", "interrupt", "prepull")


def sample(cands, per_spec):
    """Deterministic pick: one fixture per wanted feature first, then hero-tree variety."""
    chosen = []
    for want in WANT:
        if len(chosen) >= per_spec:
            break
        if any(want in features(c[2]) for c in chosen):
            continue
        for c in cands:
            if c not in chosen and want in features(c[2]):
                chosen.append(c)
                break
    subs = {c[2]["sub"] for c in chosen}
    for c in cands:
        if len(chosen) >= per_spec:
            break
        if c not in chosen and c[2]["sub"] not in subs:
            chosen.append(c)
            subs.add(c[2]["sub"])
    for c in cands:
        if len(chosen) >= per_spec:
            break
        if c not in chosen:
            chosen.append(c)
    return sorted(chosen, key=lambda c: c[0])


REF_LINE = re.compile(r"^\s*(cpm|castLinks|opener|cpmDist) = ")
REF_ID = re.compile(r"(?<![\d.])\d{2,8}(?![\d.])")


def reference_ids(specdata):
    """Spell ids the reference names (cpm, castLinks, opener), for spell names."""
    ids = set()
    if not specdata:
        return ids
    with open(specdata, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            if REF_LINE.match(line):
                ids.update(int(x) for x in REF_ID.findall(line))
    return ids


# ------------------------------------------------------------- set C
# Ruling 7.3's metamorphic list. Each perturbation of one set A fixture
# per spec carries its expected output ("expect" lines), read by
# specsim.py. The control C0 makes every X1 guard hold (the reference's
# difficulty matched, a kill, the spec listed, the current gap rule, a
# bucket of 20) and drops the deaths, so each later fixture moves ONE
# thing away from it. The seams (gapcheck, gapversion, bucketn, refdiff)
# are applied by specsim.lua to the loaded reference, never to a file.
DIFF_KEY = {14: "normal", 15: "heroic", 16: "mythic", 17: "lfr"}
PERTURBATIONS = ("C0-control", "C1-halve-most-cast", "C2-insert-10s", "C3-prepull-proc",
                 "C4-death-res", "C5-swap-hero", "C6-bucket-n9", "C7-mismatch-difficulty",
                 "C8-interrupt-dropped (empowered specs)",
                 # 1.10.3, ruling 9.1 L12 (pulls of 190 s or more for C9 and C10)
                 "C9-death-at-100s", "C10-death-at-181s", "C11-narrow-lead-band",
                 "C12a-one-cast-above", "C12b-that-cast-removed",
                 "C13-zero-length-pull", "C14-one-second-pull-with-death")
MIN_FOR_WINDOW = 190.0      # C9, C10: a death at 181 s must sit inside the pull
ONE_CAST_MIN = 3            # C12: an ability with at least this many casts


def parse_fixture(text):
    """A fixture's text -> (header lines, talents, events) for perturbing."""
    head, tal, ev = [], [], []
    for line in text.splitlines():
        if line.startswith("talent "):
            tal.append(tuple(int(x) for x in line.split()[1:4]))
        elif line.startswith("ev "):
            f = line.split()
            tag = f[4] if len(f) > 4 else ""
            ev.append([float(f[1]), f[2], int(f[3]), "predicted" if tag == "predicted" else tag == "interrupted"])
        elif line.startswith(("death ", "res ")) or line == "end":
            continue
        else:
            head.append(line)
    return head, tal, ev


def _set(head, key, value):
    out = [l for l in head if not l.startswith(key + " ")]
    out.append("%s %s" % (key, value))
    return out


def _text(fid, head, tal, ev, extra=(), deaths=()):
    L = []
    for l in head:
        if l.startswith("FIXTURE "):
            L.append("FIXTURE %s" % fid)
        elif l == "set A":
            L.append("set C")
        else:
            L.append(l)
    L += list(extra)
    L += ["talent %d %d %d" % t for t in tal]
    for d, r in deaths:
        L.append("death %.3f" % d)
        if r is not None:
            L.append("res %.3f resurrect" % r)
    L += ["ev %.3f %s %d%s" % (t, k, s, _tag(i)) for t, k, s, i in
          sorted(ev, key=lambda e: (e[0], e[1] != "begincast"))]
    L.append("end")
    return "\n".join(L) + "\n"


def _dead_spans(ev):
    life = [{"_t": t, "type": k, "abilityGameID": s} for t, k, s, _i in ev if t >= 0]
    return gaps.log_gaps(life, failed="log")["spans"]


def perturb(base_id, text, talents_db):
    """set C from one set A fixture: [(fixture id, text)], each with its expectation."""
    head, tal, ev = parse_fixture(text)
    hd = dict(l.split(" ", 1) for l in head if " " in l)
    spec = int(hd["spec"].split()[0])
    diff = int(hd["enc"].split()[1])
    dur = float(hd["dur"])
    nocast = {int(x) for x in hd.get("nocast", "").split() if x.isdigit()}
    sub = int(hd["hero"].split()[0])
    base = _set(_set(head, "outcome", "kill"), "base", base_id)
    seams = ["gapcheck yes", "gapversion %d" % gaps.GAP_REF_VERSION, "bucketn 20",
             "refdiff %s" % DIFF_KEY.get(diff, "heroic")]
    stem = "C-%d-%s" % (spec, base_id[2:])
    out = []

    def add(name, h, t, e, extra, deaths=(), expect=()):
        out.append(("%s-%s.fix" % (name, stem), _text("%s-%s" % (name, stem), _set(h, "perturb", name),
                                                     t, e, list(extra) + ["expect %s" % x for x in expect], deaths)))

    add("C0", base, tal, ev, seams, expect=["range"])
    # C1: the most-cast ability the client counts, every other cast removed
    cnt = {}
    for t, k, sid, _i in ev:
        if k == "cast" and t >= 0 and sid not in nocast:
            cnt[sid] = cnt.get(sid, 0) + 1
    if cnt:
        top = sorted(cnt.items(), key=lambda kv: (-kv[1], kv[0]))[0][0]
        e1, seen = [], 0
        for x in ev:
            if x[1] == "cast" and x[2] == top and x[0] >= 0:
                seen += 1
                if seen % 2 == 0:
                    continue
            e1.append(x)
        add("C1", base, tal, e1, seams, expect=["below %d" % top, "leads %d" % top])
    # C2: 10 s with no cast, inside the longest gap already counted
    # A gap whose start is shared by another span (a begincast with no end
    # before the next start: the log has no SPELL_CAST_FAILED for it) is
    # counted twice by both counters; insert into a gap counted once.
    spans = _dead_spans(ev)
    starts = [a for a, _g in spans]
    spans = [sp for sp in spans if starts.count(sp[0]) == 1 and sp[1] + 10.0 < gaps.GAP_MAX
             and not any(sp[0] + 1e-6 < x[0] < sp[0] + sp[1] - 1e-6 for x in ev)]   # nothing inside it
    if spans:
        at, g = sorted(spans, key=lambda sp: (-sp[1], sp[0]))[0]
        cut = at + g / 2
        e2 = [[t + 10.0 if t > cut else t, k, s, i] for t, k, s, i in ev]
        h2 = _set(base, "dur", "%.3f" % (dur + 10.0))
        add("C2", h2, tal, e2, seams, expect=["gaprise 10.0"])
    # C3: a pre-pull proc (an id the client sets aside) 2 s before the pull
    if nocast:
        proc = sorted(nocast)[0]
        add("C3", base, tal, ev + [[-2.0, "cast", proc, False]], seams,
            expect=["countsequal C0", "filtered %d" % proc])
    # C4: a death at 40 % of the pull and a res 15 s later
    d = round(dur * 0.4, 3)
    add("C4", base, tal, ev, seams, deaths=[(d, d + 15.0)], expect=["todeath %.3f" % d])
    # C5: the other hero tree's talents in place of this one's
    others = sorted({r["id_sub_tree"] for r in talents_db.rows_for(spec)
                     if r["id_sub_tree"] and r["tree_index"] == 3} - {sub})
    if sub and others:
        new = others[0]
        keep = [t for t in tal if talents_db.by_entry.get(t[1], {}).get("id_sub_tree") != sub]
        nodes = {}
        for r in talents_db.rows_for(spec):
            if r["id_sub_tree"] == new and r["tree_index"] == 3:
                nodes.setdefault(r["id_node"], r)
        swap = keep + [(nid, nodes[nid]["id_trait_node_entry"], 1) for nid in sorted(nodes)]
        nocast5 = sorted(set(talents_db.nocast(spec, swap)) | (nocast - set(talents_db.nocast(spec, tal))))
        h5 = _set(_set(base, "hero", "%d %s" % (new, trait_data.HERO_TREE_NAMES.get(new, str(new)).replace(" ", "_"))),
                  "nocast", " ".join(str(x) for x in nocast5) or "-")
        add("C5", h5, sorted(swap), ev, seams, expect=["bucket %d" % new])
    # C8 (DE1): an interrupted empower whose interrupt Warcraft Logs drops.
    # The client sees the interrupt; the reference side must close the
    # hold without it. Chosen where the next cast event follows within
    # 1.5 s (so closing there loses no idle time), and where leaving the
    # hold open would read differently (so the fixture can tell the rules
    # apart): gaps.py is run both ways on the life without the interrupt.
    es = sorted(ev, key=lambda e: (e[0], e[1] != "begincast"))

    def life_without(drop):
        return [{"_t": t, "type": k, "abilityGameID": s} for t, k, s, _i in ev
                if t >= 0 and not (t == drop[0] and k == "empowerend" and s == drop[2])]
    for i, e in enumerate(es):
        if not (e[1] == "empowerend" and e[0] >= 0 and i + 1 < len(es) and 0 < es[i + 1][0] - e[0] <= 1.5
                and es[i + 1][2] != e[2]
                and any(x[1] == "empowerstart" and x[2] == e[2] and x[0] < e[0] for x in es[:i])):
            continue
        lw = life_without(e)
        closed = gaps.log_gaps(lw, failed="log", unended="close")["deadSeconds"]
        opened = gaps.log_gaps(lw, failed="log", unended="open")["deadSeconds"]
        if abs(opened - closed) < 2.0:
            continue
        e8 = [list(x) for x in ev]
        for x in e8:
            if x[0] == e[0] and x[1] == "empowerend" and x[2] == e[2]:
                x[3] = True
        add("C8", base, tal, e8, seams, expect=["wcldrop %.3f %d" % (e[0], e[2])])
        break
    # C6: the bucket carries 9 logs
    add("C6", base, tal, ev, [x for x in seams if not x.startswith("bucketn")] + ["bucketn 9"],
        expect=["toofew 9"])
    # C7: the reference is from another difficulty
    other = "mythic" if diff != 16 else "heroic"
    add("C7", base, tal, ev, [x for x in seams if not x.startswith("refdiff")] + ["refdiff %s" % other],
        expect=["mismatch %s" % other])
    # ---- 1.10.3, ruling 9.1 L12: six mutations, each with its known answer.
    # C9, C10 (ruling section 3): the counted window is time to the first
    # death. A death at 100 s is under the 180 s rule whatever the pull's
    # length: not compared (lead E6, own figures, no bars, Overview "Not
    # compared on this pull"). At 181 s it is compared. No res, so nothing
    # else moves.
    if dur >= MIN_FOR_WINDOW:
        add("C9", base, tal, ev, seams, deaths=[(100.0, None)], expect=["notcompared death 100.000"])
        add("C10", base, tal, ev, seams, deaths=[(181.0, None)], expect=["compared death 181.000"])
    # C11 (ruling 1.4, condition 4): whichever ability leads the control,
    # its band is made narrower than one cast around a point half a cast
    # from the player's own count (specsim.lua applies it to the loaded
    # reference, from the recorder's count). One press would cross the
    # whole band, so it may not lead.
    add("C11", base, tal, ev, seams + ["seam narrowlead"], expect=["notlead narrowed"])
    # C12 (the same condition, from the other side): an ability is put ONE
    # cast above its band (C12a), then that cast is removed (C12b, the same
    # band). It can lead in neither, so the lead equals the control's in
    # both (unless it was the control's lead: specsim.py says so, INFO).
    # The ability: the second most-cast with 3 or more casts, else the
    # most-cast; none with 3 casts, no C12.
    ranked = [sid for sid, n in sorted(cnt.items(), key=lambda kv: (-kv[1], kv[0])) if n >= ONE_CAST_MIN]
    if ranked:
        x = ranked[1] if len(ranked) > 1 else ranked[0]
        add("C12a", base, tal, ev, seams + ["seam refband %d onecast 0" % x], expect=["leadsame C0 %d" % x])
        last = max(i for i, e in enumerate(ev) if e[1] == "cast" and e[2] == x and e[0] >= 0)
        add("C12b", base, tal, ev[:last] + ev[last + 1:], seams + ["seam refband %d onecast 1" % x],
            expect=["leadsame C0 %d" % x])
    # C13, C14 (ruling section 4, fix 2): an encounter that ends within 2 s
    # with no death is not a pull; a short pull WITH a death always counts.
    # specsim.lua replays the extra encounter (length, death time or "-")
    # before this one, on the same boss.
    add("C13", base, tal, ev, seams + ["histpull 0.000 -"], expect=["drawnsame C0"])
    add("C14", base, tal, ev, seams + ["histpull 1.000 0.500"], expect=["pullcounts 1 1"])
    return out


def build(logs, out, trait_path, sv, per_spec, include_dungeons=False, quiet=False, specdata=None):
    talents_db = Talents(trait_path)
    ref_ids = reference_ids(specdata)
    all_names = {}
    pres, items = sv_filtered(sv) if sv else ([], [])
    cands, seen_specs, excluded = {}, {}, []
    for path in sorted(logs):
        label = log_label(path)
        for pi, pull in enumerate(read_pulls(path), 1):
            for sid, nm in pull.get("names", {}).items():
                all_names.setdefault(sid, nm)
            raid = pull["difficulty"] in RAID_DIFFICULTIES or pull["size"] >= RAID_SIZE
            if pull["t1"] is None:
                excluded.append("%s pull %d: no ENCOUNTER_END" % (label, pi))
                continue
            if not raid and not include_dungeons:
                excluded.append("%s pull %d: %s, difficulty %d (not a raid boss)" % (
                    label, pi, pull["name"], pull["difficulty"]))
                for g, info in pull["ci"].items():
                    seen_specs.setdefault(info[1], {"raid": 0, "other": 0})["other"] += 1
                continue
            guids = sorted(pull["ci"])
            per = {}
            for g in guids:
                fx = player_fixture(pull, g, talents_db, pres)
                seen_specs.setdefault(fx["spec"], {"raid": 0, "other": 0})["raid"] += 1
                if not fx["events"]:
                    continue
                per[fx["spec"]] = per.get(fx["spec"], 0) + 1
                fid = "A-%s-p%02d-%d-%d" % (label, pi, fx["spec"], per[fx["spec"]])
                cands.setdefault(fx["spec"], []).append((fid, label, fx))
    os.makedirs(os.path.join(out, "A"), exist_ok=True)
    os.makedirs(os.path.join(out, "trees"), exist_ok=True)
    os.makedirs(os.path.join(out, "C"), exist_ok=True)
    for d in ("A", "C", "trees"):
        for f in os.listdir(os.path.join(out, d)):
            os.remove(os.path.join(out, d, f))
    for f in ("names.txt", "items.txt"):
        if os.path.exists(os.path.join(out, f)):
            os.remove(os.path.join(out, f))
    written, report = {}, []
    set_c = []
    unended = {"logged": 0, "predicted": 0}
    npred = 0
    for spec in sorted(trait_data.SPEC_ID_NAMES):
        key = trait_data.spec_key(spec)
        cs = sorted(cands.get(spec, []), key=lambda c: c[0])
        if not cs:
            report.append("not simulated  %-28s (%d)  no boss-pull fixture in these logs%s" % (
                key, spec, "" if spec not in seen_specs else
                " (seen %d times outside raid boss pulls)" % seen_specs[spec]["other"]))
            continue
        pick = sample(cs, per_spec)
        for fid, label, fx in pick:
            written["A/%s.fix" % fid] = fixture_text(fid, fx, label)
            unended[fx["failures"]] += unended_starts(fx["pre"] + fx["events"])
            npred += fx["npred"]
        # set C's base: the spec's longest kept pull (most to perturb)
        bid, blabel, bfx = sorted(pick, key=lambda c: (-c[2]["dur"], c[0]))[0]
        for name, text in perturb(bid, written["A/%s.fix" % bid], talents_db):
            written["C/%s" % name] = text
            set_c.append(name)
        written["trees/%d.tree" % spec] = talents_db.tree_text(spec)
        feats = set()
        for _f, _l, fx in pick:
            feats |= features(fx)
        report.append("simulated      %-28s (%d)  boss-pull fixtures %d, kept %d  [%s]  castability %s" % (
            key, spec, len(cs), len(pick), " ".join(w for w in WANT if w in feats),
            pick[0][2]["castsrc"]))
    written["items.txt"] = ("# item-use spell ids the owner's client recorded (itemID, a file); "
                            "the harness's bag stub answers with these\n"
                            + "".join("item %d\n" % i for i in items))
    if ref_ids:
        written["names.txt"] = "# spell names from the combat logs (game data) for ids the reference names\n" + "".join(
            "spell %d %s\n" % (sid, all_names[sid]) for sid in sorted(ref_ids) if sid in all_names)
    for rel in sorted(written):
        with open(os.path.join(out, rel), "w", encoding="utf-8", newline="\n") as fh:
            fh.write(written[rel])
    sims = sum(1 for r in report if r.startswith("simulated"))
    nfx = sum(1 for k in written if k.startswith("A/"))
    head = ["# make_spec_fixtures.py manifest (format %d), generated; do not edit" % FORMAT,
            "# trait_data %s; logs: %s" % (talents_db.build, " ".join(log_label(p) for p in sorted(logs))),
            "# per spec: at most %d fixtures, chosen for %s, then hero-tree variety" % (per_spec, ", ".join(WANT)),
            "# castability: predicted = trait_data from the fixture's own talents; file = the owner's p.filtered (%d ids)" % len(pres),
            "coverage %d of %d specs, %d fixtures (set A); set C: %d perturbations of one fixture per spec (%s)" % (
                sims, len(trait_data.SPEC_ID_NAMES), nfx, len(set_c), ", ".join(PERTURBATIONS)),
            "unended cast starts: %d in the log writer's fixtures (as logged), %d in other players' "
            "(%d failure%s predicted)" % (unended["logged"], unended["predicted"], npred, "" if npred == 1 else "s")]
    body = head + report + ["excluded %s" % e for e in excluded]
    body += ["sha256 %s %s" % (hashlib.sha256(written[k].encode()).hexdigest()[:16], k) for k in sorted(written)]
    with open(os.path.join(out, "MANIFEST.txt"), "w", encoding="utf-8", newline="\n") as fh:
        fh.write("\n".join(body) + "\n")
    if not quiet:
        print("\n".join(head[1:] + report + ["excluded %s" % e for e in excluded]))
    return sims, nfx


# =================================================================== set B
# 1.10.4, RULING 14.17: SET B, TOP PLAYERS' OWN LOGS AGAINST A REFERENCE
# WITHOUT THEM. Built IN MEMORY from a --fresh build cache (each cached cast
# log's `life` rows, blueprint_fetch.encode_life): never written into
# spec_fixtures/ or the package. Only these fields of the cache are read:
# a log row's cpm, dur, hero, gapDied and life, and its bucket's cpm lists,
# castSamples, durs, heroAcc and heroSubTrees. No name, realm, report code
# or GUID is read, so none can be written (test_anonymisation.py and
# test_calibration.py check every byte).
SET_B_MIN_SECONDS = 180.0


def _row_sha(row):
    import json
    return hashlib.sha256(json.dumps(row, sort_keys=True, default=str).encode()).hexdigest()


def bucket_lists_match(acc, rows):
    """The check before a bucket is trusted: its cpm lists are exactly the
    union of its rows' cpm, and castSamples is its row count."""
    if not isinstance(acc, dict) or (acc.get("castSamples") or 0) != len(rows):
        return False
    want = {}
    for r in rows:
        for aid, v in (r.get("cpm") or {}).items():
            want.setdefault(str(aid), []).append(v)
    have = {str(k): sorted(v) for k, v in (acc.get("cpm") or {}).items()}
    return have == {k: sorted(v) for k, v in want.items()}


def leave_one_out(rows, hold):
    """The bucket without rows[hold], through the generator's own code
    (blueprint_fetch.cpm_medians, cpm_dist): cpm, cpmDist, castSamples and
    runSeconds. Everything else stays the shipped reference's."""
    import blueprint_fetch as bf
    others = [r for i, r in enumerate(rows) if i != hold]
    lists = {}
    for r in others:
        for aid, v in (r.get("cpm") or {}).items():
            lists.setdefault(str(aid), []).append(v)
    med = bf.cpm_medians(lists, len(others))
    durs = sorted(r["dur"] for r in others if r.get("dur") and r["dur"] > 1)
    return {"cpm": med, "cpmDist": bf.cpm_dist(lists, med), "castSamples": len(others),
            "runSeconds": int(durs[len(durs) // 2]) if durs else None}


def _loo_lines(tag, loo):
    out = ["loo %s cs %d run %s" % (tag, loo["castSamples"], loo["runSeconds"] if loo["runSeconds"] is not None else "nil")]
    for aid in sorted(loo["cpm"], key=int):
        out.append("loocpm %s %s %r" % (tag, aid, loo["cpm"][aid]))
    for aid in sorted(loo["cpmDist"], key=int):
        out.append("loodist %s %s %s" % (tag, aid, " ".join(repr(x) for x in loo["cpmDist"][aid])))
    return out


def set_b(bundle, per_pair=None):
    """(fixtures, counts). Each fixture: {"id", "spec", "key", "eid", "nn",
    "text", "gen": {id: casts the generator counts}, "dur"}. counts:
    logs, died, short, unreadable, skipped buckets and their logs.
    per_pair: at most this many logs per (spec, encounter), in nn order."""
    import blueprint_fetch as bf
    by_name = {"%s:%s" % v: k for k, v in trait_data.SPEC_ID_NAMES.items()}
    fixtures = []
    counts = {"logs": 0, "died": 0, "short": 0, "unreadable": 0, "buckets_skipped": 0, "skipped_logs": 0,
              "buckets": 0, "no_spec": 0}
    b = bundle.get("bundle", bundle) if isinstance(bundle, dict) else {}
    for k in sorted(b, key=str):
        if not str(k).startswith("__acc_"):
            continue
        eid = str(k)[6:]
        for key in sorted(b[k] or {}):
            st = b[k][key]
            if not isinstance(st, dict):
                continue
            rows = [r for r in (st.get("parses") or []) if isinstance(r, dict)]
            if not rows:
                continue
            spec = by_name.get(key)
            if spec is None:
                counts["no_spec"] += len(rows)
                continue
            order = sorted(range(len(rows)), key=lambda i: _row_sha(rows[i]))
            nn_of = {i: n + 1 for n, i in enumerate(order)}
            # the buckets: the spec's own, and each hero accumulator
            trusted = {}
            counts["buckets"] += 1
            trusted[None] = bucket_lists_match(st, rows)
            if not trusted[None]:
                counts["buckets_skipped"] += 1
            subs = {str(i): v for i, v in (st.get("heroSubTrees") or {}).items()}
            hero_rows = {}
            for i, r in enumerate(rows):
                if r.get("hero") is not None:
                    hero_rows.setdefault(str(r["hero"]), []).append(i)
            for h, idx in sorted(hero_rows.items()):
                acc = (st.get("heroAcc") or {}).get(h)
                if acc is None:
                    continue
                counts["buckets"] += 1
                trusted[h] = bucket_lists_match(acc, [rows[i] for i in idx])
                if not trusted[h]:
                    counts["buckets_skipped"] += 1
            kept = 0
            for i in order:
                if per_pair is not None and kept >= per_pair:
                    break
                r = rows[i]
                counts["logs"] += 1
                try:
                    ev = bf.decode_life(r.get("life"), 0)
                except Exception:                                  # noqa: BLE001
                    ev = []
                dur = r.get("dur") or 0
                if not ev:
                    counts["unreadable"] += 1
                    continue
                if r.get("gapDied"):
                    counts["died"] += 1
                    continue
                if dur < SET_B_MIN_SECONDS:
                    counts["short"] += 1
                    continue
                h = str(r["hero"]) if r.get("hero") is not None else None
                use_h = h if (h is not None and h in trusted) else None
                if not trusted[None] or (use_h is not None and not trusted[use_h]):
                    counts["skipped_logs"] += 1
                    continue
                kept += 1
                nn = nn_of[i]
                fid = "B-%d-%s-%02d" % (spec, eid, nn)
                # the player's hero tree, as the client reports it: the
                # bucket's own subTree, or the one tree the whole field runs
                sub = subs.get(h) if h is not None else None
                pop = [t for t, n in (st.get("heroPopulation") or {}).items() if n]
                if not sub and len(pop) == 1:
                    sub = pop[0]
                if not sub:
                    counts["hero_unknown"] = counts.get("hero_unknown", 0) + 1
                head = ["FIXTURE %s" % fid, "set B", "spec %d %s" % (spec, key.replace(" ", "_")),
                        "hero %d %s" % (int(sub) if sub else 0, trait_data.HERO_TREE_NAMES.get(int(sub), "-").replace(" ", "_")
                                        if sub else "-"),
                        "enc %s 0 20" % eid, "outcome kill", "dur %.3f" % dur,
                        "castsrc castability from the log"]
                # ruling 14.17: every id the log itself casts is castable, and
                # nothing else (a talent the player did not take, a trinket not
                # worn): the client's IsPlayerSpell would say no to those
                castable = sorted({e["abilityGameID"] for e in ev if e.get("abilityGameID") and e["type"] in
                                   ("cast", "begincast", "empowerstart")})
                head.append("castable " + " ".join(str(x) for x in castable))
                head += _loo_lines("spec", leave_one_out(rows, i))
                if use_h is not None and sub:
                    hidx = hero_rows[use_h]
                    head += _loo_lines("bucket%d" % int(sub), leave_one_out([rows[j] for j in hidx], hidx.index(i)))
                gen = {}
                for aid, v in sorted((r.get("cpm") or {}).items(), key=lambda kv: int(kv[0])):
                    gen[int(aid)] = int(round(v * dur / 60.0))
                    head.append("gen %s %d" % (aid, gen[int(aid)]))
                body = []
                # failures: a cast log holds none for this player, so they are
                # inferred exactly as the reference infers them (gaps.infer_failed),
                # each marked "predicted", as set A does for players who did not
                # write the log (judge 3f)
                both, _np = predict_failures([(e["timestamp"] / 1000.0, e["type"], e["abilityGameID"] or 0, "")
                                              for e in ev])
                # an empower with no logged end ends as the game ends it
                # (gaps.close_unended, the reference's rule), marked "predicted"
                both, _ne = predict_empower_ends(both)
                # in time order, as specsim.lua and calib.lua replay them; a cast
                # Warcraft Logs marks "fake" is replayed like any other: the
                # owner's own combat logs hold SPELL_CAST_SUCCESS for many of
                # them (Twin Flame 1265991, Reclamation 415388), and set A maps
                # every logged success to the client the same way
                for t, typ, sid, tag in both:
                    if tag == "predicted" and t > dur:
                        t = dur                       # a failure inferred past the end ends with the pull
                    body.append("ev %.3f %s %d%s" % (t, typ, sid, " predicted" if tag == "predicted" else ""))
                fixtures.append({"id": fid, "spec": spec, "key": key, "eid": eid, "nn": nn, "dur": dur,
                                 "gen": gen, "text": "\n".join(head + body) + "\n"})
    return fixtures, counts


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--logs", required=True, action="append", help="combat log path or glob (repeatable)")
    ap.add_argument("--out", required=True)
    ap.add_argument("--trait-data", default=os.path.join(HERE, "trait_data.inc"))
    ap.add_argument("--sv", help="character SavedVariables Hindsight.lua (Preservation's p.filtered)")
    ap.add_argument("--per-spec", type=int, default=3)
    ap.add_argument("--specdata", help="the addon's SpecData.lua: write names for the reference's spell ids")
    ap.add_argument("--include-dungeons", action="store_true",
                    help="also dungeon and other non-raid boss pulls (not compared by the client as boss pulls)")
    a = ap.parse_args(argv)
    logs = []
    for g in a.logs:
        logs += glob.glob(g) or [g]
    logs = sorted(set(logs))
    for p in logs:
        if not os.path.isfile(p):
            raise SystemExit("no such log: %s" % p)
    build(logs, a.out, a.trait_data, a.sv, a.per_spec, a.include_dungeons, specdata=a.specdata)
    return 0


if __name__ == "__main__":
    sys.exit(main())
