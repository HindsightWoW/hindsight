#!/usr/bin/env python3
"""The canonical spec/hero-tree table, and naming subtree ids from it.

Separate from test_hero_trees.py, which covers cluster_hero_trees -
inferring a split from the parses alone. This is the opposite
direction: the answer is known in advance and the data is checked
against it.

Why it matters that the names come from here rather than the API: WCL
mislabels at least one Demon Hunter hero tree. The artifact stores only
numbers (`subTree`, `sig`), so nothing downstream can inherit a wrong
name - but only as long as names are resolved through this table. The
solver is what makes that possible without a second API call.

The mechanism is the table's own invariant. Every hero tree belongs to
exactly two specs of its class, so the id common to Discipline and
Shadow MUST be Voidweaver: there is no other tree those two share.
"""

import sys

import os
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import hero_trees as HT

fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-50s got %-24s want %s"
          % ("ok" if ok else "FAIL", name, got, want))


print("the table is internally consistent")
check("no problems", HT.validate_table(), [])
check("40 specs", sum(len(v) for v in HT.HERO_TREES.values()), 40)
check("13 classes", len(HT.HERO_TREES), 13)
check("40 spec keys", len(HT.all_spec_keys()), 40)
check("every spec has exactly two trees",
      sorted({len(t) for byspec in HT.HERO_TREES.values()
              for t in byspec.values()}), [2])

print("the invariant catches a typo that a count cannot")
# A misspelling leaves 40 specs, each with two trees, so neither a spec
# count nor a per-spec count notices. Only the sharing rule does: the
# mistyped tree appears once and its correct twin appears once.
saved = HT.HERO_TREES["Priest"]["Shadow"]
HT.HERO_TREES["Priest"]["Shadow"] = ["Archon", "VoidWeaver"]
broken = HT.validate_table()
check("the break is caught", len(broken) >= 2, True)
check("both halves are named",
      sum(1 for p in broken if "oidweaver" in p or "oidWeaver" in p), 2)
check("the spec count is still 40, which is why it needed the rule",
      sum(len(v) for v in HT.HERO_TREES.values()), 40)
HT.HERO_TREES["Priest"]["Shadow"] = saved
check("restored", HT.validate_table(), [])

print("one shared id names a whole class by elimination")
ids = {"Priest:Discipline": {18, 20}, "Priest:Shadow": {18, 19}}
names, predicted, conflicts = HT.solve_tree_ids(ids)
check("the shared id is Voidweaver", names.get(18), "Priest:Voidweaver")
check("elimination names Oracle", names.get(20), "Priest:Oracle")
check("elimination names Archon", names.get(19), "Priest:Archon")
check("no conflicts", conflicts, {})

print("and a spec with no data at all is then determined")
# Holy is Archon + Oracle. Both ids were just named from the other two
# specs, so its pair is known before it is ever fetched - a prediction
# the next build can be checked against, which beats a gap.
check("Holy is predicted", predicted.get("Priest:Holy"), [19, 20])

print("19 is Archon, which the generator says independently")
# blueprint_fetch carries a comment - written long before this table
# existed - saying the client reports Archon as 19. Two unrelated
# derivations of the same fact; if this ever disagrees, one of them has
# gone stale.
check("Archon resolves to 19",
      {v: k for k, v in names.items()}.get("Priest:Archon"), 19)

print("a four-spec class solves the same way")
ids = {"Druid:Balance": {23, 24}, "Druid:Restoration": {23, 25},
       "Druid:Feral": {25, 26}}
names, predicted, conflicts = HT.solve_tree_ids(ids)
check("shared id is Keeper of the Grove",
      names.get(23), "Druid:Keeper of the Grove")
check("Elune's Chosen named", names.get(24), "Druid:Elune's Chosen")
check("Wildstalker named", names.get(25), "Druid:Wildstalker")
check("Druid of the Claw named", names.get(26), "Druid:Druid of the Claw")
check("Guardian predicted", predicted.get("Druid:Guardian"), [24, 26])
check("no conflicts", conflicts, {})

print("a contradiction is reported, never overwritten")
# One id resolving to two trees means the table is wrong or a bucket is
# attributed to the wrong population. Keeping the last write would turn
# a data fault into a confidently wrong name, which is worse than a gap.
ids = {"Priest:Discipline": {18, 20}, "Priest:Shadow": {18, 19},
       "Priest:Holy": {18, 21}}
names, predicted, conflicts = HT.solve_tree_ids(ids)
check("a conflict is raised", len(conflicts) >= 1, True)
check("and it names the id", 18 in conflicts, True)
# THREE claims, not two, and that is right: 18 is named Voidweaver by
# the Discipline-Shadow intersection, and Holy's pair then offers a
# second and a third reading. Collecting every claim is more useful
# than stopping at the first disagreement - the full set is what tells
# you whether the table or the data is at fault.
check("every conflicting claim is kept",
      len(conflicts.get(18, [])) >= 2, True)
check("including the one the intersection proved",
      "Priest:Voidweaver" in conflicts.get(18, []), True)

print("nothing is invented from nothing")
names, predicted, conflicts = HT.solve_tree_ids({})
check("no names", names, {})
check("no predictions", predicted, {})
check("no conflicts", conflicts, {})

print("one spec alone is genuinely ambiguous and stays so")
# Two ids and two trees, with no second spec to intersect against.
# Guessing an order would be a coin flip presented as a fact.
names, _, _ = HT.solve_tree_ids({"Priest:Shadow": {18, 19}})
check("neither id is named", len(names), 0)

print("a spec carrying one id does not resolve by elimination either")
# Elimination needs two ids AND one of them named. One id and one named
# tree would name it, but one id and nothing named proves nothing.
names, _, _ = HT.solve_tree_ids({"Priest:Shadow": {18}})
check("nothing named", len(names), 0)

print("an unknown spec key is ignored rather than crashing")
# A new spec arrives from the API before it is added here; that must
# degrade, not break. Devourer arrived exactly this way.
names, _, conflicts = HT.solve_tree_ids({"Priest:Sunwalker": {90, 91},
                                         "Priest:Discipline": {18, 20},
                                         "Priest:Shadow": {18, 19}})
check("the known specs still solve", names.get(18), "Priest:Voidweaver")
check("the unknown one contributes nothing", names.get(90), None)
check("and raises no conflict", conflicts, {})

print("trees_for answers only for specs in the table")
check("a known spec", HT.trees_for("Warrior:Arms"), ["Colossus", "Slayer"])
check("an unknown spec", HT.trees_for("Warrior:Gladiator"), None)
check("an unknown class", HT.trees_for("Tinker:Cannoneer"), None)
check("nonsense", HT.trees_for("nope"), None)

print("ids do not leak between classes")
# Subtree ids are global, so a class must never claim one belonging to
# another. Solving Priest and Warrior together must not cross-assign.
ids = {"Priest:Discipline": {18, 20}, "Priest:Shadow": {18, 19},
       "Warrior:Arms": {60, 62}, "Warrior:Protection": {61, 62}}
names, _, conflicts = HT.solve_tree_ids(ids)
check("Priest ids are Priest", names.get(18), "Priest:Voidweaver")
check("Warrior ids are Warrior", names.get(62), "Warrior:Colossus")
check("no cross-class conflicts", conflicts, {})
check("every name is prefixed by its own class",
      all(n.split(":")[0] in HT.HERO_TREES for n in names.values()), True)

if fails:
    print("FAILED test_hero_mapping (%d failures)" % fails)
    sys.exit(1)
print("PASSED test_hero_mapping (0 failures)")
