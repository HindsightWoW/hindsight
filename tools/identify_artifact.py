#!/usr/bin/env python3
"""Which artifact is this, and what can it actually drive?

qa_report.py answers "what is in an artifact". It does not answer the
question that shipped 1.8.0 with 1.0 data: whether the file carries the
FIELDS the installed addon version needs. An artifact with no cpmDist is
not damaged - every check passes, the hero contract holds, the checksum
verifies - it simply cannot run any analysis added since 1.4.0, and the
addon falls back silently because falling back is what it is supposed to
do when a distribution is absent.

So this reads capability rather than health, over as many candidate
files as you point it at, and prints one block each so the right one is
obvious by inspection.

    py identify_artifact.py SpecData.lua
    py identify_artifact.py . ~/AddOns/Hindsight     # walks for SpecData*.lua
    py identify_artifact.py --require 1.8.0 <path>   # exits 1 if it cannot drive it

Deliberately standalone: no blueprint_fetch import, no qa_report import.
The point of a third reader is that it shares no code with the thing it
is checking. This file already carries the scar of a consumption test
that searched for Core.lua and found a stale snapshot.
"""

import os
import re
import sys

# What each field unlocks, and the version that started needing it.
# Ordered lowest to highest; the artifact drives up to the last one it
# satisfies.
CAPABILITIES = [
    ("1.4.x", None, "cast rates against a median, absolute thresholds"),
    ("1.7.1", "cpmDist", "distributions, band rule, robust z, VARIABLE, "
                         "field-range wording, Why? hover"),
    ("1.8.0", "contextual", "fight-determined abilities excluded from "
                            "rate findings"),
    # 1.9.0 counts every spell id as its own action and keeps one press
    # from counting twice with the co-fire links the generator measures.
    # Old data has none: a 1.9.0 package on it counts echoes as presses.
    ("1.9.0", "castLinks", "distinct ids: co-fire links keep one press "
                           "from counting twice"),
]

META_SCALAR = re.compile(r'^    (\w+) = ("(?:[^"\\]|\\.)*"|[-\d.]+),?\s*$')
PROFILE = re.compile(r'^\s*\["([^"]+:[^"]+)"\] = \{')
CONTEXTUAL = re.compile(r'^NS\.Reference\.__contextual\s*=\s*(.*)$')


def read_artifact(path):
    """Pull identity and capability out of one emitted SpecData.lua.

    Meta scalars are taken ONLY from lines indented exactly four spaces
    inside the ReferenceMeta block. A first-match search over the whole
    file is how this project has repeatedly read a nested `samples` and
    concluded something impossible about the denominator; the same trap
    applies to `encounters`, which appears in cached bundle keys too.
    """
    info = {
        "path": path,
        "size": os.path.getsize(path),
        "meta": {},
        "profiles": 0,
        "profiles_with_dist": 0,
        "contextual": None,     # None absent, "set" correct, "list" broken
        "contextual_specs": 0,
        "castSkipped": False,
        "cohort": False,
        "castLinks": 0,          # profiles carrying co-fire links (1.9.0)
    }

    in_meta = False
    current = None
    seen_dist_in_current = False

    with open(path, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            if line.startswith("NS.ReferenceMeta = {"):
                in_meta = True
                continue
            if in_meta:
                if line.startswith("}"):
                    in_meta = False
                    continue
                m = META_SCALAR.match(line.rstrip("\n"))
                if m and m.group(1) not in info["meta"]:
                    info["meta"][m.group(1)] = m.group(2).strip('"')
                continue

            m = CONTEXTUAL.match(line)
            if m:
                body = m.group(1)
                # A SET keyed by spell id, not an array. The generator's
                # own comment says an array would make every addon lookup
                # miss silently, so reporting "present" without checking
                # the shape would recreate exactly the bug the field was
                # written to avoid.
                if "] = true" in body:
                    info["contextual"] = "set"
                else:
                    info["contextual"] = "list"
                info["contextual_specs"] = len(
                    re.findall(r'\["[^"]+:[^"]+"\] = \{', body))
                continue

            m = PROFILE.match(line)
            if m:
                if current is not None and seen_dist_in_current:
                    info["profiles_with_dist"] += 1
                current = m.group(1)
                seen_dist_in_current = False
                info["profiles"] += 1

            if "cpmDist" in line:
                seen_dist_in_current = True
            if "castSkipped" in line:
                info["castSkipped"] = True
            # Either form: the emitter writes a profile's own fields as bare
            # names (castLinks = {...}) and nested keys bracketed. Matching
            # only ["castLinks"] counted the a5aec690600a artifact's seven
            # as zero and blocked a good build (test_capability_190).
            if "castLinks" in line:
                info["castLinks"] += 1
            if "cohort" in line:
                info["cohort"] = True

    if current is not None and seen_dist_in_current:
        info["profiles_with_dist"] += 1
    return info


def version_tuple(v):
    """Padded to three parts.

    "1.4.x" parsed to (1, 4) sorts BELOW (1, 4, 0), so a 1.4 package
    blocked on the artifact that was correct for it. Compare like with
    like.
    """
    parts = [int(p) for p in re.findall(r"\d+", v)]
    return tuple((parts + [0, 0, 0])[:3])


def satisfies(info, field):
    """Does the artifact carry the field this capability needs?"""
    if field is None:
        return True
    if field == "cpmDist":
        return info["profiles_with_dist"] > 0
    if field == "castLinks":
        return info.get("castLinks", 0) > 0
    if field == "contextual":
        # A keyed set. An array is not a weaker version of present, it
        # is a silent miss on every lookup, so it counts as absent.
        return info["contextual"] == "set"
    return False


def unsatisfied(info, upto):
    """Capabilities required at or below `upto` that this file cannot do."""
    want = version_tuple(upto)
    return [(v, what) for v, field, what in CAPABILITIES
            if version_tuple(v) <= want and not satisfies(info, field)]


def drives(info):
    """Highest addon version this artifact can fully drive."""
    best = CAPABILITIES[0][0]
    for version, field, _ in CAPABILITIES[1:]:
        if satisfies(info, field):
            best = version
        else:
            break
    return best


def report(info):
    m = info["meta"]
    sha = m.get("sha256", "")
    print(info["path"])
    print("  sha256       %s   generated %s   season %s"
          % (sha[:12] or "(none)", m.get("generated", "?"),
             m.get("season", "?")))
    # MiB, because release_gate.py and qa_report.py both report MiB and
    # a 6.59 MiB artifact printed as "6.9 MB" here does not match the
    # 6.6 MB written in the handoff. A size that disagrees with every
    # other tool is how you talk yourself out of the right file.
    print("  size         %.1f MB   encounters %s   profiles %d"
          % (info["size"] / (1024.0 * 1024.0), m.get("encounters", "?"),
             info["profiles"]))

    n, total = info["profiles_with_dist"], info["profiles"]
    if n == 0:
        print("  cpmDist      absent            -> distributions DORMANT")
    else:
        print("  cpmDist      %d of %d profiles   (%.0f%%)"
              % (n, total, 100.0 * n / max(total, 1)))

    if info["contextual"] is None:
        print("  __contextual absent            -> fight-determined marks "
              "DORMANT")
    elif info["contextual"] == "list":
        print("  __contextual PRESENT BUT AN ARRAY -> every addon lookup "
              "misses; the marks do nothing")
    else:
        print("  __contextual keyed set, %d specs" % info["contextual_specs"])

    print("  castSkipped  %s          cohort %s"
          % ("present" if info["castSkipped"] else "absent",
             "present" if info["cohort"] else "absent"))

    best = drives(info)
    print("  DRIVES       Hindsight %s" % best)
    for version, field, what in CAPABILITIES:
        if version_tuple(version) > version_tuple(best):
            print("               missing at %s: %s" % (version, what))
    print()
    return best


def collect(paths):
    out = []
    for p in paths:
        if os.path.isdir(p):
            for root, _, files in os.walk(p):
                for f in files:
                    if f.startswith("SpecData") and f.endswith(".lua"):
                        out.append(os.path.join(root, f))
        elif os.path.exists(p):
            out.append(p)
        else:
            print("  no such path: %s" % p, file=sys.stderr)
    return out


def main(argv):
    require = None
    paths = []
    i = 0
    while i < len(argv):
        if argv[i] == "--require":
            require = argv[i + 1]
            i += 2
        else:
            paths.append(argv[i])
            i += 1
    if not paths:
        print(__doc__)
        return 2

    files = collect(paths)
    if not files:
        print("No SpecData*.lua found.", file=sys.stderr)
        return 2

    print()
    results = []
    for f in sorted(files):
        info = read_artifact(f)
        results.append((f, report(info)))

    if require:
        want = version_tuple(require)
        bad = [f for f, best in results if version_tuple(best) < want]
        if bad:
            print("FAIL: %d of %d cannot drive Hindsight %s"
                  % (len(bad), len(results), require))
            for f in bad:
                print("   %s" % f)
            return 1
        print("OK: all %d can drive Hindsight %s" % (len(results), require))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
