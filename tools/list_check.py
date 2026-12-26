#!/usr/bin/env python3
"""Patch-day check of the addon's hand-kept lists (task 16, part 2).

Reads addon/Hindsight/GameLists.lua (tools/gamelists.py), the build cache's
top-player cast logs and the game's talent data (trait_data.inc), and lists:

  never cast     entries no top player casts in the cache: by class for the
                 class defensives, by spec for the tank lists, by anyone for
                 the shared lists (racials, group tools, raid buffs,
                 SITUATIONAL, utility). A spell can be right and still never
                 cast (a raid buff pressed before the pull, a taunt), so this
                 is a list to look at, not a list to delete.
  offline data   ids the offline data lacks: not a talent spell in
                 trait_data.inc (granted, replaced or overriding) and not
                 cast by any top player in the cache. That doesn't make an id
                 gone (a racial or a buff is in neither): only the owner's
                 in-game check, the report's /run line, decides that.
  can't press    the entries GameLists.lua marks as procs, passives or buffs
                 (cantPress): never cast, by design, so listed apart.
  specs          spec ids the talent data doesn't name, and spec keys with no
                 top-player data in the cache.

It reports and removes nothing: an entry goes only with the owner's yes.
Item ids (the fallback item names) aren't spell ids, so they are listed
as not checked. Offline: file reads only.

    py list_check.py [--cache FILE] [--trait FILE] [--addon DIR] [--out FILE]
"""
import argparse
import json
import re
import sys
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import cdwindows as cw    # noqa: E402  (decode_life, presses)
import gamelists          # noqa: E402
import trait_data as td   # noqa: E402

CACHE = Path.home() / ".blueprint_cache" / "build_25_1_25c277f785.json"   # the November build
TRAIT = HERE / "trait_data.inc"
NAMES = HERE / "spec_fixtures" / "names.txt"


def cast_ids(bundle):
    """{"Class:Spec": set of spell ids top players cast}, from every cached
    boss and dungeon: the cast-rate table and the cast times"""
    out = defaultdict(set)
    for k, v in bundle.items():
        if not str(k).startswith("__acc_") or not isinstance(v, dict):
            continue
        for spec, st in v.items():
            if not isinstance(st, dict):
                continue
            for p in st.get("parses") or []:
                if not isinstance(p, dict):
                    continue
                for sid in (p.get("cpm") or {}):
                    try:
                        out[spec].add(int(sid))
                    except (TypeError, ValueError):
                        pass
                ev = cw.decode_life(p.get("life"))
                if ev:
                    out[spec].update(int(s) for s in cw.presses(ev))
    return out


def talent_ids(rows):
    """spell ids the talent data names, and the spec ids it covers"""
    ids, specs = set(), set()
    for r in rows:
        for k in ("id_spell", "id_replace_spell", "id_override_spell"):
            if r.get(k):
                ids.add(r[k])
        specs.update(int(s) for s in r.get("id_spec") or [] if s)
    return ids, specs


def names(addon=None, rows=()):
    """spell names: the cast logs' (names.txt), else the talent data's, else
    the list's own comment in GameLists.lua ("20594,   -- Stoneform (Dwarf)")"""
    out = {}
    if addon is not None:
        text = (Path(addon) / gamelists.FILE).read_text(encoding="utf-8")
        for m in re.finditer(r"^\s*\[?(\d+)\]?\s*(?:=\s*[^,\n]+)?,\s*--\s*(.+?)\s*$", text, re.M):
            out[int(m.group(1))] = m.group(2)
    for r in rows:
        if r.get("id_spell") and r.get("name"):
            out[r["id_spell"]] = r["name"]
    if NAMES.exists():
        for line in NAMES.read_text(encoding="utf-8").splitlines():
            parts = line.split(None, 2)
            if len(parts) == 3 and parts[0] == "spell" and parts[1].isdigit():
                out[int(parts[1])] = parts[2]
    return out


def check(lists, casts, talents, spec_ids_known):
    """the findings, as {"never": [...], "unknown": [...], "specs": [...], "items": [...], "counts": {...}}"""
    by_class = defaultdict(set)
    anyone = set()
    for spec, ids in casts.items():
        by_class[spec.split(":")[0]].update(ids)
        anyone.update(ids)
    cls_name = lists["classes"]
    entries = []     # (list, owner, id, cast set or None)
    for tok, ids in lists["defensives"].items():
        for sid in ids:
            entries.append(("class defensives", cls_name.get(tok, tok), sid, by_class.get(cls_name.get(tok, tok), set())))
    for name, key in (("racials", "racials"), ("raid buffs", "raidBuffs")):
        for sid in lists[key]:
            entries.append((name, "anyone", sid, anyone))
    for name, key in (("group tools", "externals"), ("situational", "situational"), ("utility", "utility")):
        for sid in sorted(lists[key]):
            entries.append((name, "anyone", sid, anyone))
    for spec, m in lists["tankMitigation"].items():
        for part in ("buttons", "cooldowns"):
            for sid in m.get(part) or []:
                entries.append(("tank " + part, spec, sid, casts.get(spec, set())))
        for sid in m.get("notPressed") or []:
            entries.append(("tank notPressed", spec, sid, None))      # never pressed, by design
    cant = lists.get("cantPress") or {}
    out = {"never": [], "unknown": [], "cant": [], "specs": [], "items": sorted(lists["items"]),
           "counts": defaultdict(int)}
    for lst, owner, sid, cast in entries:
        out["counts"][lst] += 1
        if sid in cant:
            out["cant"].append((lst, owner, sid, cant[sid]))      # never cast, by design
        elif cast is not None and sid not in cast:
            out["never"].append((lst, owner, sid))
        if sid not in talents and sid not in anyone:
            out["unknown"].append((lst, owner, sid))
    for spid, key in sorted(lists["specs"].items()):
        if spec_ids_known and spid not in spec_ids_known:
            out["specs"].append((spid, key, "not in the talent data"))
        if key not in casts:
            out["specs"].append((spid, key, "no top-player data in the cache"))
    return out


RUN_MAX = 255     # a chat line's length


def run_lines(ids):
    """/run lines that print each id's name in game, each under RUN_MAX"""
    head, tail = "/run for _,i in ipairs({", "})do print(i,C_Spell.GetSpellName(i))end"
    out, cur = [], []
    for i in ids:
        if cur and len(head) + len(",".join(str(x) for x in cur + [i])) + len(tail) > RUN_MAX:
            out.append(head + ",".join(str(x) for x in cur) + tail)
            cur = []
        cur.append(i)
    if cur:
        out.append(head + ",".join(str(x) for x in cur) + tail)
    return out


def report(res, nm, cache, trait_build):
    w = []
    w.append("# GameLists.lua: entries to look at")
    w.append("")
    w.append("From %s and the talent data of build %s. Nothing is removed without the owner's yes." % (cache, trait_build or "?"))
    w.append("")
    total = sum(res["counts"].values())
    w.append("%d entries checked: %s." % (total, ", ".join("%s %d" % (k, v) for k, v in sorted(res["counts"].items()))))
    w.append("")
    def name(sid):
        return nm.get(sid, "spell %d" % sid)
    w.append("## Never cast by top players (%d)" % len(res["never"]))
    w.append("")
    for lst, owner, sid in sorted(res["never"]):
        w.append("- %s, %s: %s (%d)" % (lst, owner, name(sid), sid))
    w.append("")
    w.append("## Not in the offline data (%d): not a talent spell, and no top player casts it" % len(res["unknown"]))
    w.append("")
    w.append("That doesn't make an id gone: only the in-game check below decides that.")
    w.append("")
    for lst, owner, sid in sorted(res["unknown"]):
        w.append("- %s, %s: %s (%d)" % (lst, owner, name(sid), sid))
    w.append("")
    w.append("## Can't be pressed (%d): procs, passives and buffs, never cast by design" % len(res.get("cant", [])))
    w.append("")
    w.append("Marked in GameLists.lua's cantPress: no screen says they were ready or that you didn't press them.")
    w.append("")
    for lst, owner, sid, kind in sorted(res.get("cant", [])):
        w.append("- %s, %s: %s (%d), %s" % (lst, owner, name(sid), sid, kind))
    w.append("")
    w.append("## Specs (%d)" % len(res["specs"]))
    w.append("")
    for spid, key, why in res["specs"]:
        w.append("- %d %s: %s" % (spid, key, why))
    if not res["specs"]:
        w.append("- every spec id is in the talent data and has top-player data")
    w.append("")
    doubt = sorted({sid for _l, _o, sid in res["unknown"]})
    if doubt:
        w.append("## In game: what the client calls them")
        w.append("")
        w.append("Read-only. Type each line in chat; an id the game no longer knows prints nil. Only this check says an id is gone.")
        w.append("")
        for line in run_lines(doubt):
            w.append("    " + line)
        w.append("")
    w.append("## Not checked")
    w.append("")
    w.append("- item ids (%s): an item id isn't a spell id; check the names in game" % ", ".join(str(i) for i in res["items"]))
    w.append("- the tank lists' notPressed entries: never pressed, by design (checked against the offline data only)")
    return "\n".join(w) + "\n"


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--cache", default=str(CACHE))
    ap.add_argument("--trait", default=str(TRAIT))
    ap.add_argument("--addon", default=str(gamelists.ADDON))
    ap.add_argument("--out", default=None)
    a = ap.parse_args(argv)
    if not Path(a.cache).exists():
        print("No build cache at %s: run a build first (task 17), or pass --cache." % a.cache)
        return 2
    lists = gamelists.load(a.addon)
    bundle = json.loads(Path(a.cache).read_text(encoding="utf-8"))
    rows, build = td.parse_trait_data(a.trait)
    talents, specs = talent_ids(rows)
    res = check(lists, cast_ids(bundle), talents, specs)
    text = report(res, names(a.addon, rows), Path(a.cache).name, build)
    if a.out:
        Path(a.out).write_text(text, encoding="utf-8")
        print("wrote %s: %d never cast, %d not in the offline data, %d can't be pressed" % (a.out, len(res["never"]), len(res["unknown"]), len(res["cant"])))
    else:
        sys.stdout.write(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
