#!/usr/bin/env python3
"""Hero tree assignment from client data, and its fallbacks.

cluster_hero_trees infers a split from the parses alone. It has no idea
what a hero tree IS, so it splits on whatever divides the field most
cleanly. Cross-checking the shipped SpecData against SimC's trait data
showed 242 of 382 hero signatures containing no hero-tree entry at all:
build variants wearing a hero tree's label, with the addon matching the
player's real hero tree against them.

Where the inference did find hero talents it was right - 136 of 382 map
to exactly one tree, and the four mixed cases had a decisive majority.
The method was sound and unanchored.

The 2026-08-29 note in cluster_hero_trees records a change that passed
synthetic fixtures and failed production, because the fixtures modelled
every member of a tree taking every node in it. These cases are built
from PARTIAL adoption for that reason.
"""

import os
import sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from blueprint_fetch import (assign_hero_trees, hero_split_from_trees,

# These fixtures are 4 and 3 parses, and they test the SPLIT MECHANISM -
# grouping, determinism, three trees, the unanimous case - not the
# population floor. MIN_PARSES_PER_HERO_TREE was raised from 2 to 5
# because two people are not a reference, which correctly refuses these
# fixtures. Passing min_per_tree explicitly keeps each test about the
# one thing it is about; the floor itself is tested in test_heropop.
                             cluster_hero_trees)

# Two hero trees, entries 900-905 and 910-915. Real loadouts adopt hero
# nodes partially, so no parse holds its whole tree.
E2SUB = {900: 19, 901: 19, 902: 19, 903: 19, 904: 19, 905: 19,
         910: 18, 911: 18, 912: 18, 913: 18, 914: 18, 915: 18}
CORE = {1, 2, 3, 4, 5}          # spec talents everyone takes

ARCHON = [CORE | {900, 902, 903}, CORE | {900, 901, 904},
          CORE | {901, 902, 905}, CORE | {900, 903, 905}]
VOID = [CORE | {910, 912}, CORE | {911, 913, 914},
        CORE | {910, 911, 915}]

failed = 0


def check(label, got, want):
    global failed
    ok = got == want
    if not ok:
        failed += 1
    print("  %s %-52s got %-18s want %s"
          % ("ok " if ok else "FAIL", label, repr(got)[:18], repr(want)[:18]))


def main():
    global failed

    print("assignment from client data")
    g = assign_hero_trees(ARCHON + VOID, E2SUB)
    check("two trees found", sorted(g), [18, 19])
    check("archon members", sorted(g[19]), [0, 1, 2, 3])
    check("voidweaver members", sorted(g[18]), [4, 5, 6])

    print("partial adoption is handled")
    # One parse holding a single hero node still resolves.
    g = assign_hero_trees([CORE | {900}], E2SUB)
    check("one hero node is enough", g, {19: [0]})

    print("no hero talents means no answer, never a guess")
    check("empty loadout", assign_hero_trees([CORE], E2SUB), {})
    check("no trait data at all", assign_hero_trees(ARCHON, {}), {})

    print("a tie is not evidence")
    tie = [CORE | {900, 910}]
    check("equal counts abstain", assign_hero_trees(tie, E2SUB), {})
    # But a majority within one parse still resolves.
    lean = [CORE | {900, 901, 910}]
    check("a clear majority resolves", assign_hero_trees(lean, E2SUB), {19: [0]})

    print("splitting requires two viable trees")
    sigs, order = hero_split_from_trees(ARCHON + VOID, E2SUB, min_per_tree=2)
    check("two buckets", len(sigs), 2)
    check("largest bucket first", order[0], 19)
    # Signatures contain only that tree's entries.
    check("archon signature is pure",
          all(E2SUB[e] == 19 for e in sigs[0]), True)
    check("voidweaver signature is pure",
          all(E2SUB[e] == 18 for e in sigs[1]), True)
    check("signatures are disjoint",
          set(sigs[0]).isdisjoint(sigs[1]), True)

    print("a lopsided field is one bucket and an outlier, not two")
    # 4 Archon and 1 Voidweaver must not produce a 1-parse "reference".
    sigs, _ = hero_split_from_trees(ARCHON + VOID[:1], E2SUB, min_per_tree=2)
    check("no split emitted", sigs, [])

    print("degrades to the previous behaviour, never to a guess")
    sigs, order = hero_split_from_trees(ARCHON + VOID, {}, min_per_tree=2)
    check("no trait data -> no split", sigs, [])
    check("no trait data -> no order", order, {})
    # And the old inference still works on the same input, so the
    # fallback path is live rather than theoretical.
    check("inference still returns a split",
          len(cluster_hero_trees(ARCHON + VOID)) > 0, True)

    print("determinism")
    a = assign_hero_trees(ARCHON + VOID, E2SUB)
    b = assign_hero_trees(ARCHON + VOID, E2SUB)
    check("same input, same output", a, b)
    s1, _ = hero_split_from_trees(ARCHON + VOID, E2SUB, min_per_tree=2)
    s2, _ = hero_split_from_trees(ARCHON + VOID, E2SUB, min_per_tree=2)
    check("split is stable", s1, s2)

    print("every assignment is to a tree the parse actually holds")
    sets = ARCHON + VOID
    g = assign_hero_trees(sets, E2SUB)
    bad = 0
    for sub, members in g.items():
        for i in members:
            if not any(E2SUB.get(e) == sub for e in sets[i]):
                bad += 1
    check("no parse assigned to a tree it lacks", bad, 0)

    print("three hero trees in one field")
    # Priest as a class has three; a spec sees two, but the grouping
    # must not assume a maximum of two.
    e3 = dict(E2SUB)
    e3.update({920: 20, 921: 20, 922: 20})
    oracle = [CORE | {920, 921}, CORE | {921, 922}]
    g = assign_hero_trees(ARCHON + VOID + oracle, e3)
    check("all three found", sorted(g), [18, 19, 20])
    sigs, order = hero_split_from_trees(ARCHON + VOID + oracle, e3, min_per_tree=2)
    check("three buckets emitted", len(sigs), 3)

    print("a unanimous field is not two buckets")
    # hero_split_from_trees returns nothing in two situations and they
    # are not the same: the field is unanimous on one hero tree, or the
    # trait data could not place these parses. Only the second is a case
    # for inference, and the old code inferred for both.
    #
    # Live consequence, on Nek'zali: two Shadow Priest buckets, both
    # playing Archon, one of them 2 builds and 1 cast log behind a 1-id
    # signature. Almost every raiding Shadow Priest runs Archon, so the
    # clustering divided the parses on class talents instead and called
    # the result hero buckets. 103 of 337 buckets in the last build were
    # that shape.
    MAP = {900: 19, 901: 19, 902: 19, 910: 18, 911: 18, 912: 18}

    UNANIMOUS = [{900, 901, 5}, {900, 902, 6}, {900, 901, 7}, {901, 902, 8}]
    check("unanimous field yields no split",
          hero_split_from_trees(UNANIMOUS, MAP, min_per_tree=2)[0], [])
    check("but every parse was placed",
          sum(len(v) for v in assign_hero_trees(UNANIMOUS, MAP).values()),
          len(UNANIMOUS))

    MIXED = [{900, 901}, {900, 902}, {910, 911}, {910, 912}]
    check("a real split still splits",
          len(hero_split_from_trees(MIXED, MAP, min_per_tree=2)[0]), 2)

    # Trait data absent or stale: the case the inference was written for.
    UNPLACEABLE = [{7001, 7002}, {7001, 7003}, {7004, 7005}, {7004, 7006}]
    check("nothing placeable",
          sum(len(v) for v in assign_hero_trees(UNPLACEABLE, MAP).values()), 0)
    check("also yields no split",
          hero_split_from_trees(UNPLACEABLE, MAP, min_per_tree=2)[0], [])
    check("and the inference still works there",
          len(cluster_hero_trees(UNPLACEABLE)) > 0, True)

    print("HERO TREE TESTS " + ("PASSED" if failed == 0
                                else "%d FAILED" % failed))
    raise SystemExit(0 if failed == 0 else 1)


if __name__ == "__main__":
    main()
