#!/usr/bin/env python3
"""Ruling 15.3 (castRule 2): casts.count_presses against the client's
NoteCast dedup, on the shared cast_dedup_fixtures.lua. Both must print the
same counts; the ruled answers are checked by hand; three mutations of the
rule (a 100 ms window, measuring from the last event instead of the last
counted one, a per-id lastAt) must each fail parity."""
import os, re, shutil, subprocess, sys, tempfile
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import casts  # noqa: E402

failed = 0


def check(name, cond, got=None):
    global failed
    print(("  ok    " if cond else "  FAIL  ") + name + ("" if cond or got is None else "  (got %r)" % (got,)))
    failed += 0 if cond else 1


text = open(os.path.join(HERE, "Hindsight-tests", "cast_dedup_fixtures.lua"), encoding="utf-8").read()
fixtures, cur = [], None
for line in text.split("[[", 1)[1].split("]]", 1)[0].splitlines():
    m = re.match(r"^= (.+)$", line)
    if m:
        cur = (m.group(1), []); fixtures.append(cur)
    elif cur and re.match(r"^\d", line):
        ms, sid = line.split()[:2]
        cur[1].append({"timestamp": float(ms), "abilityGameID": int(sid)})


def lines(rule):
    return ["%s | %d" % (name, sum(rule(ev))) for name, ev in fixtures]


mine = lines(casts.count_presses)
WANT = {"same id at +0": 1, "same id at +50": 1, "same id at +149.9": 1, "same id at +150": 2, "same id at +151": 2,
        "another id between two same-id events": 3, "three same-id events at 100 ms steps": 2,
        "two events per press, five presses": 5}
for name, ev in fixtures:
    check("%s: %d counted" % (name, WANT[name]), sum(casts.count_presses(ev)) == WANT[name], sum(casts.count_presses(ev)))
check("the stamp is castRule 2", casts.CAST_RULE == 2)


def window100(ev):
    out, li, lt = [], None, None
    for e in ev:
        d = li == e["abilityGameID"] and e["timestamp"] - lt < 100
        out.append(not d)
        if not d:
            li, lt = e["abilityGameID"], e["timestamp"]
    return out


def from_last_event(ev):
    out, li, lt = [], None, None
    for e in ev:
        out.append(not (li == e["abilityGameID"] and e["timestamp"] - lt < 150))
        li, lt = e["abilityGameID"], e["timestamp"]
    return out


def per_id(ev):
    out, last = [], {}
    for e in ev:
        a = e["abilityGameID"]
        d = a in last and e["timestamp"] - last[a] < 150
        out.append(not d)
        if not d:
            last[a] = e["timestamp"]
    return out


client = None
sys.path.insert(0, HERE)
from luafind import find_lua  # noqa: E402
lua, ver = find_lua(prefer="5.1")
addon = os.environ.get("HINDSIGHT_DIR") or "/home/claude/Hindsight"
if lua and os.path.isfile(os.path.join(addon, "Core.lua")):
    w = tempfile.mkdtemp()
    try:
        shutil.copytree(addon, os.path.join(w, "Hindsight"))
        for f in os.listdir(os.path.join(HERE, "Hindsight-tests")):
            if f.endswith(".lua"):
                shutil.copy(os.path.join(HERE, "Hindsight-tests", f), w)
        shim = [] if ver == "5.1" else ["-e", "unpack = unpack or table.unpack loadstring = loadstring or load"]
        r = subprocess.run([lua] + shim + ["harness_castdedup.lua"], cwd=w, capture_output=True, text=True)
        client = [l[len("DEDUPLINE "):] for l in r.stdout.splitlines() if l.startswith("DEDUPLINE ")]
    finally:
        shutil.rmtree(w, ignore_errors=True)
    check("the client (NoteCast) and count_presses print the same counts", client == mine, (client, mine))
    for nm, rule in (("a 100 ms window", window100), ("measured from the last event", from_last_event),
                     ("a per-id lastAt", per_id)):
        check("mutation, %s: fails parity" % nm, lines(rule) != client, lines(rule))
else:
    print("  skip  client parity (no Lua or no addon)")
print("CAST DEDUP %s" % ("PASSED" if failed == 0 else "FAILED (%d)" % failed))
sys.exit(1 if failed else 0)
