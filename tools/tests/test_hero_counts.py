#!/usr/bin/env python3
"""The two hero-bucket counts have to agree, and the check has to fail.

A bucket carries `samples` - how many sampled players played that hero
tree - and `nodes`, a histogram over those same players of the talent
entries they took. Both are derived from one hero_index pass over one
parseSets list, so no count in `nodes` can exceed `samples`.

The shipped data disagrees. 190 of 224 buckets in the 2026-09-03 build
declare fewer players than their own histogram holds (Evoker
Augmentation bucket 0: 6 declared, one node held by 11), and 66 in the
build before it, which is what 0.9.19 shipped. The addon renders
`samples` as "N reference players", so those buckets quote a
denominator nothing else in the file agrees with.

Driving the real functions here produces consistent counts, so whatever
built those files was not this code as it now stands. That makes this
file a tripwire rather than a reproduction: it pins the invariant, and
it watches the check fail on a hand-built inconsistency, because a
guard nobody has seen fail is a guard nobody knows works.
"""

import os
import sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from blueprint_fetch import (hero_count_mismatches, hero_index,
                             hero_split_from_trees)

failed = 0


def check(label, got, want):
    global failed
    if got != want:
        failed += 1
        print(f"  FAIL {label}: got {got!r}, wanted {want!r}")
    else:
        print(f"  ok   {label}")


# Two hero trees, partial adoption - no parse holds its whole tree.
# Modelling full adoption is what made an earlier fixture agree with a
# change that production rejected; see cluster_hero_trees' 2026-08-29
# note.
E2SUB = {e: 19 for e in range(900, 906)}
E2SUB.update({e: 21 for e in range(910, 916)})
CORE = {1, 2, 3, 4, 5}

PARSES = [CORE | {900, 902}, CORE | {900, 901}, CORE | {901, 903},
          CORE | {900, 904}, CORE | {902, 905}, CORE | {900, 903},
          CORE | {910, 912}, CORE | {910, 911}, CORE | {911, 913},
          CORE | {910, 914}]


def counts(parse_sets, e2sub):
    """The generator's own two loops, in the order it runs them."""
    sigs, _ = hero_split_from_trees(parse_sets, e2sub, min_per_tree=2)
    tally, hn = {}, {}
    for ps in parse_sets:
        hi = hero_index(sigs, ps)
        tally[hi] = tally.get(hi, 0) + 1
        if hi is None:
            continue
        d = hn.setdefault(hi, {})
        for e in ps:
            d[str(e)] = d.get(str(e), 0) + 1
    return sigs, tally, hn


def main():
    sigs, tally, hn = counts(PARSES, E2SUB)
    check("the field splits in two", len(sigs), 2)
    check("every parse is placed", tally.get(None, 0), 0)
    check("placed parses account for the field",
          sum(v for k, v in tally.items() if k is not None), len(PARSES))
    check("counts agree", hero_count_mismatches(tally, hn), [])

    # A core entry is held by every member of its bucket, so its count
    # IS the bucket size. This is the equality the shipped data breaks.
    for i in hn:
        check(f"bucket {i} histogram peaks at its member count",
              max(hn[i].values()), tally[i])

    # NOW WATCH IT FAIL. The shape below is exactly what the 2026-09-03
    # data contains: a bucket declaring 6 players with a node held by
    # 11. If this ever comes back empty, the check has stopped checking.
    shipped = hero_count_mismatches({0: 6, 1: 2},
                                    {0: {"1": 11, "2": 9}, 1: {"1": 4}})
    check("the shipped shape is caught", shipped, [(0, 6, 11), (1, 2, 4)])
    check("and it names the bucket, tally and peak", shipped[0], (0, 6, 11))

    # Empty and absent are not failures: a spec with no hero split has
    # no buckets to be wrong about.
    check("no buckets, no complaint", hero_count_mismatches({}, {}), [])
    check("no histogram, no complaint",
          hero_count_mismatches({0: 5}, {0: {}}), [])


    # THE AUDITOR'S OWN TRAP, pinned.
    #
    # Every "bucket nodes exceed declared players" failure this file was
    # written for turned out to be verify_hero_contract reading a nested
    # `samples` - firstUse's cohort size - instead of the bucket's own.
    # The generator was correct throughout. What follows fails if that
    # scoping regresses.
    from verify_hero_contract import outer_only, num

# These fixtures are 4 and 3 parses, and they test the SPLIT MECHANISM -
# grouping, determinism, three trees, the unanimous case - not the
# population floor. MIN_PARSES_PER_HERO_TREE was raised from 2 to 5
# because two people are not a reference, which correctly refuses these
# fixtures. Passing min_per_tree explicitly keeps each test about the
# one thing it is about; the floor itself is tested in test_heropop.
    bucket = (' ["castSamples"] = 8,'
              ' ["firstUse"] = { ["123"] = { ["samples"] = 6 } },'
              ' ["nodes"] = { ["1"] = 11 },'
              ' ["samples"] = 11,')
    check("nested samples is not the bucket's",
          num(outer_only(bucket), "samples"), 11)
    check("unscoped read finds the wrong one", num(bucket, "samples"), 6)

    print("HERO COUNT TESTS " + ("PASSED" if failed == 0
                                 else "%d FAILED" % failed))
    raise SystemExit(0 if failed == 0 else 1)


if __name__ == "__main__":
    main()
