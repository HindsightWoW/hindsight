#!/usr/bin/env python3
"""reference_rows.py (ruling 14.16a): the same code on two references,
each placed id that moves given its cause from the references themselves.

Hand-written specsim.lua outputs, one per reference, with one id for each
cause: Lunar Beam claimed by the new castLinks, a talent now cast by 4
players, Cat Form gone from the new cpm, Convoke now an identity id, and
one id that moves for no reason the references give ("other", which
blocks). The summary line is checked word for word.
"""
import os
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import reference_rows as rr  # noqa: E402

failed = 0


def check(name, cond, got=None):
    global failed
    if cond:
        print("  ok    " + name)
    else:
        failed += 1
        print("  FAIL  %s%s" % (name, "" if got is None else "  (got %r)" % (got,)))


def out(places, cpm, n, links=()):
    lines = ["D place %d %s %s" % (i, p, nm.replace(" ", "_")) for i, (p, nm) in sorted(places.items())]
    lines += ["D refcpm %d 1.0" % i for i in sorted(cpm)]
    lines += ["D refn %d %d" % (i, k) for i, k in sorted(n.items())]
    lines += ["D reflink triggered %d" % i for i in sorted(links)]
    return "\n".join(lines) + "\n"


PREV = out({204066: ("row", "Lunar Beam"), 50334: ("row", "Berserk"), 768: ("row", "Cat Form"),
            391528: ("row", "Convoke the Spirits"), 33917: ("row", "Mangle"), 777: ("row", "Odd")},
           cpm={204066, 50334, 768, 391528, 33917, 777}, n={204066: 20, 50334: 12, 768: 9, 391528: 20, 33917: 20, 777: 20})
CAND = out({204066: ("notDecisions", "Lunar Beam"), 50334: ("noRange", "Berserk"),
            391528: ("identity", "Convoke the Spirits"), 33917: ("row", "Mangle"), 777: ("excluded", "Odd")},
           cpm={204066, 50334, 391528, 33917, 777}, n={204066: 20, 50334: 4, 391528: 20, 33917: 20, 777: 20},
           links={204066})

print("each moved id gets its cause from the references")
fp, fc = rr.facts_of(PREV), rr.facts_of(CAND)
check("castLinks: Lunar Beam claimed by the new reference", rr.cause_of(204066, fp, fc) == "castLinks")
check("under 5: Berserk now cast by 4 players", rr.cause_of(50334, fp, fc) == "under 5")
check("absent: Cat Form gone from the new cpm", rr.cause_of(768, fp, fc) == "absent")
check("identity: Convoke now an identity id", rr.cause_of(391528, fp, fc) == "identity")
check("other: moved for no reason the references give", rr.cause_of(777, fp, fc) == "other")

pa = rr.facts_of("D place 444686 row X\nD refcpm 444686 5.0\nD refn 444686 20\nD reflink pair 444686\n")
pb = rr.facts_of("D place 444686 notDecisions X\nD refcpm 444686 5.2\nD refn 444686 20\nD reflink triggered 444686\n")
check("castLinks: the same id under another kind (Havoc 444686: pair -> triggered)", rr.cause_of(444686, pa, pb) == "castLinks")

print("compared per spec, and the line word for word")
diff = rr.compare({"A-1": ("Druid:Guardian", PREV), "A-2": ("Druid:Guardian", PREV)},
                  {"A-1": ("Druid:Guardian", CAND), "A-2": ("Druid:Guardian", CAND)})
check("Mangle, placed the same, is not listed", 33917 not in diff["Druid:Guardian"])
check("each id is counted once per spec, with its fixtures", diff["Druid:Guardian"][204066][4] == 2, diff["Druid:Guardian"][204066])
line = rr.summary_line(diff)
check("the line", line == "reference rows: 5 placed ids differ across 1 specs (1 castLinks, 1 under 5 players, "
      "1 absent, 1 identity or other tree, 1 other)", line)
# an id that is "other" on one fixture is "other" for the spec, whatever the rest say
cand2 = out({204066: ("notDecisions", "Lunar Beam")}, cpm={204066}, n={204066: 20}, links={204066})
prev2 = out({204066: ("excluded", "Lunar Beam")}, cpm={204066}, n={204066: 20}, links={204066})
d2 = rr.compare({"A-1": ("S", PREV), "A-2": ("S", prev2)}, {"A-1": ("S", CAND), "A-2": ("S", cand2)})
check("one fixture's 'other' makes the id 'other' (it blocks)", d2["S"][204066][0] == "other", d2["S"][204066])
check("the same references: nothing differs", rr.summary_line(rr.compare({"A": ("S", PREV)}, {"A": ("S", PREV)})).startswith(
    "reference rows: 0 placed ids differ across 0 specs"))

print("REFERENCE ROWS %s" % ("PASSED" if failed == 0 else "FAILED (%d)" % failed))
sys.exit(1 if failed else 0)
