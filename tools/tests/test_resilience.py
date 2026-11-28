"""A bad response must cost one parse, never the run.

The build crashed two hours in on a Mythic+ dungeon: playerDetails came
back as a list rather than a dict of role buckets, resolve_source_id
called .get on it, and the exception took the whole run down. Worse,
SpecData.lua was only written after the loop, so there was nothing on
disk to show for the work that HAD succeeded.
"""
import sys
sys.path.insert(0, '.')
import blueprint_fetch as bf

R = bf.WCL.resolve_source_id

class W:  # bare carrier for the unbound method
    pass

w = W()

# ---- every shape playerDetails has been seen in --------------------
shapes = {
    "role buckets": {"data": {"playerDetails": {
        "dps": [{"id": 7, "name": "Ana"}],
        "healers": [{"id": 8, "name": "Bo"}]}}},
    "flat list under data": {"data": {"playerDetails": [
        {"id": 7, "name": "Ana"}, {"id": 8, "name": "Bo"}]}},
    "bare list": [{"id": 7, "name": "Ana"}],
    "buckets, no wrapper": {"dps": [{"id": 7, "name": "Ana"}]},
    "double wrapped": {"data": {"playerDetails": {"data": {
        "dps": [{"id": 7, "name": "Ana"}]}}}},
}
for label, payload in shapes.items():
    got = R(w, payload, "Ana")
    assert got == 7, f"{label}: expected id 7, got {got!r}"
print("resolves a source id from every known shape       OK")

# ---- and never raises on nonsense ----------------------------------
for junk in (None, [], {}, 42, "text", {"data": None},
             [[[{"nope": 1}]]], {"data": {"playerDetails": "?"}}):
    R(w, junk, "Ana")     # must simply return None
print("returns None on junk instead of raising           OK")

# ---- anonymised parses resolve to NOTHING --------------------------
# This assertion used to require the opposite: "should fall back to the
# first player". That contract was the bug. When a ranking's player is
# anonymised the name never matches, and returning the first record in
# the report meant a stranger's entire cast history was merged into the
# sampled spec's reference - five of 680 shipped profiles carried
# another class's rotation at plausible-looking rates.
#
# Resilience means not crashing on a shape we did not expect. It does
# not mean inventing an answer when we cannot identify the player.
anon = {"data": {"playerDetails": {"dps": [{"id": 3, "name": "Anonymous"}]}}}
assert R(w, anon, "SomeoneElse") is None, \
    "an unidentifiable parse must resolve to nothing, not to a stranger"
assert R(w, anon, "Anonymous") == 3, "an exact name match must still work"
print("unidentifiable parse resolves to nothing          OK")

print("RESILIENCE TESTS PASSED")
