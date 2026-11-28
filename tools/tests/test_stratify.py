#!/usr/bin/env python3
"""select_stratified: top N of each hero tree, not top N of the field.

The cases that matter are the lopsided ones. A 50/50 field would work
under any selection rule; coverage has been 15% precisely because real
fields are not 50/50.
"""

import sys

import os
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from blueprint_fetch import hero_tree_of, select_stratified

fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-52s got %-12s want %s"
          % ("ok" if ok else "FAIL", name, got, want))


# Every fixture below uses the REAL ranking-entry shape: `talents`,
# a list of talentID/points. The previous helper built a talentLoadout,
# which does not exist in the API - so the whole suite passed against a
# function that could not resolve a single live parse.
_FIXTURE_TRAITS = {}


def rank(tree, i):
    """One ranking entry as the API actually returns it."""
    if tree is None:
        return {"name": "p%d" % i, "talents": [{"talentID": 1, "points": 1}]}
    eid = 900000 + tree
    _FIXTURE_TRAITS[eid] = tree
    return {"name": "p%d" % i,
            "talents": [{"talentID": eid, "points": 1}]}


print("the tree comes from the parse's talent entries")
# THE SHAPE THAT WAS WRONG. An earlier version read
# `talentLoadout.heroSubTreeId`, a shape taken from the offline
# self-test fixture rather than the API. A real ranking entry carries
# `talents`: a list of talentID/points, no talentLoadout. Every parse
# resolved to None and a live run on encounter 3497 reported "25 of 25
# unattributable" and aggregated zero specs.
#
# These fixtures use the REAL shape, copied from a live ranking entry.
TRAITS = {103674: 19, 103675: 19, 103680: 18}   # entry id -> subtree id


def rank_real(entries, i=0, name=None):
    """A ranking entry as WCL actually returns it."""
    return {"name": name or ("p%d" % i),
            "talents": [{"talentID": e, "points": 1} for e in entries]}


check("resolved from talents", hero_tree_of(rank_real([103674]), TRAITS), 19)
check("several entries in one tree agree",
      hero_tree_of(rank_real([103674, 103675]), TRAITS), 19)
# PLURALITY, matching assign_hero_trees. Two entries of one tree and
# one of another is a stray, not a mystery - the bucketer places it, so
# this must too, or the two disagree about the same parse.
check("plurality wins",
      hero_tree_of(rank_real([103674, 103675, 103680]), TRAITS), 19)
check("an exact tie is not evidence",
      hero_tree_of(rank_real([103674, 103680]), TRAITS), None)
check("no hero entries is unknown",
      hero_tree_of(rank_real([1, 2, 3]), TRAITS), None)
check("no talents at all is unknown", hero_tree_of({}, TRAITS), None)
check("with no trait data loaded, nothing is claimed",
      hero_tree_of(rank_real([103674]), {}), None)

print("the other spellings the API uses are handled too")
# parse_entry_set already covered guid and id, and combatantInfo
# arriving as a JSON string. Reusing it is the point - writing a second
# extractor is how the wrong shape got invented.
check("guid spelling",
      hero_tree_of({"talents": [{"guid": 103674}]}, TRAITS), 19)
check("id spelling",
      hero_tree_of({"talents": [{"id": 103674}]}, TRAITS), 19)
check("talents under combatantInfo",
      hero_tree_of({"combatantInfo": {"talents": [{"talentID": 103674}]}},
                   TRAITS), 19)

print("an unresolvable parse is unknown, never zero")
# These three all meant "no tree", and the old code returned a falsy
# heroSubTreeId for some of them - which `if tree is None` would have
# let through as a tree called 0.
check("the fixture helper resolves through the table",
      hero_tree_of(rank(18, 0), _FIXTURE_TRAITS), 18)
check("an entry with no hero talents is unknown",
      hero_tree_of(rank(None, 0), _FIXTURE_TRAITS), None)
check("an empty entry is unknown", hero_tree_of({}, _FIXTURE_TRAITS), None)
check("and nothing at all is unknown",
      hero_tree_of(None, _FIXTURE_TRAITS), None)

print("an even field splits evenly")
field = [rank(18 if i % 2 == 0 else 19, i) for i in range(20)]
picked, rep = select_stratified(field, 5, entry_to_subtree=_FIXTURE_TRAITS)
check("ten picked", len(picked), 10)
check("five of each", sorted(v["count"] for v in rep["trees"].values()),
      [5, 5])
check("nobody unattributed", rep["unattributed"], 0)

print("a lopsided field still fills both buckets")
# 95/5 - the shape that made coverage 15%. The old rule took the top 25
# of the field, got 24 of one tree and 1 of the other, and the
# comparison went hero-blind for want of a second bucket.
field = [rank(18, i) for i in range(95)]
for i in range(5):
    field.insert(i * 20 + 19, rank(19, 100 + i))
picked, rep = select_stratified(field, 5, entry_to_subtree=_FIXTURE_TRAITS)
check("both trees present", len(rep["trees"]), 2)
check("majority filled", rep["trees"][18]["count"], 5)
check("minority filled", rep["trees"][19]["count"], 5)

print("and the depth it had to go is recorded, because it is the price")
# The majority tree fills from the very top; the minority does not. A
# reader comparing the two buckets is comparing different populations
# and the artifact has to be able to say so.
check("majority is shallow", rep["trees"][18]["deepest_rank"] <= 6, True)
check("minority is deep", rep["trees"][19]["deepest_rank"] > 60, True)
check("neither is marked short",
      [rep["trees"][t]["short"] for t in (18, 19)], [False, False])

print("a tree that cannot be filled says so rather than looking full")
field = [rank(18, i) for i in range(30)] + [rank(19, 99)]
picked, rep = select_stratified(field, 5, entry_to_subtree=_FIXTURE_TRAITS)
check("minority is short", rep["trees"][19]["short"], True)
check("and reports what it got", rep["trees"][19]["count"], 1)
check("majority is not short", rep["trees"][18]["short"], False)

print("unattributable parses are counted, not quietly dropped")
# "we walked 40 and 12 had no loadout" explains a thin bucket later.
# Silently skipping them makes the same bucket look inexplicable.
field = [rank(None, i) for i in range(12)] + [rank(18, i) for i in range(8)]
picked, rep = select_stratified(field, 5, entry_to_subtree=_FIXTURE_TRAITS)
check("twelve unattributed", rep["unattributed"], 12)
check("the tree still filled", rep["trees"][18]["count"], 5)
check("and they are not a tree", None in rep["trees"], False)

print("max_rank bounds the walk")
# Going to rank 600 for a rare tree is a different population, which is
# a Phase 4 decision and not something to do by accident.
field = [rank(18, i) for i in range(10)] + [rank(19, i) for i in range(10)]
picked, rep = select_stratified(field, 5, max_rank=10, entry_to_subtree=_FIXTURE_TRAITS)
check("only the first ten considered", rep["trees"].get(19), None)
check("majority still filled", rep["trees"][18]["count"], 5)

print("the picked list stays in ranking order")
# Downstream code assumes the list descends the field. Grouping by tree
# and concatenating would put rank 600 above rank 2.
field = [rank(18 if i % 2 == 0 else 19, i) for i in range(20)]
picked, _ = select_stratified(field, 5, entry_to_subtree=_FIXTURE_TRAITS)
names = [int(e["name"][1:]) for e in picked]
check("ascending ranks", names == sorted(names), True)

print("zero per tree selects nothing rather than everything")
picked, rep = select_stratified(field, 0, entry_to_subtree=_FIXTURE_TRAITS)
check("nothing picked", len(picked), 0)

print("an empty ranking is not an error")
picked, rep = select_stratified([], 5, entry_to_subtree=_FIXTURE_TRAITS)
check("nothing picked", len(picked), 0)
check("nothing available", rep["available"], 0)
picked, rep = select_stratified(None, 5, entry_to_subtree=_FIXTURE_TRAITS)
check("None is survivable", len(picked), 0)


print("the cache key separates stratified from unstratified builds")
# --per-tree changes WHICH parses are in the cohort, so the two are
# different data under the same name. A collision here means the first
# stratified run finds a "hit", skips the fetch, re-emits the old
# population, and coverage stays at 15% with nothing to explain it.
#
# And the default must not move. Adding the token unconditionally
# changed the signature for ordinary runs too, which would invalidate
# every existing cache and silently turn the next build into a four
# hour refetch.
import types

from blueprint_fetch import cache_file


def _key(**kw):
    a = types.SimpleNamespace(season="season-mn-2", encounters="raid,mplus",
                              metric="auto", loadouts=True, cast_samples=7,
                              per_spec=25, casts=True, **kw)
    return cache_file(a).name


_old = _key()
check("an args with no per_tree still works", bool(_old), True)
check("per_tree=0 keeps the existing cache", _key(per_tree=0), _old)
check("per_tree=13 is its own build", _key(per_tree=13) != _old, True)
check("per_tree=25 differs from 13",
      _key(per_tree=25) != _key(per_tree=13), True)

print("a stratified request looks deep enough to find a minority tree")
# The ranked list arrives whole and `allr[:n]` truncates it. Filling 25
# of a tree that is 5% of the field needs about 500 entries; the
# unstratified depth is 50, which would return 2 or 3 and ship a short
# bucket whose cause looked like "not enough logs exist".
from blueprint_fetch import strat_depth, trees_present

check("off when not stratifying", strat_depth(0), 0)
check("scales with the per-tree ask", strat_depth(25) > 25 * 2, True)
check("deep enough for a 5% minority", strat_depth(25) >= 500, True)
check("bounded, not unbounded", strat_depth(25) < 10000, True)
check("three trees would ask for more",
      strat_depth(25, trees=3) > strat_depth(25, trees=2), True)

print("one hero tree is a finding, not a failure")
# Plenty of specs take one tree for raiding and one for Mythic+. An
# earlier version rejected a rung that showed only one tree, so the
# ladder walked mythic -> heroic -> normal hunting a tree nobody plays,
# trading the best available field for a weaker one and finding nothing.
solo = [rank(18, i) for i in range(60)]
picked, rep = select_stratified(solo, 25, max_rank=strat_depth(25), entry_to_subtree=_FIXTURE_TRAITS)
check("one tree found", rep["trees_found"], 1)
check("and it is marked as such", rep["single_tree"], True)
check("the bucket is full, not short", rep["trees"][18]["short"], False)
check("every parse is still used", len(picked), 25)

print("depth separates 'one tree' from 'we looked too shallow'")
# A second tree absent from six hundred ranked parses is a statement
# about raiding. Absent from fifty it was an artefact of truncation, and
# the two must not look alike in the report.
check("the whole list was searched", rep["exhausted"], True)
check("and how far is recorded", rep["searched"], 60)
shallow = [rank(18, i) for i in range(40)] + [rank(19, i) for i in range(40)]
_, rep2 = select_stratified(shallow, 25, max_rank=40, entry_to_subtree=_FIXTURE_TRAITS)
check("a truncated search says so", rep2["exhausted"], False)
check("and reports its depth", rep2["searched"], 40)
check("single_tree on a truncated search is not a claim",
      (rep2["single_tree"], rep2["exhausted"]), (True, False))

print("two trees are still reported as two")
both = [rank(18 if i % 2 == 0 else 19, i) for i in range(60)]
_, rep3 = select_stratified(both, 25, max_rank=strat_depth(25), entry_to_subtree=_FIXTURE_TRAITS)
check("two trees found", rep3["trees_found"], 2)
check("not flagged single", rep3["single_tree"], False)

print("trees_present still counts trees, for callers that need it")
# Sixty mythic parses that are all one tree satisfy min_parses and then
# stratify into a single bucket - the hero-blind state the flag exists
# to remove. The rung has to be rejected so the ladder steps down.
one_tree = [rank(18, i) for i in range(60)]
check("sixty parses, one tree", trees_present(one_tree, min_each=2, entry_to_subtree=_FIXTURE_TRAITS), 1)
two_tree = [rank(18, i) for i in range(30)] + [rank(19, i) for i in range(4)]
check("a thinner rung with both trees counts two",
      trees_present(two_tree, min_each=2, entry_to_subtree=_FIXTURE_TRAITS), 2)
check("a tree with one parse does not meet min_each=2",
      trees_present([rank(18, 0)] + [rank(19, 1)], min_each=2, entry_to_subtree=_FIXTURE_TRAITS), 0)
check("unattributable parses are not a tree",
      trees_present([rank(None, i) for i in range(20)], entry_to_subtree=_FIXTURE_TRAITS), 0)


print("the rung rule accepts a single-tree field")
# Extracted from build_reference_wcl so it can be tested at all: the
# rule was briefly "two trees required", which sent the ladder down from
# mythic hunting a tree nobody plays, and no test could see it because
# the decision lived inside a function that needs a live API.
from blueprint_fetch import rung_acceptable

_solo = [rank(18, i) for i in range(30)]
_both = [rank(18 if i % 2 else 19, i) for i in range(30)]
check("a single-tree rung is accepted", rung_acceptable(_solo, 2), True)
check("a two-tree rung is accepted", rung_acceptable(_both, 2), True)
check("a thin rung is not", rung_acceptable([rank(18, 0)], 2), False)
check("an empty rung is not", rung_acceptable([], 2), False)
check("None is not", rung_acceptable(None, 2), False)
check("one parse clears min_parses=1",
      rung_acceptable([rank(18, 0)], 1), True)


print("the hero verdict separates three states that used to look alike")
# The roadmap's invariant: a profile whose trait data can place nobody
# is hero-unidentifiable and should be a warning at build time, not a
# silent "not scored" the user has to report. Demon Hunter Devourer on
# Ula'tek is the live case - 19 cast entries, not one in either tree.
from blueprint_fetch import hero_verdict

check("two trees is a split", hero_verdict(20, 20, 2), "split")
check("one tree, all placed, is a converged field",
      hero_verdict(20, 20, 1), "converged")
check("nothing placed is unidentifiable",
      hero_verdict(0, 20, 0), "unidentifiable")
check("barely anything placed is unidentifiable",
      hero_verdict(3, 20, 1), "unidentifiable")
check("exactly half placed still counts", hero_verdict(10, 20, 1),
      "converged")
check("no parses at all is unidentifiable",
      hero_verdict(0, 0, 0), "unidentifiable")

print("a single tree from a truncated slice is not yet a claim")
# One tree found in a slice we know was cut short is the depth talking,
# not the field. If these read the same, a shallow build looks like a
# converged one and the difference is invisible.
check("one tree, whole list searched", 
      hero_verdict(20, 20, 1, searched=600, exhausted=True), "converged")
check("one tree, slice cut short",
      hero_verdict(20, 20, 1, searched=50, exhausted=False),
      "unidentifiable")
check("two trees is a split regardless of depth",
      hero_verdict(20, 20, 2, searched=50, exhausted=False), "split")


print("the stratifier and the bucketer agree, parse by parse")
# They answer the same question and must never disagree: one places a
# parse in a bucket, the other decides whether to sample it at all. An
# earlier version used unanimity where the bucketer uses plurality, so
# a stray entry made a parse unsampleable but still bucketable.
from blueprint_fetch import assign_hero_trees

_T = {901: 35, 902: 35, 911: 126}
for _c in ([901], [901, 902], [901, 902, 911], [901, 911], [1, 2], []):
    _e = {"talents": [{"talentID": _x} for _x in _c]}
    _mine = hero_tree_of(_e, _T)
    _theirs = next(iter(assign_hero_trees([set(_c)], _T)), None)
    check("entries %s agree" % (_c,), _mine, _theirs)


print("the cohort cap moves out of the way when stratifying")
# select_cohort both filters and caps. Capping at per_spec before
# stratifying threw the deep slice away - a live run asked for 600 ranks
# and searched 25, because 25 was where the cohort had already been cut,
# so the minority tree was never looked for at all.
from blueprint_fetch import cohort_keep

check("unstratified keeps per_spec", cohort_keep(25, 0), 25)
check("stratified keeps the searched depth",
      cohort_keep(25, 25), strat_depth(25))
check("which is far more than per_spec", cohort_keep(25, 25) > 25, True)
check("a smaller per-tree ask still clears per_spec",
      cohort_keep(25, 13) > 25, True)
check("request, cohort and stratifier agree on the depth",
      (cohort_keep(25, 25), strat_depth(25)), (600, 600))

if fails:
    print("FAILED test_stratify (%d failures)" % fails)
    sys.exit(1)
print("PASSED test_stratify (0 failures)")
