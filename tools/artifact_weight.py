#!/usr/bin/env python3
"""What is actually taking up the artifact?

"Keep the addon payload compact" has been a roadmap box since the
beginning with no way to check it. The artifact went from 6.6 MB to
8.1 MB with the last refresh and nobody could say which field grew,
which makes the box an opinion rather than a requirement.

This weighs the emitted file by field. Every player downloads this on
every update and the game parses it at load, so the cost is real - but
so is every field in it, and a number is the only way to argue about
which ones earn their place.

    py artifact_weight.py <SpecData.lua>

MEASURED ON THE TEXT, not on a parsed structure. The file IS the
payload: what costs a player bytes is the Lua source, including the
key names and the separators, not an idealised tree. A field that looks
small as data can be large as text when it is a table of six-digit
spell ids repeated seven hundred times.
"""

import io
import os
import re
import sys

# Emitted fields worth weighing separately. Everything unmatched lands
# in "other", which is reported rather than hidden - an "other" that
# dominates means this list has gone stale.
FIELDS = ("cpmDist", "cpm", "firstUse", "opener", "openerAgree",
          "trans", "topBuild", "topBuildSource", "nodes", "sig",
          "deaths", "heroes", "heroPopulation", "cohort", "castSkipped",
          "runSeconds", "samples", "castSamples", "appearances",
          "subTree", "spellRelations")


def weigh(path):
    """bytes attributable to each field, by brace matching from its key.

    Brace matched rather than regexed to the next comma: these values
    are nested tables, and a lazy match stops at the first `}` and
    reports a fraction of the real size. Under-reporting the biggest
    field is the specific way this tool would mislead.
    """
    with io.open(path, encoding="utf-8", errors="replace") as fh:
        text = fh.read()
    total = len(text)

    sizes = {f: 0 for f in FIELDS}
    counts = {f: 0 for f in FIELDS}
    covered = 0

    key_re = re.compile(r'(?:\["(\w+)"\]|\b(\w+))\s*=\s*')
    i = 0
    while True:
        m = key_re.search(text, i)
        if not m:
            break
        name = m.group(1) or m.group(2)
        if name not in sizes:
            i = m.end()
            continue
        j = m.end()
        if j < total and text[j] == "{":
            depth, k = 0, j
            while k < total:
                if text[k] == "{":
                    depth += 1
                elif text[k] == "}":
                    depth -= 1
                    if depth == 0:
                        k += 1
                        break
                k += 1
            end = k
        else:
            end = text.find(",", j)
            end = total if end < 0 else end
        sizes[name] += end - m.start()
        counts[name] += 1
        covered += end - m.start()
        # Resume AFTER the value, so nested keys are not counted twice.
        # Counting cpm inside cpmDist would put the total over 100% and
        # make the report obviously wrong, which is the good failure;
        # the bad one is double counting something small and nobody
        # noticing.
        i = end
    return total, sizes, counts, covered


def main(argv):
    if not argv or not os.path.exists(argv[0]):
        print(__doc__)
        return 2
    path = argv[0]
    total, sizes, counts, covered = weigh(path)

    print("\n%s" % path)
    print("  total %.1f MB" % (total / (1024.0 * 1024.0)))
    print()
    print("  %-16s %8s %8s %7s" % ("field", "MB", "count", "share"))
    rows = sorted(sizes.items(), key=lambda kv: -kv[1])
    for name, n in rows:
        if not n:
            continue
        print("  %-16s %8.2f %8d %6.1f%%"
              % (name, n / (1024.0 * 1024.0), counts[name],
                 100.0 * n / total))
    other = total - covered
    print("  %-16s %8.2f %8s %6.1f%%"
          % ("(structure/other)", other / (1024.0 * 1024.0), "-",
             100.0 * other / total))
    print()
    if other > total * 0.5:
        print("  MORE THAN HALF IS UNATTRIBUTED - the field list above")
        print("  has gone stale and this report is not telling you much.")
    print("  Every player downloads this on every update and the client")
    print("  parses it at load. Fields are not waste because they are")
    print("  large; they are waste when nothing reads them.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
