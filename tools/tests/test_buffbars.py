"""Buff bars from Warcraft Logs buff events (--timelines, Dec 25).

tools/buffbars.py builds the player's own cooldown and defensive bars from
the Buffs event list: Apply to the real Remove, through Refresh and stack
changes, a broken shield ending early, and buffs other players cast kept
apart as externals received. These tests pin it on made-up events (the
API's form); then, when the owner's export is on this machine
(docs/coach/samples, never committed: it has other players' names), check
three of its bars. Offline: file reads only. Names from the export are
never printed.
"""
import os
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import buffbars as BB  # noqa: E402

failed = 0


def check(label, cond, got=None):
    global failed
    if not cond:
        failed += 1
    print("  %-4s %s%s" % ("ok" if cond else "FAIL", label, "" if cond or got is None else "  (got %r)" % (got,)))


ME, HEALER = 7, 12
START = 1_000_000


def ev(t, kind, aid, src=ME, tgt=ME, absorb=None):
    e = {"timestamp": START + int(t * 1000), "type": kind, "abilityGameID": aid, "sourceID": src, "targetID": tgt}
    if absorb is not None:
        e["absorb"] = absorb
    return e


print("1. the player's own bars")
E = [ev(10, "applybuff", 1), ev(15, "refreshbuff", 1), ev(16, "applybuffstack", 1), ev(17, "removebuffstack", 1),
     ev(22, "removebuff", 1)]
b = BB.bars(E, ME, START)
check("Apply to Remove, through a refresh and stacks: one bar, 12.0 s", b["own"].get(1) == [[10000, 22000, False]],
      b["own"])
E = [ev(10, "applybuff", 2), ev(20, "removebuff", 2), ev(50, "applybuff", 2), ev(60, "removebuff", 2)]
check("pressed twice: two bars", BB.bars(E, ME, START)["own"].get(2) == [[10000, 20000, False], [50000, 60000, False]])
E = [ev(5, "removebuff", 3)]
check("up before the first event: starts at 0", BB.bars(E, ME, START)["own"].get(3) == [[0, 5000, False]])
E = [ev(5, "refreshbuff", 4), ev(9, "removebuff", 4)]
check("a refresh with no Apply: up before, starts at 0", BB.bars(E, ME, START)["own"].get(4) == [[0, 9000, False]])
E = [ev(40, "applybuff", 5)]
check("still up at the end: ends at the fight's end", BB.bars(E, ME, START, START + 300000)["own"].get(5)
      == [[40000, 300000, False]])
E = [ev(10, "applybuff", 6), ev(20, "applybuff", 6), ev(25, "removebuff", 6)]
check("an Apply on a bar already up: the first ended there", BB.bars(E, ME, START)["own"].get(6)
      == [[10000, 20000, False], [20000, 25000, False]])

print("2. a shield ends at its real Remove")
E = [ev(30, "applybuff", 11426, absorb=50000), ev(34, "removebuff", 11426, absorb=0)]
check("broken at 4.0 s: the bar ends there, marked early", BB.bars(E, ME, START)["own"].get(11426)
      == [[30000, 34000, True]])
E = [ev(30, "applybuff", 11426), ev(90, "removebuff", 11426)]
check("timed out: not early", BB.bars(E, ME, START)["own"][11426][0][2] is False)

print("3. buffs other players cast: externals received, never the player's bars")
E = [ev(2, "applybuff", 10060, src=HEALER), ev(17, "removebuff", 10060, src=HEALER),
     ev(20, "applybuff", 10060), ev(35, "removebuff", 10060)]
b = BB.bars(E, ME, START)
check("the player's own Power Infusion: a bar", b["own"].get(10060) == [[20000, 35000, False]], b["own"])
check("the healer's: an external received, with who cast it", b["ext"].get(10060) == [[2000, 17000, False, HEALER]],
      b["ext"])
E = [ev(2, "applybuff", 10060, src=ME, tgt=HEALER), ev(17, "removebuff", 10060, src=ME, tgt=HEALER)]
check("one the player cast on someone else: not on the player, not a bar", BB.bars(E, ME, START) == {"own": {}, "ext": {}})
E = [ev(2, "applybuff", 1, src=HEALER), ev(3, "applybuff", 1, src=ME), ev(10, "removebuff", 1, src=HEALER),
     ev(12, "removebuff", 1, src=ME)]
b = BB.bars(E, ME, START)
check("the same buff from two casters: two bars, each its own", b["own"].get(1) == [[3000, 12000, False]]
      and b["ext"].get(1) == [[2000, 10000, False, HEALER]], b)

print("4. the export's form")
check("clock: 00:27.801", BB.clock_ms("00:27.801") == 27801)
check("clock: 1:02:03.5", BB.clock_ms("1:02:03.5") == 3723500)
check("seconds, to a tenth", BB.seconds([27801, 33999, True]) == 6.2)

SAMPLE = os.path.join(HERE, "..", "docs", "coach", "samples", "buff-events-twin-fangs-frost-mage.csv")
print("5. the owner's export: a Frost Mage on Twin Fangs (Dec 25)")
if not os.path.exists(SAMPLE):
    print("  skip the export is not on this machine")
else:
    events, player = BB.read_csv(SAMPLE)
    check("read: 300 events, every one on the player", len(events) == 300 and all(e["targetID"] == player for e in events),
          len(events))
    check("the stack count and the shield strength are not part of a name",
          not any(e["ability"].startswith("[") or "Shield Strength" in e["ability"] for e in events))
    b = BB.bars(events, player)
    pot = b["own"].get("Potion of Recklessness", [])
    check("Potion of Recklessness: the player's own, 30.0 s", [BB.seconds(x) for x in pot] == [30.0],
          [BB.seconds(x) for x in pot])
    pi = b["ext"].get("Power Infusion", [])
    check("Power Infusion: from another player, an external, 15.0 s",
          [BB.seconds(x) for x in pi] == [15.0] and "Power Infusion" not in b["own"] and pi[0][3] != player,
          [BB.seconds(x) for x in pi])
    coc = b["ext"].get("Chi Cocoon", [])
    check("Chi Cocoon: an external, 6.2 s, ended early (Shield Strength: 0)",
          [(BB.seconds(x), x[2]) for x in coc] == [(6.2, True)] and "Chi Cocoon" not in b["own"],
          [(BB.seconds(x), x[2]) for x in coc])
    mine = {e["ability"] for e in events if e["sourceID"] == player}
    check("every bar of the player's is a buff the player cast", set(b["own"]) <= mine, sorted(set(b["own"]) - mine))
    check("and every external was cast by someone else",
          all(x[3] != player for v in b["ext"].values() for x in v))

print("test_buffbars: %s" % ("PASSED" if not failed else "%d FAILED" % failed))
sys.exit(1 if failed else 0)
