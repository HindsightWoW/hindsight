#!/usr/bin/env python3
"""R3 (ruling 007): the rebuild carries top players' CASTING GAPS.

One log's Warcraft Logs Casts events -> seconds in gaps over 2 s a
minute, by gaps.py (the client's 1.10.1 rule) with failed casts
inferred; per-log rows pooled per spec and hero tree; gapDist emitted as
[p10, p50, p90, n] at five logs or more, on the profile and on hero
buckets, and never below five.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import blueprint_fetch as bf
import gaps

failed = 0


def check(label, cond, got=None):
    global failed
    if cond:
        print("  ok   " + label)
    else:
        failed += 1
        print("  FAIL %s  (got %r)" % (label, got))


def ev(ms, typ, aid):
    return {"timestamp": ms, "type": typ, "abilityGameID": aid, "sourceID": 7}


# A 60 s fight starting at 100000 ms: instants every second to 10 s, then
# nothing until 14.5 s (gap 11 -> 14.5 = 3.5 s), a hardcast 20-21.5,
# an empower 30-31 held, then a begincast at 40 that never completes
# (failure inferred at 41), instant at 45 (gap 41 -> 45 = 4.0 s).
E = [ev(100000 + 1000 * k, "cast", 1) for k in range(11)]
E += [ev(114500, "cast", 1),
      ev(120000, "begincast", 2), ev(121500, "cast", 2),
      ev(130000, "empowerstart", 3), ev(130000, "cast", 3), ev(131000, "empowerend", 3),
      ev(140000, "begincast", 4),
      ev(145000, "cast", 1)]
r = bf.log_gap_rate(E, 100000, 60.0)
# gaps over 2 s: 11->14.5 (3.5), 15.5->20 (4.5), 21.5->30 (8.5), 31->40 (9.0), 41->45 (4.0)
check("one log: seconds in gaps over 2 s", r.get("deadSeconds") == 29.5, r)
check("and per minute", r.get("perMin") == 29.5, r)
life = [{"type": e["type"], "abilityGameID": e["abilityGameID"], "_t": (e["timestamp"] - 100000) / 1000.0} for e in E]
check("the same as gaps.py with failures inferred",
      r["deadSeconds"] == gaps.log_gaps(life, failed="infer")["deadSeconds"])
check("and differs from leaving failures out (the stuck cast)",
      gaps.log_gaps(life)["deadSeconds"] != r["deadSeconds"], gaps.log_gaps(life))
check("no events: nothing", bf.log_gap_rate([], 0, 60.0) == {})

# DE1: an interrupted empower (empowerstart, its `cast`, no empowerend)
# is not counted as idle until the next hardcast. 60 s fight at 100000.
U = [ev(100000, "cast", 1), ev(102000, "empowerstart", 3), ev(102000, "cast", 3)]
U += [ev(103000 + 1000 * k, "cast", 2) for k in range(10)]
U += [ev(114000, "begincast", 4), ev(115500, "cast", 4)]
r = bf.log_gap_rate(U, 100000, 60.0)
check("an empower with no end is not one long gap (13 s on 1.10.1)", r.get("deadSeconds") == 0.0, r)
# and idle after it still counts: instant at 3 s, nothing until 12 s
U2 = [ev(100000, "cast", 1), ev(102000, "empowerstart", 3), ev(102000, "cast", 3),
      ev(103000, "cast", 2), ev(112000, "begincast", 4), ev(113500, "cast", 4)]
r = bf.log_gap_rate(U2, 100000, 60.0)
check("idle after an empower with no end still counts (4 -> 12 s)", r.get("deadSeconds") == 8.0, r)

# pooled per spec and hero tree, through merge_rotation
s = {"hero": {}}
for k, g in enumerate([1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0]):
    bf.merge_rotation(s, [1, 2], {"1": 10.0}, {}, dur=300.0, hero=0 if k < 4 else 1, gap=g)
check("each log's row keeps its gap rate", [p.get("gap") for p in s["parses"]] == [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0])
out = bf.consensus_rotation(s)
check("gapDist on the profile: p10, p50, p90, n", out.get("gapDist") == [1.6, 4.0, 6.4, 7], out.get("gapDist"))
sub0 = bf.consensus_rotation(s["heroAcc"][0], _hero_pass=True)
check("a hero tree with fewer than five logs gets none", "gapDist" not in sub0, sub0.get("gapDist"))
# a row fetched before gaps existed contributes nothing, rather than a zero
bf.merge_rotation(s, [1], {"1": 10.0}, {}, dur=300.0, hero=1)
check("a log without a gap rate is left out, not counted as zero",
      len(s["gapPerMin"]) == 7 and "gap" not in s["parses"][-1])


# RULING 6.1: top players' gaps count until their OWN first death, the gap
# spanning it clipped there, over time to death - the player's definition.
# 120 s fight at 100000: instants every 1 s to 10 s, then nothing until
# 40 s (gap 11 -> 40), res'd and casting again; first death at 30 s.
D = [ev(100000 + 1000 * k, "cast", 1) for k in range(11)] + [ev(140000, "cast", 1), ev(141000, "cast", 1)]
whole = bf.log_gap_rate(D, 100000, 120.0, deaths={"died": 0, "byAbility": {}})
check("no death: the whole fight, as before", whole.get("deadSeconds") == 29.0 and whole.get("perMin") == 14.5, whole)
check("and the row says it is on gap rule 2", whole.get("rule") == gaps.GAP_REF_VERSION == 2, whole)
r = bf.log_gap_rate(D, 100000, 120.0, deaths={"died": 1, "byAbility": {}, "firstAt": 130000})
# the 11 -> 40 gap is clipped at the death (30 s): 19 s over 30 s alive
check("a death: gaps clipped at the first death, over time to death",
      r.get("deadSeconds") == 19.0 and r.get("perMin") == 38.0 and r.get("until") == 30.0, r)
r = bf.log_gap_rate(D, 100000, 120.0, deaths={"died": 1, "byAbility": {}, "firstAt": None})
check("died, but no death time: left out, with the reason", "perMin" not in r and r.get("skip") == "no death time", r)
r = bf.log_gap_rate(D, 100000, 120.0, deaths=None)
check("deaths table unreadable: left out, with the reason", "perMin" not in r and r.get("skip") == "deaths unreadable", r)
r = bf.log_gap_rate(D, 100000, 120.0, deaths={"died": 1, "byAbility": {}, "firstAt": 120000})
check("died within 30 s (the client's minimum): left out", "perMin" not in r and r.get("skip") == "died within 30 s", r)
check("a left-out log still says which rule judged it", r.get("rule") == 2, r)
# ONE DEATH DEFINITION, BOTH SIDES (judge 1.10.2 review, section 3e, J5).
# The first death ends the gap open at that moment, as an event at the
# death time would; that closed gap meets the same over-2 s and under-60 s
# rules as any other; nothing after the death counts. This is the client's
# NS.GapSecondsToDeath (busyAtDeath). The old check here pinned
# clip_until([(5,3),(11,29),(45,4)], 30) == 22, which clipped a spanning
# span WITHOUT the 2 s rule and lost the gap left open by a death with no
# event after it: that expectation was wrong, so it is replaced.
def lf(*ts, kind="cast"):
    return [{"type": kind, "abilityGameID": 1, "_t": float(t)} for t in ts]


hand = lf(1, 6, 11, 16, 21, 26)
r = gaps.log_gaps(hand, until=30.0)
check("death, no res: the gap open at the death counts (26+1 -> 30 = 3 s): 23.0",
      r.get("deadSeconds") == 23.0 and r.get("until") == 30.0, r)
r = gaps.log_gaps(hand + lf(28.5, 45, 46), until=30.0)
check("death with a res, last cast 28.5 s: the 0.5 s closed at the death is under 2 s: 20.0",
      r.get("deadSeconds") == 20.0, r)
r = gaps.log_gaps(hand + lf(70, 71), until=60.0)
check("nothing after the death: 27 -> 60 is closed at the death (33 s), 60 -> 70 never counts",
      r.get("deadSeconds") == 53.0, r)
r = gaps.log_gaps(lf(1), until=65.0)
check("the closed gap meets the 60 s rule (2 -> 65 = 63 s is not a gap)", r.get("deadSeconds") == 0.0, r)
# 2 -> 6 (4 s) and 7 -> 27 (20 s); a hardcast from 27 s is still going at the death
r = gaps.log_gaps(lf(1, 6) + [{"type": "begincast", "abilityGameID": 2, "_t": 27.0}] + lf(45), until=30.0)
check("casting at the death: no gap is open (the client's busyAtDeath = diedAt)",
      r.get("deadSeconds") == 24.0, r)
# 2 -> 6 (4 s) and 7 -> 29.5 (22.5 s); busy until 30.5, past the death at 30
r = gaps.log_gaps(lf(1, 6, 29.5), until=30.0)
check("an instant's assumed GCD running past the death leaves no gap", r.get("deadSeconds") == 26.5, r)
r = gaps.log_gaps(hand)
check("no death: unchanged (5 gaps of 4 s)", r.get("deadSeconds") == 20.0 and "until" not in r, r)
# and through the generator's own entry point, over time to death
H = [ev(100000 + 1000 * t, "cast", 1) for t in (1, 6, 11, 16, 21, 26)] + [ev(150000, "cast", 1)]
r = bf.log_gap_rate(H, 100000, 120.0, deaths={"died": 1, "byAbility": {}, "firstAt": 130000})
check("log_gap_rate: 23.0 s over 30 s to the death = 46.0 s/min",
      r.get("deadSeconds") == 23.0 and r.get("perMin") == 46.0, r)
H2 = [ev(100000 + 1000 * t, "cast", 1) for t in (1, 6, 11, 16, 21, 26, 28.5, 45, 46)]
r = bf.log_gap_rate(H2, 100000, 120.0, deaths={"died": 1, "byAbility": {}, "firstAt": 130000})
check("log_gap_rate: res'd, last cast 28.5 s: 20.0 s", r.get("deadSeconds") == 20.0, r)


# deaths_for reads each death's time; the first one is firstAt
class _T:
    def __init__(self, tbl):
        self.tbl = tbl

    def _table(self, *a, **k):
        return self.tbl


dd = bf.WCL.deaths_for(_T({"entries": [{"timestamp": 190000, "killingBlow": {"guid": 7}},
                                       {"timestamp": 150000, "killingBlow": {"guid": 8}}]}), "c", {}, 1)
check("deaths_for: first death time from the entries", dd.get("firstAt") == 150000 and dd.get("died") == 2, dd)
dd = bf.WCL.deaths_for(_T({"entries": [{"killingBlow": {"guid": 7}}]}), "c", {}, 1)
check("deaths_for: a death with no time gives firstAt None", dd.get("died") == 1 and dd.get("firstAt") is None, dd)
dd = bf.WCL.deaths_for(_T({"entries": []}), "c", {}, 1)
check("deaths_for: no death, no firstAt", dd.get("died") == 0 and dd.get("firstAt") is None, dd)

# the row keeps the rule and any reason; a left-out log never enters the range
s2 = {}
bf.merge_rotation(s2, [1], {"1": 10.0}, {}, dur=300.0, gap=2.0, gap_rule=2)
bf.merge_rotation(s2, [1], {"1": 10.0}, {}, dur=300.0, gap=None, gap_rule=2, gap_skip="no death time")
check("row: gapRule kept on every row", [p.get("gapRule") for p in s2["parses"]] == [2, 2], s2["parses"])
check("row: the reason a log was left out", s2["parses"][1].get("gapSkip") == "no death time", s2["parses"][1])
check("and only the measured log is in the range", s2.get("gapPerMin") == [2.0], s2.get("gapPerMin"))
bundle = {"3420": {}, "__acc_3420": {"Evoker:Preservation": s2}}
line = bf.gap_rule_line(bundle) if hasattr(bf, "gap_rule_line") else ""
check("the build counts the logs left out, by reason",
      "1 left out" in line and "no death time 1" in line, line)


# JUDGE 4.4 GUARD 2 (item 15): if every top log with a death was left out
# for "no death time", Warcraft Logs is not delivering the field, and a
# survivors-only range would ship looking normal. The build's last line
# says so in words, and ReferenceMeta carries the count for the gate.
r = bf.log_gap_rate(D, 100000, 120.0, deaths={"died": 1, "byAbility": {}, "firstAt": None})
check("a log with a death says so, even when left out", r.get("died") is True, r)
r = bf.log_gap_rate(D, 100000, 120.0, deaths={"died": 1, "byAbility": {}, "firstAt": 130000})
check("and when measured to its death", r.get("died") is True, r)
r = bf.log_gap_rate(D, 100000, 120.0, deaths={"died": 0, "byAbility": {}})
check("a log with no death carries no death mark", "died" not in r, r)
s3 = {}
bf.merge_rotation(s3, [1], {"1": 10.0}, {}, dur=300.0, gap=2.0, gap_rule=2)
bf.merge_rotation(s3, [1], {"1": 10.0}, {}, dur=300.0, gap=None, gap_rule=2, gap_skip="no death time", gap_died=True)
check("row: a death is kept on the row", s3["parses"][1].get("gapDied") is True and "gapDied" not in s3["parses"][0],
      s3["parses"])
NODT = "Warcraft Logs sent no death times: every top log with a death was left out"


def _b(*rows):
    return {"3420": {}, "__acc_3420": {"Evoker:Preservation": {"parses": [dict({"cpm": {}}, **r) for r in rows]}}}


all_nodt = _b({"gapRule": 2}, {"gapRule": 2, "gapDied": True, "gapSkip": "no death time"},
              {"gapRule": 2, "gapDied": True, "gapSkip": "no death time"})
line = bf.gap_rule_line(all_nodt)
check("every death left out for no time: the last line says so in words", NODT in line, line)
check("and still names the rule and the count", "2 left out (no death time 2)" in line and "gap rule 2" in line, line)
some = _b({"gapRule": 2, "gapDied": True}, {"gapRule": 2, "gapDied": True, "gapSkip": "no death time"})
check("one death measured, one left out: no such line", NODT not in bf.gap_rule_line(some), bf.gap_rule_line(some))
none = _b({"gapRule": 2}, {"gapRule": 2})
check("no death in any top log: no such line", NODT not in bf.gap_rule_line(none), bf.gap_rule_line(none))
check("no_death_times: the count when tripped, else 0",
      (bf.no_death_times(all_nodt), bf.no_death_times(some), bf.no_death_times(none)) == (2, 0, 0))
_m = lambda b: bf.emit_lua({"__multi": dict(b, **{"3420": {"Evoker:Preservation": {"cpm": {"1": 2.0}, "castSamples": 3}}})})
check("ReferenceMeta carries gapNoDeathTime for the gate when tripped",
      "    gapNoDeathTime = 2,\n" in _m(all_nodt).split("NS.Reference = ", 1)[0])
check("and nothing otherwise", "gapNoDeathTime" not in _m(some).split("NS.Reference = ", 1)[0])
_bs = open(bf.__file__, encoding="utf-8").read()
_bl2 = _bs[_bs.index("def build_reference_wcl("):]
check("the build loop passes the death mark to merge_rotation", 'gap_died=_gap.get("died"),' in _bl2[:_bl2.index("\ndef ")])


# fetch_casts_for hands the player's own deaths to the gap rate
class _FW:
    def __init__(self, deaths):
        self.d = deaths

    def combatant_info(self, code, fight_id, quiet=False):
        return {"id": 1, "startTime": 100000, "endTime": 220000}, {}

    def resolve_source_id(self, details, name, cls):
        return 7

    def casts(self, code, fight, src, quiet=False):
        return D

    def deaths_for(self, code, fight, src):
        return self.d


_e = {"report": {"code": "c", "fightID": 1}, "name": "S"}
g = {}
bf.fetch_casts_for(_FW({"died": 1, "byAbility": {}, "firstAt": 130000}), _e, gaps_out=g)
check("fetch_casts_for: a top player who died is counted until their death",
      g.get("until") == 30.0 and g.get("perMin") == 38.0 and g.get("rule") == 2, g)
g = {}
bf.fetch_casts_for(_FW({"died": 1, "byAbility": {}}), _e, gaps_out=g)
check("fetch_casts_for: died with no time -> left out", g.get("skip") == "no death time" and "perMin" not in g, g)
# the build loop stores the rule and the reason on every row it merges
_bsrc = open(bf.__file__, encoding="utf-8").read()
_bl = _bsrc[_bsrc.index("def build_reference_wcl("):]
_bl = _bl[:_bl.index("\ndef ")]
check("the build loop passes gap_rule and gap_skip to merge_rotation",
      'gap_rule=_gap.get("rule"),' in _bl and 'gap_skip=_gap.get("skip"),' in _bl, None)


# RULING 6.3: ReferenceMeta.gapRefVersion = 2 only when EVERY per-log row
# is on the new rule; 1 otherwise, so only a --fresh rebuild turns the
# client's Preservation range back on.
def bundle_of(*rule_rows, bare=False):
    b = {"3420": {"Evoker:Preservation": {"cpm": {"1": 2.0}, "castSamples": len(rule_rows)}}}
    if not bare:
        b["__acc_3420"] = {"Evoker:Preservation": {"parses": [dict({"cpm": {}}, **r) for r in rule_rows]}}
    return b


gv = getattr(bf, "gap_ref_version", lambda b: None)
check("every row on rule 2: version 2", gv(bundle_of({"gapRule": 2}, {"gapRule": 2, "gapSkip": "no death time"})) == 2)
check("one row from an older cache: version 1", gv(bundle_of({"gapRule": 2}, {"gap": 1.0})) == 1)
_two = bundle_of({"gapRule": 2})
_two["3470"] = {"Evoker:Preservation": {"cpm": {"1": 2.0}, "castSamples": 20}}   # re-emitted, no __acc_3470
check("an encounter with no per-log rows beside a fresh one: version 1", gv(_two) == 1, gv(_two))
check("no rows at all: version 1", gv({"3420": {}, "__acc_3420": {}}) == 1)
lua2 = bf.emit_lua({"__multi": bundle_of({"gapRule": 2})})
lua1 = bf.emit_lua({"__multi": bundle_of({"gapRule": 2}, {"gap": 1.0})})
meta = lambda t: t.split("NS.Reference = ", 1)[0]
check("ReferenceMeta carries gapRefVersion = 2 from a fresh build", "    gapRefVersion = 2,\n" in meta(lua2), meta(lua2)[-300:])
check("and 1 from a re-emit of older rows", "    gapRefVersion = 1,\n" in meta(lua1), meta(lua1)[-300:])
line = bf.gap_rule_line(bundle_of({"gapRule": 2}, {"gapRule": 2, "gapSkip": "no death time"})) \
    if hasattr(bf, "gap_rule_line") else ""
check("the build line ends 'gap rule 2' on a fresh build", line.endswith("gap rule 2"), line)
line1 = bf.gap_rule_line(bundle_of({"gap": 1.0})) if hasattr(bf, "gap_rule_line") else ""
check("and names --fresh when it is not", "gap rule 1" in line1 and "--fresh" in line1, line1)
# the build's LAST line is that line (owner's check after --fresh)
import contextlib, io as _io
buf = _io.StringIO()
with contextlib.redirect_stdout(buf):
    getattr(bf, "finish", lambda last: None)(line)
tail = [l for l in buf.getvalue().splitlines() if l.strip()]
check("a build's output ends on the gap-rule line", bool(tail) and tail[-1].strip() == line.strip(), tail[-3:])
buf = _io.StringIO()
with contextlib.redirect_stdout(buf):
    getattr(bf, "finish", lambda last: None)(None)
check("a probe run still ends with what to send back", "WHAT TO SEND BACK" in buf.getvalue(), buf.getvalue()[-200:])
src = open(bf.__file__, encoding="utf-8").read()
check("the multi-encounter build sets that line from its bundle",
      'BUILD_LAST_LINE"] = gap_rule_line(bundle)' in src, None)
_main = src[src.index("\ndef main():"):]
_main = _main[:_main.index("\n\n\n")]
check("main's last statement is finish(BUILD_LAST_LINE)",
      _main.rstrip().endswith("\n    finish(BUILD_LAST_LINE)"), _main.rstrip()[-80:])


# ...and it reaches the EMITTED FILE: consensus() rebuilds each profile
# field by field, which is how earlier fields were computed and lost
import collections, re
spec = collections.defaultdict(dict)
spec.update({"spec": "Preservation", "class": "Evoker", "role": "healer", "samples": 27, "runs": 27,
             "nodes": {103674: 27}, "hero": {37: 27}, "durs": [300]})
for g in [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0]:
    bf.merge_rotation(spec, [1, 2], {"1": 10.0}, {}, dur=300.0, gap=g)
ref = bf.consensus({"Evoker:Preservation": spec}, min_samples=2)
prof = ref.get("Evoker:Preservation") or {}
lua = bf.emit_lua(ref)
check("the profile carries gapDist", prof.get("gapDist") == [1.6, 4.0, 6.4, 7], prof.get("gapDist"))
check("and so does the file", re.search(r"gapDist = \{ *1\.6, *4(\.0)?, *6\.4, *7 *\}", lua) is not None,
      (re.search(r"gapDist[^}]*\}", lua) or [None])[0] if re.search(r"gapDist[^}]*\}", lua) else None)

line = bf.gap_coverage_line({"3420": ref})
check("the build says how many profiles carry a range", line.startswith("casting gaps: 1 of 1"), line)
line0 = bf.gap_coverage_line({"3420": {"X": {"cpm": {"1": 2}, "castSamples": 20}}})
check("and says so plainly when none do", "rebuild with --fresh" in line0, line0)
# nested per-log rows carry "cpm" too; they are not profiles
nested = {"3420": {"X": {"cpm": {"1": 2}, "castSamples": 20, "gapDist": [1, 2, 3, 20],
                         "parses": [{"cpm": {"1": 2}}, {"cpm": {"1": 3}}],
                         "buckets": [{"sig": "a", "cpm": {"1": 2}, "castSamples": 6}]}}}
line2 = bf.gap_coverage_line(nested)
check("counts profiles and hero buckets only, not per-log rows", line2.startswith("casting gaps: 1 of 2"), line2)

print("test_gap_reference: " + ("PASS" if failed == 0 else "%d FAIL" % failed))
sys.exit(1 if failed else 0)
