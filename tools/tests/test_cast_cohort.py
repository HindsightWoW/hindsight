#!/usr/bin/env python3
"""The cast walk may backfill past unreadable logs, but not forever.

Private and anonymised reports used to cost SAMPLES rather than
candidates: the walk took exactly the first N ranked parses and shipped
whatever survived, so asking for three and hitting two private logs
produced a profile built from one parse. The artifact then read
castSamples = 1 with nothing to say two more had been attempted, and
the addon reported low confidence for a reason no one could see.

The walk now continues down the ranking until it has what it asked for.
That introduces the opposite risk, which is what this file pins: a spec
whose reports are mostly private could walk the entire ranking, and at
some depth the generator is no longer sampling the top of the field. It
is sampling the middle of it. That is a different reference population
and a Phase 4 decision, not something to arrive at by accident because
a guild logs privately.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import blueprint_fetch as bf

failed = 0


def check(label, got, want):
    global failed
    if got != want:
        failed += 1
        print("  FAIL %s: got %r, wanted %r" % (label, got, want))
    else:
        print("  ok   %s" % label)


print("the budget always allows at least what was asked for")
for want in (1, 3, 10, 25):
    check("want %d, plenty available" % want,
          bf.cast_budget(100, want) >= want, True)

print("and never more than exists")
check("fewer candidates than requested", bf.cast_budget(4, 25), 4)
check("no candidates at all", bf.cast_budget(0, 3), 0)

print("it leaves real room to backfill")
# The point of the change. Three samples must be able to survive
# several unreadable reports without falling short.
check("want 3 gets 9 candidates", bf.cast_budget(100, 3), 9)
check("want 25 gets 75", bf.cast_budget(100, 25), 75)

print("but it is bounded, so the cohort stays near the top of the field")
check("want 3 does not walk 100", bf.cast_budget(100, 3) < 100, True)
check("want 10 stays within 30", bf.cast_budget(1000, 10), 30)

print("small requests get an absolute floor, not just a multiple")
# 3x of 1 is 1, which would leave no room to backfill at all. The
# want+5 arm exists for exactly this case.
check("want 1 still gets 6", bf.cast_budget(100, 1), 6)
check("want 2 still gets 7", bf.cast_budget(100, 2), 7)

print("zero request means zero work")
check("want 0", bf.cast_budget(100, 0), 0)
check("negative request", bf.cast_budget(100, -1), 0)

print("the budget is monotonic in the request")
prev = -1
mono = True
for want in range(0, 30):
    b = bf.cast_budget(1000, want)
    if b < prev:
        mono = False
    prev = b
check("never decreases as the request grows", mono, True)

print("%s test_cast_cohort (%d failures)"
      % ("PASSED" if failed == 0 else "FAILED", failed))
sys.exit(1 if failed else 0)
