#!/usr/bin/env python3
"""1.10.4, ruling 14.17: consensus_rotation's cpm and cpmDist blocks moved
into cpm_medians() and cpm_dist(), so set B rebuilds a bucket without one
player through the generator's own code. The emitted reference must not
change by a byte: consensus_rotation's output, the only thing the emitter
reads from that block, is pinned to digests taken from the code BEFORE the
move (200 seeded synthetic accumulators; and, when the build cache is
here, all 720 real profiles of build_25_1_25c277f785.json)."""
import hashlib
import json
import os
import random
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import blueprint_fetch as bf  # noqa: E402

failed = 0
SYNTH = "e5ce35c31edf9cfce63ea658a21e12b7f40c2a71bdb25b7b748185b9758a75e3"      # before the move
REAL = ("build_25_1_25c277f785.json", 720, "8442bf564954bf73faa7767d8c1c2694a9c946e2c041bf8924a92971b4a24fbc")


def check(name, cond, got=None):
    global failed
    if cond:
        print("  ok    " + name)
    else:
        failed += 1
        print("  FAIL  %s%s" % (name, "" if got is None else "  (got %r)" % (got,)))


def synth(seed):
    rnd = random.Random(seed)
    n = rnd.randint(3, 25)
    s = {"castSamples": n, "cpm": {}, "durs": [rnd.uniform(200, 700) for _ in range(n)]}
    for aid in range(100, 100 + rnd.randint(5, 30)):
        k = rnd.randint(1, n)
        s["cpm"][str(aid)] = [round(rnd.choice([rnd.uniform(0, 1), rnd.uniform(0, 40)]), 2) for _ in range(k)]
    return s


print("cpm_medians and cpm_dist: consensus_rotation's output unchanged by the move")
# REWRITTEN (owner, Dec 28): the two digests are taken with the rules before
# Dec 28 (blueprint_fetch's --old-rules: no CPM_MIN_SHARE, hero buckets of a
# JSON-read cache as cached). Dec 28's rules change the output on purpose (a
# row needs half the bucket's logs; a recount rebuilds hero buckets), and
# test_presence, test_heropop and test_reemit pin them; these two still prove
# the move changed nothing, byte for byte
_rules = (bf.CPM_MIN_SHARE, bf.RECOUNT_HEROES)
bf.CPM_MIN_SHARE, bf.RECOUNT_HEROES = 0, False
h = hashlib.sha256()
for seed in range(200):
    h.update(json.dumps(bf.consensus_rotation(synth(seed)), sort_keys=True).encode())
check("200 synthetic accumulators: the digest taken before the move", h.hexdigest() == SYNTH, h.hexdigest())
bf.CPM_MIN_SHARE, bf.RECOUNT_HEROES = _rules
s = synth(7)
out = bf.consensus_rotation(s)
med = bf.cpm_medians(s["cpm"], s["castSamples"])
check("cpm_medians is consensus_rotation's cpm", med == out.get("cpm", {}))
check("cpm_dist is consensus_rotation's cpmDist", bf.cpm_dist(s["cpm"], med) == out.get("cpmDist", {}))
check("cpm_dist leaves out an ability under 5 logs", all(len(s["cpm"][a]) >= 5 for a in bf.cpm_dist(s["cpm"], med)))
cache = os.environ.get("BLUEPRINT_CACHE") or str(bf.CACHE)
path = os.path.join(cache, REAL[0])
if not os.path.exists(path):
    print("  skip  the real cache's 720 profiles (no %s in %s)" % (REAL[0], cache))
else:
    b = json.load(open(path, encoding="utf-8"))
    b = b.get("bundle", b)
    bf.CPM_MIN_SHARE, bf.RECOUNT_HEROES = 0, False
    h, n = hashlib.sha256(), 0
    for k in sorted(b):
        if not k.startswith("__acc_"):
            continue
        for spec in sorted(b[k]):
            h.update(json.dumps(bf.consensus_rotation(b[k][spec]), sort_keys=True).encode())
            n += 1
    bf.CPM_MIN_SHARE, bf.RECOUNT_HEROES = _rules
    check("the 11-18 cache's %d profiles: the digest taken before the move" % REAL[1],
          (n, h.hexdigest()) == (REAL[1], REAL[2]), (n, h.hexdigest()))
print("CPM DIST %s" % ("PASSED" if failed == 0 else "FAILED (%d)" % failed))
sys.exit(1 if failed else 0)
