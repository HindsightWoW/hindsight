#!/usr/bin/env python3
"""How deep is each ranking partition right now? Read-only, cheap.

12.1.5 started a new Warcraft Logs partition: the 12.1 logs stay under
their own partition and the default is now 12.1.5. Before rebuilding the
reference, this measures, per raid boss and per partition, how many ranked
parses exist at Mythic and Heroic for four sample specs (a DPS, two
healers, a tank). Nothing is built or written; about 100 small queries.

    py partition_probe.py
    py partition_probe.py --zones 46          (a raid zone id, if discovery is wrong)

WCL_CLIENT_ID and WCL_CLIENT_SECRET must be set in the window.
"""
import argparse
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import blueprint_fetch as bf  # noqa: E402

SAMPLES = [("Mage", "Fire", "dps"), ("Evoker", "Preservation", "hps"),
           ("Priest", "Discipline", "hps"), ("Paladin", "Protection", "dps")]
DIFFS = [(5, "Mythic"), (4, "Heroic")]


def depth(w, enc, cls, spec, metric, diff, part):
    q = """query($enc: Int!, $class: String!, $spec: String!,
                 $metric: CharacterRankingMetricType!, $diff: Int!, $part: Int!) {
      worldData { encounter(id: $enc) {
        characterRankings(className: $class, specName: $spec, metric: $metric,
                          difficulty: $diff, partition: $part)
      } } }"""
    res = w.gql(q, {"enc": enc, "class": cls, "spec": spec, "metric": metric,
                    "diff": diff, "part": part})
    r = (((res or {}).get("data") or {}).get("worldData") or {}).get("encounter") or {}
    r = r.get("characterRankings")
    if isinstance(r, str):
        try:
            r = json.loads(r)
        except ValueError:
            return "?"
    if not isinstance(r, dict):
        return "?"
    n = len(r.get("rankings") or [])
    more = r.get("hasMorePages")
    return "%d%s" % (n, "+" if more else "")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--zones", default="", help="raid zone ids, comma separated (default: discover)")
    args = ap.parse_args(argv)
    cid, secret = os.environ.get("WCL_CLIENT_ID"), os.environ.get("WCL_CLIENT_SECRET")
    if not (cid and secret):
        print("Set WCL_CLIENT_ID and WCL_CLIENT_SECRET in this window first.")
        return 1
    w = bf.WCL(cid, secret)
    if not w.authenticate():
        return 1
    if args.zones:
        _ids, zones = w.zones_by_id([int(z) for z in args.zones.split(",") if z.strip()], quiet=True)
    else:
        _ids, zones = w.discover_raid_encounters(quiet=True)
    for z in zones:
        zid = z.get("id")
        parts = w.zone_partitions(zid)
        print()
        print("zone %s %s" % (zid, z.get("name")))
        for p in parts:
            print("  partition %s: %s%s" % (p.get("id"), p.get("name"),
                                            "  [default]" if p.get("default") else ""))
        if "mythic+" in str(z.get("name", "")).lower():
            print("  (dungeons: skipped)")
            continue
        head = "  %-28s %-9s" % ("boss", "partition")
        for cls, spec, _m in SAMPLES:
            for _d, dn in DIFFS:
                head += " %12s" % ("%s %s" % (spec[:5], dn[:2]))
        print(head)
        for e in z.get("encounters") or []:
            for p in parts:
                row = "  %-28s %-9s" % (str(e.get("name"))[:28], p.get("id"))
                for cls, spec, metric in SAMPLES:
                    for d, _dn in DIFFS:
                        row += " %12s" % depth(w, e["id"], cls, spec, metric, d, p.get("id"))
                print(row, flush=True)
    print()
    print("Each cell: ranked parses on the first page (100 per page; + means more pages).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
