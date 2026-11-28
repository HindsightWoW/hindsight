"""Talent spell relations, checked against the REAL trait_data.inc.

Not fixtures. A synthetic row proves the parser reads a row; it cannot
tell you that the file contains two different relationships under names
that suggest one, which is the thing that was actually wrong here.

The bug this file exists to stop: id_replace_spell and id_override_spell
were merged into a single flat map keyed by spell id. That map reported
67 entries, and 67 became the project's count of "authoritative
replacement pairs". It is 52 replacements surviving last-write-wins plus
15 overrides - a number produced entirely by the merge.
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import trait_data as td

failed = 0
ROWS, BUILD = td.parse_trait_data("trait_data.inc")


def check(label, got, want):
    global failed
    ok = got == want
    if not ok:
        failed += 1
    print("  %-4s %-52s got %-18s want %s"
          % ("ok" if ok else "FAIL", label, str(got)[:18], str(want)[:18]))


print("the file parses and knows its build")
check("build stamped", bool(BUILD), True)
check("rows read", len(ROWS) > 3000, True)

print("the two relationships are counted separately")
rep = td.talent_replacements(ROWS)
ov = td.talent_overrides(ROWS)
# 61 from 12.1.5.70391: Ice Cold (414658) now replaces Ice Block (45438).
check("replacement pairs", len(rep), 61)
check("override pairs", len(ov), 15)
# 52 + 15. Pinned so that if anyone re-flattens this, the number that
# comes back is recognisable as the old bug rather than as a new count.
byold = {p["old"] for p in rep}
check("keying by the replaced id would lose 8", len(rep) - len(byold), 8)

print("no pair points a spell at itself")
check("replacements", [p for p in rep if p["new"] == p["old"]], [])
check("overrides", [p for p in ov if p["talent"] == p["cast"]], [])
# Four rows in the file DO point a spell at itself - Avenging Wrath and
# Demoniac. Registering a == b is not a relationship, so they are
# dropped rather than emitted as no-ops the addon has to skip.
selfref = [r for r in ROWS
           if r.get("id_override_spell")
           and r["id_spell"] == r["id_override_spell"]]
check("and four such rows exist to drop", len(selfref), 4)

print("this file is talent choices, NOT cast identity")
# The distinction the whole design rests on. Void Blast reported as
# Smite is one player, one loadout, one press appearing under two ids -
# a measurement artefact, safe to fold. Shimmer against Blink is two
# players who chose differently, and folding it destroys the finding.
#
# If any of these ever DOES appear here, the semantics of the file have
# changed and the replacement relation may no longer be the right one.
ids = set()
for p in rep:
    ids.add(p["new"])
    ids.add(p["old"])
for p in ov:
    ids.add(p["talent"])
    ids.add(p["cast"])
for a, b, label in [(450983, 8092, "Void Blast / Mind Blast"),
                    (391403, 15407, "Mind Flay: Insanity"),
                    (450215, 585, "Void Blast / Smite"),
                    (1253593, 17, "Void Shield"),
                    (228260, 1242173, "Voidform / Void Volley")]:
    check("absent: " + label, (a in ids or b in ids), False)

print("spec ids resolve to the keys the profiles use")
check("Prot Paladin", td.spec_key(66), "Paladin:Protection")
check("Holy Paladin", td.spec_key(65), "Paladin:Holy")
check("Blood DK", td.spec_key(250), "Death Knight:Blood")
check("Devourer exists", td.spec_key(1480), "Demon Hunter:Devourer")
# Returns None rather than guessing: an unknown id means this table is
# older than the client data, and a wrong attribution is worse than a
# missing one.
check("unknown id is not guessed", td.spec_key(99999), None)
check("nonsense is not guessed", td.spec_key("banana"), None)

print("alternatives on one node all survive")
rel = td.spell_relations_by_spec(ROWS)
# Four separate Paladin talents replace Crusader Strike 35395. A map
# keyed by the replaced id keeps one of them.
pp = sorted(p for p in rel["Paladin:Protection"]["replacement"]
            if p[1] == 35395)
check("both Prot alternatives kept", pp, [[53595, 35395], [204019, 35395]])

print("class-wide rows expand across the class")
# Shimmer replaces Blink for every Mage spec. Expanding here means the
# addon does ONE lookup with no wildcard path to forget.
for spec in ("Mage:Arcane", "Mage:Fire", "Mage:Frost"):
    check(spec + " has Shimmer",
          [212653, 1953] in rel[spec]["replacement"], True)
# ...and does not leak to another class.
check("not on a Priest",
      any(p[0] == 212653 for p in rel["Priest:Holy"]["replacement"]), False)

print("spec-restricted rows stay on their spec")
# Holy Fire replaces Shadow Word: Pain for Holy Priest only.
check("Holy has it", [14914, 589] in rel["Priest:Holy"]["replacement"], True)
check("Shadow does not",
      any(p[0] == 14914
          for p in rel.get("Priest:Shadow", {}).get("replacement", [])),
      False)

print("every key matches a profile key")
# A key the addon never looks up is data that silently does nothing.
bad = [k for k in rel if k.count(":") != 1]
check("well-formed keys", bad, [])
# 36 specs have a replacement or an override; all 40 have choice-node
# alternatives, so the union is every spec in the game. Four specs
# appear here ONLY because of choice pairs - they had no relation at all
# before, which is to say the comparison had no way to tell a build
# difference from a rotation one for them.
check("every spec has some relation", len(rel), 40)
check("36 have a replacement or override",
      len([k for k, v in rel.items()
           if v.get("replacement") or v.get("override")]), 36)

print("choice-node alternatives are found from the node")
# The case that started this: Frost Mage's Blizzard is two spell ids,
# both named Blizzard, both on node 108864, differing only by
# selection_index. A live reference carried both - 0.8 and 1.9 casts a
# minute - so the field's Blizzard usage was split across two rows and
# one of them read as "you are missing 1.9/min" to whoever picked the
# other. Neither id declares a replacement or an override; nothing in
# those two fields could ever have caught it. The node says it outright.
cp = td.choice_pairs(ROWS)
blizzard = [p for p in cp if {p["a"], p["b"]} == {190356, 1248829}]
check("Blizzard pair found", len(blizzard), 1)
check("from one node", blizzard[0]["node"], 108864)
check("Frost only", blizzard[0]["specs"], [64])

print("rank splits are NOT alternatives")
# 40 nodes grant several spell ids under ONE name - three ids all called
# "Master of Warfare". Those are ranks of a single ability, not a choice
# between two, and calling them alternatives would invent a decision the
# player never made. node_type 2 is the filter.
names = [p for p in cp if p["a"] in (1269306, 1269307, 1269314)]
check("Master of Warfare not paired", names, [])
check("no pair shares one name",
      [p for p in cp
       if len({r["name"] for r in ROWS
               if r.get("id_spell") in (p["a"], p["b"]) and r.get("name")}) == 1
       and p["node"] in {r["id_node"] for r in ROWS
                         if td._to_int(r.get("node_type"), -1) == 1}], [])

print("a choice pair is never also a replacement")
# Registering the same two ids under two relations means the one that
# wins depends on iteration order, which is not a decision anyone made.
rel = td.spell_relations_by_spec(ROWS)
clash = 0
for key, v in rel.items():
    reps = {tuple(sorted(p)) for p in (v.get("replacement") or [])}
    for p in (v.get("choice") or []):
        if tuple(sorted(p)) in reps:
            clash += 1
check("no pair in both lists", clash, 0)

print("every spec gets its own alternatives")
check("all 40 specs covered",
      len([k for k, v in rel.items() if v.get("choice")]), 40)
check("Frost Mage has the Blizzard pair",
      any(sorted(p) == [190356, 1248829]
          for p in rel["Mage:Frost"]["choice"]), True)
check("a Priest does not",
      any(190356 in p for p in rel["Priest:Shadow"].get("choice", [])), False)

print("SPELL RELATION TESTS "
      + ("PASSED" if failed == 0 else "%d FAILED" % failed))
raise SystemExit(1 if failed else 0)
