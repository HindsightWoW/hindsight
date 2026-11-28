#!/usr/bin/env python3
"""Ruling 15.3: --recount-from-cache is the build path, offline. With the
press rule switched off it reproduces c3c3707b4d9a byte for byte (apart from
the new castRule line); with it on, Power Infusion's two events a press
count once. Needs the 11-18 cache and its SpecData.lua; skips otherwise."""
import os, re, subprocess, sys, tempfile
HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import blueprint_fetch as bf  # noqa: E402
failed = 0


def check(name, cond, got=None):
    global failed
    print(("  ok    " if cond else "  FAIL  ") + name + ("" if cond or got is None else "  (got %r)" % (got,)))
    failed += 0 if cond else 1


print("one log, recounted")
ev = [{"type": "cast", "abilityGameID": 10060, "timestamp": t} for t in (1000, 1000, 3000, 3000, 5000)]
seq, cpm, trans, first = bf.per_log_figures(ev, 60.0)
check("castRule 2: two events a press count once (3 presses)", cpm == {10060: 3.0}, cpm)
seq, cpm, trans, first = bf.per_log_figures(ev, 60.0, rule=False)
check("rule off: every event (5)", cpm == {10060: 5.0}, cpm)
cache = os.path.join(os.environ.get("BLUEPRINT_CACHE") or str(bf.CACHE), "build_25_1_25c277f785.json")
ref = os.environ.get("C3C3_SPECDATA") or "/mnt/user-data/uploads/Downloads--BlueprintTool/BlueprintTool-patched/SpecData.lua"
if not (os.path.exists(cache) and os.path.exists(ref)):
    print("  skip  the 11-18 cache or c3c3707b4d9a's SpecData.lua is not here")
else:
    out = os.path.join(tempfile.mkdtemp(), "SpecData.lua")
    env = {k: v for k, v in os.environ.items() if not k.startswith("WCL_")}
    r = subprocess.run([sys.executable, os.path.join(HERE, "blueprint_fetch.py"), "--recount-from-cache", cache,
                        "--recount-rule", "1", "--season", "season-mn-2", "--generated", "2026-11-18 05:45:44",
                        "--out", out], capture_output=True, text=True, env=env, cwd=HERE, timeout=1800)
    norm = lambda t: re.sub(r'sha256 = "[0-9a-f]{64}"', "SHA", t)
    a = norm(open(out, encoding="utf-8").read()).replace("    castRule = 1,\n", "")
    b = norm(open(ref, encoding="utf-8").read())
    check("rule off: c3c3707b4d9a byte for byte (but the castRule line)", r.returncode == 0 and a == b,
          (r.returncode, len(a), len(b)))
    check("and it says castRule 1", "    castRule = 1," in open(out, encoding="utf-8").read())
print("RECOUNT FROM CACHE %s" % ("PASSED" if failed == 0 else "FAILED (%d)" % failed))
sys.exit(1 if failed else 0)
