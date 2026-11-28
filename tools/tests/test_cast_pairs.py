#!/usr/bin/env python3
"""Either-order cast pairs (12.1.5 rebuild): one press logged under two ids.

Validation on Ula'tek found Shuriken Storm (197835 + 212743), Consuming
Fire, Skull Bash and Divine Hymn counted twice: the two ids land in the
same millisecond, and which comes first flips between logs, so the echo
rule (which reads the order) linked neither direction. The build now
ships such pairs unordered; the addon keeps whichever id its client can
press. Pins: a flipping 1:1 pair is shipped; a pair the echo rule already
links is not repeated; a triggered id is not paired; a pair that co-fires
only sometimes is not shipped; and the pair reaches the emitted profile.
"""
import os
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import blueprint_fetch as bf  # noqa: E402

fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-62s got %r%s" % ("ok" if ok else "FAIL", name, got,
                                     "" if ok else "  want %r" % (want,)))


def parse(n, after, any_=None):
    return {"cofire": {"n": n, "after": after, "any": any_ or {}}}


parses = []
for k in range(6):
    # 100/200: 20 each, all together; the order flips by log.
    first, second = (100, 200) if k % 2 else (200, 100)
    parses.append(parse(
        {100: 20, 200: 20, 401: 20, 402: 20, 501: 10, 502: 10},
        {second: {first: 20},
         402: {401: 20},                       # an ordinary echo: 402 after 401 always
         502: {501: 4}}))                      # co-fires only sometimes
links = bf.classify_cast_links(parses)
check("a flipping 1:1 pair is shipped", [100, 200] in links["pair"], True)
check("the echo the order rule already links is not repeated as a pair",
      ([401, 402] in links["pair"], links["echo"].get(402)), (False, 401))
check("a pair that co-fires only sometimes is not shipped", [501, 502] in links["pair"], False)
check("neither id of the flipping pair is called an echo",
      (links["echo"].get(100), links["echo"].get(200)), (None, None))

# A triggered id (rides on several presses) is never paired.
tp = []
for k in range(6):
    tp.append(parse({10: 20, 11: 20, 99: 40},
                    {99: {10: 20, 11: 20}, 10: {99: 20}},
                    {99: 40}))
tl = bf.classify_cast_links(tp)
check("a triggered id is triggered", 99 in tl["triggered"], True)
check("and never paired", any(99 in p for p in tl["pair"]), False)

# Fewer than LINK_MIN_PARSES parses: nothing claimed.
check("too few parses: no pair", bf.classify_cast_links(parses[:bf.LINK_MIN_PARSES - 1])["pair"], [])

# The shared rule: the audit reports exactly the pairs the build ships.
import audit_cast_links as acl  # noqa: E402
check("the audit and the build use one rule",
      sorted([f["a"], f["b"]] for f in acl.audit_parses(parses)), sorted(links["pair"]))

# It reaches the Lua the addon reads.
lua = bf.lua_value({"castLinks": {"echo": {}, "triggered": [], "pair": [[100, 200]]}})
check("emitted as a Lua array of pairs", "pair" in lua and "100" in lua and "200" in lua, True)

print("CAST PAIRS TESTS " + ("PASSED" if fails == 0 else "%d FAILED" % fails))
raise SystemExit(1 if fails else 0)
