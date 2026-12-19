"""--per-tree, warned about and recorded (after release 1, task 9b).

The shipped data is stratified: up to 25 players of each hero tree, so a
two-tree spec holds up to 50. A build without --per-tree keeps the top of
the whole field, and players on the less popular tree lose their
comparison. Checked offline:

  - a --build without --per-tree prints a clear warning; with it, none
  - ReferenceMeta.perTree is written, read from the cohorts themselves
    (so a re-emit from a cache says what the cache holds), else from
    --per-tree, and left out when neither says
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import blueprint_fetch as bf  # noqa: E402

failed = 0


def check(label, cond, got=""):
    global failed
    if not cond:
        failed += 1
    print("  %-4s %s%s" % ("ok" if cond else "FAIL", label, "" if cond else "  (got %r)" % (got,)))


print("1. the warning")
w = bf.per_tree_warning(argparse.Namespace(build=True, per_tree=0))
check("--build without --per-tree warns", w is not None and "WARNING" in w and "--per-tree 25" in w, w)
check("... and says who loses", w is not None and "less popular" in w)
check("--build --per-tree 25: no warning", bf.per_tree_warning(argparse.Namespace(build=True, per_tree=25)) is None)
check("not a build: no warning", bf.per_tree_warning(argparse.Namespace(build=False, per_tree=0)) is None)


def bundle(per_tree=None):
    prof = {"class": "Warlock", "spec": "Affliction", "samples": 25, "difficulty": "mythic", "nodes": {"1": 25}}
    if per_tree:
        prof["cohort"] = {"kept": 25, "stratified": {"per_tree": per_tree, "trees_found": 1}}
    return {"3492": {"__name": "Ula'tek", "__zone": "The Venomous Abyss", "__kind": "raid",
                     "Warlock:Affliction": prof}}


print("2. ReferenceMeta.perTree")
bf.EMIT_PER_TREE = 0
text = bf.emit_lua({"__multi": bundle(per_tree=25)})
check("read from the cohorts, whatever the flag", "    perTree = 25," in text)
bf.EMIT_PER_TREE = 25
text = bf.emit_lua({"__multi": bundle()})
check("no stratified cohort: --per-tree's value", "    perTree = 25," in text)
bf.EMIT_PER_TREE = 0
text = bf.emit_lua({"__multi": bundle()})
check("unstratified build: 0, as the addon reads it", "    perTree = 0," in text)
bf.EMIT_PER_TREE = None
text = bf.emit_lua({"__multi": bundle()})
check("neither says: left out", "perTree" not in text)
bf.EMIT_PER_TREE = 25
text = bf.emit_lua({"__multi": bundle()})
a, b = text.find("NS.ReferenceMeta = {"), text.find("\n}", text.find("NS.ReferenceMeta = {"))
check("it sits in ReferenceMeta", a < text.find("perTree = 25") < b)
bf.EMIT_PER_TREE = None

print("PER TREE TESTS " + ("PASSED" if failed == 0 else "%d FAILED" % failed))
sys.exit(1 if failed else 0)
