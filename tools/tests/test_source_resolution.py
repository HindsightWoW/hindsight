"""resolve_source_id must never substitute a different player.

The shipped bug: when a ranking's player was anonymised, the name
lookup failed and the code returned the FIRST player in the report.
That player's entire cast history was then merged into the sampled
spec's reference. Five of 680 profiles shipped contaminated - a Shadow
Priest reference containing Disintegrate, Living Flame and Hover at
Evoker rates, which reads as a completely plausible profile.

Nothing downstream could detect it: the rates were sane, the sample
counts looked right, and the file parsed. The only defence is refusing
to guess at the source in the first place."""
import sys
import os
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import blueprint_fetch as bf


class FakeWCL(bf.WCL):
    def __init__(self):
        pass          # no auth for a pure-logic test


DETAILS = {"data": {"playerDetails": {
    "dps": [
        {"id": 11, "name": "Evokerdude", "type": "Evoker"},
        {"id": 22, "name": "Shadowguy", "type": "Priest"},
    ],
    "healers": [{"id": 33, "name": "Healbot", "type": "Paladin"}],
}}}


def test_exact_name_resolves():
    w = FakeWCL()
    assert w.resolve_source_id(DETAILS, "Shadowguy") == 22
    assert w.resolve_source_id(DETAILS, "Healbot") == 33
    print("named player resolves to their own id        OK")


def test_anonymous_returns_none_not_a_stranger():
    w = FakeWCL()
    got = w.resolve_source_id(DETAILS, "Anonymous")
    assert got is None, (
        f"returned {got} for an unidentifiable parse - that is another "
        f"player's cast history about to be merged into the reference")
    print("unidentifiable parse resolves to nothing     OK")


def test_missing_name_returns_none():
    w = FakeWCL()
    assert w.resolve_source_id(DETAILS, None) is None
    assert w.resolve_source_id(DETAILS, "") is None
    print("absent name never falls back to a stranger   OK")


def test_empty_details():
    w = FakeWCL()
    assert w.resolve_source_id({}, "Shadowguy") is None
    assert w.resolve_source_id(None, "Shadowguy") is None
    print("empty playerDetails degrades to nothing      OK")


def test_flat_list_shape_still_works():
    """M+ keystones return a flat list; that shape must keep resolving."""
    w = FakeWCL()
    flat = {"data": {"playerDetails": [
        {"id": 7, "name": "Keyrunner", "type": "Monk"},
    ]}}
    assert w.resolve_source_id(flat, "Keyrunner") == 7
    assert w.resolve_source_id(flat, "Someone Else") is None
    print("flat keystone shape resolves, no fallback    OK")


DUPES = {"data": {"playerDetails": {"dps": [
    {"id": 5, "name": "Shadow", "type": "Shaman"},
    {"id": 6, "name": "Shadow", "type": "Mage"},
]}}}


def test_same_name_different_class():
    """Names are not unique across realms. A raid report lists both
    with no realm attached, and "first match" picked whoever WCL
    ordered first - which put a Shaman's whole rotation into an Arcane
    Mage profile."""
    w = FakeWCL()
    assert w.resolve_source_id(DUPES, "Shadow", "Mage") == 6, \
        "class should disambiguate a shared name"
    assert w.resolve_source_id(DUPES, "Shadow", "Shaman") == 5
    got = w.resolve_source_id(DUPES, "Shadow")
    assert got is None, \
        f"an ambiguous name with no class hint must resolve to nothing, got {got}"
    print("shared names resolve by class, else nothing   OK")


def test_class_mismatch_rejected():
    w = FakeWCL()
    assert w.resolve_source_id(DETAILS, "Shadowguy", "Warlock") is None, \
        "a single match whose class contradicts the ranking must be rejected"
    assert w.resolve_source_id(DETAILS, "Shadowguy", "Priest") == 22
    print("class mismatch on a lone match is rejected    OK")


if __name__ == "__main__":
    try:
        test_exact_name_resolves()
        test_anonymous_returns_none_not_a_stranger()
        test_missing_name_returns_none()
        test_empty_details()
        test_flat_list_shape_still_works()
        test_same_name_different_class()
        test_class_mismatch_rejected()
    except AssertionError as e:
        print(f"FAILED: {e}")
        sys.exit(1)
    print("SOURCE RESOLUTION TESTS PASSED")


