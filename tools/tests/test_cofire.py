#!/usr/bin/env python3
"""Two ids, one decision - measured, not assumed.

Hindsight separates SAME_ACTION (two ids for one player decision) from
REPLACEMENT (distinct actions). Nothing measured the first. Verdant
Embrace logs 360995 and then 361195 for one press; the reference
carried both at identical rates, and any consumer that summed them
counted every press twice.

The evidence is timing. The Casts events carry millisecond timestamps.
An id that lands in the same millisecond, straight after another id,
for essentially every one of its events, in essentially every parse,
is not a separate decision.

Pinned here:
  fetch_casts_for
    fills cofire_out when given one; returns the same seven values
    either way (test_castfetch pins the arity)
  merge_rotation
    carries the co-fire evidence on the parse row
  classify_cast_links
    echo       B follows one A in the same ms, >=95% of B's events,
               in >=90% of parses casting B, >=5 such parses,
               and B never outnumbers A
    triggered  B follows SOME other cast in the same ms at those rates,
               but no single partner explains it
    nothing    50% co-fire; too few parses; a pair in the reverse
               direction (the press is never the echo of its echo)
  consensus
    ships the classification; an old parse row without evidence is
    ignored, never read as "no co-fire"
"""
import os
import sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import blueprint_fetch as bf

fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-52s got %-24r%s" % ("ok" if ok else "FAIL", name, got,
                                         "" if ok else "  want %r" % (want,)))


class FakeW:
    def __init__(self, events):
        self._events = events

    def combatant_info(self, code, fight_id, quiet=False):
        return {"id": 1, "startTime": 0, "endTime": 60000}, {}

    def resolve_source_id(self, details, name, cls):
        return 12

    def casts(self, code, fight, src, quiet=False):
        return self._events


ENTRY = {"report": {"code": "abc", "fightID": 7}, "name": "S", "class": "Evoker"}
VE, VE_HEAL, EB, ECHO, TWIN, LF = 360995, 361195, 355913, 364343, 1265991, 361469


def ev(ts, aid):
    return {"timestamp": ts, "type": "cast", "sourceID": 12, "abilityGameID": aid}


def one_parse():
    """A minute of a Preservation Evoker, shaped like the live reference:
    Verdant Embrace always followed by its heal id in the same ms; Twin
    Flame riding on Emerald Blossom and Echo alike; Living Flame alone."""
    out, t = [], 1000
    for i in range(6):
        out += [ev(t, VE), ev(t, VE_HEAL)]
        t += 1500
        out += [ev(t, EB), ev(t, TWIN)]
        t += 1500
        out += [ev(t, ECHO), ev(t, TWIN)]
        t += 1500
        out.append(ev(t, LF))
        t += 1500
    return out


print("fetch_casts_for measures same-millisecond co-firing")
cof = {}
out = bf.fetch_casts_for(FakeW(one_parse()), ENTRY, cofire_out=cof)
check("still seven values", len(out), 7)
check("event counts recorded", cof.get("n", {}).get(VE_HEAL), 6)
check("heal id follows Verdant Embrace", cof.get("after", {}).get(VE_HEAL, {}).get(VE), 6)
check("never the other way", cof.get("after", {}).get(VE, {}).get(VE_HEAL), None)
check("Twin Flame follows something every time", cof.get("any", {}).get(TWIN), 12)
check("Living Flame follows nothing", cof.get("any", {}).get(LF), None)
check("no cofire_out: still seven values",
      len(bf.fetch_casts_for(FakeW(one_parse()), ENTRY)), 7)

print("merge_rotation carries the evidence on the parse row")
s = {}
seq, cpm, trans, dur, first_at, _d, _p = out
bf.merge_rotation(s, seq, cpm, trans, dur, first_at=first_at, cofire=cof)
check("row has it", s["parses"][0].get("cofire") is cof, True)


def spec_of(n_parses, extra_rows=()):
    s = {}
    for _ in range(n_parses):
        c = {}
        o = bf.fetch_casts_for(FakeW(one_parse()), ENTRY, cofire_out=c)
        bf.merge_rotation(s, o[0], o[1], o[2], o[3], first_at=o[4], cofire=c)
    for row in extra_rows:
        s["parses"].append(row)
    return s


print("classify_cast_links")
links = bf.classify_cast_links(spec_of(6)["parses"])
check("heal id is an echo of Verdant Embrace", links.get("echo", {}).get(VE_HEAL), VE)
check("Verdant Embrace is not an echo of its heal", links.get("echo", {}).get(VE), None)
check("Twin Flame is triggered", TWIN in links.get("triggered", []), True)
check("Twin Flame is not an echo of one press", links.get("echo", {}).get(TWIN), None)
check("Living Flame is a decision", LF in links.get("triggered", []), False)
check("Emerald Blossom is a decision", links.get("echo", {}).get(EB), None)

print("too few parses: nothing claimed")
few = bf.classify_cast_links(spec_of(4)["parses"])
check("no echo from four parses", few.get("echo", {}), {})

print("half the time is not always")
half = {"n": {VE_HEAL: 10, VE: 10}, "after": {VE_HEAL: {VE: 5}}, "any": {VE_HEAL: 5}}
rows = [{"cofire": half, "cpm": {}} for _ in range(6)]
check("50% co-fire is not an echo",
      bf.classify_cast_links(rows).get("echo", {}).get(VE_HEAL), None)

print("an echo never outnumbers its press")
more = {"n": {VE_HEAL: 12, VE: 6}, "after": {VE_HEAL: {VE: 12}}, "any": {VE_HEAL: 12}}
rows = [{"cofire": more, "cpm": {}} for _ in range(6)]
out_more = bf.classify_cast_links(rows)
check("12 heals on 6 presses is not an echo", out_more.get("echo", {}).get(VE_HEAL), None)

print("rows from an old cache carry no evidence and are skipped")
old = spec_of(6, extra_rows=[{"cpm": {str(VE_HEAL): 6.0}} for _ in range(10)])
check("still an echo on the six that were measured",
      bf.classify_cast_links(old["parses"]).get("echo", {}).get(VE_HEAL), VE)

print("consensus ships it")
spec = spec_of(6)
spec.update({"spec": "Preservation", "class": "Evoker", "role": "healer",
             "samples": 6, "runs": 6, "seen": set(), "nodes": {"1": 6},
             "loadouts": {}, "hero": {}, "enchants": {}, "gems": {}, "items": {}})
prof = bf.consensus({"Evoker:Preservation": spec}, min_samples=1).get(
    "Evoker:Preservation") or {}
cl = prof.get("castLinks") or {}
check("echo emitted with string keys", cl.get("echo", {}).get(str(VE_HEAL)), VE)
check("triggered emitted", TWIN in (cl.get("triggered") or []), True)
lua = bf.emit_lua({"Evoker:Preservation": prof})
check("reaches the Lua artifact", "castLinks" in lua, True)

print("DE2: a proc logged a few ms late is measured, not missed")


def late_parse(twin_ms=(1, 40, 150), lf_after=None):
    """Twin Flame 1 to 150 ms after Emerald Blossom or Echo (as the E1
    cache measured: 5177 of 5194 within 150 ms), never in the same ms."""
    out, t, k = [], 1000, 0
    for i in range(6):
        for press in (EB, ECHO):
            out += [ev(t, press), ev(t + twin_ms[k % len(twin_ms)], TWIN)]
            k += 1
            t += 1500
        out.append(ev(t, LF))
        if lf_after is not None:
            out.append(ev(t + lf_after, VE))
        t += 1500
    return out


cof = {}
bf.fetch_casts_for(FakeW(late_parse()), ENTRY, cofire_out=cof)
check("Twin Flame lands within 150 ms of another cast 12 of 12", cof.get("near", {}).get(TWIN), 12)
check("never in the same ms, so the same-ms rule saw none", cof.get("any", {}).get(TWIN), None)
check("Living Flame 1.4 s after Twin Flame is not near", cof.get("near", {}).get(LF), None)
# a repeat of the SAME id is not "near another cast" (Fire's Pyroblast logs
# two events in the same ms, DE12): only another id can trigger a proc
dbl = {}
bf.fetch_casts_for(FakeW([ev(1000, LF), ev(1000, LF), ev(3000, LF), ev(3050, LF), ev(3100, EB), ev(3120, EB)]),
                   ENTRY, cofire_out=dbl)
check("a same-id double is not near; the 2nd of a same-id pair after another id is",
      (dbl.get("near", {}).get(LF), dbl.get("near", {}).get(EB)), (None, 2))
cof151 = {}
bf.fetch_casts_for(FakeW(late_parse(twin_ms=(151,))), ENTRY, cofire_out=cof151)
check("151 ms is outside the window", cof151.get("near", {}).get(TWIN), None)


def rows_of(n, **kw):
    rows = []
    for _ in range(n):
        c = {}
        bf.fetch_casts_for(FakeW(late_parse(**kw)), ENTRY, cofire_out=c)
        rows.append({"cofire": c, "cpm": {}})
    return rows


late = bf.classify_cast_links(rows_of(6))
check("Twin Flame a few ms late is triggered", TWIN in late.get("triggered", []), True)
check("Emerald Blossom, Echo, Living Flame stay decisions",
      sorted(set(late.get("triggered", [])) & {EB, ECHO, LF}), [])
check("too few parses: nothing claimed", bf.classify_cast_links(rows_of(4)).get("triggered", []), [])
# near only half the time: a decision that sometimes follows a press quickly
half = [{"cofire": {"n": {TWIN: 10, EB: 10}, "after": {}, "any": {}, "near": {TWIN: 5}}, "cpm": {}}
        for _ in range(6)]
check("within 150 ms only half the time is not triggered",
      TWIN in bf.classify_cast_links(half).get("triggered", []), False)
# 95% of events in 90% of parses: 5 parses of 6 agreeing is under 90%
mixed = [{"cofire": {"n": {TWIN: 20}, "after": {}, "any": {}, "near": {TWIN: 20 if i < 5 else 2}}, "cpm": {}}
         for i in range(6)]
check("near in 5 of 6 parses (under 90%) is not triggered",
      TWIN in bf.classify_cast_links(mixed).get("triggered", []), False)

print("COFIRE TESTS " + ("PASSED" if fails == 0 else "%d FAILED" % fails))
raise SystemExit(1 if fails else 0)
