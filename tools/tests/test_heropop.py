#!/usr/bin/env python3
"""How many of the field run each hero tree, all the way to the file.

A tree with two parses is too thin to score against - p10-p90 and a MAD
from two people are not a reference. But "2 of 27 top parses run
Voidweaver" is worth telling a Voidweaver player, and nothing in the
artifact carried it, so the only two outcomes were a two-person
reference or silence. This is the changelog's own rule one level up: a
minority talent choice is reported as a minority choice rather than an
error, and a minority hero tree deserves the same.

ASSERTED ON THE EMITTED FILE, NOT ON THE PROFILE DICT. consensus()
rebuilds profiles field by field, so a field can be computed perfectly
and never arrive - which is exactly what happened to castSkipped,
cpmDist and cohort, one each. Checking the dict would have passed in
every one of those cases.
"""

import collections
import re
import sys

import os
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import blueprint_fetch as bf

fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-48s got %-20s want %s"
          % ("ok" if ok else "FAIL", name, got, want))


def spec_stub(**over):
    """A spec accumulator. defaultdict because consensus reads a long
    list of optional tallies and enumerating them here would just be a
    second copy of that list, going stale on its own schedule."""
    s = collections.defaultdict(dict)
    s.update({
        "spec": "Shadow", "class": "Priest", "role": "dps",
        "samples": 27, "runs": 27, "nodes": {103674: 27},
        "hero": {19: 25, 18: 2},
        "durs": [300],
    })
    s.update(over)
    return s


def emit(spec):
    ref = bf.consensus({"Priest:Shadow": spec}, min_samples=2)
    return ref.get("Priest:Shadow") or {}, bf.emit_lua(ref)


print("a lopsided field reaches the artifact as counts")
# 25 Archon, 2 Voidweaver: the live shape on The Lost Explorers.
prof, lua = emit(spec_stub(heroPopulation={19: 25, 18: 2}))
check("the profile carries it", prof.get("heroPopulation"), {19: 25, 18: 2})
check("and so does the FILE", "heroPopulation" in lua, True)
m = re.search(r'heroPopulation = \{([^}]*)\}', lua)
body = m.group(1) if m else ""
check("the majority count is in the file", '["19"] = 25' in body, True)
check("the minority count is too", '["18"] = 2' in body, True)

print("a converged field says so rather than saying nothing")
# One tree at 27 of 27 is a fact about the field, not a gap - and it is
# the thing that tells a player their tree IS the consensus.
prof, lua = emit(spec_stub(heroPopulation={19: 27}, hero={19: 27}))
check("one tree is still emitted", "heroPopulation" in lua, True)
check("with its full count", '["19"] = 27' in re.search(
    r'heroPopulation = \{([^}]*)\}', lua).group(1), True)

print("nothing is emitted when nothing is known")
# An unplaceable profile must not emit an empty table that reads as
# "no tree is popular".
prof, lua = emit(spec_stub(heroPopulation={}))
check("no key at all", "heroPopulation" in lua, False)
prof, lua = emit(spec_stub())
check("absent stays absent", "heroPopulation" in lua, False)

print("the counts are independent of whether a bucket was built")
# heroClusters answers "can this be scored"; heroPopulation answers
# "what is the field doing". Collapsing them is what forced a choice
# between a two-person reference and silence.
prof, lua = emit(spec_stub(heroPopulation={19: 25, 18: 2},
                           heroClusters=[]))
check("counts survive with no clusters", "heroPopulation" in lua, True)


print("a thin tree does not become a reference")
# THE HAZARD. At the old floor of 2, a live field of 25 Archon to 2
# Voidweaver emitted a Voidweaver bucket whose p10-p90 and MAD came from
# a sample of two, and a Voidweaver player would have been scored
# against it. That is worse than hero-blind, which at least says so.
from blueprint_fetch import (MIN_PARSES_PER_HERO_TREE,
                             hero_split_from_trees)

T = {901: 19, 902: 19, 911: 18}          # 19 = Archon, 18 = Voidweaver


def field(archon, voidweaver):
    return ([{901, 902} for _ in range(archon)]
            + [{911} for _ in range(voidweaver)])


check("the floor matches the engine's own", MIN_PARSES_PER_HERO_TREE, 5)
sigs, order = hero_split_from_trees(field(25, 2), T)
check("25 vs 2 is not a split", sigs, [])
sigs, order = hero_split_from_trees(field(25, 5), T)
check("25 vs 5 is", len(sigs), 2)
sigs, order = hero_split_from_trees(field(25, 4), T)
check("one under the floor is not", sigs, [])
sigs, order = hero_split_from_trees(field(3, 3), T)
check("both under the floor is not", sigs, [])

print("but the counts survive the refusal")
# The tree is not dropped - that is the whole point. The player still
# gets told their tree is a minority choice and why nothing is scored.
prof, lua = emit(spec_stub(heroPopulation={19: 25, 18: 2},
                           heroClusters=[]))
check("the minority count is still emitted",
      '["18"] = 2' in lua, True)

print("the floor is overridable, because it is a judgement")
sigs, order = hero_split_from_trees(field(25, 2), T, min_per_tree=2)
check("the old behaviour is still reachable", len(sigs), 2)


print("firstUse is omitted unless something asks for it")
# 12.7% of the artifact - about a megabyte on the 8.1 MB build - and
# nothing consumes it. Not the addon: no Lua file mentions it. Not the
# tooling: the only references are comments warning about its nested
# `samples` field. It is kept deliberately as a cheaper substitute for
# per-phase cast rates, but that consumer was never built, so every
# player downloaded it every week for a feature that does not exist.
#
# Asserted on the EMITTED FILE, because the question is what ships.
import blueprint_fetch as _bf


def _emit_firstuse(flag):
    _bf.EMIT_FIRSTUSE = flag
    s = spec_stub()
    # The real input is per-ability first-cast timings, not a prebuilt
    # firstUse table - an earlier version of this test set the output
    # key and proved nothing, because consensus_rotation rebuilds it.
    s["firstAt"] = {100: [28.1, 27.5, 29.0, 28.4, 28.9]}
    _prof, lua = emit(s)
    return lua


_off = _emit_firstuse(False)
_on = _emit_firstuse(True)
_bf.EMIT_FIRSTUSE = False
check("omitted by default", "firstUse" in _off, False)
check("included when asked", "firstUse" in _on, True)
check("and it costs real bytes", len(_on) > len(_off), True)

print("and omitted from the HERO BUCKETS too, not just the profile")
# THE HALF THAT WAS MISSED. consensus_rotation runs once per profile
# AND once per hero bucket, and the bucket takes its output directly.
# Guarding only the profile-level copy left firstUse in all 238
# buckets, the artifact did not shrink, and this test still passed -
# because it only ever built a profile without buckets.


def _emit_with_buckets(flag):
    _bf.EMIT_FIRSTUSE = flag
    s = spec_stub(hero={19: 13, 18: 12})
    s["firstAt"] = {100: [28.1, 27.5, 29.0, 28.4, 28.9]}
    # Two hero accumulators, each with their own first-cast timings, so
    # the per-bucket path is exercised rather than assumed.
    # heroAcc is keyed by CLUSTER INDEX and the loop only runs when
    # heroClusters is present. A first version keyed it by subtree id
    # with no clusters, so no bucket was built and the assertion below
    # proved nothing while passing - the third fixture this session to
    # miss the path it claimed to cover.
    # ZERO-BASED. `for i, sig in enumerate(clusters)` - the index is
    # enumerate's, not a 1-based Lua-style key. Keyed from 1, acc.get(i)
    # returned nothing for every bucket and none were built, while the
    # assertions below went on passing. Read the loop.
    s["heroClusters"] = [[1], [2]]
    s["heroSubTrees"] = {0: 19, 1: 18}
    s["heroSamples"] = {0: 13, 1: 12}
    s["heroNodes"] = {0: {1: 13}, 1: {1: 12}}
    s["heroAcc"] = {
        # EIGHT timings, not three. firstUse needs enough samples before
        # it is computed at all, so a three-value fixture produced a
        # bucket with no firstUse in it - and the assertion that the
        # bucket was stripped passed without the strip ever running.
        # Four fixtures in a row this session missed the path they
        # claimed to cover; this one is checked against the real
        # threshold rather than assumed.
        0: {"firstAt": {100: [28.0 + 0.1 * k for k in range(8)]},
            "samples": 13, "castSamples": 13, "durs": [300],
            # REWRITTEN (owner, Dec 28): was [9.0, 9.2], two rates for 13
            # cast logs. A rate row needs half the bucket's logs to cast it,
            # so that bucket had no row and was never built: one rate a log
            "nodes": {1: 13}, "cpm": {100: [9.0 + 0.02 * k for k in range(13)]}},
        1: {"firstAt": {100: [27.0 + 0.1 * k for k in range(8)]},
            "samples": 12, "castSamples": 12, "durs": [300],
            "nodes": {1: 12}, "cpm": {100: [9.1 + 0.02 * k for k in range(12)]}},
    }
    _prof, lua = emit(s)
    return lua


_boff = _emit_with_buckets(False)
_bon = _emit_with_buckets(True)
_bf.EMIT_FIRSTUSE = False
# The fixture is only meaningful if buckets were actually emitted.
check("hero buckets were built at all", "heroes = {" in _bon, True)
# And that the buckets genuinely CARRY firstUse when asked - otherwise
# "stripped when off" is true of a bucket that never had it.
check("a bucket carries it when asked",
      _bon.count("firstUse") >= 2, True)
check("no firstUse anywhere when off", "firstUse" in _boff, False)
check("the flag still brings it back", "firstUse" in _bon, True)

if fails:
    print("FAILED test_heropop (%d failures)" % fails)
    sys.exit(1)
print("PASSED test_heropop (0 failures)")
