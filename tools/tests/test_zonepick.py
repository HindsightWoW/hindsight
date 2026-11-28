#!/usr/bin/env python3
"""Discovery keeps the current raid tier and the dungeon pool. Not more.

The changelog states the scope: "the current raid tier and the Mythic+
dungeon pool". Discovery took the three newest zones, and since zones
sort newest first, the third was LAST TIER - so Rotmire from Sporefall
reappeared in the encounter list, which 1.0.1 had already removed once.

Driven through the real method with a fake API, because the selection
rule is the thing being tested and a copy of it here would prove
nothing - the same mistake that made evaluate_sensitivity's exclusions
untestable.
"""

import sys

import os
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from blueprint_fetch import WCL

fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-50s got %-26s want %s"
          % ("ok" if ok else "FAIL", name, got, want))


def zone(zid, name, ids):
    return {"id": zid, "name": name,
            "encounters": [{"id": i, "name": "e%d" % i} for i in ids]}


class FakeWCL(WCL):
    """Only the query is faked; the selection logic is the real one."""

    def __init__(self, zones):
        self._zones = zones

    def gql(self, query, variables=None):
        return {"data": {"worldData": {"expansions": [
            {"id": 7, "name": "Midnight", "zones": self._zones}]}}}


# Newest first, as the API returns them: dungeon pool, current raid
# (live and PTR mirror), last tier, and a dummy zone.
ZONES = [
    zone(56, "Mythic+ Season 2 (PTR)", [62993, 62825]),
    zone(55, "Mythic+ Season 2", [12993, 12825, 61762]),
    zone(54, "The Venomous Abyss", [53470, 53445]),
    zone(53, "The Venomous Abyss", [3470, 3445, 3497]),
    zone(52, "Dummy Dome", [3591, 3590]),
    zone(51, "Sporefall (PTR)", [53159]),
    zone(50, "Sporefall", [3159]),
]

# The second return is the ZONE OBJECTS, not their names. Checked
# rather than assumed - an earlier draft read them as strings and the
# two "is it there" assertions failed against a correct selection.
ids, picked = FakeWCL(ZONES).discover_raid_encounters(quiet=True)
names = [z.get("name", "") for z in (picked or [])]

print("the current tier and the dungeon pool, and nothing else")
check("two zones kept", len(names), 2)
check("the dungeon pool is there",
      any("Mythic+" in n for n in names), True)
check("the current raid is there",
      any("Venomous" in n for n in names), True)

print("last tier stays out - this is the bug that came back")
check("no Sporefall", any("Sporefall" in n for n in names), False)
check("Rotmire is not an encounter", 3159 in ids, False)

print("PTR mirrors and dummies stay out too")
# The mirror rule keeps the lower ids; dummies are filtered by name.
check("no PTR raid ids", 53470 in ids, False)
check("live raid ids kept", 3470 in ids, True)
check("no dummy ids", 3591 in ids, False)

print("both kinds of encounter are present")
check("raid encounters present", 3497 in ids, True)
check("dungeon encounters present", 12993 in ids, True)

print("the rule is a COUNT, not a claim about kinds of zone")
# An earlier fix counted raids and pools separately and capped each at
# one. That broke a tier with two concurrent raids and no pool, which
# test_autodiscovery already protected - a constraint invented here
# that the codebase never had. Two newest zones, whatever they are.
two_raids = [zone(99, "Raid A", [3410, 3411]),
             zone(98, "Raid B", [3401, 3402])]
ids2, picked2 = FakeWCL(two_raids).discover_raid_encounters(quiet=True)
check("two raids and no pool keeps both", len(picked2), 2)
check("and all their encounters", sorted(ids2),
      [3401, 3402, 3410, 3411])

print("asking for breadth still gets breadth")
# max_zones above three is a deliberate multi-tier build.
ids4, picked4 = FakeWCL(ZONES).discover_raid_encounters(max_zones=4,
                                                        quiet=True)
check("more zones when asked", len(picked4) > 2, True)
check("and last tier comes back", 3159 in ids4, True)

if fails:
    print("FAILED test_zonepick (%d failures)" % fails)
    sys.exit(1)
print("PASSED test_zonepick (0 failures)")

print("the default that SHIPS is the argparse one, not the signature")
# THE GAP THAT LET THIS THROUGH. discover_raid_encounters' own default
# was changed to 2 and the build still produced 18 encounters with
# Rotmire in it, because main passes --auto-zones explicitly and that
# parser default was still 3. The signature default is dead code; this
# asserts the value a user actually gets.
#
# Comments stripped, so this cannot match the prose above describing
# the very value it checks - four assertions have failed that way.
import re

from srccode import code_of

_src = code_of("blueprint_fetch.py")
_m = re.search(r'--auto-zones[^)]*?default\s*=\s*(\d+)', _src, re.S)
check("--auto-zones has a default", bool(_m), True)
check("and it is two", _m and _m.group(1), "2")

_sig = re.search(r'def discover_raid_encounters\([^)]*max_zones\s*=\s*(\d+)',
                 _src, re.S)
check("the signature agrees", _sig and _sig.group(1), "2")
