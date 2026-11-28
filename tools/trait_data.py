#!/usr/bin/env python3
"""Parse SimulationCraft's generated talent tables into ground truth.

Hindsight currently GUESSES three things it does not have to guess:

  hero tree      inferred by clustering a parse's talents and looking
                 for overlap with known buckets
  spell identity inferred from a hand-maintained equivalence table plus
                 rate heuristics
  talent identity keyed on the localised talent NAME

All three are stated outright in the client data. SimulationCraft
extracts that data every patch and commits it under GPL-3.0, the same
licence Hindsight ships under, so it can be used directly.

trait_data.inc gives, per talent entry:

    id_trait_node_entry   stable identity, survives renames and locales
    id_spell              what the talent grants
    id_replace_spell      "id_spell replaces id_replace_spell"
    id_override_spell     "id_spell is overridden by id_override_spell"
    id_sub_tree           the HERO TREE this entry belongs to
    id_spec[4]            which specs can take it

The hero tree ids need no translation: SimC's hero_tree_e says
HERO_ARCHON = 19, and a live client reports the same 19 to the addon.
Same number space on both sides of the comparison.

BUILD STAMP. Every table here is extracted from one WoW build and goes
stale on patch day. A stale replacement map does not error - it folds
two spells that are no longer the same spell, silently, which is the
failure class this project exists to close. The build is parsed out of
the file header and carried through so a mismatch can be SEEN.
"""

import re

# ---------------------------------------------------------------------
# hero_tree_e, from simc engine/sc_enums.hpp.
#
# Kept as a literal rather than parsed, because the enum is a header and
# the .inc files are the only thing guaranteed to be regenerated per
# patch. If a new hero tree appears, its id still flows through - only
# the human-readable NAME would be missing, and the pipeline reports
# unknown ids rather than dropping them.
# ---------------------------------------------------------------------
HERO_TREE_NAMES = {
    18: "Voidweaver", 19: "Archon", 20: "Oracle",
    21: "Druid of the Claw", 22: "Wildstalker", 23: "Keeper of the Grove",
    24: "Elune's Chosen", 31: "San'layn", 32: "Rider of the Apocalypse",
    33: "Deathbringer", 34: "Fel-Scarred", 35: "Aldrachi Reaver",
    36: "Scalecommander", 37: "Flameshaper", 38: "Chronowarden",
    39: "Sunfury", 40: "Spellslinger", 41: "Frostfire", 42: "Sentinel",
    43: "Pack Leader", 44: "Dark Ranger", 48: "Templar", 49: "Lightsmith",
    50: "Herald of the Sun", 51: "Trickster", 52: "Fatebound",
    53: "Deathstalker", 54: "Totemic", 55: "Stormbringer", 56: "Farseer",
    57: "Soul Harvester", 58: "Hellcaller", 59: "Diabolist", 60: "Slayer",
    61: "Mountain Thane", 62: "Colossus", 64: "Conduit of the Celestials",
    65: "Shado-Pan", 66: "Master of Harmony", 124: "Annihilator",
    126: "Void-Scarred",
}

# Field order mirrors trait_data_t in engine/dbc/trait_data.hpp. The two
# 4-element spec arrays are collapsed to a single token before splitting
# so positions stay fixed.
_FIELDS = [
    "tree_index", "id_class", "id_trait_node_entry", "id_node",
    "max_ranks", "req_points", "id_trait_definition", "id_spell",
    "id_replace_spell", "id_override_spell", "row", "col",
    "selection_index", "name", "id_spec", "id_spec_starter",
    "id_sub_tree", "node_type",
]

_ROW = re.compile(r"^\s*\{\s*(.+?)\s*\},\s*$", re.M)
_ARRAY = re.compile(r"\{[^{}]*\}")
_BUILD = re.compile(r"wow build\s+([0-9.]+)", re.I)


class TraitDataError(RuntimeError):
    pass


def _split_row(raw):
    """Split one brace-row into fields, preserving the quoted name."""
    arrays = []

    def stash(m):
        arrays.append(m.group(0))
        return "\x00ARR%d\x00" % (len(arrays) - 1)

    flat = _ARRAY.sub(stash, raw)

    parts, buf, in_str = [], [], False
    for ch in flat:
        if ch == '"':
            in_str = not in_str
            buf.append(ch)
        elif ch == "," and not in_str:
            parts.append("".join(buf).strip())
            buf = []
        else:
            buf.append(ch)
    parts.append("".join(buf).strip())

    out = []
    for p in parts:
        m = re.fullmatch(r"\x00ARR(\d+)\x00", p)
        if m:
            nums = re.findall(r"-?\d+", arrays[int(m.group(1))])
            out.append([int(n) for n in nums])
        elif p.startswith('"'):
            out.append(p.strip('"'))
        else:
            out.append(p)
    return out


def _to_int(v, default=0):
    try:
        return int(str(v).strip())
    except (TypeError, ValueError):
        return default


# Numeric specialization id -> (class name, spec name), as the addon and
# Warcraft Logs spell them.
#
# NOT TYPED. Derived from two SimC generated files at build
# 12.1.0.69497 - sc_specialization_data.inc for the numbers and
# sc_spec_list.inc for the class grouping - by taking each class
# group's longest common token prefix as the class name. A wrong spec
# id here would attribute one spec's talent replacements to another,
# which is the silent-misattribution failure this project exists to
# remove, so no digit below was written by hand.
#
# Checked against every one of the 40 spec keys in the shipped
# SpecData.lua: all 40 resolve.
SPEC_ID_NAMES = {
    62   : ("Mage", "Arcane"),
    63   : ("Mage", "Fire"),
    64   : ("Mage", "Frost"),
    65   : ("Paladin", "Holy"),
    66   : ("Paladin", "Protection"),
    70   : ("Paladin", "Retribution"),
    71   : ("Warrior", "Arms"),
    72   : ("Warrior", "Fury"),
    73   : ("Warrior", "Protection"),
    102  : ("Druid", "Balance"),
    103  : ("Druid", "Feral"),
    104  : ("Druid", "Guardian"),
    105  : ("Druid", "Restoration"),
    250  : ("Death Knight", "Blood"),
    251  : ("Death Knight", "Frost"),
    252  : ("Death Knight", "Unholy"),
    253  : ("Hunter", "Beast Mastery"),
    254  : ("Hunter", "Marksmanship"),
    255  : ("Hunter", "Survival"),
    256  : ("Priest", "Discipline"),
    257  : ("Priest", "Holy"),
    258  : ("Priest", "Shadow"),
    259  : ("Rogue", "Assassination"),
    260  : ("Rogue", "Outlaw"),
    261  : ("Rogue", "Subtlety"),
    262  : ("Shaman", "Elemental"),
    263  : ("Shaman", "Enhancement"),
    264  : ("Shaman", "Restoration"),
    265  : ("Warlock", "Affliction"),
    266  : ("Warlock", "Demonology"),
    267  : ("Warlock", "Destruction"),
    268  : ("Monk", "Brewmaster"),
    269  : ("Monk", "Windwalker"),
    270  : ("Monk", "Mistweaver"),
    577  : ("Demon Hunter", "Havoc"),
    581  : ("Demon Hunter", "Vengeance"),
    1467 : ("Evoker", "Devastation"),
    1468 : ("Evoker", "Preservation"),
    1473 : ("Evoker", "Augmentation"),
    1480 : ("Demon Hunter", "Devourer"),
}


def spec_key(spec_id):
    """"Class:Spec" for a numeric spec id, or None if unknown.

    Returns None rather than guessing. An unrecognised spec id means
    this table is older than the client data, and a wrong attribution
    is worse than an absent one.
    """
    v = SPEC_ID_NAMES.get(_to_int(spec_id, 0))
    return "%s:%s" % v if v else None


def parse_trait_data(path):
    """Read trait_data.inc -> (rows, build_string).

    Rows are dicts keyed by the struct field names. Malformed rows are
    skipped rather than raising: SimC's generator changes shape
    occasionally, and losing one row is better than losing a rebuild.
    """
    with open(path, encoding="utf-8", errors="replace") as fh:
        text = fh.read()

    build = None
    m = _BUILD.search(text[:2000])
    if m:
        build = m.group(1)

    if "{ {" not in text:
        raise TraitDataError("%s does not look like a generated .inc" % path)
    body = text.split("{ {", 1)[1]

    rows, skipped = [], 0
    for raw in _ROW.findall(body):
        vals = _split_row(raw)
        if len(vals) != len(_FIELDS):
            skipped += 1
            continue
        row = dict(zip(_FIELDS, vals))
        for k in ("tree_index", "id_class", "id_trait_node_entry", "id_node",
                  "id_spell", "id_replace_spell", "id_override_spell",
                  "id_sub_tree", "node_type"):
            row[k] = _to_int(row[k])
        if not row["id_trait_node_entry"]:
            skipped += 1
            continue
        specs = row.get("id_spec") or []
        row["id_spec"] = [s for s in specs if s]
        rows.append(row)

    if not rows:
        raise TraitDataError("parsed 0 usable rows from %s" % path)
    return rows, build


# ---------------------------------------------------------------------
# derived tables
# ---------------------------------------------------------------------

def hero_tree_map(rows):
    """entry id -> hero sub_tree id, for entries that belong to one.

    Replaces talent-overlap clustering. An entry either belongs to a
    hero tree or it does not; there is nothing to infer.
    """
    return {r["id_trait_node_entry"]: r["id_sub_tree"]
            for r in rows if r["id_sub_tree"]}


def spell_hero_map(rows):
    """spell id -> hero sub_tree id.

    A spell granted by two different hero trees would make this
    ambiguous, so those are dropped rather than picking a winner: a
    wrong hero attribution is worse than an absent one.
    """
    seen, bad = {}, set()
    for r in rows:
        sid, sub = r["id_spell"], r["id_sub_tree"]
        if not sid or not sub:
            continue
        if sid in seen and seen[sid] != sub:
            bad.add(sid)
        seen[sid] = sub
    for sid in bad:
        seen.pop(sid, None)
    return seen


def talent_replacements(rows):
    """Talent-replaces-baseline pairs, scoped to the specs that can take
    them.

    id_spell is the talent; id_replace_spell is the baseline ability it
    stands in for - Shimmer for Blink, Impending Victory for Victory
    Rush, Devastator for Devastate.

    THIS IS A BUILD FACT, NOT AN IDENTITY FACT, and the distinction is
    the whole reason this replaced a single flat map. Two ids for one
    button because the client answers GetBaseSpell in combat and not out
    of it - Void Blast reported as Smite - is a measurement artefact:
    one player, one loadout, one press. Shimmer against Blink is two
    players who made different choices. Folding the first is a fix;
    folding the second destroys the finding.

    Nothing in this file is the first kind. Every one of the five
    runtime-override pairs the addon actually had to fix is absent from
    it, checked. So these pairs must never become SAME_ACTION
    relationships - they are the REPLACEMENT kind, surfaced and excluded
    from scoring, which lets the addon say "the field casts Blessed
    Hammer 12.1/min, you have Hammer of the Righteous in that slot"
    instead of either inventing a match or accusing someone of missing
    twelve casts a minute of a talent they did not take.

    Returns a list of dicts rather than a map keyed by the replaced id.
    A map loses data here: four separate Paladin talents replace
    Crusader Strike, and eight of the sixty pairs vanished to
    last-write-wins in the version that did that.
    """
    out, seen = [], set()
    for r in rows:
        new_id, old_id = r["id_spell"], r["id_replace_spell"]
        if not new_id or not old_id or new_id == old_id:
            continue
        key = (new_id, old_id)
        if key in seen:
            continue
        seen.add(key)
        out.append({
            "new": new_id, "old": old_id, "name": r.get("name") or "",
            "class": r.get("id_class") or 0,
            "specs": [s for s in (r.get("id_spec") or []) if s],
        })
    return out


def talent_overrides(rows):
    """Pairs where the TALENT's spell id is not the id that gets cast.

    Separate from talent_replacements and deliberately not merged with
    it. This is the same button under two ids for the same build -
    Fortifying Brew's talent entry is 388917 while the cast is 115203 -
    so it is an identity fact, and it is the one that could tell the
    addon a reference ability IS castable when IsPlayerSpell says no.
    Core.lua already records that failure against Void Volley: "a
    Voidweaver ability the client does not report through IsPlayerSpell
    and whose cast id is not the talent's spellID".

    Fifteen usable pairs, so it narrows that problem rather than solving
    it. Four rows point a spell at itself (Avenging Wrath, Demoniac) and
    are dropped: registering a == b is not a relationship.
    """
    out, seen = [], set()
    for r in rows:
        base, over = r["id_spell"], r["id_override_spell"]
        if not base or not over or base == over:
            continue
        key = (base, over)
        if key in seen:
            continue
        seen.add(key)
        out.append({
            "talent": base, "cast": over, "name": r.get("name") or "",
            "class": r.get("id_class") or 0,
            "specs": [s for s in (r.get("id_spec") or []) if s],
        })
    return out


def resolve_chain(replacements, spell_id, limit=8):
    """Follow a replacement chain to its end, tolerating cycles."""
    seen, cur = set(), spell_id
    for _ in range(limit):
        nxt = replacements.get(cur)
        if not nxt or nxt in seen:
            break
        seen.add(cur)
        cur = nxt
    return cur


def entry_name_map(rows):
    """entry id -> talent name, for display only.

    Names are labels, not identities: two talents can share a name and
    one talent can be renamed. Identity is the entry id; this exists so
    a human can read a diff.
    """
    return {r["id_trait_node_entry"]: r["name"]
            for r in rows if r.get("name")}


def summarise(rows, build=None):
    heroes = {}
    for r in rows:
        if r["id_sub_tree"]:
            heroes.setdefault(r["id_sub_tree"], 0)
            heroes[r["id_sub_tree"]] += 1
    repl = talent_replacements(rows)
    over = talent_overrides(rows)
    unknown = sorted(h for h in heroes if h not in HERO_TREE_NAMES)
    return {
        "build": build,
        "rows": len(rows),
        "hero_trees": len(heroes),
        "hero_entries": sum(heroes.values()),
        "replacements": len(repl),
        "talent_overrides": len(over),
        "unknown_hero_ids": unknown,
    }


if __name__ == "__main__":
    import sys
    if len(sys.argv) < 2:
        print("usage: trait_data.py <path to trait_data.inc>")
        raise SystemExit(2)
    rows, build = parse_trait_data(sys.argv[1])
    info = summarise(rows, build)
    for k, v in info.items():
        print("  %-18s %s" % (k, v))
    print("\n  sample replacements (talent -> baseline it stands in for):")
    for p in talent_replacements(rows)[:8]:
        specs = ", ".join(spec_key(s) or str(s) for s in p["specs"])
        print("    %7d -> %7d  %-24s %s"
              % (p["new"], p["old"], p["name"], specs or "class-wide"))
    print("\n  sample overrides (talent id -> id actually cast):")
    for p in talent_overrides(rows)[:6]:
        print("    %7d -> %7d  %s" % (p["talent"], p["cast"], p["name"]))


def choice_pairs(rows):
    """Abilities that are ALTERNATIVES on one choice node.

    Frost Mage's Blizzard is two spell ids - 190356 and 1248829 - both
    named Blizzard, both on node 108864, differing only by
    selection_index. Neither replaces the other; you pick one. A live
    reference carried both at 0.8 and 1.9 casts a minute, so the
    field's Blizzard usage was split across two rows, each understating
    it, and one of them reads as "you are missing 1.9/min" to every
    player who chose the other.

    Nothing in id_replace_spell or id_override_spell covers this: those
    rows declare no relationship at all. The node does.

    THESE ARE BUILD DIFFERENCES, so they are never same_action. Folding
    two options of a choice node claims a player's rates match the field
    when they are not pressing the same button. Surfaced and excluded is
    the honest answer: "the field casts X, you have Y in that slot,
    12 of 15 chose X."

    node_type 2 ONLY. 40 further nodes grant several spell ids under one
    name - three ids all called "Master of Warfare" - and those are rank
    splits of a single ability, not a choice between two. Treating them
    as alternatives would invent a decision the player never made. They
    are arguably same_action, which is a different relation and a
    different risk; left alone deliberately.
    """
    by_node = {}
    for r in rows:
        nid, sid = r.get("id_node"), r.get("id_spell")
        if not nid or not sid or _to_int(r.get("node_type"), -1) != 2:
            continue
        by_node.setdefault(nid, {}).setdefault(sid, r)
    out = []
    for nid, spells in by_node.items():
        ids = sorted(spells)
        if len(ids) < 2:
            continue
        for i in range(len(ids)):
            for j in range(i + 1, len(ids)):
                a, b = ids[i], ids[j]
                ra = spells[a]
                out.append({
                    "a": a, "b": b, "node": nid,
                    "name": ra.get("name") or "",
                    "class": ra.get("id_class") or 0,
                    "specs": [s for s in (ra.get("id_spec") or []) if s],
                })
    return out


def _class_names(rows):
    """class id -> class name, LEARNED from rows that carry both an
    id_class and an id_spec. Not a typed table: the mapping is already
    stated by the data, and restating it is a second source of truth."""
    out = {}
    for r in rows:
        cid = _to_int(r.get("id_class"), 0)
        if not cid:
            continue
        for s in (r.get("id_spec") or []):
            v = SPEC_ID_NAMES.get(_to_int(s, 0))
            if v:
                out.setdefault(cid, v[0])
    return out


def spell_relations_by_spec(rows):
    """Both relations, keyed by "Class:Spec" exactly as the profiles are.

    Class-wide rows are expanded across that class's specs rather than
    emitted under a wildcard. One shape means the addon does one lookup
    and there is no second code path to forget; the duplication is about
    thirty entries.

    Pairs are LISTS, not maps keyed by spell id. A map loses the case
    where one talent replaces two abilities, and it is how eight pairs
    disappeared from the old flat version without anyone noticing.
    """
    cls = _class_names(rows)
    by_class = {}
    for sid, (c, s) in SPEC_ID_NAMES.items():
        by_class.setdefault(c, []).append("%s:%s" % (c, s))

    def targets(p):
        keys = [spec_key(s) for s in p["specs"]]
        keys = [k for k in keys if k]
        if keys:
            return keys
        # No spec restriction: it applies to the whole class. An
        # unknown class id yields nothing rather than everything.
        return by_class.get(cls.get(_to_int(p["class"], 0)), [])

    out = {}
    for p in talent_replacements(rows):
        for k in targets(p):
            out.setdefault(k, {}).setdefault("replacement", []).append(
                [p["new"], p["old"]])
    for p in talent_overrides(rows):
        for k in targets(p):
            out.setdefault(k, {}).setdefault("override", []).append(
                [p["talent"], p["cast"]])
    # A pair already stated as a replacement is not also a choice. Both
    # would register the same relation twice, and the second write would
    # be indistinguishable from the first - so which fact the addon is
    # acting on would depend on iteration order.
    for p in choice_pairs(rows):
        pair = [p["a"], p["b"]]
        for k in targets(p):
            reps = out.get(k, {}).get("replacement") or []
            if pair in reps or [p["b"], p["a"]] in reps:
                continue
            out.setdefault(k, {}).setdefault("choice", []).append(pair)
    for k in out:
        for kind in out[k]:
            out[k][kind].sort()
    return out
