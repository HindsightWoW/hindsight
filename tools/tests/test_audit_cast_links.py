#!/usr/bin/env python3
"""audit_cast_links: same-millisecond pairs the cohort rule misses.

Validation on Ula'tek found one press logged under two ids counted twice
in the shipped reference (Shuriken Storm 197835 + 212743, Consuming Fire,
Skull Bash; Divine Hymn's cast + its ticks). classify_cast_links reads
which of two same-millisecond events came first, and that order flips
between logs, so neither direction reaches its share. The audit finds
pairs that co-fire in EITHER order and the current rule did not link.
"""
import os
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import audit_cast_links as acl  # noqa: E402

fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-60s got %r%s" % ("ok" if ok else "FAIL", name, got,
                                     "" if ok else "  want %r" % (want,)))


def parse(n, after):
    return {"cpm": {}, "cofire": {"n": n, "after": after, "any": {}}}


parses = []
for i in range(6):
    flip = i % 2 == 0
    # 1:1 pair whose same-ms order flips between logs (Shuriken Storm)
    a, b = (100, 200) if flip else (200, 100)
    after = {str(b): {str(a): 50}}
    # cast + ticks (Divine Hymn): 3 casts, each with a tick in the same ms
    after["302"] = {"301": 3}
    # an already-linked echo, always the same order
    after["402"] = {"401": 20}
    # a loose pair: together only half the time
    after["502"] = {"501": 5}
    parses.append(parse({"100": 50, "200": 50, "301": 3, "302": 15,
                         "401": 20, "402": 20, "501": 10, "502": 10}, after))
cache = {"__acc_3492": {"Rogue:Subtlety": {"parses": parses}}}

found = acl.audit(cache)
pairs = sorted(tuple(sorted((f["a"], f["b"]))) for f in found)
check("an order-flipping 1:1 pair is found", (100, 200) in pairs, True)
check("a cast and its ticks are found", (301, 302) in pairs, True)
check("a pair the current rule links is not reported again", (401, 402) in pairs, False)
check("a pair that co-fires only sometimes is not found", (501, 502) in pairs, False)
one = [f for f in found if tuple(sorted((f["a"], f["b"]))) == (100, 200)][0]
check("it says where and how strongly", (one["encounter"], one["spec"], one["agree"], one["parses"]),
      ("3492", "Rogue:Subtlety", 6, 6))

print("AUDIT CAST LINKS TESTS " + ("PASSED" if fails == 0 else "%d FAILED" % fails))
raise SystemExit(1 if fails else 0)
