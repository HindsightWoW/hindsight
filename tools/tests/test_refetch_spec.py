"""--refetch-spec splices one spec back into a cached bundle.

Why it exists: the only way to correct a single bad profile was a full
--fresh rebuild - four hours of API traffic to fix four profiles out of
680. That cost is what makes people ship known defects instead, so the
narrow path has to exist for a weekly cadence to be sustainable.

The splice is the risky part. Everything not named must survive byte
for byte, and a spec that returns nothing must be REMOVED rather than
left stale - the old profile is the thing being corrected, so silently
keeping it is the one outcome that defeats the whole feature.
"""
import sys

import os
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from srccode import code_of
import blueprint_fetch as bf


def cached_bundle():
    return {
        "3492": {
            "__name": "Ula'tek", "__zone": "The Venomous Abyss",
            "__kind": "raid",
            "Mage:Arcane": {"spec": "Arcane", "cpm": {"51505": 9.9},
                            "samples": 24},        # contaminated
            "Priest:Shadow": {"spec": "Shadow", "cpm": {"8092": 5.0},
                              "samples": 24},
            "Warlock:Affliction": {"spec": "Affliction",
                                   "cpm": {"980": 3.0}, "samples": 24},
        },
    }


def splice(done, eid, fresh_ref, combos):
    """Mirror of the generator's splice, isolated so the merge rule can
    be tested without a network round trip."""
    merged = dict(done[eid])
    for cls, spc in combos:
        key = f"{cls}:{spc}"
        merged.pop(key, None)
        if key in fresh_ref:
            merged[key] = fresh_ref[key]
    for k in ("__name", "__zone", "__kind"):
        if k in done[eid]:
            merged[k] = done[eid][k]
    return merged


def test_named_spec_is_replaced():
    done = cached_bundle()
    fresh = {"Mage:Arcane": {"spec": "Arcane", "cpm": {"30451": 8.0},
                             "samples": 24}}
    out = splice(done, "3492", fresh, [("Mage", "Arcane")])
    assert out["Mage:Arcane"]["cpm"] == {"30451": 8.0}, "spec not replaced"
    assert "51505" not in out["Mage:Arcane"]["cpm"], \
        "the contaminated entry survived the refetch"
    print("named spec is replaced wholesale             OK")


def test_other_specs_are_untouched():
    done = cached_bundle()
    before = dict(done["3492"]["Priest:Shadow"])
    fresh = {"Mage:Arcane": {"spec": "Arcane", "cpm": {"30451": 8.0}}}
    out = splice(done, "3492", fresh, [("Mage", "Arcane")])
    assert out["Priest:Shadow"] == before, "an unrelated spec changed"
    assert out["Warlock:Affliction"] == done["3492"]["Warlock:Affliction"]
    assert len(out) == len(done["3492"]), "spec count changed"
    print("every other spec survives untouched          OK")


def test_encounter_metadata_survives():
    done = cached_bundle()
    out = splice(done, "3492", {"Mage:Arcane": {"cpm": {}}},
                 [("Mage", "Arcane")])
    assert out["__name"] == "Ula'tek", "encounter name lost in the splice"
    assert out["__zone"] == "The Venomous Abyss"
    assert out["__kind"] == "raid"
    print("encounter metadata survives the splice       OK")


def test_empty_result_removes_rather_than_keeps():
    """A spec with no parses this time must not keep its old profile -
    the old one is precisely what is being corrected."""
    done = cached_bundle()
    out = splice(done, "3492", {}, [("Mage", "Arcane")])
    assert "Mage:Arcane" not in out, \
        "a failed refetch left the stale profile in place"
    assert "Priest:Shadow" in out, "removal took an innocent spec with it"
    print("a failed refetch removes, never keeps stale  OK")


def test_multiple_specs():
    done = cached_bundle()
    fresh = {"Mage:Arcane": {"cpm": {"30451": 8.0}},
             "Priest:Shadow": {"cpm": {"8092": 6.0}}}
    out = splice(done, "3492", fresh,
                 [("Mage", "Arcane"), ("Priest", "Shadow")])
    assert out["Mage:Arcane"]["cpm"] == {"30451": 8.0}
    assert out["Priest:Shadow"]["cpm"] == {"8092": 6.0}
    assert out["Warlock:Affliction"] == done["3492"]["Warlock:Affliction"]
    print("several specs at once, others still safe     OK")


def test_schema_version_is_in_the_cache_key():
    """The cache stores finalised profiles, so changing consensus()
    without changing the key produces old-shaped data under a new
    build - which is how three separate features appeared not to work."""
    assert hasattr(bf, "CACHE_SCHEMA"), "no cache schema version defined"
    assert isinstance(bf.CACHE_SCHEMA, int) and bf.CACHE_SCHEMA >= 2
    # Comments stripped: this file's own assertions have fired twice
    # on correct code by matching a comment that documented the
    # rule being checked. See srccode.
    src = code_of("blueprint_fetch.py")
    i = src.index("sig = hashlib.md5(")
    assert "schema" in src[i:i + 400], \
        "CACHE_SCHEMA exists but is not part of the cache key"
    print("cache key carries the schema version         OK")


def test_refetch_skips_uncached_encounters():
    """A refetch patches what exists. Building a new encounter from one
    spec would write a 1-profile entry that reads as complete to
    everything downstream."""
    # Comments stripped: this file's own assertions have fired twice
    # on correct code by matching a comment that documented the
    # rule being checked. See srccode.
    src = code_of("blueprint_fetch.py")
    assert "if refetch and str(eid) not in done:" in src, \
        "refetch would build new encounters from a single spec"
    i = src.index("if refetch and str(eid) not in done:")
    # the guard is followed by a multi-line log() then continue; 500
    # chars was simply too short a window, not a missing continue
    assert "continue" in src[i:i + 900], "guard does not skip"
    print("refetch patches only cached encounters       OK")


def test_cache_key_has_one_definition():
    """cache_path.py recomputed the key independently and disagreed
    with the build, because --encounters is rewritten from "auto" to
    the resolved id list before the key is built. The helper said the
    cache existed; the build said it did not; --refetch-spec refused to
    run on a cache that was sitting right there."""
    assert hasattr(bf, "cache_file"), "no shared cache-key function"
    from types import SimpleNamespace
    a = SimpleNamespace(season="auto", encounters="1,2,3", metric="auto",
                        loadouts=True, cast_samples=10, per_spec=24,
                        casts=True)
    p1 = bf.cache_file(a)
    b = SimpleNamespace(**{**a.__dict__, "encounters": "auto"})
    assert bf.cache_file(b) != p1, \
        "resolved ids and 'auto' must not hash to the same cache"

    # Comments stripped: this file's own assertions have fired twice
    # on correct code by matching a comment that documented the
    # rule being checked. See srccode.
    src = code_of("blueprint_fetch.py")
    assert src.count("hashlib.md5(") == 1, \
        "the cache key is computed in more than one place again"
    # cache_path.py is gone: --season and --encounters are BOTH
    # rewritten before the key is computed, so no external tool can
    # derive it. Adoption now happens inside the build, via
    # --adopt-cache, in the same function that owns the formula.
    import os
    assert not os.path.exists("cache_path.py"), \
        "the external key-deriving helper is back; it cannot see the rewrites"
    assert "--adopt-cache" in src and "--show-cache" in src, \
        "the build must own cache adoption"
    print("cache key has exactly one definition          OK")


if __name__ == "__main__":
    try:
        test_named_spec_is_replaced()
        test_other_specs_are_untouched()
        test_encounter_metadata_survives()
        test_empty_result_removes_rather_than_keeps()
        test_multiple_specs()
        test_schema_version_is_in_the_cache_key()
        test_refetch_skips_uncached_encounters()
        test_cache_key_has_one_definition()
    except AssertionError as e:
        print(f"FAILED: {e}")
        sys.exit(1)
    print("REFETCH-SPEC TESTS PASSED")




