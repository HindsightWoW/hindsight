#!/usr/bin/env python3
"""WHAT MATTERS FOR EACH SPEC: a research pass over the November build cache.

    py spec_research.py [--cache FILE] [--out DIR] [--selftest]

Reads the November build cache only (no network, no Warcraft Logs) and the
addon's own spell lists (read as text; nothing in the addon changes). Writes
one file per spec, <out>/<class>-<spec>.md, and <out>/README.md. The default
<out> is docs/coach/specs.

Only the raid bosses are read: a key's run is one long fight with trash, so
its times say nothing about a boss. Every figure comes from the top players'
cast logs the cache keeps (about 20 a spec and boss): who pressed what, and
when, counted from the pull.

  * Cooldown, measured: the 10th percentile of the gaps a top player leaves
    between two presses of the same spell (cooldown_timing.py's rule). A
    spell with charges shows its charge gap, not its cooldown.
  * On a timer or on demand: uses a kill against the uses the measured
    cooldown allows (pressed at most every cooldown, the first at the pull).
    3 in 4 or more is "on a timer", under half "on demand". "Tight windows":
    for half or more of its uses, 8 in 10 top players press that use inside
    30 s (cooldown_timing.window).
  * Stacking: of A's presses, how many have a press of B within 5 s, set
    against what chance alone would give (B's presses spread evenly).
  * Spreading: two defensives or raid cooldowns top players almost never
    press within 5 s of each other: chance alone would put them together 5
    times or more over all the logs, and top players do it half of that or
    less. Every pair is printed with both figures: "kept apart", "stacked"
    (twice chance or more) or "as chance".
  * Big hits: times in a boss fight where most top players of a group (more
    than half of those still in the fight) press a defensive within 3 s.
    Only defensives with a cooldown of 25 s or more count (a healing
    cooldown 45 s), none pressed on a timer (those follow their own
    clock), and nothing in the first 10 s.

Kinds come from the addon's lists (MM_Core.lua's class, racial and group
defensives; Coach.lua's tank mitigation; Rotation.lua's situational spells)
or are measured (a cooldown of 45 s or more on no list). Game knowledge is
kept apart, in KNOWLEDGE, and printed only under "Needs checking by a player
of this spec".
"""
import argparse
import json
import math
import re
import statistics
import sys
from collections import Counter, defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
ADDON = ROOT / "addon" / "Hindsight"
CACHE = Path.home() / ".blueprint_cache" / "build_25_1_25c277f785.json"   # the November build
OUT = ROOT / "docs" / "coach" / "specs"

sys.path.insert(0, str(HERE))
import cooldown_timing as ct   # noqa: E402  (decode_life, presses, window, spell_names)

STACK_S = 5.0        # "pressed together": within 5 s
STACK_MIN = 0.40     # a pair shown when 4 in 10 of A's presses have B close
STACK_PRESSES = 20   # and A has this many presses
SPREAD_EXPECT = 5    # "almost never": chance alone would put them together 5 times or more
SPREAD_SHARE = 0.5   # and top players do it half of that or less ("kept apart")
STACKED = 2.0        # twice what chance gives or more: "stacked"
HIT_HALF = 3.0       # big hits: a press within 3 s of the moment
HIT_SHARE = 0.5      # more than half of the group still in the fight
HIT_ALIVE = 10       # and at least this many still in it
HIT_FROM = 10.0      # presses in the first 10 s are the opener, not a hit
LONG_CD = 45         # a cooldown this long or longer is a cooldown, not a rotation spell
ROT_CD = 15          # shorter than this: a rotation spell (no cooldown to speak of)
DEF_CD = 25          # a defensive from the addon's lists counts for big hits from this (charges and talents shorten them)
TIMER = 0.75
DEMAND = 0.5
TIGHT_S = 30
SHOW_SHARE = 0.3     # spells pressed in fewer logs than this aren't listed

CLASS_TOKEN = {"Death Knight": "DEATHKNIGHT", "Demon Hunter": "DEMONHUNTER", "Druid": "DRUID",
               "Evoker": "EVOKER", "Hunter": "HUNTER", "Mage": "MAGE", "Monk": "MONK",
               "Paladin": "PALADIN", "Priest": "PRIEST", "Rogue": "ROGUE", "Shaman": "SHAMAN",
               "Warlock": "WARLOCK", "Warrior": "WARRIOR"}


# ---------------------------------------------------------------- the addon's lists
def _block(src, name):
    m = re.search(r"local %s = \{(.*?)\n\}" % name, src, re.S)
    return re.sub(r"--[^\n]*", "", m.group(1)) if m else ""


def addon_lists(addon=ADDON):
    """The addon's spell lists, read as text: class defensives (by class
    token), racials, group tools (id -> "raid" | "ally"), tank mitigation
    (spec key -> buttons, cooldowns, notPressed) and situational spells
    (id -> interrupt | taunt | movement)."""
    mm = (addon / "MM_Core.lua").read_text(encoding="utf-8", errors="replace")
    co = (addon / "Coach.lua").read_text(encoding="utf-8", errors="replace")
    ro = (addon / "Rotation.lua").read_text(encoding="utf-8", errors="replace")
    cls = {}
    for tok, ids in re.findall(r"(\w+)\s*=\s*\{([\d,\s]+)\}", _block(mm, "CLASS_DEFENSIVES")):
        cls[tok] = [int(x) for x in re.findall(r"\d+", ids)]
    racial = [int(x) for x in re.findall(r"\b(\d{4,7})\b", _block(mm, "RACIAL_DEFENSIVES"))]
    group = {int(a): b for a, b in re.findall(r"\[(\d+)\]\s*=\s*\"(\w+)\"", _block(mm, "EXTERNAL_DEFENSIVES"))}
    tank = {}
    tm = _block(co, "TANK_MITIGATION")
    for m in re.finditer(r"\[\"([^\"]+)\"\]\s*=\s*\{", tm):
        depth, i = 1, m.end()
        while depth and i < len(tm):
            depth += {"{": 1, "}": -1}.get(tm[i], 0)
            i += 1
        key, body = m.group(1), tm[m.end():i - 1]
        entry = {}
        for part in ("buttons", "cooldowns", "notPressed"):
            m = re.search(part + r"\s*=\s*\{([^}]*)\}", body)
            entry[part] = [int(x) for x in re.findall(r"\d+", m.group(1))] if m else []
        tank[key] = entry
    m = re.search(r"NS\.SITUATIONAL = \{(.*?)\n\}", ro, re.S)
    situ = {int(a): b for a, b in re.findall(r"\[(\d+)\]\s*=\s*\"(\w+)\"", m.group(1))} if m else {}
    return {"class": cls, "racial": racial, "group": group, "tank": tank, "situ": situ}


# Taunts and movement the addon's SITUATIONAL list doesn't have. GAME
# KNOWLEDGE, not from the cache: each spec file that has one lists it
# under "Needs checking by a player of this spec".
EXTRA_UTILITY = {6795: "taunt", 355: "taunt", 62124: "taunt", 56222: "taunt", 185245: "taunt",
                 49576: "movement", 48265: "movement"}
SHARED_CLASSES = 3   # pressed by top players of this many classes: an item, a potion or a racial


def shared_ids(per_spec):
    """spell id -> classes, for ids pressed in 2 in 10 logs or more by
    specs of SHARED_CLASSES classes or more: trinkets, potions, raid items"""
    by = defaultdict(set)
    for spec, st in per_spec.items():
        for sid, x in st.items():
            if x["share"] >= 0.2:
                by[sid].add(spec.split(":")[0])
    return {sid: len(c) for sid, c in by.items() if len(c) >= SHARED_CLASSES}


# ---------------------------------------------------------------- names
def names():
    """spell names: the game's (fixtures' names.txt and specsim records,
    both from combat logs), then the 12.1 trait data, then
    cooldown_timing's baseline names"""
    out = dict(ct.spell_names())
    for path in sorted((HERE / "records").glob("specsim_rows-*.txt")):
        for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
            m = re.match(r"\S+\s+(\d+)\s+(.+)$", line)
            if m:
                out[int(m.group(1))] = m.group(2).strip()
    nt = HERE / "spec_fixtures" / "names.txt"
    if nt.exists():
        for line in nt.read_text(encoding="utf-8", errors="replace").splitlines():
            m = re.match(r"spell\s+(\d+)\s+(.+)$", line)
            if m:
                out[int(m.group(1))] = m.group(2).strip()
    return out


# ---------------------------------------------------------------- the cache
def raid_bosses(d):
    return [k for k in d if not k.startswith("__") and isinstance(d[k], dict) and d[k].get("__kind") == "raid"]


def spec_logs(d, spec):
    """every raid log of one spec: {boss, dur, presses, phases}"""
    out = []
    for b in raid_bosses(d):
        acc = d.get("__acc_" + b, {}).get(spec)
        if not isinstance(acc, dict):
            continue
        parses = acc.get("parses") or []
        phase_at = acc.get("phaseAt") or {}
        aligned = all(len(v) == len(parses) for v in phase_at.values()) and len(phase_at) > 1
        for i, p in enumerate(parses):
            ev = ct.decode_life(p.get("life"))
            if not ev:
                continue
            ph = None
            if aligned:
                ph = sorted((float(v[i]), int(k)) for k, v in phase_at.items() if v[i] is not None and float(v[i]) <= p["dur"])
            out.append({"boss": b, "dur": float(p.get("dur") or 0), "presses": ct.presses(ev), "phases": ph,
                        "diff": acc.get("difficulty")})
    return out


# ---------------------------------------------------------------- per spell
def pct(xs, q):
    xs = sorted(xs)
    if not xs:
        return None
    i = (len(xs) - 1) * q
    lo, hi = math.floor(i), math.ceil(i)
    return xs[lo] + (xs[hi] - xs[lo]) * (i - lo)


def spell_stats(logs):
    """spell id -> share of logs, median uses and per minute, measured
    cooldown, the uses it allows, and tight windows"""
    ids = set()
    for lg in logs:
        ids.update(lg["presses"])
    out = {}
    n = len(logs)
    by_boss = defaultdict(list)
    for lg in logs:
        by_boss[lg["boss"]].append(lg)
    for sid in ids:
        uses = [len(lg["presses"].get(sid, ())) for lg in logs]
        pressed = sum(1 for u in uses if u)
        cpm = [u * 60.0 / lg["dur"] for u, lg in zip(uses, logs) if lg["dur"] > 0]
        gaps = []
        for lg in logs:
            ts = lg["presses"].get(sid, [])
            gaps.extend(b - a for a, b in zip(ts, ts[1:]) if b - a >= 1.0)
        cd = pct(gaps, 0.10) if len(gaps) >= 5 else None
        ratio = None
        if cd and cd >= ROT_CD:
            r = [len(lg["presses"].get(sid, ())) / (math.floor(lg["dur"] / cd) + 1) for lg in logs
                 if lg["presses"].get(sid)]
            ratio = statistics.median(r) if r else None
        tight = None
        med = statistics.median(uses)
        if (cd is None or cd >= LONG_CD) and pressed >= n / 2 and 0 < med <= 6:
            found = usable = 0
            for blogs in by_boss.values():
                tl = [(lg["dur"], lg["presses"].get(sid, [])) for lg in blogs]
                for k in range(1, int(med) + 1):
                    w = ct.window(tl, k)
                    if w:
                        found += 1
                        usable += (w[1] - w[0]) <= TIGHT_S
            tight = (usable, found)
        out[sid] = {"share": pressed / n if n else 0, "uses": med, "cpm": statistics.median(cpm) if cpm else 0,
                    "cd": cd, "mingap": min(gaps) if gaps else None, "ratio": ratio, "tight": tight,
                    "presses": sum(uses), "gaps": len(gaps)}
    return out


def mode_of(st):
    cd = st["cd"]
    if cd is None:
        return "once a pull" if st["uses"] <= 1.5 else "no gap measured"
    if cd < ROT_CD:
        return "rotation"
    r = st["ratio"] or 0
    if r >= TIMER:
        m = "on a timer"
    elif r < DEMAND:
        m = "on demand"
    else:
        m = "partly on a timer"
    t = st["tight"]
    if t and t[1] and t[0] / t[1] >= 0.5:
        m += ", tight windows"
    return m


def kind_of(sid, spec, role, st, L, nm, triggered, sampler, shared=None):
    """(kind, source)"""
    cls_tok = CLASS_TOKEN.get(spec.split(":")[0])
    tank = L["tank"].get(spec) or {}
    if sid in tank.get("notPressed", []):
        return None, None
    if sid in triggered:
        return "fires with another press", "cache: castLinks"
    if sid in L["situ"]:
        return "utility (%s)" % L["situ"][sid], "addon: Rotation.lua SITUATIONAL"
    if sid in EXTRA_UTILITY:
        return "utility (%s)" % EXTRA_UTILITY[sid], "game knowledge (needs checking)"
    if sid in tank.get("buttons", []) or sid in sampler:
        return "mitigation button", "addon: Coach.lua TANK_MITIGATION / sampler"
    if sid in L["group"]:
        return ("raid cooldown" if L["group"][sid] == "raid" else "external (one ally)"), "addon: MM_Core.lua EXTERNAL_DEFENSIVES"
    if sid in L["class"].get(cls_tok, []) or sid in tank.get("cooldowns", []):
        return "personal defensive", "addon: MM_Core.lua CLASS_DEFENSIVES" + (" / TANK_MITIGATION" if sid in tank.get("cooldowns", []) else "")
    if sid in L["racial"]:
        return "racial", "addon: MM_Core.lua RACIAL_DEFENSIVES"
    name = nm.get(sid, "")
    if re.search(r"Potion|Healthstone|Phial|Flask", name):
        return "consumable", "name"
    if shared and sid in shared:
        return "item (trinket or shared)", "cache: pressed by %d classes" % shared[sid]
    cd = st["cd"]
    if cd is not None and cd >= LONG_CD or (cd is None and st["uses"] <= 3 and st["share"] >= 0.5):
        if role == "healer":
            return "healing cooldown", "measured"
        if role == "tank":
            return "long cooldown", "measured"
        return "burst cooldown", "measured"
    if st["cpm"] >= 0.5 and st["share"] >= 0.6:
        return "core rotation", "measured"
    return "other", "measured"


# ---------------------------------------------------------------- stacking and spreading
def close_pairs(logs, a, b, s=STACK_S):
    """A's presses, how many have B within s, the |dt| of each, and the
    chance figure: B's presses spread evenly over the pull"""
    presses = hits = 0
    dts, chance = [], []
    nlogs = 0
    for lg in logs:
        ta, tb = lg["presses"].get(a), lg["presses"].get(b)
        if not ta or not tb:
            continue
        nlogs += 1
        for t in ta:
            presses += 1
            best = min(abs(u - t) for u in tb)
            if best <= s:
                hits += 1
                dts.append(best)
        chance.extend([min(1.0, len(tb) * 2 * s / max(lg["dur"], 1.0))] * len(ta))
    return {"presses": presses, "hits": hits, "rate": hits / presses if presses else 0,
            "chance": statistics.mean(chance) if chance else 0, "logs": nlogs,
            "dt": statistics.median(dts) if dts else None}


def stacking(logs, cands):
    out = []
    ids = sorted(cands)
    for i, a in enumerate(ids):
        for b in ids[i + 1:]:
            ab, ba = close_pairs(logs, a, b), close_pairs(logs, b, a)
            best = ab if ab["rate"] >= ba["rate"] else ba
            if best["presses"] >= STACK_PRESSES and best["rate"] >= STACK_MIN and best["rate"] > best["chance"] * 1.5:
                first, second = (a, b) if best is ab else (b, a)
                out.append((first, second, best, ba if best is ab else ab))
    out.sort(key=lambda x: -x[2]["rate"])
    return out


def defensive_pairs(logs, cands):
    """every pair of defensives with enough presses: (a, b, figures, label)"""
    out = []
    ids = sorted(cands)
    for i, a in enumerate(ids):
        for b in ids[i + 1:]:
            ab = close_pairs(logs, a, b)
            expect = ab["chance"] * ab["presses"]
            if ab["logs"] < 10 or expect < SPREAD_EXPECT:
                continue
            ab["expect"] = expect
            label = "kept apart" if ab["hits"] <= SPREAD_SHARE * expect else (
                "stacked" if ab["hits"] >= STACKED * expect else "as chance")
            out.append((a, b, ab, label))
    out.sort(key=lambda x: x[2]["hits"] / x[2]["expect"])
    return out


def spreading(logs, cands):
    out = []
    ids = sorted(cands)
    for i, a in enumerate(ids):
        for b in ids[i + 1:]:
            ab = close_pairs(logs, a, b)
            expect = ab["chance"] * ab["presses"]
            if ab["logs"] >= 10 and expect >= SPREAD_EXPECT and ab["hits"] <= SPREAD_SHARE * expect:
                ab["expect"] = expect
                out.append((a, b, ab))
    out.sort(key=lambda x: (x[2]["hits"] - x[2]["expect"]))
    return out


# ---------------------------------------------------------------- big hits
def clusters(logs, ids, share=HIT_SHARE, alive_min=HIT_ALIVE, half=HIT_HALF, phase=None):
    """moments where more than `share` of the logs still in the fight press
    one of `ids` within `half` s: [(t, share, alive, Counter of spells)].
    phase: count from that phase's start (logs without it are left out)"""
    rows = []
    for lg in logs:
        start, end = 0.0, lg["dur"]
        if phase is not None:
            ph = lg.get("phases")
            if not ph:
                continue
            starts = dict((k, t) for t, k in ph)
            if phase not in starts:
                continue
            start = starts[phase]
            later = [t for t, k in ph if t > start]
            end = min(later) if later else lg["dur"]
        ts = sorted((t - start, sid) for sid in ids for t in lg["presses"].get(sid, ())
                    if start <= t <= end and t >= HIT_FROM)
        rows.append((end - start, ts))
    if len(rows) < alive_min:
        return []
    top = max((e for e, _ in rows), default=0)
    scan = []
    c = 0.0
    while c <= top:
        alive = [r for r in rows if r[0] >= c + half]
        if len(alive) >= alive_min:
            hit = [r for r in alive if any(abs(t - c) <= half for t, _ in r[1])]
            scan.append((c, len(hit) / len(alive), len(alive)))
        c += 0.5
    peaks = []
    for i, (c, s, a) in enumerate(scan):
        if s <= share:
            continue
        lo = scan[i - 1][1] if i else 0
        hi = scan[i + 1][1] if i + 1 < len(scan) else 0
        if s >= lo and s >= hi:
            if peaks and c - peaks[-1][0] < 2 * half + 4:
                if s > peaks[-1][1]:
                    peaks[-1] = (c, s, a)
                continue
            peaks.append((c, s, a))
    out = []
    for c, s, a in peaks:
        cnt = Counter()
        for e, ts in rows:
            if e < c + half:
                continue
            seen = set(sid for t, sid in ts if abs(t - c) <= half)
            cnt.update(seen)
        out.append((c, s, a, cnt))
    return out


# ---------------------------------------------------------------- the data run
EVENT_BYTES = 150      # one Warcraft Logs event as JSON, about


def data_run(spec, role, logs, kinds):
    """what a data run would fetch for this spec, and its size: (rows, total MB)"""
    n = len(logs)
    cd_ids = [sid for sid, (k, _s) in kinds.items() if k and (k.endswith("cooldown") or k in (
        "personal defensive", "raid cooldown", "external (one ally)", "mitigation button", "racial"))]
    aura_ev = statistics.mean(sum(len(lg["presses"].get(s, ())) for s in cd_ids) * 2 for lg in logs) if logs else 0
    rows = []
    rows.append(("Buffs: the effect of each cooldown, defensive and mitigation button (%d spells): when it starts and ends, so durations and uptime are measured, not guessed" % len(cd_ids),
                 n, aura_ev * EVENT_BYTES))
    rows.append(("Deaths: each top player's own death times (the cache keeps only a count)", n, 2 * EVENT_BYTES))
    hits_s = 4.0 if role == "tank" else 1.5
    dur = statistics.mean(lg["dur"] for lg in logs) if logs else 0
    rows.append(("Damage taken by the player, hits only (assumed %.1f a second): which hits a defensive answered" % hits_s,
                 n, hits_s * dur * EVENT_BYTES))
    if role == "damage":
        rows.append(("Damage done by target (one table a log): the right target", n, 40 * EVENT_BYTES))
    if role == "healer":
        rows.append(("Healing done by spell, with overhealing (one table a log): whether a cooldown landed on damage", n, 40 * EVENT_BYTES))
    total = sum(r[1] * r[2] for r in rows) / 1e6
    return rows, total


# ---------------------------------------------------------------- game knowledge (needs checking)
# Written from general game knowledge, NOT from the cache. Printed only under
# "Needs checking by a player of this spec". Midnight (12.x) may have
# changed any of it.
KNOWLEDGE = {
    "Death Knight:Blood": ["Death Strike is both the heal and the reason Blood survives: its value follows the damage just taken, so pressing it after a big hit, not before, matters.",
                           "Bone Shield (kept up by Marrowrend) is the mitigation to keep up; Vampiric Blood, Icebound Fortitude, Anti-Magic Shell and Dancing Rune Weapon are the cooldowns for big hits; Anti-Magic Zone helps the raid against magic.",
                           "Uptime of Bone Shield stacks, not presses, is the real measure."],
    "Death Knight:Frost": ["Pillar of Frost is the main burst window; Empower Rune Weapon and Frostwyrm's Fury, where taken, are usually lined up with it.",
                           "Anti-Magic Shell and Icebound Fortitude are the personal defensives; Anti-Magic Zone is a raid cooldown."],
    "Death Knight:Unholy": ["Army of the Dead, Dark Transformation, Apocalypse and Unholy Assault (names vary by talents) are the burst cooldowns; they are meant to overlap.",
                            "Festering Wound management is the core of the rotation; casts a minute only partly show it."],
    "Demon Hunter:Havoc": ["Metamorphosis is the burst window; Eye Beam and The Hunt are pressed often and line up with it.",
                           "Blur and Netherwalk are the personal defensives; Darkness is a raid cooldown."],
    "Demon Hunter:Vengeance": ["Demon Spikes is the mitigation button; Fiery Brand and Metamorphosis are the big defensive cooldowns.",
                               "Spirit Bomb and Soul Cleave spend Soul Fragments; their use is the damage and the self-healing."],
    "Demon Hunter:Devourer": ["Devourer is new in Midnight: I have no reliable knowledge of its spells. Everything about it needs a player of the spec."],
    "Druid:Balance": ["Celestial Alignment or Incarnation is the burst window; Convoke the Spirits, where taken, goes inside it.",
                      "Moonfire and Sunfire uptime matters on every target; Barkskin is the personal defensive."],
    "Druid:Feral": ["Tiger's Fury is pressed on its timer; Berserk or Incarnation is the burst window; Convoke goes inside it.",
                    "Rip and Rake uptime (bleeds) is core; casts a minute cannot show uptime."],
    "Druid:Guardian": ["Ironfur stacks are the mitigation; Frenzied Regeneration the self-heal; Barkskin and Survival Instincts the cooldowns for big hits.",
                       "Rage spent on Ironfur versus Maul is the main choice; Incarnation or Berserk is both damage and defence."],
    "Druid:Restoration": ["Tranquility is the raid cooldown; Convoke the Spirits and Incarnation: Tree of Life are throughput cooldowns; Ironbark is the external.",
                          "Rejuvenation and Lifebloom upkeep before damage is what Restoration is judged on, and casts a minute only partly show it."],
    "Evoker:Augmentation": ["Augmentation's damage is mostly given to others: Ebon Might uptime, Prescience on the right allies and Breath of Eons timed with the raid's burst are what matter.",
                            "The cache's per-player figures under-count its value; a support spec needs its own measures."],
    "Evoker:Devastation": ["Dragonrage is the burst window; Fire Breath and Eternity Surge (empowered) are pressed on cooldown inside it.",
                           "Obsidian Scales and Renewing Blaze are the personal defensives; Zephyr is a raid cooldown."],
    "Evoker:Preservation": ["Rewind, Dream Flight and Emerald Communion are the big healing cooldowns; Time Dilation is the external; Stasis stores three spells to release later.",
                            "Echo and Reversion before damage, and empowered Dream Breath and Spiritbloom on damage, are the core."],
    "Hunter:Beast Mastery": ["Bestial Wrath is pressed on its timer; Call of the Wild, where taken, is the bigger burst.",
                             "Barbed Shot keeps Frenzy up: its timing matters more than its count. Aspect of the Turtle, Survival of the Fittest and Exhilaration are the defensives."],
    "Hunter:Marksmanship": ["Trueshot is the burst window; Aimed Shot and Rapid Fire are the core.",
                            "Survival of the Fittest, Exhilaration and Aspect of the Turtle are the defensives."],
    "Hunter:Survival": ["Coordinated Assault is the burst window; Wildfire Bomb charges and Kill Command are the core.",
                        "Survival is melee: uptime on the target matters."],
    "Mage:Arcane": ["Arcane Surge is the burst window, prepared with Touch of the Magi; mana management across the fight decides the rest.",
                    "Ice Block, Prismatic Barrier, Mirror Image and Alter Time are the defensives."],
    "Mage:Fire": ["Combustion is the burst window; Fire Blast and Phoenix Flames charges are saved for it.",
                  "Blazing Barrier, Ice Block and Mirror Image are the defensives."],
    "Mage:Frost": ["Icy Veins is the burst window; Frozen Orb and Comet Storm or Ray of Frost line up with it.",
                   "Ice Barrier, Ice Block and Mirror Image are the defensives."],
    "Monk:Brewmaster": ["Stagger turns damage into damage over time; Purifying Brew clears it and Celestial Brew absorbs. Keeping stagger low, not uptime of one buff, is the measure.",
                        "Fortifying Brew, Dampen Harm and Diffuse Magic are the cooldowns; Shuffle (from Keg Smash and Blackout Kick) is the passive mitigation to keep up."],
    "Monk:Mistweaver": ["Revival is the raid cooldown, Life Cocoon the external; Invoke Yu'lon or Chi-Ji and Mana Tea are the throughput cooldowns.",
                        "Renewing Mist and the chosen hero tree's play decide the rest."],
    "Monk:Windwalker": ["Storm, Earth, and Fire or Serenity (talent) and Invoke Xuen are the burst window; Touch of Death on its timer.",
                        "Not repeating the same ability twice in a row (Hit Combo / Mastery) is core, and casts a minute cannot show it."],
    "Paladin:Holy": ["Aura Mastery is the raid cooldown; Avenging Wrath is throughput; Blessing of Sacrifice and Blessing of Protection are externals; Lay on Hands an emergency heal.",
                     "Holy Shock on cooldown and Holy Power spent well are the core."],
    "Paladin:Protection": ["Shield of the Righteous is the mitigation button; Ardent Defender, Guardian of Ancient Kings and Divine Shield are the cooldowns for big hits.",
                           "Word of Glory is the self-heal; Holy Power split between the two is the main choice."],
    "Paladin:Retribution": ["Avenging Wrath (or Crusade) is the burst window; Wake of Ashes and Execution Sentence or Final Reckoning line up with it.",
                            "Divine Shield, Shield of Vengeance and Divine Protection are the defensives."],
    "Priest:Discipline": ["Discipline heals through damage (Atonement): applying Atonement before damage, then a damage ramp, is the core. Casts a minute of heals don't show it.",
                          "Power Word: Barrier is the raid cooldown, Pain Suppression the external; Evangelism (talent) extends the ramp."],
    "Priest:Holy": ["Divine Hymn is the raid cooldown, Guardian Spirit the external; Apotheosis is throughput.",
                    "Holy Word cooldowns are reduced by other casts, so their gaps vary with what else is cast."],
    "Priest:Shadow": ["Voidform or Dark Ascension (talent) is the burst window; Mindbender or Shadowfiend lines up with it.",
                      "Shadow Word: Pain and Vampiric Touch uptime matter; Dispersion and Vampiric Embrace are the defensives."],
    "Rogue:Assassination": ["Deathmark is the burst window; Kingsbane and Shiv line up with it.",
                            "Bleed and poison uptime is core; Cloak of Shadows, Evasion and Feint are the defensives."],
    "Rogue:Outlaw": ["Adrenaline Rush is the burst window; Roll the Bones decides which buffs are up and is rerolled.",
                     "Feint, Cloak of Shadows and Evasion are the defensives."],
    "Rogue:Subtlety": ["Shadow Blades and Shadow Dance are the burst windows; Symbols of Death lines up with Shadow Dance.",
                       "Feint, Cloak of Shadows and Evasion are the defensives."],
    "Shaman:Elemental": ["Ascendance or Stormkeeper and the chosen burst talents are the burst window; Flame Shock uptime matters.",
                         "Astral Shift is the personal defensive."],
    "Shaman:Enhancement": ["Feral Spirit, Doom Winds and Ascendance (talents) are the burst cooldowns; Maelstrom Weapon spending is core.",
                           "Astral Shift is the personal defensive."],
    "Shaman:Restoration": ["Spirit Link Totem and Healing Tide Totem are the raid cooldowns; Ascendance is throughput.",
                           "Riptide and Healing Rain upkeep before damage is core."],
    "Warlock:Affliction": ["Darkglare (Summon Darkglare) is the burst window; damage-over-time uptime on every target is core.",
                           "Unending Resolve and Dark Pact are the defensives."],
    "Warlock:Demonology": ["Summon Demonic Tyrant is the burst window; demons summoned just before it (Dreadstalkers, Vilefiend, Grimoire) are what it extends.",
                           "Unending Resolve and Dark Pact are the defensives."],
    "Warlock:Destruction": ["Summon Infernal is the burst window; Chaos Bolt spending and Havoc on two targets are core.",
                            "Unending Resolve and Dark Pact are the defensives."],
    "Warrior:Arms": ["Colossus Smash or Warbreaker is the window; Avatar and Bladestorm line up with it.",
                     "Die by the Sword, Rallying Cry (raid) and Ignore Pain are the defensives."],
    "Warrior:Fury": ["Recklessness and Avatar are the burst window; Enrage uptime is core.",
                     "Enraged Regeneration and Rallying Cry (raid) are the defensives."],
    "Warrior:Protection": ["Shield Block and Ignore Pain are the mitigation buttons; Shield Wall, Last Stand and Demoralizing Shout are the cooldowns for big hits.",
                           "Shield Block against physical hits and Spell Reflection against casts is the main choice."],
}


# ---------------------------------------------------------------- the report
def fmt_s(s):
    if s is None:
        return "-"
    if s >= 60:
        return "%d:%02d" % (int(s) // 60, int(round(s)) % 60)
    return "%.0f s" % s if s >= 10 else "%.1f s" % s


def clock(s):
    s = int(round(s))
    return "%d:%02d" % (s // 60, s % 60)


def role_of(prof):
    r = (prof or {}).get("role")
    return {"tank": "tank", "healer": "healer"}.get(r, "damage")


KIND_ORDER = ["burst cooldown", "healing cooldown", "long cooldown", "personal defensive", "raid cooldown",
              "external (one ally)", "mitigation button", "core rotation", "item (trinket or shared)", "racial", "consumable",
              "utility (interrupt)", "utility (taunt)", "utility (movement)", "fires with another press", "other"]


def analyse(d, spec, L, nm, shared=None, pre=None):
    logs, st = pre if pre else (spec_logs(d, spec), None)
    prof = None
    for b in raid_bosses(d):
        if isinstance(d[b].get(spec), dict):
            prof = d[b][spec]
            break
    role = role_of(prof)
    st = st or spell_stats(logs)
    triggered, sampler = set(), set()
    mit = {}
    for b in raid_bosses(d):
        p = d[b].get(spec)
        if not isinstance(p, dict):
            continue
        triggered.update((p.get("castLinks") or {}).get("triggered") or [])
        for k, v in ((p.get("tank") or {}).get("buttons") or {}).items():
            sampler.update(int(x) for x in v)
        for k, v in ((p.get("tank") or {}).get("mitigation") or {}).items():
            mit.setdefault(int(k), []).append(v.get("pct"))
    kinds = {}
    for sid, s in st.items():
        if s["share"] < SHOW_SHARE and sid not in L["class"].get(CLASS_TOKEN.get(spec.split(":")[0]), []):
            continue
        k, src = kind_of(sid, spec, role, s, L, nm, triggered, sampler, shared)
        if k:
            kinds[sid] = (k, src)
    long_ids = [sid for sid, (k, _s) in kinds.items() if k in ("burst cooldown", "healing cooldown", "long cooldown",
                "personal defensive", "raid cooldown", "external (one ally)", "racial", "consumable",
                "item (trinket or shared)") and st[sid]["share"] >= 0.5]
    defs = [sid for sid, (k, _s) in kinds.items() if k in ("personal defensive", "raid cooldown", "external (one ally)")
            or (role == "healer" and k == "healing cooldown")]
    # big hits: a defensive with a real cooldown, pressed when needed
    hit_ids = [sid for sid in defs if (st[sid]["cd"] is None
               or st[sid]["cd"] >= (LONG_CD if kinds[sid][0] == "healing cooldown" else DEF_CD))
               and (st[sid]["ratio"] or 0) < TIMER]     # pressed on a timer: its own clock, not a hit
    stacks = stacking(logs, long_ids)
    spreads = spreading(logs, [sid for sid in hit_ids if st[sid]["share"] >= 0.5])
    dpairs = defensive_pairs(logs, [sid for sid in hit_ids if st[sid]["share"] >= 0.5])
    hits = {}
    by_boss = defaultdict(list)
    for lg in logs:
        by_boss[lg["boss"]].append(lg)
    for b, blogs in by_boss.items():
        hits[b] = clusters(blogs, hit_ids)
    return {"spec": spec, "role": role, "logs": logs, "stats": st, "kinds": kinds, "stacks": stacks,
            "spreads": spreads, "dpairs": dpairs, "hits": hits, "mit": mit, "defs": hit_ids, "prof": prof,
            "bosses": sorted(by_boss, key=lambda b: d[b]["__name"]),
            "diff": Counter(lg["diff"] for lg in logs)}


def pooled_hits(d, specs_done, L):
    """big hits per boss from every top tank and healer's defensives (the
    addon's lists only: personal, raid, external, tank cooldowns)"""
    out = {}
    for b in raid_bosses(d):
        logs, ids = [], set()
        for a in specs_done:
            if a["role"] not in ("tank", "healer"):
                continue
            ds = [sid for sid in a["defs"] if a["kinds"][sid][0] != "healing cooldown"]
            for lg in a["logs"]:
                if lg["boss"] == b:
                    logs.append(lg)
            ids.update(ds)
        out[b] = (clusters(logs, ids), len(logs), clusters(logs, ids, share=0.35))
    return out


def coached(a, nm):
    """the 3 to 5 things, most important first: (thing, basis, status)"""
    st, kinds, role = a["stats"], a["kinds"], a["role"]
    def named(ids, n=3):
        ids = sorted(ids, key=lambda s: -st[s]["share"])[:n]
        return ", ".join(nm.get(s, "spell %d" % s) for s in ids)
    burst = [s for s, (k, _) in kinds.items() if k == "burst cooldown" and st[s]["share"] >= 0.6]
    timer = [s for s in burst if "on a timer" in mode_of(st[s])]
    heal = [s for s, (k, _) in kinds.items() if k == "healing cooldown" and st[s]["share"] >= 0.6]
    core = [s for s, (k, _) in kinds.items() if k == "core rotation"]
    mitb = [s for s, (k, _) in kinds.items() if k == "mitigation button"]
    pers = [s for s, (k, _) in kinds.items() if k == "personal defensive" and st[s]["share"] >= 0.3]
    grp = [s for s, (k, _) in kinds.items() if k in ("raid cooldown", "external (one ally)") and st[s]["share"] >= 0.3]
    nhit = sum(len(v) for v in a["hits"].values())
    at_hits = Counter()
    for v in a["hits"].values():
        for _c, _s, _a, cnt in v:
            at_hits.update(cnt)
    hit_named = ", ".join(nm.get(x, "spell %d" % x) for x, _n in at_hits.most_common(3))
    stack_b = [x for x in a["stacks"] if kinds[x[0]][0] in ("burst cooldown", "healing cooldown")
               and kinds[x[1]][0] in ("burst cooldown", "healing cooldown") and (x[2]["dt"] or 0) > 0.3]
    out = []
    if role == "damage":
        if burst:
            out.append((("Burst cooldowns on their timer: %s" if timer else "Burst cooldowns, pressed when needed: %s") % named(timer or burst),
                        "cache: %d of %d burst cooldowns are pressed on a timer by top players" % (len(timer), len(burst)), "today"))
        out.append(("Core spells per minute: %s" % named(core), "cache: top players' casts a minute", "today"))
        if stack_b:
            f = stack_b[0]
            out.append(("Burst alignment: %s with %s" % (nm.get(f[0], "spell %d" % f[0]), nm.get(f[1], "spell %d" % f[1])),
                        "cache: %d in 10 of its presses have the other within 5 s" % round(f[2]["rate"] * 10), "data in hand (new rule)"))
        out.append(("A personal defensive at the boss's big hits: %s" % (named(pers) or "none pressed by most"),
                    "cache: %d moments where most top players of this spec press one" % nhit, "data run (boss casts) + in-game test"))
        out.append(("The right target", "not in the cache", "data run"))
    elif role == "tank":
        out.append(("Mitigation uptime: %s" % (named(mitb) or "no button seen"),
                    "cache: " + (", ".join("%s up %.0f%% of the fight" % (nm.get(s, s), 100 * statistics.median([x for x in v if x is not None]))
                                           for s, v in a["mit"].items() if any(x is not None for x in v)) or "no uptime figure"),
                    "today"))
        out.append(("Defensives against big hits: %s" % (hit_named or named(pers)),
                    "cache: %d moments where most top players of this spec press one" % nhit, "today (windows); boss casts: data run"))
        kept = [p for p in a["dpairs"] if p[3] == "kept apart"]
        out.append(("Overlaps: defensives not stacked",
                    "cache: %d of %d defensive pairs kept apart by top players" % (len(kept), len(a["dpairs"])) if a["dpairs"] else "cache: too few pairs to say",
                    "data in hand (new rule)"))
        out.append(("Damage: core spells per minute: %s" % named(core), "cache: top players' casts a minute", "today"))
    else:
        out.append(("Cooldowns at the big hits: %s" % (hit_named or named(heal + grp) or "none seen"),
                    "cache: %d moments where most top players of this spec press one" % nhit, "today (windows); boss casts: data run"))
        out.append(("Spells to press whenever ready: %s" % named([s for s in timer + heal if "on a timer" in mode_of(st[s])] or heal),
                    "cache: pressed on a timer by top players", "today"))
        kept = [p for p in a["dpairs"] if p[3] == "kept apart"]
        out.append(("Raid cooldowns and externals spread, not stacked",
                    "cache: %d of %d pairs kept apart by top players" % (len(kept), len(a["dpairs"])) if a["dpairs"] else "cache: too few pairs to say",
                    "data in hand (new rule); across players: data run"))
        out.append(("Casting gaps", "cache: gapDist on every profile", "in-game test (GapCheck lists no spec)"))
        out.append(("A personal defensive at the big hits: %s" % (named(pers) or "none pressed by most"),
                    "cache: presses only", "data run (boss casts)"))
    return out[:5]


def write_spec(a, d, nm, out_dir, pooled):
    spec, st, kinds, role = a["spec"], a["stats"], a["kinds"], a["role"]
    cls, sp = spec.split(":")
    lines = []
    w = lines.append
    w("# %s %s" % (sp, cls))
    w("")
    w("Research only (spec_research.py, the November build cache, raid bosses). Figures are top players' cast logs: "
      "%d logs over %d bosses (%s). Nothing here is in the addon." % (
          len(a["logs"]), len(a["bosses"]), ", ".join("%d %s" % (n, k) for k, n in sorted(a["diff"].items()))))
    w("")
    w("## 1. Role, and what the coach should judge")
    w("")
    w("Role: **%s**." % role)
    w("")
    w("| # | Judge | Basis | Coach |")
    w("|---|---|---|---|")
    for i, (t, basis, status) in enumerate(coached(a, nm), 1):
        w("| %d | %s | %s | %s |" % (i, t, basis, status))
    w("")
    w("## 2. Spells by kind")
    w("")
    w("Cooldown: the shortest gaps top players leave (10th percentile); a spell with charges shows its charge gap. "
      "Uses/allowed: a kill's presses against what that cooldown allows. Spells pressed in fewer than %d in 10 logs are left out." % int(SHOW_SHARE * 10))
    w("")
    groups = defaultdict(list)
    for sid, (k, src) in kinds.items():
        groups[k].append(sid)
    for k in KIND_ORDER:
        ids = groups.get(k)
        if not ids:
            continue
        ids.sort(key=lambda s: (-st[s]["share"], -st[s]["cpm"]))
        w("### %s" % k[0].upper() + k[1:])
        w("")
        w("| Id | Name | In logs | Uses a kill | A minute | Cooldown | Uses/allowed | How | Kind from |")
        w("|---|---|---|---|---|---|---|---|---|")
        for sid in ids[:14 if k in ("core rotation", "other") else 30]:
            s = st[sid]
            w("| %d | %s | %d%% | %s | %.2f | %s | %s | %s | %s |" % (
                sid, nm.get(sid, "(no name in the cache)"), round(100 * s["share"]),
                ("%.0f" % s["uses"]) if s["uses"] >= 1 else ("%.1f" % s["uses"]), s["cpm"], fmt_s(s["cd"]),
                ("%.0f%%" % (100 * s["ratio"])) if s["ratio"] is not None else "-", mode_of(s), kinds[sid][1]))
        if len(ids) > (14 if k in ("core rotation", "other") else 30):
            w("")
            w("(%d more, pressed less.)" % (len(ids) - (14 if k in ("core rotation", "other") else 30)))
        w("")
    w("## 3. From the cache")
    w("")
    w("### a) Stacking: cooldowns pressed within 5 s of each other")
    w("")
    if a["stacks"]:
        w("| Pressed | With | Of its presses | Back the other way | Chance alone | Logs | Median gap |")
        w("|---|---|---|---|---|---|---|")
        for x, y, ab, ba in a["stacks"][:15]:
            w("| %s | %s | %d%% (%d of %d) | %d%% | %d%% | %d | %s |" % (
                nm.get(x, "spell %d" % x), nm.get(y, "spell %d" % y), round(100 * ab["rate"]), ab["hits"], ab["presses"],
                round(100 * ba["rate"]), round(100 * ab["chance"]), ab["logs"], fmt_s(ab["dt"])))
        same = [p for p in a["stacks"] if p[2]["dt"] is not None and p[2]["dt"] <= 0.3]
        if same:
            w("")
            w("A median gap of 0.3 s or less is one press or a macro, not a choice: %s." % "; ".join(
                "%s with %s" % (nm.get(x, x), nm.get(y, y)) for x, y, _a, _b in same[:6]))
    else:
        w("No two cooldowns are pressed within 5 s of each other in 4 in 10 presses or more.")
    w("")
    w("### b) Spreading: defensives and raid cooldowns almost never pressed together")
    w("")
    if a["dpairs"]:
        w("Every pair of this spec's defensives and raid cooldowns (those big hits count, in half the logs or more) "
          "with enough presses to say: how often top players press them within 5 s of each other, against chance alone.")
        w("")
        w("| One | The other | Together within 5 s | Chance alone would give | Logs | Reads |")
        w("|---|---|---|---|---|---|")
        for x, y, ab, label in a["dpairs"]:
            w("| %s | %s | %d of %d presses | %.0f | %d | %s |" % (nm.get(x, "spell %d" % x), nm.get(y, "spell %d" % y),
                                                               ab["hits"], ab["presses"], ab["expect"], ab["logs"], label))
        kept = [p for p in a["dpairs"] if p[3] == "kept apart"]
        w("")
        w("Kept apart (half of chance or less): %s." % ("; ".join("%s and %s" % (nm.get(x, x), nm.get(y, y)) for x, y, _ab, _l in kept)
                                                         if kept else "none"))
    else:
        w("Too few presses of two defensives in the same logs to say.")
    w("")
    w("One log is one player, so this says nothing about spreading across a raid's players.")
    w("")
    w("### c) Big-hit times, from this spec's own defensives")
    w("")
    w("Moments where more than half of this spec's top players still in the fight press a defensive%s within 3 s: "
      "%s. Cooldowns of 25 s or more (healing cooldowns 45 s) not pressed on a timer only, none in the first 10 s. Times from the pull. "
      "The raid-wide table from every tank and healer is in README.md." % (
          " or a healing cooldown" if role == "healer" else "",
          ", ".join(nm.get(s, "spell %d" % s) for s in a["defs"]) or "none"))
    w("")
    any_hit = False
    w("| Boss | Time | Pressed by | Of | Spells pressed there |")
    w("|---|---|---|---|---|")
    for b in a["bosses"]:
        for c, s, alive, cnt in a["hits"].get(b, []):
            any_hit = True
            w("| %s | %s | %d%% | %d | %s |" % (d[b]["__name"], clock(c), round(100 * s), alive,
                                               ", ".join("%s %d" % (nm.get(k, k), n) for k, n in cnt.most_common(3))))
    if not any_hit:
        w("| - | - | - | - | no moment where most of them press one |")
    w("")
    w("## 4. What the cache can't tell, and the data run")
    w("")
    w("- **Effect durations**: the cache has presses only, so how long a buff or a defensive lasts, and mitigation uptime other than the sampler's one button, aren't known.")
    w("- **Boss casts**: the big-hit times above are when top players pressed, not when the boss hit. A data run fetches each boss's own casts once, for every spec (about 20 logs a boss).")
    w("- **Deaths**: the cache keeps a count of top players' deaths, not their times or causes.")
    w("- **Other players**: one log is one player: externals received, and spreading across a raid, aren't in it.")
    w("")
    rows, total = data_run(spec, role, a["logs"], kinds)
    w("| Fetch | Requests (one a log) | Size a log | Size |")
    w("|---|---|---|---|")
    for what, n, b in rows:
        w("| %s | %d | %.0f KB | %.1f MB |" % (what, n, b / 1e3, n * b / 1e6))
    w("| **Total for this spec** | | | **%.1f MB** |" % total)
    w("")
    w("Sizes assume %d bytes an event; the cast counts are the cache's own. Boss casts are shared by every spec (README.md)." % EVENT_BYTES)
    w("")
    w("## 5. Needs checking by a player of this spec")
    w("")
    w("Game knowledge, not from the cache. Midnight may have changed any of it.")
    w("")
    for line in KNOWLEDGE.get(spec, ["No notes."]):
        w("- " + line)
    extra = [sid for sid, (k, src) in kinds.items() if src.startswith("game knowledge")]
    if extra:
        w("- Kinds from game knowledge, not the addon's lists: %s." % ", ".join(
            "%s (%s) as %s" % (nm.get(sx, sx), sx, kinds[sx][0]) for sx in extra))
    unnamed = [sid for sid in kinds if sid not in nm]
    if unnamed:
        w("- Spells with no name in the cache or the trait data, to identify: %s." % ", ".join(str(s) for s in sorted(unnamed)[:20]))
    measured = [sid for sid, (k, src) in kinds.items() if src == "measured" and k.endswith("cooldown")]
    if measured:
        w("- Kinds measured, not on any addon list (is each burst, a raid cooldown, or an item?): %s." % ", ".join(
            "%s (%s)" % (nm.get(s, s), s) for s in sorted(measured, key=lambda s: -st[s]["share"])[:12]))
    w("")
    fn = out_dir / ("%s-%s.md" % (cls.lower().replace(" ", ""), sp.lower().replace(" ", "")))
    fn.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return fn


LEAST_SURE_WHY = {
    "Demon Hunter:Devourer": "a new spec: no game knowledge to check the measured kinds against",
    "Evoker:Augmentation": "a support spec: its value is in others' damage, which per-player casts can't show",
    "Priest:Discipline": "heals through damage: casts a minute of heals miss the ramp",
    "Monk:Brewmaster": "stagger, not a buff's uptime, is its mitigation: the sampler's measure may not fit",
    "Monk:Windwalker": "the rule against repeating an ability isn't a rate",
}


def write_readme(results, d, nm, out_dir, pooled):
    lines = []
    w = lines.append
    w("# What the coach should judge, spec by spec")
    w("")
    w("Research only, from the November build cache (`~/.blueprint_cache/build_25_1_25c277f785.json`), raid bosses only, "
      "by `tools/spec_research.py`. One file a spec in this folder. No network call, nothing in the addon changed.")
    w("")
    w("Coach column: **today** the coach does it now; **data in hand** the cache has what a new rule needs; "
      "**data run** needs a fetch the cache doesn't have; **in-game test** needs the owner to check it in the game.")
    w("")
    w("| Spec | Role | Logs | 1 | 2 | 3 | 4 | 5 |")
    w("|---|---|---|---|---|---|---|---|")
    for a in results:
        cl = coached(a, nm)
        cells = ["%s *(%s)*" % (t, status) for t, _b, status in cl]
        cells += [""] * (5 - len(cells))
        cls, sp = a["spec"].split(":")
        link = "%s-%s.md" % (cls.lower().replace(" ", ""), sp.lower().replace(" ", ""))
        w("| [%s %s](%s) | %s | %d | %s |" % (sp, cls, link, a["role"], len(a["logs"]), " | ".join(cells)))
    w("")
    w("## Today, data in hand, data run, in-game test")
    w("")
    cnt = Counter()
    for a in results:
        for _t, _b, status in coached(a, nm):
            for part in ("today", "data in hand", "data run", "in-game test"):
                if part in status:
                    cnt[part] += 1
    w("Of the things above: %d the coach does today, %d need only a new rule on data in hand, %d need the data run, %d need an in-game test "
      "(a thing can need more than one)." % (cnt["today"], cnt["data in hand"], cnt["data run"], cnt["in-game test"]))
    w("")
    w("## Big hits per boss, from every top tank and healer")
    w("")
    w("Moments where more than half of the top tanks' and healers' logs still in the fight press a defensive, raid cooldown "
      "or external from the addon's lists within 3 s; weaker ones (a third or more) in the last column. Times from the pull; "
      "they're presses, not the boss's casts.")
    w("")
    w("| Boss | Logs | Big hits | Weaker |")
    w("|---|---|---|---|")
    for b in sorted(pooled, key=lambda b: d[b]["__name"]):
        strong, n, weak = pooled[b]
        st = ", ".join("%s (%d%%)" % (clock(c), round(100 * s)) for c, s, _a, _c in strong) or "none"
        sv = set(round(c) for c, *_ in strong)
        wk = ", ".join("%s (%d%%)" % (clock(c), round(100 * s)) for c, s, _a, _c in weak
                       if all(abs(round(c) - x) > 6 for x in sv)) or "-"
        w("| %s | %d | %s | %s |" % (d[b]["__name"], n, st, wk))
    w("")
    w("Most moments are one spec's, not every tank's and healer's. Moments that three or more tank and healer specs "
      "each have (from each spec file's table, within 4 s):")
    w("")
    w("| Boss | Time | Specs, and how many of their top players press |")
    w("|---|---|---|")
    shared = []
    for b in sorted(pooled, key=lambda b: d[b]["__name"]):
        peaks = []
        for a in results:
            if a["role"] in ("tank", "healer"):
                for c, s, _al, _cnt in a["hits"].get(b, []):
                    peaks.append((c, a["spec"], s))
        peaks.sort()
        group = []
        for pk in peaks + [(1e9, None, 0)]:
            if group and pk[0] - group[0][0] > 4:
                specs = {}
                for c, sp, s in group:
                    specs[sp] = max(s, specs.get(sp, 0))
                if len(specs) >= 3:
                    t = statistics.median(c for c, _sp, _s in group)
                    shared.append(b)
                    w("| %s | %s | %s |" % (d[b]["__name"], clock(t), ", ".join(
                        "%s %d%%" % (sp.split(":")[1] + " " + sp.split(":")[0], round(100 * s)) for sp, s in sorted(specs.items(), key=lambda x: -x[1]))))
                group = []
            group.append(pk)
    if not shared:
        w("| - | - | none |")
    w("")
    w("## The data run, all specs")
    w("")
    tot = 0
    for a in results:
        _rows, t = data_run(a["spec"], a["role"], a["logs"], a["kinds"])
        tot += t
    nb = len(raid_bosses(d))
    w("Per spec: buffs, deaths, damage taken, and a damage-by-target or healing table: %.0f MB for all 40 (sizes in each file). "
      "Shared: each boss's own casts, once, about 20 logs a boss, %d bosses: about %.0f MB at 400 casts a log (assumed). "
      "Event size assumed %d bytes." % (tot, nb, nb * 20 * 400 * EVENT_BYTES / 1e6, EVENT_BYTES))
    w("")
    w("## The five specs I'm least sure of")
    w("")
    for spec, why in LEAST_SURE_WHY.items():
        w("- **%s**: %s." % (spec.replace(":", " "), why))
    w("")
    w("## How it was measured")
    w("")
    w("See the docstring of `tools/spec_research.py`. Cooldowns from the shortest gaps (10th percentile); on a timer at 3 in 4 "
      "of the uses a cooldown allows; stacking within 5 s, against chance; spreading: together half as often as chance or less, "
      "where chance gives 5 or more; big hits where more than half of a spec's top players press a defensive (25 s or more, not on "
      "a timer) within 3 s. Kinds come from the addon's own lists, or are measured; a spell pressed by 3 classes or more is an item. "
      "Game knowledge is only under each file's \"Needs checking by a player of this spec\", and in the few taunts and movement "
      "spells the addon's list misses (EXTRA_UTILITY), which those files name.")
    w("")
    (out_dir / "README.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


# ---------------------------------------------------------------- self-test
def selftest():
    ok = True
    def check(what, cond):
        nonlocal ok
        print(("ok    " if cond else "FAIL  ") + what)
        ok = ok and cond
    logs = [{"boss": "b", "dur": 300.0, "phases": None, "diff": "mythic",
             "presses": {1: [0.0, 120.0, 240.0], 2: [1.0, 121.0, 241.5], 3: [60.0], 4: [200.0]}} for _ in range(12)]
    st = spell_stats(logs)
    check("a 2-minute cooldown measures 2:00", abs(st[1]["cd"] - 120) < 1)
    check("pressed every time it allows: on a timer", mode_of(st[1]).startswith("on a timer"))
    p = close_pairs(logs, 1, 2)
    check("two cooldowns 1 s apart stack every time", p["rate"] == 1.0 and abs(p["dt"] - 1.0) < 0.01)
    check("chance alone is low for them", p["chance"] < 0.2)
    sp = spreading(logs, [3, 4])
    check("two once-a-pull spells far apart aren't 'spread' (chance too low to say)", sp == [])
    many = [{"boss": "b", "dur": 300.0, "phases": None, "diff": "mythic",
             "presses": {5: [30.0 + 60 * k for k in range(5)], 6: [60.0 + 60 * k for k in range(4)]}} for _ in range(30)]
    sp = spreading(many, [5, 6])
    check("two 1-minute defensives always 30 s apart are spread", len(sp) == 1)
    cl = clusters(logs, [3])
    check("a defensive all press at 1:00 is a big hit at 1:00", len(cl) == 1 and abs(cl[0][0] - 60) <= 3 and cl[0][1] == 1.0)
    L = addon_lists()
    check("the addon's lists read: class defensives, group tools, tank mitigation",
          len(L["class"]) == 13 and L["group"].get(740) == "raid" and "Druid:Guardian" in L["tank"])
    return ok


def main(argv=None):
    ap = argparse.ArgumentParser()
    ap.add_argument("--cache", default=str(CACHE))
    ap.add_argument("--out", default=str(OUT))
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args(argv)
    if a.selftest:
        return 0 if selftest() else 1
    d = json.load(open(a.cache, encoding="utf-8"))
    L = addon_lists()
    nm = names()
    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    specs = sorted({s for b in raid_bosses(d) for s in d[b] if not s.startswith("__")})
    pre = {}
    for spec in specs:
        lg = spec_logs(d, spec)
        pre[spec] = (lg, spell_stats(lg))
    shared = shared_ids({spec: v[1] for spec, v in pre.items()})
    results = []
    for spec in specs:
        r = analyse(d, spec, L, nm, shared, pre[spec])
        results.append(r)
        print("%-28s %-7s %4d logs, %3d spells, %2d stacks, %2d spreads, %3d hits" % (
            spec, r["role"], len(r["logs"]), len(r["kinds"]), len(r["stacks"]), len(r["spreads"]),
            sum(len(v) for v in r["hits"].values())))
    pooled = pooled_hits(d, results, L)
    for r in results:
        write_spec(r, d, nm, out, pooled)
    write_readme(results, d, nm, out, pooled)
    print("wrote %d spec files and README.md to %s" % (len(results), out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
