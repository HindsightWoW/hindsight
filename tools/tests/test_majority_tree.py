"""A field that is mostly one hero tree is ONE bucket and an outlier.

hero_split_from_trees already says so in its docstring - "14 Archon and
1 Voidweaver is not two buckets, it is one bucket and an outlier" - but
nothing ever emitted the one bucket. The split returned nothing, the
outlier stayed in the spec-wide numbers, and the addon had to report
the profile as mixed and unscored.

In the 2026-09-14 artifact that is 195 profiles, each 80% or more one
tree with 1 to 6 minority parses. Nine of them had 5 or 6 minority
parses and DID split, but the minority bucket had no cast logs (its
parses sit deep in the rankings, below the 20 that get cast data), and
consensus() dropped every bucket unless two survived - taking the good
majority bucket with it.

Pinned here:
  majority_tree_split
    one tree clears the floor, others exist      -> one bucket, that tree
    one tree, every parse placed on it           -> nothing (unchanged:
                                                    the whole sample IS
                                                    the tree, and the
                                                    addon reads that from
                                                    heroPopulation)
    two trees clear the floor                    -> nothing (that is
                                                    hero_split_from_trees'
                                                    job, unchanged)
    no trait data                                -> nothing
    one tree plus UNPLACED parses                -> one bucket
  hero_index with one cluster
    minority parse -> None, unplaced -> None, majority -> 0
  consensus()
    a lone bucket with a declared subTree        -> kept
    a lone bucket WITHOUT a declared subTree     -> dropped (inference
                                                    alone never earns a
                                                    single bucket)
    two buckets                                  -> kept (unchanged)
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import blueprint_fetch as bf

failed = 0


def check(label, got, want):
    global failed
    ok = got == want
    if not ok:
        failed += 1
    print("  %-4s %-52s got %r%s" % ("ok" if ok else "FAIL", label, got,
                                      "" if ok else "  want %r" % (want,)))


A, B = 37, 38                                   # Flameshaper, Chronowarden
E2SUB = {e: A for e in range(900, 906)}
E2SUB.update({e: B for e in range(910, 916)})
CORE = {1, 2, 3, 4, 5}
MAJ = [CORE | {900, 901}, CORE | {900, 902}, CORE | {901, 903},
       CORE | {900, 904}, CORE | {902, 905}, CORE | {900, 903}]
MIN = [CORE | {910, 911}]
UNPLACED = [set(CORE), set(CORE)]

split = getattr(bf, "majority_tree_split", None)
check("majority_tree_split exists", callable(split), True)
if not callable(split):
    print("MAJORITY TREE TESTS %d FAILED" % failed)
    raise SystemExit(1)

print("six on one tree, one on the other")
sigs, order = split(MAJ + MIN, E2SUB, min_per_tree=5)
check("one bucket", len(sigs), 1)
check("it is the majority tree", order, {0: A})
check("its signature holds only that tree's entries",
      all(E2SUB.get(e) == A for e in sigs[0]), True)

print("the whole field on one tree, every parse placed - unchanged")
check("no bucket", split(MAJ, E2SUB, min_per_tree=5), ([], {}))

print("two trees clear the floor - not this function's job")
check("no bucket", split(MAJ + MIN * 5, E2SUB, min_per_tree=5), ([], {}))

print("no trait data - never a guess")
check("no bucket", split(MAJ + MIN, {}, min_per_tree=5), ([], {}))

print("one tree plus parses the trait data could not place")
sigs_u, order_u = split(MAJ + UNPLACED, E2SUB, min_per_tree=5)
check("one bucket, excluding the unplaced", (len(sigs_u), order_u), (1, {0: A}))

print("hero_index with a single cluster does not force membership")
check("minority parse", bf.hero_index(sigs, MIN[0]), None)
check("unplaced parse", bf.hero_index(sigs, UNPLACED[0]), None)
check("majority parse", bf.hero_index(sigs, MAJ[0]), 0)

print("hero_split_from_trees is unchanged by this")
check("still no split for a lopsided field",
      bf.hero_split_from_trees(MAJ + MIN, E2SUB, min_per_tree=5), ([], {}))


def spec_with(buckets):
    return {"spec": "Preservation", "class": "Evoker", "role": "healer",
            "samples": 7, "runs": 7, "seen": set(),
            "nodes": {"112112": 7}, "loadouts": {}, "hero": {},
            "enchants": {}, "gems": {}, "items": {},
            "cpm": {"355913": [10.0] * 7}, "durs": [300] * 7,
            "castSamples": 7, "_buckets": buckets}


def run_consensus(buckets):
    real = bf.consensus_rotation

    def fake(s, _hero_pass=False):
        out = real(s, _hero_pass=_hero_pass)
        if not _hero_pass:
            out["heroes"] = s["_buckets"]
        return out
    bf.consensus_rotation = fake
    try:
        return bf.consensus({"Evoker:Preservation": spec_with(buckets)},
                            min_samples=1).get("Evoker:Preservation") or {}
    finally:
        bf.consensus_rotation = real


DECLARED = {"sig": [900], "subTree": A, "samples": 6, "castSamples": 6,
            "cpm": {"355913": 10.0}}
INFERRED = {"sig": [900], "samples": 6, "castSamples": 6,
            "cpm": {"355913": 10.0}}
OTHER = {"sig": [910], "subTree": B, "samples": 5, "castSamples": 5,
         "cpm": {"355913": 8.0}}

print("consensus() keeps a lone bucket only when its tree is declared")
check("declared lone bucket kept",
      len(run_consensus([DECLARED]).get("heroes") or []), 1)
check("inferred lone bucket dropped",
      run_consensus([INFERRED]).get("heroes"), None)
check("two buckets still kept",
      len(run_consensus([DECLARED, OTHER]).get("heroes") or []), 2)
check("a castless minority no longer takes the majority down",
      len(run_consensus([DECLARED, dict(OTHER, cpm={})]).get("heroes") or []), 1)

print("MAJORITY TREE TESTS " + ("PASSED" if failed == 0 else "%d FAILED" % failed))
raise SystemExit(1 if failed else 0)
