#!/usr/bin/env python3
"""A single report describing exactly what is in a reference artifact.

The gate answers "may this ship?". This answers "what is this?", which
is a different question and the one that keeps coming up: why is a spec
unscored, whether a fight has cast data, whether two people are holding
the same file.

Written for the roadmap's Phase 0. Its output is the control group
record: run it once against the shipped 1.0 artifact, keep the file,
and every later model change has a documented before.

Everything here is computed from the artifact alone. Nothing needs the
generator, the network, or the client, so anyone with the file can
reproduce the report and compare.
"""
import argparse
import re
import sys
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

try:
    from stamp_checksum import digest, read_stamp
except ImportError:                                   # pragma: no cover
    digest = read_stamp = None


def encounters(text):
    """Encounter id -> (name, zone, kind), in file order."""
    out = {}
    for m in re.finditer(
            r'__byEncounter\["(\d+)"\] = \{([^}]*)\}', text):
        eid, body = m.group(1), m.group(2)
        def field(f):
            g = re.search(r'__%s = "([^"]*)"' % f, body)
            return g.group(1) if g else ""
        out[eid] = (field("name"), field("zone"), field("kind"))
    return out


def profile_blocks(text):
    """Yield (encounter_id, spec_key, body) for every profile."""
    # Encounter blocks are emitted as a meta line followed by a
    # `for k, v in pairs({ ... })` table. Walking by brace depth rather
    # than regex, for the reason test_reference_consumption exists.
    for m in re.finditer(r'__byEncounter\["(\d+)"\] = \{', text):
        eid = m.group(1)
        start = text.find("for k, v in pairs({", m.end())
        if start < 0:
            continue
        nxt = text.find('__byEncounter["', m.end())
        region = text[start:nxt if nxt > 0 else len(text)]
        for pm in re.finditer(r'\n    \["([^"]+)"\] = \{', region):
            i = region.index("{", pm.end() - 1)
            depth, j = 0, i
            while j < len(region):
                if region[j] == "{":
                    depth += 1
                elif region[j] == "}":
                    depth -= 1
                    if depth == 0:
                        break
                j += 1
            yield eid, pm.group(1), region[i + 1:j]


def own_fields(body):
    """Depth-zero text only, so nested `samples` cannot be misread."""
    depth, buf = 0, []
    for ch in body:
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
        elif depth == 0:
            buf.append(ch)
    return "".join(buf)


def num(body, field):
    m = re.search(r"\b%s = (\d+)" % field, body)
    return int(m.group(1)) if m else None


def count_entries(body, field):
    m = re.search(r"\b%s = \{" % field, body)
    if not m:
        return 0
    depth, i = 1, m.end()
    while i < len(body) and depth:
        if body[i] == "{":
            depth += 1
        elif body[i] == "}":
            depth -= 1
        i += 1
    return len(re.findall(r"\[", body[m.end():i - 1]))


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("path")
    ap.add_argument("--out", default="", help="write the report to a file")
    args = ap.parse_args()

    p = Path(args.path)
    text = p.read_text(encoding="utf-8", errors="replace")
    L = []
    def say(s=""):
        L.append(s)

    # ---- identity -------------------------------------------------
    meta = text.split("NS.ReferenceMeta = {", 1)
    meta = own_fields(meta[1].split("\n}", 1)[0]) if len(meta) > 1 else ""
    def mfield(f):
        m = re.search(r'%s = "([^"]*)"' % f, meta)
        return m.group(1) if m else "unstamped"

    say("HINDSIGHT REFERENCE ARTIFACT")
    say("=" * 64)
    say()
    say("  file          %s" % p.name)
    say("  size          %.1f MB" % (p.stat().st_size / 1024 / 1024))
    if digest:
        stamped, computed = read_stamp(text), digest(text)
        state = ("verified" if stamped == computed
                 else "UNSTAMPED" if stamped is None else "MISMATCH")
        say("  sha256        %s  (%s)" % (computed, state))
    say("  generated     %s" % mfield("generated"))
    say("  season        %s" % mfield("season"))
    say("  trait build   %s" % mfield("traitBuild"))
    say()

    # ---- population ------------------------------------------------
    encs = encounters(text)
    profs = list(profile_blocks(text))
    hero_profiles = [x for x in profs if "heroes = {" in x[2]]
    # Count the tables inside each `heroes = { ... }` by brace depth.
    # Counting '{ name = "' returned zero: fields are emitted
    # alphabetically, so `name` is never the first one. A count that
    # silently reads zero is exactly the kind of number this report
    # exists to stop people trusting.
    def bucket_count(body):
        m = re.search(r"heroes = \{", body)
        if not m:
            return 0
        depth, i, n = 1, m.end(), 0
        while i < len(body) and depth:
            c = body[i]
            if c == "{":
                if depth == 1:
                    n += 1
                depth += 1
            elif c == "}":
                depth -= 1
            i += 1
        return n
    buckets = sum(bucket_count(x[2]) for x in hero_profiles)

    say("POPULATION")
    say("-" * 64)
    say("  encounters              %d" % len(encs))
    flat = len(re.findall(r'\n    \["[A-Z][A-Za-z ]+:[A-Za-z ]+"\] = \{', text)) \
        - len(profs)
    say("  profiles                %d" % len(profs))
    if flat > 0:
        # A profile set outside __byEncounter, kept for clients that
        # select no encounter. Reported separately rather than folded
        # in, because a total that does not match the auditor's is how
        # two people end up comparing different numbers.
        say("  profiles outside an encounter  %d" % flat)
    say("  hero-segmented          %d  (%.0f%%)" % (
        len(hero_profiles),
        100.0 * len(hero_profiles) / max(1, len(profs))))
    say("  hero buckets            %d" % buckets)
    say()

    # ---- coverage --------------------------------------------------
    say("COVERAGE BY ENCOUNTER")
    say("-" * 64)
    say("  %-28s %5s %6s %6s %5s" % ("encounter", "specs", "median", "with", "hero"))
    say("  %-28s %5s %6s %6s %5s" % ("", "", "builds", "casts", "split"))
    by_enc = defaultdict(list)
    for eid, key, body in profs:
        by_enc[eid].append((key, body))
    for eid, (name, zone, kind) in encs.items():
        rows = by_enc.get(eid, [])
        samples = sorted(num(own_fields(b), "samples") or 0 for _, b in rows)
        med = samples[len(samples) // 2] if samples else 0
        withcast = sum(1 for _, b in rows
                       if (num(own_fields(b), "castSamples") or 0) > 0)
        split = sum(1 for _, b in rows if "heroes = {" in b)
        say("  %-28s %5d %6d %6d %5d" % (
            (name or eid)[:28], len(rows), med, withcast, split))
    say()

    # ---- thin and missing ------------------------------------------
    # These are the profiles that produce "not scored" in the addon.
    # Naming them here turns a user report into something you already
    # knew.
    say("PROFILES THAT CANNOT BE FULLY COMPARED")
    say("-" * 64)
    no_cast, thin, no_nodes = [], [], []
    for eid, key, body in profs:
        own = own_fields(body)
        cs = num(own, "castSamples") or 0
        sm = num(own, "samples") or 0
        if cs == 0:
            no_cast.append((encs.get(eid, (eid,))[0], key))
        if sm and sm < 5:
            thin.append((encs.get(eid, (eid,))[0], key, sm))
        if count_entries(body, "nodes") == 0:
            no_nodes.append((encs.get(eid, (eid,))[0], key))
    say("  no cast data            %d profiles" % len(no_cast))
    for e, k in no_cast[:8]:
        say("      %-28s %s" % (e[:28], k))
    if len(no_cast) > 8:
        say("      ... and %d more" % (len(no_cast) - 8))
    say("  thin build sample (<5)  %d profiles" % len(thin))
    for e, k, n in thin[:8]:
        say("      %-28s %-24s %d" % (e[:28], k, n))
    if len(thin) > 8:
        say("      ... and %d more" % (len(thin) - 8))
    say("  no talent histogram     %d profiles" % len(no_nodes))
    for e, k in no_nodes[:8]:
        say("      %-28s %s" % (e[:28], k))

    # Unreadable logs are a different problem from a small field, and
    # they used to look identical in the artifact. A profile that
    # attempted five cast logs and got two is not the same as one where
    # only two players cleared the fight.
    skipped = []
    for eid, key, body in profs:
        n = num(own_fields(body), "castSkipped") or 0
        if n:
            skipped.append((encs.get(eid, (eid,))[0], key, n))
    say("  cast logs unreadable    %d profiles" % len(skipped))
    for e, k, n in skipped[:8]:
        say("      %-28s %-24s %d skipped" % (e[:28], k, n))
    if len(skipped) > 8:
        say("      ... and %d more" % (len(skipped) - 8))
    say()

    say("NOTES")
    say("-" * 64)
    say("  A profile with no cast data compares build only.")
    say("  A thin build sample is reported as low confidence, not hidden.")
    say("  Unreadable cast logs are private or anonymised reports. The")
    say("  generator walks further down the ranking to backfill them.")
    say("  Hero segmentation is absent where the sampled field ran one")
    say("  hero tree; the addon identifies that case from cast rates.")
    say()

    report = "\n".join(L)
    print(report)
    if args.out:
        Path(args.out).write_text(report + "\n", encoding="utf-8")
        print("written to %s" % args.out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
