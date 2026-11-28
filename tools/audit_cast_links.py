#!/usr/bin/env python3
"""Audit: same-millisecond id pairs the cohort rule did not link.

Read-only. Reads a build cache and prints every pair of ids that land in
the same millisecond - in EITHER order - for most of the rarer id's casts,
across most of the parses that cast both, and that classify_cast_links
did not link. Each such pair is one press counted twice in the reference
(two ids for one action), or a cast with its ticks.

Why: validation on Ula'tek found Shuriken Storm (197835 + 212743),
Consuming Fire, Skull Bash and Divine Hymn counted twice. The cohort rule
reads which of two same-millisecond events came first, and that order
flips between logs, so neither direction reaches its share.

    py audit_cast_links.py
    py audit_cast_links.py --cache "%USERPROFILE%\\.blueprint_cache\\build_25_1_25c277f785.json"

Nothing is written. The output decides whether - and how - the build's
linking rule changes.
"""
import argparse
import json
import sys
from pathlib import Path

import blueprint_fetch as bf

PAIR_EVENT_SHARE = bf.LINK_EVENT_SHARE   # of the rarer id's casts
PAIR_PARSE_SHARE = bf.LINK_PARSE_SHARE   # of the parses casting both
PAIR_MIN_PARSES = bf.LINK_MIN_PARSES


def _ikey(d):
    out = {}
    for k, v in (d or {}).items():
        try:
            out[int(k)] = v
        except (TypeError, ValueError):
            continue
    return out


def audit_parses(parses):
    """Pairs (a, b) co-firing in either order that the echo rule did not link.

    The rule itself is bf.cofire_pairs, shared with the build, so the
    audit and what ships cannot drift apart.
    """
    linked = bf.classify_cast_links(parses)["echo"]
    return [f for f in bf.cofire_pairs(parses)
            if linked.get(f["b"]) != f["a"] and linked.get(f["a"]) != f["b"]]


def audit(cache):
    out = []
    for key, specs in (cache or {}).items():
        if not str(key).startswith("__acc_") or not isinstance(specs, dict):
            continue
        enc = str(key)[len("__acc_"):]
        for spec, s in specs.items():
            if not isinstance(s, dict):
                continue
            for f in audit_parses(s.get("parses") or []):
                f["encounter"], f["spec"] = enc, spec
                out.append(f)
    return out


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cache", help="build cache JSON (default: the newest build_*.json)")
    args = ap.parse_args(argv)
    path = Path(args.cache) if args.cache else None
    if path is None:
        found = sorted(bf.CACHE.glob("build_*.json"), key=lambda p: p.stat().st_mtime)
        if not found:
            print("no build cache found in", bf.CACHE)
            return 1
        path = found[-1]
    cache = json.loads(path.read_text())
    rows = audit(cache)
    print("cache:", path)
    print("unlinked same-millisecond pairs: %d" % len(rows))
    by_pair = {}
    for r in rows:
        k = (r["spec"], r["a"], r["b"])
        by_pair.setdefault(k, []).append(r)
    print("distinct (spec, pair): %d" % len(by_pair))
    print()
    print("%-28s %9s %9s %10s %10s %s" % ("spec", "id a", "id b", "a/parse", "b/parse", "agreeing parses (encounters)"))
    for (spec, a, b), rs in sorted(by_pair.items()):
        na = sorted(r["na"] for r in rs)[len(rs) // 2]
        nb = sorted(r["nb"] for r in rs)[len(rs) // 2]
        agree = sum(r["agree"] for r in rs)
        tot = sum(r["parses"] for r in rs)
        print("%-28s %9d %9d %10d %10d %d of %d (%d)" % (spec[:28], a, b, na, nb, agree, tot, len(rs)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
