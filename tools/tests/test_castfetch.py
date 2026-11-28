#!/usr/bin/env python3
"""fetch_casts_for returns seven values on every path.

It used to return four, grew to seven, and its three early exits were
never updated. The caller unpacks seven, so each exit raised

    ValueError: not enough values to unpack (expected 7, got 4)

which the per-parse guard caught and printed as "cast fetch failed for
one parse". It appeared several HUNDRED times in the 2026-09-12 refresh
and sat in the handoff for weeks as an undiagnosed API shape problem.

It was never the API. Every one of those lines was this function's own
way of saying "nothing to fetch here" - and each cost a cast log and
reported a mystery instead of a reason. 66 buckets shipped under five
cast logs partly because of it.

An arity mismatch on a path nobody exercises is invisible to every test
that only exercises the happy path, which is why this file walks all
four.
"""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import blueprint_fetch as bf

fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-48s got %-28s want %s"
          % ("ok" if ok else "FAIL", name, repr(got), repr(want)))


class FakeW:
    """Just enough Warcraft Logs to reach each exit."""

    def __init__(self, fight=None, src=None, events=None):
        self._fight, self._src, self._events = fight, src, events or []

    def combatant_info(self, code, fight_id, quiet=False):
        return self._fight, {}

    def resolve_source_id(self, details, name, cls):
        return self._src

    def casts(self, code, fight, src, quiet=False):
        return self._events


GOOD_REPORT = {"report": {"code": "abc", "fightID": 7},
               "name": "Someone", "class": "Priest"}

print("every exit returns seven values")
# THE WHOLE BUG. Four of anything here and the caller raises.
cases = [
    ("no report code", {}, FakeW(), "no report code"),
    ("unreadable fight", GOOD_REPORT, FakeW(None),
     "fight not readable"),
    ("player not in the fight", GOOD_REPORT, FakeW({"id": 1}, None),
     "player not found in the fight"),
]
for label, entry, w, reason in cases:
    out = bf.fetch_casts_for(w, entry)
    check("%s returns seven" % label, len(out), 7)
    check("%s yields no sequence" % label, out[0], None)
    check("%s says why" % label, out[6], reason)

print("the success path returns seven too")
# Not assumed: if the happy path ever returns a different count, the
# early exits matching each other proves nothing.
events = [{"timestamp": 1000, "type": "cast", "abilityGameID": 348},
          {"timestamp": 2500, "type": "cast", "abilityGameID": 348}]
out = bf.fetch_casts_for(FakeW({"id": 1, "startTime": 0, "endTime": 60000},
                               12, events), GOOD_REPORT)
check("seven values", len(out), 7)
check("and a sequence this time", bool(out[0]), True)

print("the reasons are distinct")
# Three exits collapsing to one string would leave the operator no
# better off than the ValueError did.
reasons = {c[3] for c in cases}
check("three different reasons", len(reasons), 3)
check("none of them empty", all(r for r in reasons), True)

print("the unpack the caller performs actually works")
# The failure was never inside this function - it was at the caller's
# seven-name assignment. Perform it here so a future arity change
# breaks a test rather than a four hour fetch.
for label, entry, w, _r in cases:
    try:
        (seq, cpm, trans, dur, first_at,
         rdeaths, rphases) = bf.fetch_casts_for(w, entry)
        ok = seq is None and isinstance(rphases, str)
    except ValueError as exc:
        ok = "unpack: %s" % exc
    check("%s unpacks cleanly" % label, ok, True)

if fails:
    print("FAILED test_castfetch (%d failures)" % fails)
    sys.exit(1)
print("PASSED test_castfetch (0 failures)")
