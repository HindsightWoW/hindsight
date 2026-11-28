#!/usr/bin/env python3
"""Audit: reference cast logs whose total cast rate looks implausible.

Read-only, no API calls. The 2026-10-17 build printed "IMPLAUSIBLE cast
rate" 52 times, all Demon Hunter: Devourer 45 (up to 203 a minute) and
Vengeance 7 (up to 186). The build's check adds every logged cast id per
minute and flags a total over 180 or under 8. It cannot tell a fast spec
from one press logging several ids. This reads the build cache and, for
each flagged cast log, shows:

  * the ids carrying most of the rate (casts per minute);
  * what the build's own links already merge (echo, triggered, pair) -
    the addon counts those as one press;
  * how much of the rate lands in the same millisecond as another id;
  * the total after both, which is the number the comparison actually
    uses.

    py audit_cast_rates.py
    py audit_cast_rates.py --spec "Demon Hunter:Devourer"
    py audit_cast_rates.py --cache "%USERPROFILE%\\.blueprint_cache\\build_25_1_xxxx.json"

Paste the output back. Nothing is written; it decides whether the
warning is a fast spec (leave the data), a double count the links miss
(fix the links), or a duration error (fix the fetch).
"""
import argparse
import json
import sys
from pathlib import Path

import blueprint_fetch as bf

HIGH, LOW = 180.0, 8.0


def _ikey(d):
    out = {}
    for k, v in (d or {}).items():
        try:
            out[int(k)] = v
        except (TypeError, ValueError):
            continue
    return out


def merged_ids(parses):
    """Ids the build already treats as part of another press."""
    links = bf.classify_cast_links(parses)
    gone = set(int(b) for b in links.get("echo", {}))
    gone |= set(int(t) for t in links.get("triggered", []))
    pair_drop = set()
    for p in links.get("pair", []):
        try:
            a, b = int(p[0]), int(p[1])
        except (TypeError, ValueError, IndexError, KeyError):
            continue
        pair_drop.add(max(a, b))     # one of the two; which is pressed is the client's call
    return gone, pair_drop


def row_report(row, gone, pair_drop):
    cpm = {int(k): float(v) for k, v in (row.get("cpm") or {}).items()
           if str(k).lstrip("-").isdigit()}
    total = sum(cpm.values())
    after_links = sum(v for k, v in cpm.items() if k not in gone and k not in pair_drop)
    cf = row.get("cofire") if isinstance(row.get("cofire"), dict) else None
    same_ms = None
    if cf:
        n = {k: int(v) for k, v in _ikey(cf.get("n")).items()}
        anyc = {k: int(v) for k, v in _ikey(cf.get("any")).items()}
        same_ms = sum(v * (anyc.get(k, 0) / n[k]) for k, v in cpm.items() if n.get(k))
    top = sorted(cpm.items(), key=lambda kv: -kv[1])[:6]
    return {"total": total, "after_links": after_links, "same_ms": same_ms,
            "dur": row.get("dur"), "top": top}


def audit(cache, spec_filter=None):
    out = []
    for key, specs in (cache or {}).items():
        if not str(key).startswith("__acc_") or not isinstance(specs, dict):
            continue
        enc = str(key)[len("__acc_"):]
        for spec, s in specs.items():
            if not isinstance(s, dict):
                continue
            if spec_filter and spec != spec_filter:
                continue
            parses = s.get("parses") or []
            gone, pair_drop = merged_ids(parses)
            for row in parses:
                if not isinstance(row, dict) or not row.get("cpm"):
                    continue
                r = row_report(row, gone, pair_drop)
                if r["total"] > HIGH or r["total"] < LOW:
                    r["encounter"], r["spec"] = enc, spec
                    r["gone"] = sorted(i for i, _ in r["top"] if i in gone or i in pair_drop)
                    out.append(r)
    return out


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--cache", help="build cache JSON (default: the newest build_*.json)")
    ap.add_argument("--spec", help='only this spec, e.g. "Demon Hunter:Devourer"')
    args = ap.parse_args(argv)
    path = Path(args.cache) if args.cache else None
    if path is None:
        found = sorted(bf.CACHE.glob("build_*.json"), key=lambda p: p.stat().st_mtime)
        if not found:
            print("no build cache found in", bf.CACHE)
            return 1
        path = found[-1]
    cache = json.loads(path.read_text())
    rows = audit(cache, args.spec)
    print("cache:", path)
    print("cast logs over %d or under %d casts a minute: %d" % (HIGH, LOW, len(rows)))
    if not rows:
        return 0
    by_spec = {}
    for r in rows:
        by_spec.setdefault(r["spec"], []).append(r)
    for spec, rs in sorted(by_spec.items()):
        rs.sort(key=lambda r: -r["total"])
        still = sum(1 for r in rs if r["after_links"] > HIGH)
        print()
        print("%s: %d logs flagged; %d still over %d after the build's links"
              % (spec, len(rs), still, HIGH))
        print("  %-8s %6s %8s %11s %9s  top ids (casts/min; * = merged by the links)"
              % ("enc", "dur s", "total", "after links", "same ms"))
        for r in rs[:12]:
            tops = ", ".join("%d%s %.0f" % (i, "*" if i in r["gone"] else "", v) for i, v in r["top"])
            print("  %-8s %6s %8.1f %11.1f %9s  %s" % (
                r["encounter"], "%.0f" % r["dur"] if r["dur"] else "?", r["total"],
                r["after_links"], "%.1f" % r["same_ms"] if r["same_ms"] is not None else "-",
                tops))
        if len(rs) > 12:
            print("  ... %d more" % (len(rs) - 12))
    return 0


if __name__ == "__main__":
    sys.exit(main())
