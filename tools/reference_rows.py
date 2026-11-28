#!/usr/bin/env python3
"""What a new reference changes on the Execution tab, with the code held
still (ruling 14.16a).

    py reference_rows.py <last released Hindsight> --previous <SpecData.lua>
                         --candidate <SpecData.lua> [--fixtures spec_fixtures] [--jobs N]

The last released code is run twice over every set A and set C fixture
(specsim.py), once on each reference. Code against code on one reference
is L6's job; this is the other half: the same code on two references, so
the data change is its own line and never read as the code's.

It writes, in records/ beside this script:
  specsim_rows-<release>-<sha12>.txt   for each reference: L6's baseline
                                       (every fixture's placed ids)
  reference_rows-<prev12>-<cand12>.txt every (spec, id) placed under one
                                       reference and not the other, with
                                       its cause and the summary line

Each id gets a cause from the references themselves, first match wins:
  1 castLinks   claimed by one reference's castLinks and not the other's,
                or under another kind (echo, triggered or pair)
  2 under 5     cast by fewer than 5 top players under one, 5 or more
                under the other
  3 absent      in one profile's cpm and not the other's
  4 identity    identity or other hero tree under either
  5 other       none of these: the code placed it differently for no
                reason the references give. Any "other" blocks the gate.

Prints, word for word:
  reference rows: {n} placed ids differ across {s} specs ({a} castLinks,
  {b} under 5 players, {c} absent, {d} identity or other tree, {e} other)
"""
import argparse
import os
import shutil
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import specsim  # noqa: E402

CAUSES = ("castLinks", "under 5", "absent", "identity", "other")


def facts_of(out):
    """From one specsim.lua output: {places: {id: place}, names: {id: name},
    cpm: set(ids), n: {id: players}, links: set(ids)}."""
    f = {"places": {}, "names": {}, "cpm": set(), "n": {}, "links": set()}
    for line in out.splitlines():
        if not line.startswith("D "):
            continue
        d = line[2:].split(" ")
        if d[0] == "place" and len(d) >= 4:
            f["places"][int(d[1])] = d[2]
            f["names"][int(d[1])] = d[3].replace("_", " ")
        elif d[0] == "refcpm":
            f["cpm"].add(int(d[1]))
        elif d[0] == "refn":
            f["n"][int(d[1])] = float(d[2])
        elif d[0] == "reflink":
            f["links"].add(int(d[2]))
            f.setdefault("kinds", {}).setdefault(int(d[2]), set()).add(d[1])
    return f


def _under5(f, sid):
    return sid in f["cpm"] and f["n"].get(sid, 0) < 5


def cause_of(sid, fp, fc):
    """The first cause in CAUSES that explains why `sid` is placed
    differently under the previous (fp) and candidate (fc) references."""
    if (sid in fp["links"]) != (sid in fc["links"]):
        return "castLinks"
    # the same id under another kind of link (Havoc 444686: a cross-name
    # "pair" the client never claims under 283dba547a4a, "triggered" under R2)
    if (fp.get("kinds") or {}).get(sid) != (fc.get("kinds") or {}).get(sid):
        return "castLinks"
    if sid in fp["cpm"] and sid in fc["cpm"] and _under5(fp, sid) != _under5(fc, sid):
        return "under 5"
    if (sid in fp["cpm"]) != (sid in fc["cpm"]):
        return "absent"
    pl = (fp["places"].get(sid) or "") + "+" + (fc["places"].get(sid) or "")
    if "identity" in pl or "otherTree" in pl:
        return "identity"
    return "other"


def compare(prev, cand):
    """prev, cand: {fixture id: (spec key, output)}. Returns {spec: {id:
    (cause, name, previous place, candidate place, fixtures)}}: every id
    whose place differs on some fixture. An id is "other" if any fixture
    gives "other"; else its first cause in CAUSES order."""
    out = {}
    for fid in sorted(set(prev) & set(cand)):
        key, op = prev[fid]
        _k, oc = cand[fid]
        fp, fc = facts_of(op), facts_of(oc)
        for sid in sorted(set(fp["places"]) | set(fc["places"])):
            a, b = fp["places"].get(sid), fc["places"].get(sid)
            if a == b:
                continue
            cz = cause_of(sid, fp, fc)
            name = fc["names"].get(sid) or fp["names"].get(sid) or str(sid)
            cur = out.setdefault(key, {}).get(sid)
            if cur is None:
                cur = out[key][sid] = [cz, name, a or "-", b or "-", 0, []]
            cur[4] += 1
            cur[5].append((fid, cz, a or "-", b or "-"))
            if True:
                if cz == "other" or (cur[0] != "other" and CAUSES.index(cz) < CAUSES.index(cur[0])):
                    cur[0] = cz
    return out


def summary_line(diff):
    n = sum(len(v) for v in diff.values())
    c = {k: 0 for k in CAUSES}
    for v in diff.values():
        for row in v.values():
            c[row[0]] += 1
    return ("reference rows: %d placed ids differ across %d specs (%d castLinks, %d under 5 players, %d absent, "
            "%d identity or other tree, %d other)" % (n, len(diff), c["castLinks"], c["under 5"], c["absent"],
                                                     c["identity"], c["other"]))


def result_path(prev12, cand12):
    return os.path.join(HERE, "records", "reference_rows-%s-%s.txt" % (prev12, cand12))


def read_result(prev12, cand12):
    """The summary line of a recorded run for this pair, or None."""
    p = result_path(prev12, cand12)
    if not os.path.exists(p):
        return None
    for line in open(p, encoding="utf-8"):
        if line.startswith("reference rows:"):
            return line.rstrip("\n")
    return None


def _run_on(addon, specdata, fdir, jobs):
    work = tempfile.mkdtemp(prefix="refrows_")
    try:
        dst = os.path.join(work, "Hindsight")
        shutil.copytree(addon, dst)
        shutil.copy(specdata, os.path.join(dst, "SpecData.lua"))
        return specsim.run(dst, fdir, jobs)
    finally:
        shutil.rmtree(work, ignore_errors=True)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("addon", help="the LAST RELEASED Hindsight (its code; its SpecData.lua is replaced)")
    ap.add_argument("--previous", required=True)
    ap.add_argument("--candidate", required=True)
    ap.add_argument("--fixtures", default=specsim.FIXTURES)
    ap.add_argument("--jobs", type=int, default=max(1, min(8, os.cpu_count() or 1)))
    a = ap.parse_args(argv)
    release = specsim.last_release()[0]
    shas = []
    runs = []
    for sd in (a.previous, a.candidate):
        sha = specsim.reference_sha(sd)
        if not sha:
            raise SystemExit("%s states no ReferenceMeta.sha256" % sd)
        res = _run_on(a.addon, sd, os.path.abspath(a.fixtures), a.jobs)
        specsim.write_baseline(res, specsim.baseline_path(sha[:12], release))
        print("wrote %s (%d fixtures)" % (os.path.basename(specsim.baseline_path(sha[:12], release)), len(res)))
        shas.append(sha[:12])
        runs.append({fx["id"]: (fx["key"], out) for fx, _r, out, _f in res})
    diff = compare(runs[0], runs[1])
    line = summary_line(diff)
    with open(result_path(*shas), "w", encoding="utf-8") as fh:
        fh.write("# reference_rows.py: Hindsight %s's code on %s (previous) and %s (candidate)\n" % (release, shas[0], shas[1]))
        fh.write(line + "\n\n")
        for key in sorted(diff):
            fh.write("%s\n" % key)
            for sid, (cz, nm, pa, pb, nf, per) in sorted(diff[key].items(), key=lambda kv: (CAUSES.index(kv[1][0]), kv[0])):
                fh.write("  %-10s %8d %-34s %s -> %s  (%d fixtures)\n" % (cz, sid, nm[:34], pa, pb, nf))
                # each fixture's own cause (ruling 15: an "other" names its fixture)
                for fid, c2, a2, b2 in per:
                    fh.write("      %-10s %s  %s -> %s\n" % (c2, fid, a2, b2))
    print(line)
    print("wrote %s" % os.path.basename(result_path(*shas)))
    return 1 if "0 other)" not in line else 0


if __name__ == "__main__":
    sys.exit(main())
