#!/usr/bin/env python3
"""Check the model against real logs before trusting it.

For one encounter, this picks ONE solid log per class / spec / hero tree
and prints every spell id that player cast, with what Hindsight would
make of it. A human reads the report next to the log and confirms each
line, or finds the line that is wrong. Nothing here writes to the
reference data or the build cache.

    py validate_logs.py --encounter 3492
    py validate_logs.py --encounter 3492 --class Evoker --spec Preservation
    py validate_logs.py --encounter 3492 --cache "%USERPROFILE%\\.blueprint_cache\\build_25_1_1e360b32f3.json"

WHAT "ONE SOLID LOG" MEANS HERE
    The highest-ranked parse on that hero tree whose casts could be read.
    With --cache, the highest-ranked parse from a player who is NOT in the
    reference cohort - a holdout, never used to build what it is checked
    against. Without --cache, cohort membership is reported as unknown
    rather than guessed.

WHAT EACH CAST ID IS CALLED
    press            counted as the player's own decision
    logged with X    in THIS log, lands in the same millisecond straight
                     after X for >=95% of its casts and never outnumbers X:
                     one press, two ids (the step 2b-A rule, one log's worth)
    triggered        lands in the same millisecond after some other cast
                     for >=95% of its casts, with no single partner
    too few to tell  under LINK_MIN_CASTS casts in this log that would
                     otherwise read as linked or triggered: a coincidence
                     at this size, never counted as a disagreement
    over 20/min      over DERIVED_MIN_CPM casts a minute: a spawned unit,
                     a per-tick id, or a real press on a fast GCD - look

    These describe ONE log. The shipped classification is measured across
    the whole cohort; where the two disagree, the report says so, and that
    disagreement is exactly what a human should look at.

    Flags beside each line:
    not in reference   cast here, absent from the shipped reference
    outside field      rate outside the reference's middle 80%
    hero: <tree>       a hero talent spell of that tree (12.1 trait data)
    replaces / choice  a talent relation from 12.1 trait data

RESOURCES AT CAST
    One extra query per log asks Warcraft Logs for resources on cast
    events. The report states which fields came back, or the error. That
    is the evidence needed before resource-conditioned analysis is built;
    nothing else here depends on it.

Reports carry the log link and rank, not player names: the link is what
verification needs, and a name adds nothing to it.
"""
import argparse
import json
import os
import re
import sys
import time
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import blueprint_fetch as bf          # noqa: E402
import trait_data as td               # noqa: E402

LINK_SHARE = 0.95                     # same rule as classify_cast_links
FOLLOW_MIN = 5                        # casts before "always follows" means anything
RESOURCE_FIELDS = ("classResources", "hitPoints", "maxHitPoints",
                   "resourceActor", "attackPower", "spellPower", "armor")


# ---------------------------------------------------------------- Lua reader
class LuaReadError(ValueError):
    pass


def _skip_ws(s, i):
    n = len(s)
    while i < n:
        c = s[i]
        if c in " \t\r\n,;":
            i += 1
        elif s.startswith("--", i):
            j = s.find("\n", i)
            i = n if j < 0 else j + 1
        else:
            break
    return i


def read_lua_value(s, i=0):
    """Parse the subset of Lua the generator emits. Returns (value, next_i).

    Tables become dicts when any key is explicit, lists when every entry
    is positional. Keys: bare names, ["strings"], [numbers].
    """
    i = _skip_ws(s, i)
    c = s[i]
    if c == "{":
        return _read_table(s, i + 1)
    if c == '"':
        j, out = i + 1, []
        while s[j] != '"':
            if s[j] == "\\":
                out.append(s[j + 1])
                j += 2
            else:
                out.append(s[j])
                j += 1
        return "".join(out), j + 1
    m = re.compile(r"-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?").match(s, i)
    if m:
        t = m.group(0)
        return (float(t) if any(x in t for x in ".eE") else int(t)), m.end()
    for word, val in (("true", True), ("false", False), ("nil", None)):
        if s.startswith(word, i):
            return val, i + len(word)
    raise LuaReadError("unexpected %r at %d" % (s[i:i + 20], i))


def _read_table(s, i):
    items, keyed = [], False
    while True:
        i = _skip_ws(s, i)
        if s[i] == "}":
            break
        key = None
        if s[i] == "[":
            key, i = read_lua_value(s, i + 1)
            i = _skip_ws(s, i)
            if s[i] != "]":
                raise LuaReadError("expected ] at %d" % i)
            i = _skip_ws(s, i + 1)
            if s[i] != "=":
                raise LuaReadError("expected = at %d" % i)
            i += 1
        else:
            m = re.compile(r"([A-Za-z_][A-Za-z0-9_]*)\s*=(?!=)").match(s, i)
            if m:
                key, i = m.group(1), m.end()
        val, i = read_lua_value(s, i)
        if key is not None:
            keyed = True
        items.append((key, val))
    if not keyed:
        return [v for _, v in items], i + 1
    out, pos = {}, 1
    for k, v in items:
        if k is None:
            k, pos = pos, pos + 1
        out[k] = v
    return out, i + 1


def load_reference(artifact_path, encounter_id):
    """{ "Class:Spec": profile } for one encounter, from SpecData.lua."""
    text = Path(artifact_path).read_text(encoding="utf-8")
    head = 'NS.Reference.__byEncounter["%s"] =' % encounter_id
    at = text.find(head)
    if at < 0:
        return {}
    at = text.find("pairs({", at)
    if at < 0:
        return {}
    val, _ = read_lua_value(text, at + len("pairs("))
    return val if isinstance(val, dict) else {}


# ------------------------------------------------------------------- cohort
def cohort_names(cache_path, encounter_id, class_name, spec_name):
    """Player names the reference cohort used, from the build cache.

    WCL entries are recorded as "name|report|fight". Membership is by
    NAME: the same player on another night still shares the habits that
    shaped the reference, so they are not a holdout.
    Returns None when the cache cannot answer.
    """
    try:
        bundle = json.loads(Path(cache_path).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    acc = bundle.get("__acc_%s" % encounter_id)
    if not isinstance(acc, dict):
        return None
    def norm(x):
        return str(x or "").replace(" ", "").lower()
    names = set()
    found = False
    for spec in acc.values():
        if not isinstance(spec, dict):
            continue
        # Warcraft Logs spells some classes both ways ("Death Knight" /
        # "DeathKnight"); the cache keeps whichever it was given.
        if (norm(spec.get("class")) != norm(class_name)
                or norm(spec.get("spec")) != norm(spec_name)):
            continue
        found = True
        for who in spec.get("seen") or []:
            names.add(str(who).split("|", 1)[0])
    return names if found else None


def choose_logs(entries, entry_to_subtree, cohort, per_tree_tries=3):
    """[(subtree, [candidate entries in rank order], holdout_state)].

    holdout_state: "holdout" (player not in cohort), "in cohort" (every
    ranked player on the tree was used), or "unknown" (no cache).
    """
    psets = [bf.parse_entry_set(e) for e in entries]
    groups = bf.assign_hero_trees(psets, entry_to_subtree) if entry_to_subtree else {}
    out = []
    for sub, idxs in groups.items():
        ranked = [entries[i] for i in idxs]
        if cohort is None:
            out.append((sub, ranked[:per_tree_tries], "unknown"))
            continue
        outside = [e for e in ranked if e.get("name") not in cohort]
        if outside:
            out.append((sub, outside[:per_tree_tries], "holdout"))
        else:
            out.append((sub, ranked[:per_tree_tries], "in cohort"))
    return out


# ---------------------------------------------------------------- WCL extras
def ability_names(w, code):
    q = """
    query($code: String!) {
      reportData { report(code: $code) {
        masterData { abilities { gameID name } }
      } }
    }"""
    res = w.gql(q, {"code": code}) or {}
    rep = ((res.get("data") or {}).get("reportData") or {}).get("report") or {}
    out = {}
    for a in ((rep.get("masterData") or {}).get("abilities") or []):
        if a.get("gameID") is not None:
            out[int(a["gameID"])] = a.get("name") or ""
    return out


def probe_resources(w, code, fight, src):
    """Which resource fields Warcraft Logs returns on cast events."""
    q = """
    query($code: String!, $start: Float!, $end: Float!, $src: Int!) {
      reportData { report(code: $code) {
        events(dataType: Casts, sourceID: $src, startTime: $start,
               endTime: $end, limit: 25, includeResources: true) { data }
      } }
    }"""
    try:
        res = w.gql(q, {"code": code, "start": fight["startTime"],
                        "end": fight["endTime"], "src": src}) or {}
    except Exception as exc:                              # noqa: BLE001
        return {"ok": False, "error": "%s: %s" % (type(exc).__name__, exc)}
    if res.get("errors"):
        return {"ok": False, "error": str(res["errors"])[:300]}
    ev = (((res.get("data") or {}).get("reportData") or {}).get("report")
          or {}).get("events") or {}
    data = ev.get("data")
    if isinstance(data, str):
        data = json.loads(data)
    casts = [e for e in (data or []) if bf.WCL.is_cast_event(e)]
    if not casts:
        return {"ok": False, "error": "no cast events came back"}
    fields = sorted({k for e in casts for k in e if k in RESOURCE_FIELDS})
    sample = next((e.get("classResources") for e in casts
                   if e.get("classResources")), None)
    return {"ok": bool(fields), "fields": fields, "sample": sample,
            "error": None if fields else "cast events carried no resource fields"}


# ------------------------------------------------------------ classification
# Fewer casts than this in ONE log and a same-millisecond partner is a
# coincidence, not a link: Ula'tek validation flagged Skull Bash, Holy Word:
# Chastise and Healthstone - one or two casts each - as disagreeing with the
# cohort. Such ids read "too few to tell" and are never a disagreement.
LINK_MIN_CASTS = 5


def classify_log(cpm, cofire, names, spec_key, ref_prof, spell_hero,
                 hero_names, relations, trans=None):
    """One row per cast id in this log."""
    # prev -> next cast counts, to spot an id that always comes straight
    # after one other id without sharing its millisecond (Verdant
    # Embrace's heal id lands after the leap). Evidence only: no reading
    # changes because of it.
    follows = {}
    for a, row in (trans or {}).items():
        for b, c in (row or {}).items():
            follows.setdefault(int(b), {})[int(a)] = int(c)
    n = {int(k): int(v) for k, v in (cofire.get("n") or {}).items()}
    after = {int(b): {int(a): int(c) for a, c in (row or {}).items()}
             for b, row in (cofire.get("after") or {}).items()}
    anyc = {int(k): int(v) for k, v in (cofire.get("any") or {}).items()}
    ref_cpm = {int(k): float(v) for k, v in ((ref_prof or {}).get("cpm") or {}).items()}
    dist = {int(k): v for k, v in ((ref_prof or {}).get("cpmDist") or {}).items()}
    links = (ref_prof or {}).get("castLinks") or {}
    ref_echo = {int(k): int(v) for k, v in (links.get("echo") or {}).items()}
    ref_trig = {int(x) for x in (links.get("triggered") or [])}
    rel_note = {}
    for kind in ("replacement", "override", "choice"):
        for a, b in relations.get(kind) or []:
            word = {"replacement": "replaces", "override": "overrides",
                    "choice": "choice with"}[kind]
            rel_note.setdefault(int(a), []).append((word, int(b)))
            if kind == "choice":
                rel_note.setdefault(int(b), []).append((word, int(a)))

    def nm(x):
        return names.get(x) or ("spell %d" % x)

    rows = []
    for sid_raw, rate in (cpm or {}).items():
        sid = int(sid_raw)
        cnt = n.get(sid, 0)
        verdict, partner, share = "press", None, None
        if cnt:
            best = max((after.get(sid) or {}).items(), key=lambda kv: kv[1],
                       default=None)
            if best and best[1] >= LINK_SHARE * cnt and cnt <= n.get(best[0], 0):
                verdict, partner, share = "logged with", best[0], best[1] / cnt
            elif anyc.get(sid, 0) >= LINK_SHARE * cnt:
                verdict, share = "triggered", anyc[sid] / cnt
            if verdict != "press" and cnt < LINK_MIN_CASTS:
                verdict, partner, share = "too few to tell", None, None
        if verdict == "press" and rate > bf.DERIVED_MIN_CPM:
            # Could be a pet, a per-tick id - or a real press on a fast
            # GCD (Discipline's Void Blast at 26/min). A reason to look.
            verdict = "over 20/min - check"
        flags = []
        if ref_prof is not None and sid not in ref_cpm:
            flags.append("not in reference")
        d = dist.get(sid)
        if isinstance(d, list) and len(d) >= 5 and (rate < d[0] or rate > d[4]):
            flags.append("outside field (%.1f-%.1f)" % (d[0], d[4]))
        # At least FOLLOW_MIN casts: the second live run printed "Time
        # Spiral always follows Twin Flame" on a single cast.
        if verdict == "press" and cnt >= FOLLOW_MIN:
            prev = max((follows.get(sid) or {}).items(), key=lambda kv: kv[1],
                       default=None)
            if prev and prev[1] >= LINK_SHARE * cnt and n.get(prev[0], 0) >= cnt:
                flags.append("always follows %s (not the same ms)" % nm(prev[0]))
        sub = spell_hero.get(sid)
        if sub:
            flags.append("hero: %s" % hero_names.get(sub, sub))
        for word, other in rel_note.get(sid, []):
            flags.append("%s %s" % (word, nm(other)))
        shipped = None
        if sid in ref_echo:
            shipped = "logged with %s" % nm(ref_echo[sid])
        elif sid in ref_trig:
            shipped = "triggered"
        elif sid in ref_cpm:
            shipped = "press"
        here = verdict if verdict != "logged with" else "logged with %s" % nm(partner)
        if shipped and shipped != here and verdict != "too few to tell" and not (
                shipped == "press" and verdict == "over 20/min - check"):
            flags.append("DISAGREES with shipped: %s" % shipped)
        rows.append({
            "id": sid, "name": nm(sid), "count": cnt, "cpm": round(rate, 2),
            "verdict": verdict, "partner": partner,
            "partner_name": nm(partner) if partner else None,
            "share": round(share, 3) if share is not None else None,
            "ref_cpm": ref_cpm.get(sid), "flags": flags,
        })
    ref_only = []
    for sid, r in sorted(ref_cpm.items(), key=lambda kv: -kv[1]):
        if sid not in {row["id"] for row in rows}:
            ref_only.append({"id": sid, "name": nm(sid), "ref_cpm": r})
    rows.sort(key=lambda r: -r["cpm"])
    return rows, ref_only


# ------------------------------------------------------------------ report
def render_markdown(meta, rows, ref_only, resources):
    L = []
    L.append("# %s - %s %s (%s)" % (meta["encounter_name"], meta["spec"],
                                     meta["class"], meta["hero"]))
    L.append("")
    L.append("Log: %s  " % meta["link"])
    L.append("Rank %s on this tree - %s (reference: %s) - fight %.0fs - %s  " % (
        meta["rank"], meta["difficulty"], meta.get("reference_difficulty", "unknown"),
        meta["duration"], meta["holdout"]))
    L.append("Reference: %s  " % meta["reference"])
    res = resources or {}
    L.append("Resources on cast events: %s" % (
        ", ".join(res.get("fields") or []) if res.get("ok")
        else "not available (%s)" % res.get("error")))
    L.append("")
    L.append("| id | ability | casts | per min | ref per min | reading | flags |")
    L.append("|---:|---|---:|---:|---:|---|---|")
    for r in rows:
        reading = r["verdict"]
        if r["verdict"] == "logged with":
            reading = "logged with %s (%d%%)" % (r["partner_name"], round(100 * r["share"]))
        elif r["verdict"] == "triggered":
            reading = "triggered (%d%%)" % round(100 * r["share"])
        L.append("| %d | %s | %d | %.2f | %s | %s | %s |" % (
            r["id"], r["name"].replace("|", "/"), r["count"], r["cpm"],
            "%.2f" % r["ref_cpm"] if r["ref_cpm"] is not None else "-",
            reading, "; ".join(r["flags"])))
    if ref_only:
        L.append("")
        L.append("In the reference but not cast in this log:")
        L.append("")
        for x in ref_only:
            L.append("- %s (%d) - reference %.2f/min" % (x["name"], x["id"], x["ref_cpm"]))
    L.append("")
    return "\n".join(L)


def safe(s):
    return re.sub(r"[^A-Za-z0-9]+", "_", str(s)).strip("_")


# -------------------------------------------------------------------- main
def validate_spec(w, enc, enc_name, class_name, spec_name, args, ref_all,
                  spell_hero, out_dir, summary, fallback_names=None):
    key = "%s:%s" % (class_name, spec_name)
    metric = bf.metric_for(class_name, spec_name)
    entries, diff_used = [], None
    ref_prof = ref_all.get(key)
    ref_diff = (ref_prof or {}).get("difficulty")
    # SAME DIFFICULTY AS THE REFERENCE. The first live run checked a
    # mythic log against a heroic reference and flagged the rank-1
    # player outside the field on 13 of 30 abilities; Frost, where both
    # were mythic, flagged 2. Unless --difficulty is given, use the one
    # the shipped reference was built from.
    if args.difficulty:
        order = [args.difficulty] + (["heroic"] if args.difficulty == "mythic" else [])
    elif ref_diff in bf.WCL.DIFF:
        order = [ref_diff]
    else:
        order = ["mythic", "heroic"]
    for diff in order:
        # Through spec_top_variants, as the build does: the rankings query
        # wants "DeathKnight" / "BeastMastery", and calling spec_top with
        # the spaced names returned nothing for seven specs on the first
        # full run.
        entries, _cn, _sn = w.spec_top_variants(
            enc, class_name, spec_name, n=args.depth,
            metric=metric, difficulty=bf.WCL.DIFF.get(diff))
        if len(entries) >= 2:
            diff_used = diff
            break
    if not entries:
        summary.append({"spec": key, "hero": "-", "status": "no rankings"})
        return
    enc_name = getattr(w, "last_encounter_name", None) or enc_name
    cohort = (cohort_names(args.cache, enc, class_name, spec_name)
              if args.cache else None)
    picks = choose_logs(entries, bf.TRAIT_ENTRY_SUBTREE, cohort)
    if not picks:
        summary.append({"spec": key, "hero": "-",
                        "status": "no parse placed on a hero tree"})
        return
    for sub, candidates, holdout in picks:
        hero = td.HERO_TREE_NAMES.get(sub, str(sub))
        done = False
        for entry in candidates:
            cof = {}
            got = bf.fetch_casts_for(w, entry, cofire_out=cof)
            seq, cpm, dur = got[0], got[1], got[3]
            if not seq:
                continue
            rep = entry.get("report") or {}
            code, fid = rep.get("code"), rep.get("fightID")
            names = ability_names(w, code)
            fight, details = w.combatant_info(code, fid, quiet=True)
            src = w.resolve_source_id(details, entry.get("name"),
                                      entry.get("class") or entry.get("type"))
            resources = (probe_resources(w, code, fight, src)
                         if (fight and src and not args.no_resources) else None)
            merged_names = dict(fallback_names or {})
            merged_names.update(names)
            rows, ref_only = classify_log(
                cpm, cof, merged_names, key, ref_prof, spell_hero,
                td.HERO_TREE_NAMES,
                bf.TRAIT_SPELL_RELATIONS.get(key) or {}, trans=got[2])
            rank = entries.index(entry) + 1
            meta = {
                "encounter": enc, "encounter_name": enc_name,
                "class": class_name, "spec": spec_name, "hero": hero,
                "link": "https://www.warcraftlogs.com/reports/%s#fight=%s" % (code, fid),
                "rank": rank, "difficulty": diff_used, "duration": dur or 0,
                "reference_difficulty": ref_diff or "unknown",
                "holdout": {"holdout": "holdout (player not in the reference)",
                            "in cohort": "IN the reference cohort - not a holdout",
                            "unknown": "cohort membership unknown (no --cache)"}[holdout],
                "reference": ("%d reference abilities" % len((ref_prof or {}).get("cpm") or {})
                              if ref_prof else "none shipped for this spec"),
            }
            base = out_dir / ("%s_%s_%s" % (safe(class_name), safe(spec_name), safe(hero)))
            base.with_suffix(".md").write_text(
                render_markdown(meta, rows, ref_only, resources), encoding="utf-8")
            base.with_suffix(".json").write_text(json.dumps(
                {"meta": meta, "rows": rows, "referenceOnly": ref_only,
                 "resources": resources}, indent=1), encoding="utf-8")
            summary.append({
                "spec": key, "hero": hero, "status": "ok", "holdout": holdout,
                "link": meta["link"], "ids": len(rows),
                "not_in_ref": sum(1 for r in rows if "not in reference" in r["flags"]),
                "disagree": sum(1 for r in rows
                                if any(f.startswith("DISAGREES") for f in r["flags"])),
                "outside": sum(1 for r in rows
                               if any(f.startswith("outside field") for f in r["flags"])),
                "resources": (resources or {}).get("ok"),
                "file": base.with_suffix(".md").name,
            })
            done = True
            break
        if not done:
            summary.append({"spec": key, "hero": hero,
                            "status": "no readable cast log in %d tries" % len(candidates)})
        time.sleep(args.pause)


def write_summary(out_dir, enc, enc_name, summary):
    L = ["# Validation - %s (%s)" % (enc_name, enc), "",
         "One log per class / spec / hero tree. Open each file beside its log.", "",
         "| spec | hero tree | status | holdout | ids | not in ref | disagree | outside field | resources | report |",
         "|---|---|---|---|---:|---:|---:|---:|---|---|"]
    for s in summary:
        L.append("| %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |" % (
            s["spec"], s["hero"], s["status"], s.get("holdout", "-"),
            s.get("ids", "-"), s.get("not_in_ref", "-"), s.get("disagree", "-"),
            s.get("outside", "-"),
            {True: "yes", False: "no", None: "-"}[s.get("resources")],
            s.get("file", "-")))
    (out_dir / "SUMMARY.md").write_text("\n".join(L) + "\n", encoding="utf-8")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--encounter", type=int, required=True)
    ap.add_argument("--class", dest="class_name")
    ap.add_argument("--spec", dest="spec_name")
    ap.add_argument("--difficulty", default=None,
                    choices=sorted(bf.WCL.DIFF),
                    help="default: whatever the shipped reference was built from")
    ap.add_argument("--depth", type=int, default=100,
                    help="ranked parses read per spec (the build offers 100)")
    ap.add_argument("--cache", help="build cache JSON, to choose holdout logs")
    ap.add_argument("--artifact", default=str(
        Path("C:/Program Files (x86)/World of Warcraft/_retail_/Interface"
             "/AddOns/Hindsight/SpecData.lua")))
    ap.add_argument("--out", default="validation")
    ap.add_argument("--pause", type=float, default=0.3)
    ap.add_argument("--no-resources", action="store_true")
    args = ap.parse_args(argv)

    cid, secret = os.environ.get("WCL_CLIENT_ID"), os.environ.get("WCL_CLIENT_SECRET")
    if not cid or not secret:
        print("Set WCL_CLIENT_ID and WCL_CLIENT_SECRET in this window first.")
        return 2
    bf.load_trait_data(str(Path(__file__).with_name("trait_data.inc")))
    rows, _ = td.parse_trait_data(str(Path(__file__).with_name("trait_data.inc")))
    spell_hero = td.spell_hero_map(rows)
    # Names for ids this log never cast (reference-only lines read
    # "spell 153595" otherwise). The log's own names still win.
    fallback_names = {}
    for r in rows:
        if r.get("id_spell") and r.get("name"):
            fallback_names.setdefault(int(r["id_spell"]), r["name"])
    try:
        ref_all = load_reference(args.artifact, args.encounter)
    except (OSError, LuaReadError) as exc:
        print("Could not read the reference (%s); continuing without it." % exc)
        ref_all = {}
    w = bf.WCL(cid, secret)
    # LOG IN FIRST. Without a token every query goes out as "Bearer None"
    # and Warcraft Logs answers with a 404 page, not an auth error - which
    # is how the first live run produced nothing but "Not Found".
    if not w.authenticate():
        print("Could not log in to Warcraft Logs. Check WCL_CLIENT_ID and"
              " WCL_CLIENT_SECRET in this window.")
        return 2
    w.check_rate_limit()
    specs = sorted(set(td.SPEC_ID_NAMES.values()))
    if args.class_name:
        specs = [s for s in specs if s[0].lower() == args.class_name.lower()]
    if args.spec_name:
        specs = [s for s in specs if s[1].lower() == args.spec_name.lower()]
    if not specs:
        print("No spec matches --class/--spec.")
        return 2
    enc_name = str(args.encounter)
    out_dir = Path(args.out) / safe("%s" % args.encounter)
    out_dir.mkdir(parents=True, exist_ok=True)
    summary = []
    for class_name, spec_name in specs:
        print("-- %s %s" % (spec_name, class_name))
        validate_spec(w, args.encounter, enc_name, class_name, spec_name, args,
                      ref_all, spell_hero, out_dir, summary,
                      fallback_names=fallback_names)
        enc_name = w.last_encounter_name if getattr(w, "last_encounter_name", None) else enc_name
    write_summary(out_dir, args.encounter, enc_name, summary)
    print("\nWrote %d report(s) to %s" % (sum(1 for s in summary if s["status"] == "ok"),
                                          out_dir.resolve()))
    print("Start with %s" % (out_dir / "SUMMARY.md").resolve())
    return 0


if __name__ == "__main__":
    sys.exit(main())
