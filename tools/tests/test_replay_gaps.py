"""replay_gaps: a logged fight replayed through the addon's own gap
counter, with the game's UnitCastingInfo/UnitChannelInfo answers.

On the addon in this package (1.10.1) an empowered hold is busy, so the
replay must equal gaps.py's rule. The 1.10.0 behaviour - the empower's
SUCCEEDED arriving while UnitChannelInfo says "channelling", so it
neither closed a gap nor made the player busy - is checked by removing
the empower handlers from a copy of the addon."""
import contextlib, io, os, re, shutil, sys, tempfile
sys.path.insert(0, '.')
from luafind import find_lua
addon = None
for cand in (os.environ.get("HINDSIGHT_ADDON"), "../Hindsight", "/home/claude/Hindsight"):
    if cand and os.path.exists(os.path.join(cand, "Rotation.lua")):
        addon = cand; break
if not find_lua(prefer=None)[0] or not addon:
    print("test_replay_gaps: SKIP (no lua or no addon folder)"); sys.exit(0)
import combatlog, replay_gaps

ME = 'Player-3676-0E105C50,"Psychostep-Area52-US",0x511,0x0'
NOBODY = '0000000000000000,nil,0x80000000,0x80000000'
def L(stamp, ev, sid, name, extra=""):
    return '10/12/2026 %s-4  %s,%s,%s,%d,"%s",0x8%s' % (stamp, ev, ME, NOBODY, sid, name, extra)

base = "22:10"
lines = [
    '10/12/2026 %s:00.000-4  ENCOUNTER_START,3420,"Sszorak",16,20,3004' % base,
    L(base + ":01.000", "SPELL_CAST_SUCCESS", 361469, "Living Flame"),
    L(base + ":02.000", "SPELL_EMPOWER_START", 355936, "Dream Breath"),
    L(base + ":02.000", "SPELL_CAST_SUCCESS", 355936, "Dream Breath"),
    L(base + ":04.500", "SPELL_EMPOWER_END", 355936, "Dream Breath", ",1"),
    L(base + ":05.600", "SPELL_CAST_SUCCESS", 361469, "Living Flame"),
    L(base + ":09.000", "SPELL_CAST_SUCCESS", 361469, "Living Flame"),
    L(base + ":10.000", "SPELL_CAST_START", 361469, "Living Flame"),
    L(base + ":12.000", "SPELL_CAST_SUCCESS", 361469, "Living Flame"),
    '10/12/2026 %s:13.000-4  ENCOUNTER_END,3420,"Sszorak",16,20,1,13000' % base,
]
t0 = combatlog.parse_time("10/12/2026 %s:00.000-4" % base)
d = tempfile.mkdtemp()
log = os.path.join(d, "WoWCombatLog.txt"); open(log, "w").write("\n".join(lines) + "\n")
sv = os.path.join(d, "Hindsight.lua")
open(sv, "w").write('HindsightCharDB = { pulls = { ["1"] = { encounterID = 3420, startedAt = %d, duration = 13,'
                    ' kind = "boss", dead = { { at = 6.6, len = 2.4 } }, castAt = { 1.0, 2.0, 5.6, 9.0, 12.0 },'
                    ' castID = { 361469, 355936, 361469, 361469, 361469 } } } }\n' % int(t0))

# a copy of the addon with the empower handlers taken out: 1.10.0's rule
old = os.path.join(d, "old"); shutil.copytree(addon, old)
rot = open(os.path.join(old, "Rotation.lua"), encoding="utf-8").read()
rot2 = rot.replace('or event == "UNIT_SPELLCAST_EMPOWER_START"', '').replace('or event == "UNIT_SPELLCAST_EMPOWER_STOP"', '')
assert rot2 != rot, "empower branches not found in Rotation.lua"
open(os.path.join(old, "Rotation.lua"), "w", encoding="utf-8").write(rot2)

buf = io.StringIO()
with contextlib.redirect_stdout(buf):
    rc = replay_gaps.main(["--log", log, "--sv", sv, "--player", "Psychostep", "--addon", addon, "--addon", old])
out = buf.getvalue()
assert rc == 0, out
row = [l for l in out.splitlines() if l.startswith("Sszorak")]
assert row, out
nums = [float(x) for x in re.findall(r"([\d.]+)s", row[0])]
recorded, rule, cur_a, cur_b, old_a, old_b = nums
assert recorded == 2.4 and rule == 2.4, out
assert cur_a == 2.4 and cur_b == 2.4, out          # 1.10.1: the hold is busy, equals gaps.py
print("1.10.1 replay equals the log rule (hold is busy)        OK")
# 1.10.0: the empower neither closes the 1.0 -> 5.6 gap nor holds: 2.0 -> 5.6 = 3.6, plus 6.6 -> 9.0
assert old_a == 6.0 and old_b == 6.0, out
print("1.10.0 replay counts the hold as a gap (3.6 + 2.4 s)    OK")
assert "reproduces the recorded pull on 1 of 1" in out, out
print("the build the pull was recorded on reproduces it        OK")
