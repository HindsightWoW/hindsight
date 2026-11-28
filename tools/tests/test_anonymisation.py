"""No character name may reach the shipped data file.

This shipped twice. First: only one of the two source fields was
anonymised, leaving 423 character-realm strings. Then: --anonymize
realm stripped the REALM and kept the NAME, so the Build tab read
"from Ompr - the build they killed with" - a real player, named in a
file distributed to everyone.

The second one survived a re-emit because anonymisation ran in
consensus(), before the cache write, so a bundle cached under the old
policy carried its names straight through a stricter one. It now runs
again at emit, which is the only point every path passes through.
"""
import sys
import os
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import blueprint_fetch as bf

REAL = [
    "Ompr-Ravencrest (EU)",
    "Wazocutie (EU)",
    "Frôststrike-Ravencrest (EU)",
    "一之瀬明日奈 (CN)",
    "Анон-Гордунни (EU)",
    "Ompr",
]
FRAGMENTS = ["Ompr", "Wazocutie", "Frôststrike", "一之瀬", "Анон"]


def test_no_name_survives():
    for mode in ("full", "realm"):
        bf.EMIT_ANON = mode
        for name in REAL:
            out = bf._anon_name(name)
            for frag in FRAGMENTS:
                assert frag not in out, f"{mode}: {frag!r} leaked as {out!r}"
    print("no character name survives either mode        OK")


def test_idempotent():
    """Runs twice per build now. A second pass must not change or
    degrade a value the first pass already made safe."""
    for mode in ("full", "realm"):
        bf.EMIT_ANON = mode
        for name in REAL + ["a top EU parse", "a parse from Ravencrest (EU)"]:
            once = bf._anon_name(name)
            twice = bf._anon_name(once)
            assert once == twice, f"{mode}: {once!r} -> {twice!r}"
    print("applying it twice is a no-op                  OK")


def test_realm_keeps_the_realm():
    bf.EMIT_ANON = "realm"
    assert bf._anon_name("Ompr-Ravencrest (EU)") == "a parse from Ravencrest (EU)"
    # a source with no realm must not fall back to the bare name
    assert bf._anon_name("Ompr") == "a top parse"
    print("realm mode keeps the realm, never the name    OK")


def test_region_has_no_parentheses():
    bf.EMIT_ANON = "full"
    out = bf._anon_name("Wazocutie (EU)")
    assert out == "a top EU parse", f"malformed region: {out!r}"
    print("region renders without stray parentheses      OK")


def test_emit_applies_it():
    """The regression that let cached names through: emit must
    anonymise even when the value handed to it was not."""
    bf.EMIT_ANON = "full"
    text = bf.emit_lua({"priest_shadow": {
        "spec": "Shadow", "class": "Priest", "samples": 10,
        "loadoutSource": "Ompr-Ravencrest (EU)",
        "topBuildSource": "Wazocutie (EU)",
        "cpm": {"8092": 5.0},
    }})
    for frag in FRAGMENTS:
        assert frag not in text, f"{frag!r} reached the emitted file"
    assert "a top EU parse" in text
    print("emit anonymises regardless of its input       OK")


def test_cached_unsafe_values_are_repaired():
    """The cache stores finalised profiles, so a bundle built under an
    older policy carries that policy's output. Idempotence must not
    protect a value that is already wrong - or the only fix for a
    cosmetic defect is a four-hour refetch."""
    bf.EMIT_ANON = "realm"
    assert bf._anon_name("a parse from 罗宁 (CN)") == "a top CN parse"
    assert bf._anon_name("a parse from 白银之手 (CN)") == "a top CN parse"
    # a value that IS safe must survive untouched
    assert bf._anon_name("a parse from Tarren Mill (EU)") \
        == "a parse from Tarren Mill (EU)"
    assert bf._anon_name("a top EU parse") == "a top EU parse"
    print("cached non-ASCII values are repaired, not kept OK")


def test_everything_emitted_is_ascii():
    """WoW's default font draws boxes for Cyrillic and CJK. A source
    line reading "a parse from [][][]" looks like a broken addon."""
    for mode in ("full", "realm"):
        bf.EMIT_ANON = mode
        for name in REAL + ["Someone-罗宁 (CN)", "Someone-Гордунни (EU)",
                            "a parse from 金色平原 (CN)"]:
            out = bf._anon_name(name)
            assert out.isascii(), f"{mode}: non-ASCII survived: {out!r}"
    print("every emitted source string is ASCII          OK")


def test_set_b_writes_no_name():
    """1.10.4, ruling 14.17: set B's fixtures, built from a build cache whose
    accumulators carry players' names (seen, parseKeys, topBuildSource,
    loadoutSource), hold none of them."""
    import make_spec_fixtures as msf
    events = [{"type": "cast", "abilityGameID": 116, "timestamp": 1000 * k} for k in range(1, 250)]
    row = {"cpm": {"116": 49.8}, "dur": 300.0, "hero": None, "life": bf.encode_life(events, 0)}
    st = {"castSamples": 1, "cpm": {"116": [49.8]}, "durs": [300.0], "parses": [row],
          "seen": ["%s|AbC|1" % n for n in REAL], "parseKeys": REAL, "topBuildSource": REAL[0],
          "loadoutSource": REAL[1], "heroPopulation": {"40": 1}}
    fx, _c = msf.set_b({"3429": {}, "__acc_3429": {"Mage:Frost": st}})
    blob = "".join(f["text"] for f in fx)
    assert fx, "set B built no fixture"
    for frag in FRAGMENTS + ["Ravencrest", "Gordunni", "(EU)", "(CN)"]:
        assert frag not in blob, f"set B wrote {frag!r}"
    print("set B fixtures carry no name                  OK")


if __name__ == "__main__":
    try:
        test_no_name_survives()
        test_idempotent()
        test_realm_keeps_the_realm()
        test_region_has_no_parentheses()
        test_emit_applies_it()
        test_cached_unsafe_values_are_repaired()
        test_everything_emitted_is_ascii()
        test_set_b_writes_no_name()
    except AssertionError as e:
        print(f"FAILED: {e}")
        sys.exit(1)
    print("ANONYMISATION TESTS PASSED")


