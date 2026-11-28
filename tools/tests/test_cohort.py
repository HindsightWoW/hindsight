#!/usr/bin/env python3
"""Which parses become the reference.

The pipeline took WCL's top N by metric and used all of them,
unfiltered. Nothing rejected a parse that could not be a fair
reference; the only quality signal anywhere was an IMPLAUSIBLE cast
rate warning that fired after the fact and changed nothing.

These lock the two properties that matter most, because both failure
modes are silent:

  a filter must never empty or thin the cohort - a reference of three
  is worse than a reference of fifteen with one oddity in it

  a filter must never throw - WCL has changed ranking payloads before,
  and an exception inside selection takes a 4-hour rebuild with it
"""

import os
import sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from blueprint_fetch import (select_cohort, _entry_duration,
                             COHORT_POLICY_VERSION)


def entry(dur=None, code="abc", fight=1, name="Someone"):
    e = {"name": name, "report": {"code": code, "fightID": fight}}
    if dur is not None:
        e["duration"] = dur
    return e


failed = 0


def check(label, got, want):
    global failed
    ok = got == want
    if not ok:
        failed += 1
    print("  %s %-52s got %-14s want %s"
          % ("ok " if ok else "FAIL", label, repr(got)[:14], repr(want)[:14]))


def main():
    global failed

    print("a normal field passes through, capped at what we keep")
    ents = [entry(dur=300) for _ in range(30)]
    kept, rep = select_cohort(ents, keep=15)
    check("kept the cap", len(kept), 15)
    check("offered recorded", rep["offered"], 30)
    check("policy version recorded", rep["policy"], COHORT_POLICY_VERSION)
    check("nothing dropped", "dropped" in rep, False)

    print("parses we could never fetch are dropped before costing a call")
    ents = [entry(dur=300) for _ in range(10)]
    ents.append({"name": "no report"})
    ents.append({"name": "no fight", "report": {"code": "x"}})
    kept, rep = select_cohort(ents, keep=15)
    check("both dropped", rep["dropped"]["unfetchable"], 2)
    check("rest kept", len(kept), 10)

    print("duration outliers go, relative to the field's own median")
    # 12 parses around 300s, plus a 20s oddity and a 40-minute one.
    ents = [entry(dur=300 + i) for i in range(12)]
    ents.insert(0, entry(dur=20))
    ents.append(entry(dur=2400))
    kept, rep = select_cohort(ents, keep=15)
    check("two outliers dropped", rep["dropped"]["duration_outlier"], 2)
    check("the field survives", len(kept), 12)
    durs = [_entry_duration(e) for e in kept]
    check("no oddity survived", (20 in durs) or (2400 in durs), False)

    print("a thin field is never filtered thinner")
    # Five parses, one an outlier. Filtering would leave four.
    ents = [entry(dur=300) for _ in range(4)] + [entry(dur=20)]
    kept, rep = select_cohort(ents, keep=15)
    check("all five kept", len(kept), 5)
    check("no duration filtering attempted",
          "duration_outlier" in rep.get("dropped", {}), False)

    print("a filter that would gut the cohort declines instead")
    # Above the thin threshold, but almost everything is an outlier.
    ents = [entry(dur=300), entry(dur=305)] + [entry(dur=20) for _ in range(5)]
    kept, rep = select_cohort(ents, keep=15)
    check("nothing removed", len(kept), 7)
    check("and it says why",
          "duration_filter_skipped_thin" in rep.get("dropped", {}), True)

    print("missing durations do not trigger filtering")
    # Only one parse carries duration: the median would be meaningless.
    ents = [entry() for _ in range(9)] + [entry(dur=300)]
    kept, rep = select_cohort(ents, keep=15)
    check("all kept", len(kept), 10)
    check("no duration filtering", "duration_outlier" in rep.get("dropped", {}),
          False)

    print("milliseconds are recognised, not treated as a 5-hour fight")
    check("ms converted", _entry_duration({"duration": 300000}), 300.0)
    check("seconds untouched", _entry_duration({"duration": 300}), 300.0)

    print("trimming the top is opt-in and off by default")
    ents = [entry(dur=300, name=str(i)) for i in range(20)]
    kept, _ = select_cohort(ents, keep=15)
    check("first parse retained by default", kept[0]["name"], "0")
    kept, rep = select_cohort(ents, keep=15, trim_top=3)
    check("with trim, top three gone", kept[0]["name"], "3")
    check("and it is recorded", rep["dropped"]["trimmed_top"], 3)

    print("selection is deterministic")
    ents = [entry(dur=300 + i) for i in range(25)]
    a, _ = select_cohort(ents, keep=15)
    b, _ = select_cohort(ents, keep=15)
    check("same input, same cohort", [x["name"] for x in a],
          [x["name"] for x in b])

    print("degenerate input cannot raise")
    for bad in (None, [], [None], [{}], ["not a dict"],
                [{"report": None}], [{"report": {"code": None}}],
                [{"duration": "nonsense", "report": {"code": "a",
                                                     "fightID": 0}}]):
        try:
            k, r = select_cohort(bad, keep=15)
        except Exception as exc:  # noqa: BLE001
            print("  FAIL raised on %r: %s" % (bad, exc))
            failed += 1
    check("no exception on any malformed input", True, True)
    # fightID 0 is falsy but valid - it must survive.
    k, _ = select_cohort([{"duration": 300,
                           "report": {"code": "a", "fightID": 0}}], keep=15)
    check("fightID 0 is not treated as missing", len(k), 1)

    print("COHORT TESTS " + ("PASSED" if failed == 0 else "%d FAILED" % failed))
    raise SystemExit(0 if failed == 0 else 1)


if __name__ == "__main__":
    main()
