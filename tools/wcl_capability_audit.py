#!/usr/bin/env python3
"""Audit the Warcraft Logs schema for the data Hindsight cares about.

  py wcl_capability_audit.py                 read wcl_schema.json, report
  py wcl_capability_audit.py --area talents   one area only
  py wcl_capability_audit.py --md audit.md    also write a Markdown report
  py wcl_capability_audit.py --all-matches    do not truncate long areas

Entirely offline. It reads the JSON written by wcl_schema_dump.py and
never touches the network, so it costs no API budget and can be run as
often as you like.

WHY THIS EXISTS

Hindsight's hardest bugs have all been boundary problems: WoW's event
identity is not Warcraft Logs' identity is not Hindsight's comparison
identity. The hero-tree signature that turned out to be node ids rather
than entry ids is the same shape of mistake. Guessing which field holds
which identifier, from field names alone, is how those happen.

So this does not guess. It reports the exact type, field, GraphQL type
and Warcraft Logs' own description for everything that plausibly bears
on a capability, and leaves the judgement to a human reading it.

Nothing here modifies the addon, SpecData, or blueprint_fetch.
"""

import argparse
import json
import re
import sys
from pathlib import Path

DEFAULT_SCHEMA = "wcl_schema.json"

# Each area is (name, strong, weak).
#   strong  matched against the FIELD or TYPE name
#   weak    matched against the description only
#
# Two tiers because a field called `talentID` is certainly relevant and
# a field whose description merely mentions talents usually is not. The
# report keeps them apart rather than blending them into one ranked
# list, so a reader can see which is which.
AREAS = [
    ("identity", {
        "strong": [r"\bactor", r"sourceID", r"targetID", r"\bguid\b",
                   r"playerDetails", r"\bcharacter", r"\breport.*actor",
                   r"^id$", r"canonicalID", r"\bserver", r"\brealm"],
        "weak":   [r"\bactor\b", r"unique identifier", r"player"],
        "note": "The join key between a parse and a player. Hindsight "
                "needs the id that is stable across fights in one report "
                "and the one that is stable across reports.",
    }),
    ("talents", {
        "strong": [r"talent", r"heroTalent", r"subTree", r"specialization",
                   r"\bspec\b", r"loadout", r"\bnode", r"\bentry"],
        "weak":   [r"talent", r"hero talent", r"specialization"],
        "note": "THE CURRENT OPEN QUESTION. Hindsight matches hero "
                "signatures against C_Traits entry ids; the emitted "
                "signatures appear to be node ids. Whatever WCL calls "
                "these, the exact field and its description decide "
                "whether the two sides can ever line up.",
    }),
    ("combatantinfo", {
        "strong": [r"combatantInfo", r"\bstats\b", r"\bgear\b", r"\bauras\b",
                   r"itemLevel", r"\bcovenant", r"\bconduit"],
        "weak":   [r"combatant", r"at the start of the fight"],
        "note": "The snapshot Hindsight builds reference profiles from.",
    }),
    ("casts", {
        "strong": [r"\bcast", r"abilityGameID", r"\bability\b", r"\bevents?\b",
                   r"spellID", r"\bsequence"],
        "weak":   [r"\bcast\b", r"ability used"],
        "note": "Openers, casts per minute, transitions. The identity "
                "problem lives here: whether abilityGameID is the raw "
                "id, the override, or something normalised by WCL.",
    }),
    ("auras", {
        "strong": [r"\baura", r"\bbuff", r"\bdebuff", r"\bstack"],
        "weak":   [r"aura", r"buff", r"debuff"],
        "note": "Uptime and proc windows - the things Hindsight "
                "currently declares invisible.",
    }),
    ("resources", {
        "strong": [r"resource", r"\bmana\b", r"\bpower\b", r"\benergy",
                   r"\brage\b", r"\bfocus\b", r"\bcombo"],
        "weak":   [r"resource", r"power type"],
        "note": "Not used today. Would let 'you capped a resource' become "
                "a finding.",
    }),
    ("deaths", {
        "strong": [r"\bdeath", r"\bdied", r"killingBlow", r"\bwipe",
                   r"deathEvents", r"\bres(urrect)?"],
        "weak":   [r"death", r"killing blow"],
        "note": "Survival compares against nothing today - it is entirely "
                "local. Reference death data would change that.",
    }),
    ("damage", {
        "strong": [r"damage", r"\bDamageDone", r"\bDamageTaken", r"\bamount\b",
                   r"\bunmitigated", r"\babsorb", r"\boverkill"],
        "weak":   [r"damage"],
        "note": "Damage taken per ability is what Survival's timeline "
                "would need to compare a death against the field.",
    }),
    ("healing", {
        "strong": [r"healing", r"\bHealingDone", r"\bheal\b", r"overheal",
                   r"\babsorbed"],
        "weak":   [r"healing", r"overhealing"],
        "note": "The overheal reference. Confirm whether WCL's amount "
                "includes overhealing - Hindsight's own recorder had "
                "that exact bug.",
    }),
    ("defensives", {
        "strong": [r"defensive", r"mitigat", r"cooldown", r"\bimmun",
                   r"damageReduc", r"externals?"],
        "weak":   [r"defensive", r"mitigation", r"cooldown"],
        "note": "Whether the field's defensive usage is queryable at all. "
                "Hindsight currently infers this locally from cast "
                "history because the cooldown API is secret in combat.",
    }),
    ("gear", {
        "strong": [r"\bgear\b", r"\bitem", r"\benchant", r"\bgem",
                   r"\bbonusIDs?", r"\bslot\b", r"itemLevel", r"\bsetID"],
        "weak":   [r"equipped", r"enchant", r"gem"],
        "note": "Drives the BEFORE YOU PULL prep check.",
    }),
    ("encounters", {
        "strong": [r"encounter", r"\bboss", r"\bzone\b", r"\bdifficulty",
                   r"\bexpansion", r"\bpartition"],
        "weak":   [r"encounter", r"difficulty"],
        "note": "Encounter discovery and the mythic/heroic/normal ladder.",
    }),
    ("fights", {
        "strong": [r"\bfight", r"startTime", r"endTime", r"\bkill\b",
                   r"\bpercentage", r"\bbossPercentage", r"\bfightPercentage"],
        "weak":   [r"\bfight\b", r"pull"],
        "note": "Pull boundaries and durations. Hindsight's cast rates "
                "are per active minute, so fight timing has to be exact.",
    }),
    ("dungeonpulls", {
        "strong": [r"dungeonPull", r"\bkeystone", r"\bmythicPlus",
                   r"\baffix", r"\bbracket"],
        "weak":   [r"dungeon pull", r"keystone", r"mythic\+"],
        "note": "M+ is measured as whole-run totals, so per-pull structure "
                "is what would let trash and boss be separated.",
    }),
    ("npcs", {
        "strong": [r"\bnpc", r"\benemy", r"gameID", r"instanceCount",
                   r"\bmasterData"],
        "weak":   [r"\bnpc\b", r"enemy"],
        "note": "Naming what killed you, and telling adds from the boss.",
    }),
    ("positions", {
        "strong": [r"\bposition", r"\bcoordinate", r"\bmapID", r"\bfacing",
                   r"\b[xy]\b"],
        "weak":   [r"position", r"coordinate", r"map"],
        "note": "Not used today. Would turn 'four deaths at 1:33' into "
                "'four deaths at 1:33, all in the same place'.",
    }),
]


def type_name(t):
    """Render a wrapped type reference in GraphQL source syntax."""
    if not t:
        return "?"
    k = t.get("kind")
    if k == "NON_NULL":
        return type_name(t.get("ofType")) + "!"
    if k == "LIST":
        return "[" + type_name(t.get("ofType")) + "]"
    return t.get("name") or "?"


def load(path):
    p = Path(path)
    if not p.exists():
        print(f"  {p} does not exist.")
        print("  Run:  py wcl_schema_dump.py")
        sys.exit(2)
    return json.loads(p.read_text(encoding="utf-8"))


def collect(schema):
    """Flatten the schema into (type, field, gql type, description) rows."""
    rows = []
    for t in schema.get("types", []):
        name = t.get("name") or ""
        if name.startswith("__"):
            continue
        tdesc = (t.get("description") or "").replace("\n", " ").strip()
        for key in ("fields", "inputFields"):
            for f in t.get(key) or []:
                desc = (f.get("description") or "").replace("\n", " ").strip()
                if f.get("isDeprecated"):
                    desc = ("DEPRECATED: "
                            + (f.get("deprecationReason") or "").strip()
                            + " " + desc).strip()
                rows.append({
                    "type": name,
                    "type_desc": tdesc,
                    "field": f.get("name") or "",
                    "gql": type_name(f.get("type")),
                    "desc": desc,
                    "args": [a.get("name") for a in (f.get("args") or [])],
                    "deprecated": bool(f.get("isDeprecated")),
                })
    return rows


def audit(rows, areas, limit=None):
    out = {}
    for area, spec in areas:
        strong = [re.compile(p, re.I) for p in spec["strong"]]
        weak = [re.compile(p, re.I) for p in spec["weak"]]
        hits_strong, hits_weak = [], []
        for r in rows:
            # DIRECT means the FIELD is named for the thing.
            #
            # Matching strong patterns against the type name as well
            # swept in every field of any type whose name happened to
            # contain the word: `CharacterTalent.subTreeID` landed under
            # identity because the type contains "Character". A report
            # that pads each area with its neighbours' fields is one
            # nobody finishes reading.
            if any(p.search(r["field"]) for p in strong):
                hits_strong.append(r)
                continue
            # INDIRECT is everything that only mentions it - the type it
            # hangs off, or the prose. Kept, because a description like
            # "raw event data including abilityGameID" is exactly the
            # kind of pointer this audit exists to surface, but kept
            # separate so it cannot be mistaken for a named field.
            hay = f"{r['type']} {r['desc']}"
            if any(p.search(hay) for p in strong) \
                    or (r["desc"] and any(p.search(r["desc"]) for p in weak)):
                hits_weak.append(r)
        # Stable, readable ordering: by type then field, not by score. A
        # ranked list invites reading only the top of it, and the whole
        # point is to see everything that bears on the question.
        keyf = lambda r: (r["type"], r["field"])  # noqa: E731
        hits_strong.sort(key=keyf)
        hits_weak.sort(key=keyf)
        out[area] = {
            "note": spec.get("note", ""),
            "strong": hits_strong,
            "weak": hits_weak,
            "truncated": bool(limit) and (len(hits_strong) > limit),
        }
    return out


def render(result, limit=None, md=False):
    lines = []
    add = lines.append
    if md:
        add("# Warcraft Logs capability audit\n")
        add("Generated by `wcl_capability_audit.py` from the saved schema. "
            "Every row is the exact type, field, GraphQL type and Warcraft "
            "Logs' own description.\n")
        add("**Direct** rows are fields *named* for the thing. "
            "**Indirect** rows only mention it - in the type they hang "
            "off, or in the description - and are listed separately "
            "because a pointer in prose is not the same as a named "
            "field, but is often where the answer actually is.\n")

    for area, data in result.items():
        title = area.upper()
        if md:
            add(f"\n---\n\n## {title}\n")
            if data["note"]:
                add(f"> {data['note']}\n")
        else:
            add("")
            add("=" * 70)
            add(f"  {title}   ({len(data['strong'])} direct, "
                f"{len(data['weak'])} indirect)")
            add("=" * 70)
            if data["note"]:
                for ln in _wrap(data["note"], 66):
                    add("  " + ln)
                add("")

        if not data["strong"] and not data["weak"]:
            add("  nothing in the schema matched." if not md
                else "_Nothing in the schema matched._")
            continue

        for label, key in (("Direct", "strong"), ("Indirect", "weak")):
            rows = data[key]
            if not rows:
                continue
            shown = rows if not limit else rows[:limit]
            if md:
                add(f"\n**{label}** ({len(rows)})\n")
                add("| Type | Field | GraphQL type | Description |")
                add("| --- | --- | --- | --- |")
                for r in shown:
                    d = r["desc"].replace("|", "\\|") or "_(none)_"
                    args = ("(" + ", ".join(r["args"]) + ")") if r["args"] else ""
                    add(f"| `{r['type']}` | `{r['field']}{args}` "
                        f"| `{r['gql']}` | {d} |")
            else:
                add(f"  -- {label} ({len(rows)}) " + "-" * (50 - len(label)))
                for r in shown:
                    args = ("(" + ", ".join(r["args"]) + ")") if r["args"] else ""
                    add(f"    {r['type']}.{r['field']}{args}")
                    add(f"        : {r['gql']}")
                    if r["desc"]:
                        for ln in _wrap(r["desc"], 60):
                            add("          " + ln)
            if limit and len(rows) > limit:
                more = len(rows) - limit
                add(("_...and %d more (use --all-matches)_" % more) if md
                    else f"    ...and {more} more (use --all-matches)")
    return "\n".join(lines)


def _wrap(text, width):
    words, line, out = text.split(), "", []
    for w in words:
        if len(line) + len(w) + 1 > width:
            out.append(line)
            line = w
        else:
            line = (line + " " + w).strip()
    if line:
        out.append(line)
    return out


def main():
    ap = argparse.ArgumentParser(
        description="Audit the saved WCL schema for Hindsight's data needs.")
    ap.add_argument("--schema", default=DEFAULT_SCHEMA,
                    help=f"schema JSON to read (default: {DEFAULT_SCHEMA})")
    ap.add_argument("--area", action="append",
                    help="limit to one area; repeatable. "
                         "Areas: " + ", ".join(a for a, _ in AREAS))
    ap.add_argument("--all-matches", action="store_true",
                    help="do not truncate long areas")
    ap.add_argument("--md", help="also write a Markdown report to this path")
    args = ap.parse_args()

    schema = load(args.schema)
    rows = collect(schema)

    areas = AREAS
    if args.area:
        want = {a.lower() for a in args.area}
        areas = [(n, s) for n, s in AREAS if n.lower() in want]
        if not areas:
            print("  no such area. Known: "
                  + ", ".join(a for a, _ in AREAS))
            sys.exit(2)

    limit = None if args.all_matches else 25
    result = audit(rows, areas, limit=limit)

    print("=" * 70)
    print("  WARCRAFT LOGS CAPABILITY AUDIT")
    print("=" * 70)
    print(f"  schema   {args.schema}")
    print(f"  types    {len([t for t in schema.get('types', []) if not (t.get('name') or '').startswith('__')])}")
    print(f"  fields   {len(rows)}")
    print(render(result, limit=limit))

    if args.md:
        Path(args.md).write_text(render(result, limit=None, md=True),
                                 encoding="utf-8")
        print(f"\n  WROTE: {args.md}")

    print()
    print("  Read the DIRECT rows. This reports what exists and what")
    print("  Warcraft Logs says it means; it does not decide whether a")
    print("  field is the right one - that judgement needs a human who")
    print("  knows what Hindsight is trying to join it to.")


if __name__ == "__main__":
    main()
