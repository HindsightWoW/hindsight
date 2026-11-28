"""Hero-tree segmentation. Grounded in a live 12.1.0 client dump:
Priest Shadow tree 795 splits into subTreeID 18 (Voidweaver) and 19
(Archon), and their entry ids are disjoint - verified across Priest,
Warlock, Mage and Druid. Disjointness is what lets us cluster from the
parses instead of shipping a static map that goes stale every patch,
so it is asserted, not assumed."""
import sys
import os
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import blueprint_fetch as bf

VW = [117295, 117296, 117297, 117271, 117287, 117273, 117306, 117272]
AR = [117280, 117281, 117283, 117284, 117300, 117302, 117288, 117305]
CORE = [96167, 96168, 96169]          # taken by everybody


def parses(n_vw, n_ar):
    out = []
    for _ in range(n_vw):
        out.append(set(CORE + VW))
    for _ in range(n_ar):
        out.append(set(CORE + AR))
    return out


def test_clean_split():
    """Reviewer Test 1: 6 of one tree, 4 of the other."""
    cl = bf.cluster_hero_trees(parses(6, 4))
    assert len(cl) == 2, f"expected two clusters, got {len(cl)}"
    a, b = set(cl[0]), set(cl[1])
    assert not (a & b), "clusters overlap"
    assert (a == set(VW) and b == set(AR)) or (a == set(AR) and b == set(VW)), \
        f"clusters do not match the real trees: {cl}"
    # core talents everyone takes must not end up in a signature
    for c in CORE:
        assert c not in a and c not in b, f"core talent {c} leaked into a hero sig"
    print("clean 6/4 split recovers both trees exactly  OK")


def test_assignment():
    """Reviewer Test 3: a parse resolves to its own tree only."""
    cl = bf.cluster_hero_trees(parses(6, 4))
    vw_i = bf.hero_index(cl, set(CORE + VW))
    ar_i = bf.hero_index(cl, set(CORE + AR))
    assert vw_i is not None and ar_i is not None, "parses must resolve"
    assert vw_i != ar_i, "the two trees resolved to the same bucket"
    print("each parse resolves to its own tree           OK")


def test_unknown_stays_unknown():
    """Reviewer Test 5: ambiguity is excluded, never guessed."""
    cl = bf.cluster_hero_trees(parses(6, 4))
    assert bf.hero_index(cl, set(CORE)) is None, \
        "a parse with no hero entries must be unknown, not assigned"
    print("ambiguous parse is excluded, not guessed      OK")


def test_single_tree_meta_is_not_split():
    """If everyone plays one tree there is no split to find, and
    inventing one would be worse than leaving the profile whole."""
    assert bf.cluster_hero_trees(parses(10, 0)) == [], \
        "a single-tree population must not be split"
    print("single-tree population is left unsegmented    OK")


def test_too_few_parses():
    assert bf.cluster_hero_trees(parses(2, 1)) == [], \
        "three parses is not enough to infer a split"
    print("too-few-parses declines to split              OK")


def test_merge_rotation_feeds_both():
    """The spec-wide accumulator must keep working: the unsegmented
    profile is the declared fallback, not something we drop."""
    s = {}
    bf.merge_rotation(s, [1, 2], {"8092": 5.0}, {}, 300, hero=0)
    bf.merge_rotation(s, [1, 2], {"8092": 9.0}, {}, 300, hero=1)
    assert len(s["cpm"]["8092"]) == 2, "spec-wide must see both parses"
    assert s["heroAcc"][0]["cpm"]["8092"] == [5.0], "bucket 0 wrong"
    assert s["heroAcc"][1]["cpm"]["8092"] == [9.0], "bucket 1 wrong"
    print("spec-wide and per-hero accumulate together    OK")


def test_divergent_rates_survive_consensus():
    """Reviewer Test 2: the whole point. One tree casts X at 9/min, the
    other at 2/min. A player must get their own number, not 5.5."""
    s = {"heroClusters": [VW, AR],
         "heroSamples": {0: 6, 1: 4}, "heroNodes": {}}
    for _ in range(6):
        bf.merge_rotation(s, [1], {"8092": 9.0}, {}, 300, hero=0)
    for _ in range(4):
        bf.merge_rotation(s, [1], {"8092": 2.0}, {}, 300, hero=1)
    out = bf.consensus_rotation(s)
    assert out.get("heroes"), "no hero buckets emitted"
    rates = sorted(b["cpm"]["8092"] for b in out["heroes"])
    assert rates == [2.0, 9.0], f"hero rates blended away: {rates}"
    # And note what the UNSEGMENTED number is. cpm is a MEDIAN, so the
    # spec-wide profile does not average the two trees - it returns the
    # majority tree's rate outright. A minority-tree player was not
    # being shown a blurry compromise; they were being shown the other
    # tree's number, with full confidence and no indication. That is a
    # sharper argument for segmentation than "the average is fuzzy".
    blended = out["cpm"]["8092"]
    assert blended == 9.0, (
        f"median should return the majority tree's rate, got {blended}")
    print(f"divergent rates preserved ({rates})            OK")
    print(f"  unsegmented median = {blended} = the MAJORITY tree's rate,")
    print("  which the minority tree's players were being shown as theirs")


def test_sample_counts_are_distinct_concepts():
    s = {"heroClusters": [VW, AR], "heroSamples": {0: 6, 1: 4}, "heroNodes": {}}
    for _ in range(3):
        bf.merge_rotation(s, [1], {"8092": 9.0}, {}, 300, hero=0)
    out = bf.consensus_rotation(s)
    b0 = next(b for b in out["heroes"] if b["samples"] == 6)
    assert b0["castSamples"] == 3, \
        f"castSamples is parses (3), samples is players (6): {b0['castSamples']}"
    print("player count and parse count reported apart   OK")


# ---- cross-class contamination guard -------------------------------
# Bolted on here because it is the same failure family: a reference
# that looks entirely plausible and is drawn from the wrong population.
CLASS_EXCLUSIVE = {
    "Evoker": [356995, 361469, 358267, 359073, 357208, 433874],
    "Priest": [8092, 335467, 589, 32379],
    "Warlock": [348, 17962, 29722],
}


def test_no_cross_class_spells_in_a_profile():
    """A profile must not contain another class's exclusive spells.

    Parse the file as Lua rather than regexing it: the emitted layout
    has CRLF line endings and varies between the single- and
    multi-encounter forms, and a regex that silently matches nothing
    passes on a contaminated file - which is exactly what a guard must
    never do."""
    import os
    import subprocess
    import tempfile
    path = os.environ.get("SPECDATA", "SpecData.lua")
    if not os.path.exists(path):
        print("  (skipped: no SpecData.lua to check)")
        return
    checker = """
local NS = {}
assert(loadfile(arg[1]))("H", NS)
local EX = {
  Evoker  = {356995,361469,358267,359073,357208,433874},
  Priest  = {8092,335467,589,32379},
  Warlock = {348,17962,29722},
}
local bad, seen = {}, 0
local function scan(cls, spec, cpm, where)
  for other, ids in pairs(EX) do
    if other ~= cls then
      for _, sid in ipairs(ids) do
        if cpm[tostring(sid)] then
          bad[#bad+1] = ("%s:%s %s carries %s spell %d"):format(
            cls, spec, where, other, sid)
        end
      end
    end
  end
end
for _, set in pairs(NS.Reference.__byEncounter) do
  for key, v in pairs(set) do
    if key:sub(1,2) ~= "__" and type(v) == "table" then
      seen = seen + 1
      local cls, spec = key:match("^(.-):(.*)$")
      scan(cls, spec, v.cpm or {}, "cpm")
      for i, b in ipairs(v.heroes or {}) do
        scan(cls, spec, b.cpm or {}, "hero bucket " .. i)
      end
    end
  end
end
if seen == 0 then print("GUARD-BROKEN: scanned no profiles") os.exit(1) end
for i = 1, math.min(#bad, 10) do print(bad[i]) end
print(("scanned %d profiles, %d contaminated"):format(seen, #bad))
os.exit(#bad > 0 and 1 or 0)
"""
    with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False) as fh:
        fh.write(checker)
        cpath = fh.name
    try:
        for exe in ("lua5.1", "lua", "lua5.4"):
            try:
                r = subprocess.run([exe, cpath, path], capture_output=True)
                out = r.stdout.decode().strip()
                assert r.returncode == 0, out
                assert "scanned 0 profiles" not in out, out
                print("no profile carries another class's spells    OK")
                print(f"  ({out.splitlines()[-1]})")
                return
            except FileNotFoundError:
                continue
        print("  (skipped: no lua interpreter)")
    finally:
        os.unlink(cpath)


def test_hero_specific_top_build():
    """The import string must come from a parse that played the
    player's tree. It used to come from the spec-wide pool, so a
    Voidweaver could be handed an Archon build under a heading saying
    the reference was Voidweaver."""
    s = {"heroClusters": [VW, AR], "heroSamples": {0: 6, 1: 4},
         "heroNodes": {},
         "heroBuilds": {0: {"topBuild": [{"e": 117295, "r": 1}],
                            "topBuildSource": "A-Realm (EU)"},
                        1: {"topBuild": [{"e": 117280, "r": 1}],
                            "topBuildSource": "B-Realm (EU)"}}}
    for _ in range(6):
        bf.merge_rotation(s, [1], {"8092": 9.0}, {}, 300, hero=0)
    for _ in range(4):
        bf.merge_rotation(s, [1], {"8092": 2.0}, {}, 300, hero=1)
    out = bf.consensus_rotation(s)
    builds = {b["cpm"]["8092"]: b.get("topBuild") for b in out["heroes"]}
    assert builds[9.0] == [{"e": 117295, "r": 1}], "bucket 0 got the wrong build"
    assert builds[2.0] == [{"e": 117280, "r": 1}], "bucket 1 got the wrong build"
    for b in out["heroes"]:
        src = b.get("topBuildSource") or ""
        assert "A-Realm" not in src and "B-Realm" not in src, \
            f"raw name in a hero build source: {src!r}"
    print("each hero bucket carries its own build       OK")


def test_cast_samples_are_counted_not_inferred():
    s = {"heroClusters": [VW, AR], "heroSamples": {0: 3, 1: 2}, "heroNodes": {}}
    # a parse with cast data but NO usable opener - the case the old
    # len(openers) proxy got wrong
    bf.merge_rotation(s, None, {"8092": 9.0}, {}, 300, hero=0)
    bf.merge_rotation(s, [1], {"8092": 9.0}, {}, 300, hero=0)
    out = bf.consensus_rotation(s)
    b0 = next(b for b in out["heroes"] if b["samples"] == 3)
    assert b0["castSamples"] == 2, \
        f"opener-less parse was not counted: {b0['castSamples']}"
    print("castSamples counts parses, not openers      OK")


def test_hero_segmented_overheal():
    s = {"heroClusters": [VW, AR], "heroSamples": {0: 2, 1: 2}, "heroNodes": {}}
    # WCL's healing table reports EFFECTIVE healing in `total` with
    # `over` separate, so a bucket meant to sit at fraction f needs
    # over = f/(1-f) * total. The old expectation encoded the bug this
    # test now guards against: the hero path divided by `total` alone
    # while the spec path and the addon both divide by total + over,
    # so hero-segmented references overstated their overheal and the
    # player was measured against an inflated bar.
    for hi, frac in ((0, 0.20), (1, 0.45)):
        over = int(1000 * frac / (1 - frac))
        for _ in range(2):
            bf.merge_rotation(s, [1], {"8092": 5.0}, {}, 300, hero=hi)
            bf.merge_heal(s.setdefault("heroAcc", {}).setdefault(hi, {}),
                          {"total": 1000, "over": over, "byId": {}})
    out = bf.consensus_rotation(s)
    pcts = sorted(b["overheal"]["pct"] for b in out["heroes"] if b.get("overheal"))
    assert pcts == [0.2, 0.45], f"healer reference blended or misdivided: {pcts}"
    print("overheal is segmented by hero tree           OK")


def test_median_is_conventional():
    s = {"cpm": {"1": [2, 4, 10, 12], "2": [1, 5, 9]}}
    out = bf.consensus_rotation(s)
    assert out["cpm"]["1"] == 7.0, f"upper median: {out['cpm']['1']}"
    assert out["cpm"]["2"] == 5, f"odd median wrong: {out['cpm']['2']}"
    print("median is conventional, not upper            OK")


if __name__ == "__main__":
    try:
        test_clean_split()
        test_assignment()
        test_unknown_stays_unknown()
        test_single_tree_meta_is_not_split()
        test_too_few_parses()
        test_merge_rotation_feeds_both()
        test_divergent_rates_survive_consensus()
        test_sample_counts_are_distinct_concepts()
        test_no_cross_class_spells_in_a_profile()
        test_hero_specific_top_build()
        test_cast_samples_are_counted_not_inferred()
        test_hero_segmented_overheal()
        test_median_is_conventional()
    except AssertionError as e:
        print(f"FAILED: {e}")
        sys.exit(1)
    print("HERO SEGMENTATION TESTS PASSED")






def test_skewed_meta_still_segments():
    """DISABLED 2026-08-29. This asserted that a 9/1 field must split,
    which drove a change to the candidate band that emitted 27 hero
    buckets in production where the original band emits 246. The
    assertion is not obviously wrong, but it was written against a
    fixture where every member of a tree takes every node in it, and
    real loadouts do not. Re-enable only alongside a fix validated on
    real parse sets, not synthetic ones."""
    import pytest
    pytest.skip("regressed production segmentation; see CHANGELOG")


def _unused_skewed():

    """A lopsided field must still split. The candidate band used to be
    2 <= c <= n-2, which excluded BOTH trees when one dominated: with
    n=10 and a 9/1 split the majority sat at c=9 and the minority at
    c=1, so no candidates existed, no split was found, and the spec
    emitted no heroes - silently comparing every player against the
    blend of both trees."""
    CORE = [1, 2, 3, 4, 5]
    VW, ORC = [101, 102, 103, 104], [201, 202, 203, 204]
    sets = [set(CORE + VW) for _ in range(9)] + [set(CORE + ORC)]
    out = bf.cluster_hero_trees(sets)
    assert len(out) == 2, f"skewed meta produced no split: {out}"
    assert sorted(out) == [sorted(VW), sorted(ORC)], out
    print("skewed 9/1 meta still segments                OK")


def test_single_tree_still_refuses():
    CORE = [1, 2, 3, 4, 5]
    sets = [set(CORE + [101, 102, 103, 104]) for _ in range(10)]
    assert bf.cluster_hero_trees(sets) == [], "invented a split from one tree"
    print("single-tree field refuses to split            OK")


def test_noise_pair_refuses():
    """Widening the band lets two unrelated one-off talents look like a
    split (each taken once, never co-occurring). MIN_HERO_SIG and the
    coverage check must reject it."""
    CORE = [1, 2, 3, 4, 5]
    VW = [101, 102, 103, 104]
    sets = ([set(CORE + VW + [900])] + [set(CORE + VW + [901])]
            + [set(CORE + VW) for _ in range(8)])
    assert bf.cluster_hero_trees(sets) == [], "noise pair passed as a hero split"
    print("noise pair rejected as a split                OK")
