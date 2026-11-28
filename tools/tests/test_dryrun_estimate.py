#!/usr/bin/env python3
"""The dry run's call estimate must count cast logs.

It printed "~2178 API calls" for an 18-encounter build with 20 cast logs
per spec: the formula charged 2 calls per spec for ALL cast data and
ignored --cast-samples. Each cast log is several requests (fight info,
paged cast events, deaths), so the real figure was ~30x higher - the
estimate existed so "a surprise rate-limit is not the first sign that
something was misconfigured", and it would have been exactly that.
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
    print("  %-4s %-56s got %-10r%s" % ("ok" if ok else "FAIL", name, got,
                                         "" if ok else "  want %r" % (want,)))


est = getattr(bf, "estimate_calls", None)
check("estimate_calls exists", callable(est), True)
if callable(est):
    no_casts = est(18, casts=False, cast_samples=20)
    five = est(18, casts=True, cast_samples=5)
    twenty = est(18, casts=True, cast_samples=20)
    check("rankings only: one per spec per encounter, plus the encounter",
          no_casts, 18 * (1 + 40))
    check("cast logs scale the estimate", twenty > five > no_casts, True)
    check("20 cast logs cost CALLS_PER_CAST_LOG each",
          twenty - no_casts, 18 * 40 * 20 * bf.CALLS_PER_CAST_LOG)
    check("the 18-encounter build is tens of thousands, not 2178",
          twenty > 50000, True)

print("DRYRUN ESTIMATE TESTS " + ("PASSED" if fails == 0 else "%d FAILED" % fails))
raise SystemExit(1 if fails else 0)
