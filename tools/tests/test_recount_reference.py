"""recount_reference counts buckets, opener agreement and next-press
concentration from a SpecData.lua, the way the 005 skeptic did."""
import os, subprocess, sys, tempfile
sys.path.insert(0, '.')
from luafind import find_lua

lua, _ = find_lua(prefer=None)
if not lua:
    print("test_recount_reference: SKIP (no lua)"); sys.exit(0)
src = r'''
local ADDON_NAME, NS = ...
NS.ReferenceMeta = { generated = "2026-10-17", season = "s" }
NS.Reference = { __byEncounter = {} }
NS.Reference.__byEncounter["1"] = { __name = "Boss", __kind = "raid",
  ["A:One"] = { castSamples = 12, openerSamples = 12, openerAgree = { 11, 5 },
                trans = { ["1"] = { ["2"] = 80 }, ["3"] = { ["4"] = 75 }, ["5"] = { ["6"] = 90 }, ["7"] = { ["8"] = 40 } } },
  ["B:Two"] = { heroes = {
      { castSamples = 1, openerSamples = 1, openerAgree = {}, trans = {} },
      { castSamples = 4, openerSamples = 4, openerAgree = { 3 }, trans = { ["1"] = { ["2"] = 50 } } } } },
}
NS.Reference.__byEncounter["2"] = { __name = "Key", __kind = "dungeon",
  ["A:One"] = { castSamples = 9, openerSamples = 9, openerAgree = { 0 }, trans = {} } }
'''
d = tempfile.mkdtemp(); p = os.path.join(d, "SpecData.lua")
open(p, "w").write(src)
r = subprocess.run([sys.executable, "recount_reference.py", p], capture_output=True, text=True)
out = r.stdout
assert r.returncode == 0, out + r.stderr
assert "2 encounters, 3 spec profiles, 4 hero-tree buckets" in out, out
assert "raid        3 buckets:    2 under 10,    2 under 5,    1 with exactly 1" in out, out
assert "dungeon     1 buckets:    1 under 10,    0 under 5,    0 with exactly 1" in out, out
assert "split by tree only: 2 buckets: 2 under 10, 2 under 5, 1 with exactly 1" in out, out
assert "position  1: median" in out
assert "5 rows: median top share 75%, 3 (60%) at 70% or more" in out, out
assert "1 of 2 specs have at least one such bucket" in out, out
print("test_recount_reference: PASS")
