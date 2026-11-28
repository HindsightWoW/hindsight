#!/usr/bin/env python3
"""TalentChanges.lua is the tool's output, never hand-edited (ruling 004).

The shipped file must equal what talent_changes.py emits from the two
trait files beside it, and list exactly the entries whose talent changed
between them (4 for 12.1.0.69497 -> 12.1.5.70391; position-only moves stay
out).
"""
import os
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import talent_changes as tc  # noqa: E402
import trait_data as td  # noqa: E402

fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-58s got %r%s" % ("ok" if ok else "FAIL", name, got, "" if ok else "  want %r" % (want,)))


OLD = os.path.join(HERE, "trait_data-12.1.0.69497.inc")
NEW = os.path.join(HERE, "trait_data.inc")
old_rows, _ = td.parse_trait_data(OLD)
new_rows, _ = td.parse_trait_data(NEW)
ch = tc.changed_entries(old_rows, new_rows)
check("the four entries whose talent changed", sorted(ch), [80141, 103733, 103745, 128609])
check("Unload became Blood Fletching", ch.get(128609), ("Unload", "Blood Fletching"))
check("a position-only move (Eradicate 132287) is not listed", 132287 in ch, False)
check("patch from the build", tc.patch_of("12.1.5.70391"), "12.1.5")
# The shipped file, wherever the addon sits beside the tests.
cands = [os.path.join(HERE, "Hindsight", "TalentChanges.lua"),
         os.path.join(HERE, "..", "Hindsight", "TalentChanges.lua")]
addon = os.environ.get("HINDSIGHT_ADDON")
if addon:
    cands.insert(0, os.path.join(addon, "TalentChanges.lua"))
shipped = next((c for c in cands if os.path.exists(c)), None)
if shipped:
    with open(shipped, encoding="utf-8") as f:
        check("the shipped TalentChanges.lua is the tool's output", f.read(), tc.emit(OLD, NEW))
else:
    print("  (no addon folder beside the tools; the shipped file is checked by harness_patchday)")
print("TALENT CHANGES TESTS " + ("PASSED" if fails == 0 else "%d FAILED" % fails))
raise SystemExit(1 if fails else 0)
