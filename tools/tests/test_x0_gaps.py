"""x0_gaps: a saved pull and the same fight in the combat log are paired,
gap seconds compared with gaps.py's rule, and empowered-cast timing read
from Hindsight's own cast times."""
import contextlib, io, os, sys, tempfile
sys.path.insert(0, '.')
from luafind import find_lua
if not find_lua(prefer=None)[0]:
    print("test_x0_gaps: SKIP (no lua)"); sys.exit(0)
import combatlog, x0_gaps
_rp = os.path.join(os.path.dirname(os.path.abspath(x0_gaps.__file__)), "x0_results.json")
_real_before = open(_rp, "rb").read() if os.path.exists(_rp) else None

ME = 'Player-3676-0E105C50,"Psychostep-Area52-US",0x511,0x0'
NOBODY = '0000000000000000,nil,0x80000000,0x80000000'
def L(stamp, ev, sid, name, extra=""):
    return '10/12/2026 %s-4  %s,%s,%s,%d,"%s",0x8%s' % (stamp, ev, ME, NOBODY, sid, name, extra)

lines, svpulls = [], []
for k, (h, mm) in enumerate([("22", "10"), ("22", "20"), ("22", "30")]):
    base = "%s:%s" % (h, mm)
    lines += [
        '10/12/2026 %s:00.000-4  ENCOUNTER_START,3420,"Sszorak",16,20,3004' % base,
        L(base + ":01.000", "SPELL_CAST_SUCCESS", 361469, "Living Flame"),
        L(base + ":02.000", "SPELL_EMPOWER_START", 355936, "Dream Breath"),
        L(base + ":02.000", "SPELL_CAST_SUCCESS", 355936, "Dream Breath"),
        L(base + ":04.500", "SPELL_EMPOWER_END", 355936, "Dream Breath", ",1"),
        L(base + ":05.600", "SPELL_CAST_SUCCESS", 361469, "Living Flame"),
        L(base + ":09.000", "SPELL_CAST_SUCCESS", 361469, "Living Flame"),
        '10/12/2026 %s:20.000-4  ENCOUNTER_END,3420,"Sszorak",16,20,%d,20000' % (base, 1 if k == 2 else 0),
    ]
    t0 = combatlog.parse_time("10/12/2026 %s:00.000-4" % base)
    # what the 1.10.1 client saves for this pull: one gap over 2 s, 6.6 -> 9.0
    dead = "{ { at = 6.6, len = 2.4 } }" if k < 2 else "{ { at = 6.6, len = 9.4 } }"
    svpulls.append('["%d"] = { encounterID = 3420, startedAt = %d, duration = 20, kind = "boss", dead = %s,'
                   ' castAt = { 1.0, 2.0, 5.6, 9.0 }, castID = { 361469, 355936, 361469, 361469 } }'
                   % (k, int(t0), dead))
d = tempfile.mkdtemp()
log = os.path.join(d, "WoWCombatLog.txt"); open(log, "w").write("\n".join(lines) + "\n")
sv = os.path.join(d, "Hindsight.lua")
open(sv, "w").write("HindsightCharDB = { pulls = { %s } }\n" % ", ".join(svpulls))

buf = io.StringIO()
with contextlib.redirect_stdout(buf):
    rc = x0_gaps.main(["--log", log, "--sv", sv, "--player", "Psychostep", "--results", os.path.join(d, "x0_results.json")])
out = buf.getvalue()
assert rc == 0, out
assert "saved boss pulls: 3   fights in the log: 3   matched: 3" in out, out
assert "X0: 2 of 3 pulls agree (need 3)  ->  FAIL" in out, out
assert out.count("2.4s       2.4s         5.0s          2.4s  yes") == 2, out
assert "agree with this night's real ones on 3 of 3 pulls" in out, out
assert "after the empower STARTED: median +0.00 s" in out, out
assert "after the empower was RELEASED: median -2.50 s" in out, out
print("pairs pulls, compares gap seconds, reads empower timing   OK")

# 1.10.3 T8 (ruling section 6): the disagreement, seen and not guessed.
# --intervals prints, per pull, Hindsight's gap intervals beside the log's,
# paired by overlap, and writes NOTHING (no results file, no GapCheck).
rows = x0_gaps.interval_rows([(6.6, 2.4), (30.0, 3.0)], [(6.6, 2.4), (12.0, 4.9), (31.0, 2.0)])
assert [r[2] for r in rows] == ["same", "only in the log", "start +1.00 s, length -1.00 s"], rows
assert x0_gaps.interval_rows([(6.6, 9.4)], [(6.6, 2.4)])[0][2] == "start +0.00 s, length -7.00 s"
assert x0_gaps.interval_rows([(1.0, 3.0)], [])[0][2] == "only in Hindsight"
# Hindsight splits one of the log's gaps in two: one log span pairs once
split = x0_gaps.interval_rows([(10.0, 2.5), (13.0, 3.0)], [(10.0, 6.0)])
assert [r[2] for r in split] == ["start +0.00 s, length +3.50 s", "only in Hindsight"], split
tot = x0_gaps.interval_totals(rows)
assert tot == {"hindsight": 5.4, "log": 9.3, "onlyLog": 4.9, "onlyHindsight": 0.0, "lengthDiff": -1.0}, tot
ip = os.path.join(d, "x0_results_intervals.json")
buf = io.StringIO()
with contextlib.redirect_stdout(buf):
    rc = x0_gaps.main(["--log", log, "--sv", sv, "--player", "Psychostep", "--results", ip, "--intervals"])
out = buf.getvalue()
assert rc == 0, out
assert not os.path.exists(ip), "--intervals wrote a results file"
assert out.count("Hindsight            log") == 3, out
assert "  6.60 +2.40      6.60 +2.40      same" in out, out
assert "  6.60 +9.40      6.60 +2.40      start +0.00 s, length -7.00 s" in out, out
assert "Hindsight 9.4 s, log 2.4 s: only in the log 0.0 s, only in Hindsight 0.0 s, length differences -7.0 s" in out, out
assert "X0:" not in out, "--intervals must not print or score the agreement table"
print("gap intervals side by side, read-only (T8)                OK")

# DE1, rule 7: on a pull with an interrupted empower, x0 shows which reading
# Hindsight's own figure matches. Held 2.0 -> 6.0, interrupted, next cast
# start at 10.0: closed at the interrupt = 4.0 s gap; held on = 8.0 s.
ilines, ipulls = [], []
for k, (mm, rec) in enumerate([("40", "{ { at = 6.0, len = 4.0 } }"), ("50", "{ { at = 2.0, len = 8.0 } }")]):
    base = "22:%s" % mm
    ilines += ['10/12/2026 %s:00.000-4  ENCOUNTER_START,3420,"Sszorak",16,20,3004' % base,
               L(base + ":01.000", "SPELL_CAST_SUCCESS", 361469, "Living Flame"),
               L(base + ":02.000", "SPELL_EMPOWER_START", 355936, "Dream Breath"),
               L(base + ":02.000", "SPELL_CAST_SUCCESS", 355936, "Dream Breath"),
               L(base + ":06.000", "SPELL_EMPOWER_INTERRUPT", 355936, "Dream Breath", ",1"),
               L(base + ":10.000", "SPELL_CAST_START", 361469, "Living Flame"),
               L(base + ":11.500", "SPELL_CAST_SUCCESS", 361469, "Living Flame"),
               '10/12/2026 %s:15.000-4  ENCOUNTER_END,3420,"Sszorak",16,20,1,15000' % base]
    t0 = combatlog.parse_time("10/12/2026 %s:00.000-4" % base)
    ipulls.append('["%d"] = { encounterID = 3420, startedAt = %d, duration = 15, kind = "boss", dead = %s,'
                  ' castAt = { 1.0, 2.0, 11.5 }, castID = { 361469, 355936, 361469 } }' % (k, int(t0), rec))
ilog = os.path.join(d, "WoWCombatLog-int.txt"); open(ilog, "w").write("\n".join(ilines) + "\n")
isv = os.path.join(d, "Hindsight_int.lua"); open(isv, "w").write("HindsightCharDB = { pulls = { %s } }\n" % ", ".join(ipulls))
buf = io.StringIO()
with contextlib.redirect_stdout(buf):
    rc = x0_gaps.main(["--log", ilog, "--sv", isv, "--player", "Psychostep", "--results", os.path.join(d, "r_int.json")])
out = buf.getvalue()
assert "Sszorak (kill)                      1       4.0s           4.0s             8.0s  closed" in out, out
assert "Sszorak (kill)                      1       8.0s           4.0s             8.0s  left open" in out, out
assert "closed: 1   left open: 1   can't tell: 0   neither: 0" in out, out
print("an interrupted empower: x0 shows which reading matches   OK")

# AE12: each pull's agreement in s/min, beside top players' range width
spd = os.path.join(d, "SpecData.lua")
open(spd, "w").write('local _, NS = ...\nNS.Reference = { __byEncounter = {} }\n'
                     'NS.Reference.__byEncounter["3420"] = { __name = "Sszorak", __kind = "raid" }\n'
                     'for k, v in pairs({ ["Evoker:Preservation"] = { gapDist = { 0.33, 1.8, 4.24, 20 } } }) do '
                     'NS.Reference.__byEncounter["3420"][k] = v end\n')
sv_spec = os.path.join(d, "Hindsight_spec.lua")
open(sv_spec, "w").write("HindsightCharDB = { pulls = { %s } }\n"
                         % ", ".join(x.replace('kind = "boss",', 'kind = "boss", specKey = "Evoker:Preservation",')
                                     for x in svpulls))
buf = io.StringIO()
with contextlib.redirect_stdout(buf):
    rc = x0_gaps.main(["--log", log, "--sv", sv_spec, "--player", "Psychostep",
                       "--results", os.path.join(d, "r_ae12.json"), "--specdata", spd])
out = buf.getvalue()
assert rc == 0, out
# 20 s pulls: 2.4 s vs 2.4 s -> 0.00 s/min, allowed 2 s -> 6.00 s/min; 9.4 vs 2.4 -> -21.00
assert out.count("+0.00 s/min    6.00 s/min  0.33 to 4.24 s/min, width 3.91 (20 logs)") == 2, out
assert "-21.00 s/min" in out, out
print("each pull's agreement in s/min beside the range width     OK")

# JUDGE 1.10.2 ITEM 13 (rules 1.1, 1.4, 6.2; rule 7): each paired pull prints
# what the recorder saved against what the game's own log says: difficultyID
# against ENCOUNTER_START, kill against ENCOUNTER_END, diedAt against the
# first UNIT_DIED (an unconscious one is not a death), and the first res.
DIED = '10/12/2026 %s-4  UNIT_DIED,0000000000000000,nil,0x80000000,0x80000000,' + ME + ',%s'
RES = ('10/12/2026 %s-4  SPELL_RESURRECT,Player-1-0000AAAA,"Healer-Area52-US",0x512,0x0,'
       + ME + ',20484,"Rebirth",0x8')
clines = []
for mm, end_ok in (("10", 0), ("20", 1), ("30", 0)):
    base = "23:%s" % mm
    clines += ['10/12/2026 %s:00.000-4  ENCOUNTER_START,3421,"The Twin Fangs",15,20,3004' % base,
               L(base + ":01.000", "SPELL_CAST_SUCCESS", 361469, "Living Flame")]
    if mm == "10":
        clines += [DIED % (base + ":30.000", "1"),            # unconscious (feign): not a death
                   DIED % (base + ":40.250", "0"),
                   RES % (base + ":55.500"),
                   L(base + ":56.000", "SPELL_CAST_SUCCESS", 361469, "Living Flame")]
    if mm == "30":
        clines.append(DIED % (base + ":40.250", "0"))
    clines.append('10/12/2026 %s:59.000-4  ENCOUNTER_END,3421,"The Twin Fangs",15,20,%d,59000' % (base, end_ok))
cl = os.path.join(d, "WoWCombatLog-cols.txt"); open(cl, "w").write("\n".join(clines) + "\n")
cp = []
for k, mm in enumerate(("10", "20", "30")):
    t0 = combatlog.parse_time("10/12/2026 23:%s:00.000-4" % mm)
    saved = {"10": ' difficultyID = 15, kill = false, diedAt = 40.3,', "20": "",
             "30": ' difficultyID = 16, kill = true, diedAt = 48.0,'}[mm]
    cp.append('["%d"] = { encounterID = 3421, startedAt = %d, duration = 59, kind = "boss",%s dead = {},'
              ' castAt = { 1.0 }, castID = { 361469 } }' % (k, int(t0), saved))
csv_ = os.path.join(d, "Hindsight_cols.lua")
open(csv_, "w").write("HindsightCharDB = { pulls = { %s } }\n" % ", ".join(cp))
buf = io.StringIO()
with contextlib.redirect_stdout(buf):
    rc = x0_gaps.main(["--log", cl, "--sv", csv_, "--player", "Psychostep", "--results", os.path.join(d, "r_cols.json")])
out = buf.getvalue()
assert "What Hindsight saved, against the combat log" in out, out
blk = out.split("What Hindsight saved, against the combat log", 1)[1]
w, k = blk.split("The Twin Fangs (kill)", 1)
k, w2 = k.split("The Twin Fangs (wipe)", 1)
assert "difficulty saved 15 / log 15  same" in w, out
assert "kill saved wipe / log wipe  same" in w, out
assert "died saved 40.30 s / log 40.25 s (first UNIT_DIED)  same" in w, out
assert "first res log 55.50 s" in w, out
assert "difficulty not saved / log 15" in k, out
assert "kill not saved / log kill" in k, out
assert "died not saved / log none" in k, out
assert "first res log none" in k, out
# a saved field the log contradicts is called out
assert "difficulty saved 16 / log 15  DIFFERENT" in w2, out
assert "kill saved kill / log wipe  DIFFERENT" in w2, out
assert "died saved 48.00 s / log 40.25 s (first UNIT_DIED)  DIFFERENT" in w2, out
print("saved difficulty, kill, death and res against the log       OK")

# DE3 through main: an unreadable results file stops the run, names the
# file and writes nothing - neither the results nor GapCheck.lua
addon = os.path.join(d, "addon"); os.mkdir(addon)
rbad = os.path.join(d, "r_bad.json")
open(rbad, "w").write('{"psychostep|1": {"spec": "Priest:Shadow", "agr')
gc = os.path.join(addon, "GapCheck.lua"); open(gc, "w").write("-- earlier GapCheck\n")
buf = io.StringIO()
try:
    with contextlib.redirect_stdout(buf):
        rc = x0_gaps.main(["--log", log, "--sv", sv, "--player", "Psychostep",
                           "--results", rbad, "--write-gapcheck", addon])
except Exception as e:  # noqa: BLE001
    rc = repr(e)
assert rc == 2 and "STOPPED" in buf.getvalue() and rbad in buf.getvalue(), (rc, buf.getvalue())
assert open(rbad).read() == '{"psychostep|1": {"spec": "Priest:Shadow", "agr', "results file changed"
assert open(gc).read() == "-- earlier GapCheck\n", "GapCheck.lua written after a refused read"
assert not os.path.exists(rbad + ".tmp") and not os.path.exists(rbad + ".bak")
print("an unreadable results file stops x0, file and GapCheck kept OK")

# the listed specs are printed against the GapCheck being replaced
rp2 = os.path.join(d, "r_drop.json")
x0_gaps.write_gapcheck(addon, {"x|%d" % k: {"spec": "Evoker:Preservation", "gapRule": 2, "agrees": True,
                                            "startedAt": k} for k in range(3)})
buf = io.StringIO()
with contextlib.redirect_stdout(buf):
    x0_gaps.main(["--log", log, "--sv", sv, "--player", "Psychostep", "--results", rp2,
                  "--write-gapcheck", addon])
assert "DROPPED Evoker:Preservation (was 3 of 3 pulls agreeing)" in buf.getvalue(), buf.getvalue()
print("a spec dropping off GapCheck is named                     OK")

# a log from another night pairs nothing
open(sv, "w").write("HindsightCharDB = { pulls = { [\"9\"] = { encounterID = 3420, startedAt = 1, duration = 20,"
                    " kind = \"boss\", dead = {}, castAt = {}, castID = {} } } }\n")
buf = io.StringIO()
with contextlib.redirect_stdout(buf):
    rc = x0_gaps.main(["--log", log, "--sv", sv, "--player", "Psychostep", "--results", os.path.join(d, "x0_results.json")])
assert rc == 1 and "No saved pull matches" in buf.getvalue(), buf.getvalue()
print("a log from another night is said plainly                 OK")
# the owner's REAL results live beside the tools (F1 wrote them): this
# test must leave that file exactly as it was, present or not
_real = os.path.join(os.path.dirname(os.path.abspath(x0_gaps.__file__)), "x0_results.json")
assert _real_before == (open(_real, "rb").read() if os.path.exists(_real) else None), \
    "a test changed the real results file beside the tools"

# the account file is not the character file
open(sv, "w").write("HindsightDB = { probeLog = {} }\n")
try:
    x0_gaps.main(["--log", log, "--sv", sv, "--player", "Psychostep", "--results", os.path.join(d, "x0_results.json")])
    raise AssertionError("account file accepted")
except SystemExit as e:
    assert "CHARACTER" in str(e), e
print("the account SavedVariables is refused, with why          OK")
print("test_x0_gaps: PASS")
