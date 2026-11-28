"""emit_lua must be non-destructive.

The bug this pins: emit_lua() read its encounter metadata with
bundle.pop(), which REMOVED __name/__zone/__kind from the caller's dict.
That was invisible while emit ran once, at the end of the build. When the
incremental write landed - "write the Lua file as we go, not only at the
end" - emit_lua started running after every encounter on the same dict.
The first call stripped __name; every later call fell back to
str(encID). The shipped file was complete, valid Lua, correct in every
other respect, and named 17 of 18 encounters by raw WCL id.

Nothing in the build log showed it: the log line prints `nm` from before
the pop, so it read "42 specs for Voidscar Arena" while writing
__name = "12923". Only the addon's dropdown showed numbers.

Same family as test_encounter_names / harness16: a bug whose output
looks entirely plausible until something downstream reads it.
"""
import sys
import os
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import blueprint_fetch as bf


def make_bundle():
    return {
        "12923": {
            "__name": "Voidscar Arena",
            "__zone": "Mythic+ Season 2",
            "__kind": "dungeon",
            "Priest:Shadow": {"cpm": {"8092": 5.0}, "samples": 24,
                              "runSeconds": 1693},
        },
        "3492": {
            "__name": "Ula'tek",
            "__zone": "The Venomous Abyss",
            "__kind": "raid",
            "Priest:Shadow": {"cpm": {"8092": 4.0}, "samples": 24,
                              "difficulty": "heroic"},
        },
    }


def test_repeated_emit_is_stable():
    """The exact shape of the incremental write: emit on every pass."""
    bundle = make_bundle()
    first = bf.emit_lua({"__multi": bundle})
    second = bf.emit_lua({"__multi": bundle})
    third = bf.emit_lua({"__multi": bundle})
    assert first == second == third, (
        "emit_lua is destructive - repeated calls diverge, which is "
        "exactly what the per-encounter incremental write does")
    print("repeated emit is byte-identical            OK")


def test_names_survive_and_are_not_ids():
    bundle = make_bundle()
    for _ in range(5):
        out = bf.emit_lua({"__multi": bundle})
    assert '__name = "Voidscar Arena"' in out, "dungeon name lost"
    assert '__name = "Ula\'tek"' in out or '__name = "Ula' in out, "raid name lost"
    # the failure mode itself: a name that is just the encounter id
    import re
    ids = re.findall(r'__name = "(\d+)"', out)
    assert not ids, f"encounter named by raw id: {ids}"
    print("names survive repeated emit, none are ids   OK")


def test_source_bundle_not_mutated():
    bundle = make_bundle()
    bf.emit_lua({"__multi": bundle})
    for encID, ref in bundle.items():
        assert "__name" in ref, f"{encID}: emit_lua ate __name"
        assert "__zone" in ref, f"{encID}: emit_lua ate __zone"
        assert "__kind" in ref, f"{encID}: emit_lua ate __kind"
    print("caller's bundle is left intact              OK")


def test_sidecar_keys_stay_out_of_profiles():
    """pop() was also the thing keeping __ keys out of the spec list.
    Switching to get() without filtering would ship __name as a spec."""
    bundle = make_bundle()
    out = bf.emit_lua({"__multi": bundle})
    body = out.split("for k, v in pairs(", 1)[1]
    assert '["__name"]' not in body, "__name leaked into the profile table"
    assert '["__zone"]' not in body, "__zone leaked into the profile table"
    assert '["__kind"]' not in body, "__kind leaked into the profile table"
    print("sidecar keys stay out of the spec list      OK")


if __name__ == "__main__":
    bf.EMIT_SEASON = "season-mn-2"
    try:
        test_repeated_emit_is_stable()
        test_names_survive_and_are_not_ids()
        test_source_bundle_not_mutated()
        test_sidecar_keys_stay_out_of_profiles()
    except AssertionError as e:
        print(f"FAILED: {e}")
        sys.exit(1)
    print("EMIT IDEMPOTENCE TESTS PASSED")
