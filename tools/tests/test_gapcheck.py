#!/usr/bin/env python3
"""GapCheck.lua (ruling 007, F2): which specs show top players' casting-
gap range, generated from the author's own pulls checked against their
combat logs.

Listed: 3 or more agreeing pulls and none disagreeing. An Evoker spec
counts only pulls counted under the current gap rule (1.10.0 counted
empower holds as gaps); other specs' older pulls count. The file is
stamped in stamp_checksum.py's canonical form, so the gate's --verify
accepts it and refuses a hand edit.
"""
import os
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import x0_gaps as X

failed = 0


def check(name, cond, got=None):
    global failed
    print("  %-4s %s%s" % ("ok" if cond else "FAIL", name, "" if cond else "  (got %r)" % (got,)))
    if not cond:
        failed += 1


def R(spec, rule, ok, n):
    return {"spec": spec, "gapRule": rule, "agrees": ok, "startedAt": n}


res = {}
for k in range(4):                       # Preservation on 1.10.0: not counted
    res["Psychostep|%d" % k] = R("Evoker:Preservation", 0, True, k)
for k in range(3):                       # Mage on 1.10.0: counted (rule unchanged)
    res["Combustep|%d" % k] = R("Mage:Fire", 0, True, k)
res["Chaostep|1"] = R("Priest:Shadow", 0, True, 1)
for k in range(2, 5):                    # Shadow: one disagreement keeps it out
    res["Chaostep|%d" % k] = R("Priest:Shadow", 0, k != 3, k)
specs = X.gapcheck_specs(res)
check("an Evoker spec from 1.10.0 files is not listed", "Evoker:Preservation" not in specs, specs)
check("a non-Evoker spec with 3 agreeing older pulls is", specs.get("Mage:Fire") == {"pulls": 3, "agree": 3}, specs)
check("a spec with a disagreeing pull is not", "Priest:Shadow" not in specs, specs)
for k in range(10, 13):
    res["Psychostep|%d" % k] = R("Evoker:Preservation", X.GAP_RULE, True, k)
specs = X.gapcheck_specs(res)
check("Evoker pulls on the 1.10.1 rule list it, counting only those",
      specs.get("Evoker:Preservation") == {"pulls": 3, "agree": 3}, specs)
res["?|1"] = R("?", X.GAP_RULE, True, 1)
check("an unknown spec never lists", "?" not in X.gapcheck_specs(res))

d = tempfile.mkdtemp()
path, sp = X.write_gapcheck(d, res, built=1792776519)
here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
v = subprocess.run([sys.executable, os.path.join(here, "stamp_checksum.py"), "--verify", path],
                   capture_output=True, text=True)
check("the written file verifies with stamp_checksum.py", v.returncode == 0 and "OK" in v.stdout, v.stdout)
txt = open(path, encoding="utf-8").read()
check("it lists the specs with their counts", '["Evoker:Preservation"] = { pulls = 3, agree = 3 },' in txt, txt)
open(path, "w", encoding="utf-8", newline="\n").write(txt.replace("agree = 3", "agree = 9", 1))
v = subprocess.run([sys.executable, os.path.join(here, "stamp_checksum.py"), "--verify", path],
                   capture_output=True, text=True)
check("a hand edit fails verification", v.returncode != 0 and "MISMATCH" in v.stdout, v.stdout)

# results merge across runs, keyed by character and pull start
rp = os.path.join(d, "x0_results.json")
X.save_results(rp, "Psychostep", [{"startedAt": 5, "spec": "Evoker:Preservation", "gapRule": 2, "agrees": True}])
data = X.save_results(rp, "Psychostep", [{"startedAt": 5, "spec": "Evoker:Preservation", "gapRule": 2, "agrees": False},
                                         {"startedAt": 6, "spec": "Evoker:Preservation", "gapRule": 2, "agrees": True}])
check("results merge across runs; the same pull is replaced, not doubled",
      len(data) == 2 and data.get("psychostep|5", {}).get("agrees") is False, data)

# DE3: the history is never lost. Every write below goes to a temp dir.
import codecs, json
ROW = {"startedAt": 7, "spec": "Evoker:Preservation", "gapRule": 2, "agrees": True}
rp = os.path.join(d, "hist.json")
X.save_results(rp, "Psychostep", [dict(ROW, startedAt=k) for k in (1, 2, 3)])
good = open(rp, "rb").read()
# an editor re-saved it with a UTF-8 BOM: it reads normally
open(rp, "wb").write(codecs.BOM_UTF8 + good)
try:
    data = X.save_results(rp, "Psychostep", [dict(ROW, startedAt=4)])
    check("a results file with a UTF-8 BOM reads normally (3 kept + 1 new)", len(data) == 4, sorted(data))
except Exception as e:  # noqa: BLE001
    check("a results file with a UTF-8 BOM reads normally (3 kept + 1 new)", False, repr(e))
# a truncated write: stop, name the file, write nothing
cut = good[: len(good) // 2]
open(rp, "wb").write(cut)
try:
    X.save_results(rp, "Psychostep", [dict(ROW, startedAt=9)])
    check("an unreadable results file stops the save", False, "saved")
except getattr(X, "ResultsUnreadable", ()) as e:
    check("an unreadable results file stops the save, naming the file", rp in str(e), str(e))
except Exception as e:  # noqa: BLE001
    check("an unreadable results file stops the save, naming the file", False, repr(e))
check("and the unreadable file is left exactly as it was", open(rp, "rb").read() == cut)
check("and no temp file is left beside it", not os.path.exists(rp + ".tmp"))
# a JSON value that is not a results table is unreadable too
open(rp, "w", encoding="utf-8").write("[]")
try:
    X.save_results(rp, "Psychostep", [dict(ROW, startedAt=9)])
    check("a results file holding a list, not a table, stops the save", False, "saved")
except Exception as e:  # noqa: BLE001
    check("a results file holding a list, not a table, stops the save",
          isinstance(e, getattr(X, "ResultsUnreadable", ())) and open(rp).read() == "[]", repr(e))
# atomic write with ONE .bak, holding the file as it was before this save
os.remove(rp)
X.save_results(rp, "Psychostep", [dict(ROW, startedAt=1)])
first = open(rp, "rb").read()
X.save_results(rp, "Psychostep", [dict(ROW, startedAt=2)])
check("the previous file is kept as .bak", os.path.exists(rp + ".bak") and open(rp + ".bak", "rb").read() == first)
X.save_results(rp, "Psychostep", [dict(ROW, startedAt=3)])
baks = sorted(f for f in os.listdir(d) if f.startswith("hist.json") and f != "hist.json")
check("one .bak only, no temp file", baks == ["hist.json.bak"], baks)
check("written whole and readable", len(json.load(open(rp, encoding="utf-8"))) == 3)

# DE4: player keys are case-folded, and old keys migrate on read
rp = os.path.join(d, "case.json")
X.save_results(rp, "Psychostep", [dict(ROW, startedAt=k) for k in (1, 2)])
data = X.save_results(rp, "psychostep", [dict(ROW, startedAt=k) for k in (1, 2)])
check("the same pulls under 'Psychostep' and 'psychostep' count once", len(data) == 2, sorted(data))
data = X.save_results(rp, "PSYCHOSTEP", [dict(ROW, startedAt=3)])
check("so a third pull lists the spec as 3 pulls, not 5",
      X.gapcheck_specs(data).get("Evoker:Preservation") == {"pulls": 3, "agree": 3}, X.gapcheck_specs(data))
old = {"Psychostep|1": dict(ROW, startedAt=1, player="Psychostep"),
       "psychostep|1": dict(ROW, startedAt=1, player="psychostep"),
       "Psychostep|2": dict(ROW, startedAt=2, player="Psychostep")}
open(rp, "w", encoding="utf-8").write(json.dumps(old))
data = X.load_results(rp) if hasattr(X, "load_results") else {}
check("old mixed-case keys migrate on read to one case-folded key per pull",
      sorted(data) == ["psychostep|1", "psychostep|2"], sorted(data))

# DE13: GapCheck re-runs are byte-identical (built = newest result, not the clock)
import time
g1 = os.path.join(d, "g1"); g2 = os.path.join(d, "g2"); os.mkdir(g1); os.mkdir(g2)
X.write_gapcheck(g1, res)
time.sleep(1.1)
X.write_gapcheck(g2, res)
b1, b2 = open(os.path.join(g1, "GapCheck.lua"), "rb").read(), open(os.path.join(g2, "GapCheck.lua"), "rb").read()
check("GapCheck written twice from the same results: identical bytes", b1 == b2)
check("and built is the newest result's startedAt",
      ("built = %d," % max(r["startedAt"] for r in res.values())) in b1.decode(), b1.decode())

# the listed specs, against the GapCheck being replaced
prev = X.read_gapcheck_specs(os.path.join(g1, "GapCheck.lua")) if hasattr(X, "read_gapcheck_specs") else None
check("the previous GapCheck's specs are read back", prev == X.gapcheck_specs(res), prev)
lines = X.gapcheck_changes({"Evoker:Preservation": {"pulls": 5, "agree": 5}}, {}) \
    if hasattr(X, "gapcheck_changes") else []
check("a spec that drops off the list is named", any(l.startswith("DROPPED Evoker:Preservation") for l in lines), lines)
lines = X.gapcheck_changes({}, {"Mage:Fire": {"pulls": 3, "agree": 3}}) if hasattr(X, "gapcheck_changes") else []
check("a spec that joins is named", any(l.startswith("NEW Mage:Fire") for l in lines), lines)
lines = X.gapcheck_changes({"Mage:Fire": {"pulls": 3, "agree": 3}}, {"Mage:Fire": {"pulls": 4, "agree": 4}}) \
    if hasattr(X, "gapcheck_changes") else []
check("a spec still listed says so, with both counts", any(l.startswith("listed Mage:Fire") and "was 3 of 3" in l
                                                           for l in lines), lines)

print("test_gapcheck: " + ("PASS" if failed == 0 else "%d FAIL" % failed))
sys.exit(1 if failed else 0)
