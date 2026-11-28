#!/usr/bin/env python3
"""1.9.0 needs the 1.9.0 reference: co-fire links (castLinks).

1.9.0 compares every spell id as its own action, and keeps one press
from counting twice with the castLinks the generator measures. An older
artifact has none, so a 1.9.0 package on old data would quietly count
echoes as presses. The gate blocks that pairing the way it blocks every
older version on data that cannot drive it.
"""
import os
import sys
import tempfile

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import identify_artifact as ia  # noqa: E402

fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-58s got %r%s" % ("ok" if ok else "FAIL", name, got,
                                     "" if ok else "  want %r" % (want,)))


base = {"profiles_with_dist": 3, "contextual": "set"}
check("the table names 1.9.0", any(v == "1.9.0" for v, _f, _w in ia.CAPABILITIES), True)
new = dict(base, castLinks=12)
old = dict(base, castLinks=0)
check("new data drives 1.9.0", ia.drives(new), "1.9.0")
check("and nothing is missing for it", ia.unsatisfied(new, "1.9.0"), [])
check("old data drives 1.8.0", ia.drives(old), "1.8.0")
check("and 1.9.0 is blocked on it", len(ia.unsatisfied(old, "1.9.0")), 1)
check("an older package on old data is unaffected", ia.unsatisfied(old, "1.8.9"), [])

with tempfile.TemporaryDirectory() as d:
    p = os.path.join(d, "SpecData.lua")
    with open(p, "w") as fh:
        fh.write('local _, NS = ...\n'
                 'NS.Reference = {\n'
                 '  ["Monk:Brewmaster"] = {\n'
                 '    ["castLinks"] = { ["echo"] = { ["124506"] = 124503 }, ["triggered"] = {} },\n'
                 '  },\n'
                 '  ["Evoker:Preservation"] = {\n'
                 '        castLinks = { ["echo"] = { ["1265991"] = 1265980 }, ["triggered"] = {} },\n'
                 '  },\n'
                 '  ["Priest:Shadow"] = {\n'
                 '  },\n'
                 '}\n')
    info = ia.read_artifact(p)
    # The emitter writes a profile's own fields with BARE names
    # (blueprint_fetch.py: f"        {field} = {lua_value(val)},") - the
    # form the a5aec690600a artifact actually carries, which a reader
    # matching only ["castLinks"] counted as zero and blocked a good build.
    check("the reader counts castLinks in either form", info.get("castLinks"), 2)

print("CAPABILITY 1.9.0 TESTS " + ("PASSED" if fails == 0 else "%d FAILED" % fails))
raise SystemExit(1 if fails else 0)
