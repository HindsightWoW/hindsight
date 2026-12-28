#!/usr/bin/env python3
"""The shipped data is what the generator makes from its cache (Dec 28).

1. The November cache, re-emitted offline with the rules before Dec 28
   (--old-rules: every spell's rate row, hero buckets as cached), gives the
   file that shipped from it byte for byte: its ReferenceMeta sha256.
2. The Dec 28 Mythic build's cache, re-emitted offline with today's rules
   (--recount-from-cache, as docs/PATCH-DAY.md step 4 says), gives the
   addon's SpecData.lua byte for byte.

Offline: reads the two caches, writes to a temporary folder, no network
call. Each part skips when its cache is not on this machine. A few minutes
each: --recount-from-cache recounts every cached cast log.
"""
import hashlib
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import blueprint_fetch as bf  # noqa: E402

ADDON = os.environ.get("HINDSIGHT_DIR") or os.path.join(HERE, "..", "addon", "Hindsight")
CACHE_DIR = os.environ.get("BLUEPRINT_CACHE") or str(bf.CACHE)
NOVEMBER = ("build_25_1_25c277f785.json", "2026-11-18 05:45:44",
            "0c3ed1d835218dd4466762e63616e9de2380c7136037e19d80721efe75f30b0c")
DEC28 = ("build_25_1_e8cb80b86b.json", "2026-12-28 04:13:49")   # dated when its logs were fetched
failed = 0


def check(name, cond, got=None):
    global failed
    print(("  ok    " if cond else "  FAIL  ") + name + ("" if cond or got is None else "  (got %r)" % (got,)))
    failed += 0 if cond else 1


def reemit(cache, extra):
    out = os.path.join(tempfile.mkdtemp(), "SpecData.lua")
    env = {k: v for k, v in os.environ.items() if not k.startswith("WCL_")}
    r = subprocess.run([sys.executable, os.path.join(HERE, "blueprint_fetch.py"), "--recount-from-cache", cache,
                        "--season", "season-mn-2", "--out", out] + extra,
                       capture_output=True, text=True, env=env, cwd=HERE, timeout=3600)
    return r.returncode, (open(out, "rb").read() if os.path.exists(out) else b"")


def meta_sha(data):
    m = re.search(rb'sha256 = "([0-9a-f]{64})"', data[:400000])
    return m.group(1).decode() if m else None


print("1. the November cache, with the rules before Dec 28")
cache = os.path.join(CACHE_DIR, NOVEMBER[0])
if not os.path.exists(cache):
    print("  skip  the November cache is not on this machine")
else:
    rc, data = reemit(cache, ["--generated", NOVEMBER[1], "--old-rules"])
    check("re-emitted, offline", rc == 0, rc)
    check("the file that shipped from it (sha256 %s...)" % NOVEMBER[2][:12], meta_sha(data) == NOVEMBER[2],
          meta_sha(data))

print("2. the Dec 28 cache, with today's rules")
cache = os.path.join(CACHE_DIR, DEC28[0])
shipped = os.path.join(ADDON, "SpecData.lua")
if not (os.path.exists(cache) and os.path.exists(shipped)):
    print("  skip  the Dec 28 cache or the addon's SpecData.lua is not here")
else:
    rc, data = reemit(cache, ["--generated", DEC28[1]])
    want = open(shipped, "rb").read()
    check("re-emitted, offline", rc == 0, rc)
    check("the addon's SpecData.lua byte for byte", data == want,
          (hashlib.sha256(data).hexdigest()[:12], hashlib.sha256(want).hexdigest()[:12]))

print("REEMIT %s" % ("PASSED" if failed == 0 else "FAILED (%d)" % failed))
sys.exit(1 if failed else 0)
