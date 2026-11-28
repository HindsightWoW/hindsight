#!/usr/bin/env python3
"""DE8 / judge 7.3 set B: each cast log's compact cast lifecycle is kept on
its per-log row in the BUILD CACHE (never in the artifact), so a later
rule change (gaps, triggered ids) or a leave-one-out replay of a top log
"as the player" needs no refetch.

Pinned here:
  encode_life / decode_life
    round trip of begincast, cast (fake kept apart), empowerstart and
    empowerend with their ids and ms; anything else left out; the gap
    rate computed from the decoded lifecycle equals the one the build
    computed from the raw events
  fetch_casts_for(life_out=)
    fills it, with the first death on the same clock; seven values kept
  merge_rotation(life=)
    puts it on the per-log row, which is additive (no CACHE_SCHEMA bump)
  consensus / emit_lua
    the lifecycle never reaches the emitted file
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import blueprint_fetch as bf

failed = 0


def check(label, cond, got=None):
    global failed
    if cond:
        print("  ok   " + label)
    else:
        failed += 1
        print("  FAIL %s  (got %r)" % (label, got))


def ev(ms, typ, aid, **kw):
    return dict({"timestamp": ms, "type": typ, "abilityGameID": aid, "sourceID": 7}, **kw)


# a minute at 100000: instants, a hardcast, an empower released, one with
# no end, a "fake" cast, and a damage event that is not part of the lifecycle
E = [ev(100000 + 1000 * k, "cast", 1) for k in range(8)]
E += [ev(110000, "begincast", 2), ev(111500, "cast", 2),
      ev(115000, "empowerstart", 3), ev(115000, "cast", 3), ev(116200, "empowerend", 3, empowermentLevel=2),
      ev(120000, "empowerstart", 3), ev(120000, "cast", 3),                 # interrupted: no end
      ev(121000, "cast", 4), ev(121000, "cast", 5, fake=True),
      ev(122000, "damage", 6),
      ev(140000, "begincast", 2), ev(141500, "cast", 2)]

enc = getattr(bf, "encode_life", None)
dec = getattr(bf, "decode_life", None)
if enc is None or dec is None:
    check("encode_life / decode_life exist", False, None)
else:
    life = enc(E, 100000)
    back = dec(life, 100000)
    want = [(e["type"], e["abilityGameID"], e["timestamp"], bool(e.get("fake")))
            for e in E if e["type"] in ("begincast", "cast", "empowerstart", "empowerend")]
    got = [(e["type"], e["abilityGameID"], e["timestamp"], bool(e.get("fake"))) for e in back]
    check("round trip: every lifecycle event, in order, ids and ms exact", got == want, got)
    check("the damage event is left out", all(e["type"] != "damage" for e in back))
    check("a fake cast stays marked fake", any(e.get("fake") for e in back))
    check("the gap rate from the stored lifecycle equals the build's",
          bf.log_gap_rate(back, 100000, 60.0) == bf.log_gap_rate(E, 100000, 60.0),
          (bf.log_gap_rate(back, 100000, 60.0), bf.log_gap_rate(E, 100000, 60.0)))
    check("compact: under 12 bytes an event", len(life["ev"]) < 12 * len(want), len(life["ev"]) / len(want))
    check("versioned", life.get("v") == 1, life.get("v"))
    check("an empty log stores an empty lifecycle", dec(enc([], 0), 0) == [])


class FW:
    def combatant_info(self, code, fight_id, quiet=False):
        return {"id": 1, "startTime": 100000, "endTime": 160000}, {}

    def resolve_source_id(self, details, name, cls):
        return 7

    def casts(self, code, fight, src, quiet=False):
        return E

    def deaths_for(self, code, fight, src):
        return {"died": 1, "byAbility": {}, "firstAt": 150000}


lo = {}
try:
    out = bf.fetch_casts_for(FW(), {"report": {"code": "c", "fightID": 1}, "name": "S"}, life_out=lo)
except TypeError as e:
    out = ()
    check("fetch_casts_for takes life_out", False, repr(e))
check("fetch_casts_for still returns seven values", len(out) == 7, len(out))
check("and fills the lifecycle", bool(lo.get("ev")) and lo.get("v") == 1, lo)
check("with the first death on the lifecycle's clock (ms from the start)", lo.get("death") == 50000, lo.get("death"))

s = {}
try:
    bf.merge_rotation(s, [1, 2], {"1": 8.0}, {}, dur=60.0, life=lo)
except TypeError as e:
    s = {"parses": [{}]}
    check("merge_rotation takes life", False, repr(e))
check("the per-log row keeps the lifecycle", s["parses"][-1].get("life") is lo)

# it never reaches the emitted file
import collections
spec = collections.defaultdict(dict)
spec.update({"spec": "Preservation", "class": "Evoker", "role": "healer", "samples": 27, "runs": 27,
             "nodes": {103674: 27}, "hero": {37: 27}, "durs": [60]})
for _ in range(6):
    bf.merge_rotation(spec, [1, 2], {"1": 8.0}, {}, dur=60.0, life=lo)
ref = bf.consensus({"Evoker:Preservation": spec}, min_samples=2)
lua = bf.emit_lua(ref)
check("the lifecycle stays in the cache, never in the artifact",
      bool(lo.get("ev")) and lo["ev"][:20] not in lua and "life" not in (ref.get("Evoker:Preservation") or {}), None)

src = open(bf.__file__, encoding="utf-8").read()
bl = src[src.index("def build_reference_wcl("):]
bl = bl[:bl.index("\ndef ")]
check("the build loop asks for the lifecycle and keeps it on the row",
      "life_out=_life)" in bl and "life=_life or None)" in bl, None)

print("test_lifecycle: " + ("PASS" if failed == 0 else "%d FAIL" % failed))
sys.exit(1 if failed else 0)
