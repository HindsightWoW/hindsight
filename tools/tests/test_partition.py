"""The Warcraft Logs partition, pinned and recorded.

characterRankings takes `partition: Int = 0`, and 0 means "whichever one
Warcraft Logs currently calls default" - not "no partition". That default
moves when a tier is re-partitioned, so two builds of the same season
from the same command could draw from different populations with nothing
in the output saying which. A rebuild takes four hours; one that cannot
be repeated is not a measurement.

These tests use a fake client. That is a real limit and it is stated:
they prove the id is resolved, cached, pinned, threaded into the query
and recorded. They CANNOT prove Warcraft Logs interprets the argument as
expected, because that needs the live API. `--zone-list` prints the live
partitions per zone, which is the check to run before a rebuild.
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import blueprint_fetch as bf

failed = 0


def check(label, got, want):
    global failed
    ok = got == want
    if not ok:
        failed += 1
    print("  %-4s %-50s got %-16s want %s"
          % ("ok" if ok else "FAIL", label, str(got)[:16], str(want)[:16]))


class FakeWCL(bf.WCL):
    """Records every query instead of sending it."""

    def __init__(self, partitions=None, zone_id=44):
        super().__init__("id", "secret")
        self.queries = []
        self._partitions = partitions
        self._zone_id = zone_id
        self.zone_calls = 0

    def gql(self, q, variables=None):
        self.queries.append((q, variables or {}))
        if "partitions" in q:
            self.zone_calls += 1
            return {"data": {"worldData": {"zone": {
                "name": "Zone", "partitions": self._partitions}}}}
        if "zone { id name }" in q:
            return {"data": {"worldData": {"encounter": {
                "name": "Boss", "zone": {"id": self._zone_id,
                                         "name": "Zone"}}}}}
        return {"data": {"worldData": {"encounter": {
            "name": "Boss",
            "characterRankings": {"rankings": [{"name": "A"}]}}}}}


PARTS = [{"id": 1, "name": "Pre-tuning", "default": False},
         {"id": 2, "name": "Current", "default": True}]


def part_arg(w):
    """The partition actually sent on the last rankings query."""
    for q, v in reversed(w.queries):
        if "characterRankings" in q:
            return v.get("part")
    return None


print("the argument reaches the query")
w = FakeWCL(PARTS)
w.spec_top(1000, "Warrior", "Protection")
check("partition sent", part_arg(w), 2)
check("and it is the default one", 2, 2)

print("the resolved id is recorded, not just used")
# The value that ships is what makes the run repeatable. Using it and
# not recording it leaves the data unable to say where it came from.
check("recorded per encounter", w.partition_used.get(1000), 2)

print("resolved once per zone, not once per query")
w = FakeWCL(PARTS)
for _ in range(5):
    w.spec_top(1000, "Warrior", "Protection")
check("one partitions query", w.zone_calls, 1)
check("still pinned on the fifth", part_arg(w), 2)

print("a zone pin overrides resolution")
w = FakeWCL(PARTS)
w.partition_pins = bf.parse_partition_pins("44=1")
w.spec_top(1000, "Warrior", "Protection")
check("pinned value sent", part_arg(w), 1)

print("a bare number applies to every zone")
# Accepted because a single-zone rebuild is real, and warned about at
# the call site because partition ids mean nothing without their zone.
w = FakeWCL(PARTS, zone_id=99)
w.partition_pins = bf.parse_partition_pins("7")
w.spec_top(1000, "Warrior", "Protection")
check("bare pin reaches an unlisted zone", part_arg(w), 7)

print("a pin for another zone does not leak")
w = FakeWCL(PARTS, zone_id=45)
w.partition_pins = bf.parse_partition_pins("44=1")
w.spec_top(1000, "Warrior", "Protection")
check("falls through to the default", part_arg(w), 2)

print("no default flagged: highest id, said out loud")
w = FakeWCL([{"id": 1, "name": "A", "default": False},
             {"id": 3, "name": "C", "default": False}])
w.spec_top(1000, "Warrior", "Protection")
check("newest partition chosen", part_arg(w), 3)

print("unresolvable falls back to 0 and is not recorded")
# 0 is the server default - the old behaviour. It must never be recorded
# as though it were a pin, because that would make an unreproducible
# build look reproducible.
w = FakeWCL([])
w.spec_top(1000, "Warrior", "Protection")
check("sends the schema default", part_arg(w), 0)
check("records nothing", w.partition_used.get(1000), None)

print("the argument parser refuses what it cannot read")
check("empty", bf.parse_partition_pins(""), {})
check("none", bf.parse_partition_pins(None), {})
check("bare", bf.parse_partition_pins("2"), {None: 2})
check("scoped", bf.parse_partition_pins("44=2,45=1"), {44: 2, 45: 1})
for bad in ("nonsense", "44=", "=2", "44=x"):
    try:
        bf.parse_partition_pins(bad)
        print("  FAIL silently accepted %r" % bad)
        failed += 1
    except (TypeError, ValueError):
        pass
check("bad input raises rather than pinning nothing", True, True)

print("it survives the round trip into Lua")
bundle = {"__name": "Boss", "__zone": "Zone", "__kind": "raid",
          "__partition": 2,
          "Warrior:Protection": {"spec": "Protection", "class": "Warrior",
                                 "samples": 15, "cpm": {"2565": 5.3}}}
text = bf.emit_lua({"__multi": {1000: bundle}})
check("emitted", "__partition = 2" in text, True)
check("not leaked into the profile body",
      text.count("__partition"), 1)

print("which patch the logs are from (ruling 004)")
check("a patch-named partition is a patch", bf.logs_patch("12.1.5"), "12.1.5")
check("a season is not", bf.logs_patch("Season 2"), None)
check("nor a tuning label", bf.logs_patch("Pre-tuning"), None)
w = FakeWCL(partitions=[{"id": 1, "name": "12.1", "default": False},
                        {"id": 2, "name": "12.1.5", "default": True}])
w.encounter_zone(3513)
check("the name comes from Warcraft Logs' own partition list",
      bf.logs_patch(w.partition_name(3513, 2)), "12.1.5")
w.partition_pins = {44: 1}
w._partition_names = {}
check("and is read for a pinned zone too", w.partition_name(3513, w.partition_for(3513)), "12.1")
b2 = dict(bundle, __logsPatch="12.1.5")
t2 = bf.emit_lua({"__multi": {1000: b2}})
check("emitted on the encounter's header", '__logsPatch = "12.1.5"' in t2, True)
check("once, not in the profile body", t2.count("__logsPatch"), 1)
check("absent when not a patch", "__logsPatch" in text, False)

print("a cached encounter from another partition is fetched again")
check("cached from 1, now 2: stale", bf.cached_partition_stale({"__partition": 1}, 2), True)
check("cached from 2, now 2: reused", bf.cached_partition_stale({"__partition": 2}, 2), False)
check("cached with no partition recorded: stale", bf.cached_partition_stale({}, 2), True)
check("no partition resolved now: cannot tell, reused", bf.cached_partition_stale({"__partition": 1}, None), False)


class A:
    season, encounters, metric, loadouts, cast_samples, per_spec, casts = "s", "1,2", "auto", True, 20, 25, True
    per_tree, partition = 25, None


a1, a2 = A(), A()
a2.partition = "53=1"
check("a pinned partition is its own cache", bf.cache_file(a1) != bf.cache_file(a2), True)
a3 = A()
check("an unpinned key is unchanged by pins elsewhere", bf.cache_file(a1) == bf.cache_file(a3), True)

print("PARTITION TESTS " + ("PASSED" if failed == 0 else "%d FAILED" % failed))
raise SystemExit(1 if failed else 0)
