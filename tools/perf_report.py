"""What the addon costs, offline: Hindsight-tests/perf.lua over fixtures.

    py perf_report.py <addon folder> [fixture name pattern ...]

With no pattern it measures five fixtures: a healer, a DPS, a tank, a
Mythic healer and the longest pull. For each it prints perf.lua's P lines
(see the top of Hindsight-tests/perf.lua for what each one means), then a
short summary. Numbers only: nothing passes or fails, and nothing in the
addon changes. Offline; no network.
"""
import glob
import os
import shutil
import subprocess
import sys

import specsim as S

DEFAULT = [
    "C0-C-65-2026-10-18_1359-p04-65-2.fix",      # Holy Paladin, Mythic
    "A-2026-10-16_0949-p03-72-1.fix",            # Fury
    "A-2026-10-18_1359-p01-250-1.fix",           # Blood
    "A-2026-10-14_1714-p02-258-1.fix",           # Shadow
    "C3-C-1480-2026-10-24_1213-p01-1480-1.fix",  # the longest pull
]


def summary(lines):
    out, draws = [], 0
    for line in lines:
        x = line.split()
        if len(x) < 3 or x[0] != "P":
            continue
        k = x[1]
        if k == "load":
            out.append("  load: %s ms, %s KB kept" % (x[2], x[3]))
        elif k == "ev" and x[2] == "UNIT_SPELLCAST_SUCCEEDED":
            n = float(x[3])
            out.append("  casts: %d, %s ms in all, %.2f KB a cast"
                       % (n, x[4], float(x[6]) / max(n, 1)))
        elif k == "tick":
            n = float(x[3])
            out.append("  group poll: %d ticks, %s ms, %.2f KB a tick"
                       % (n, x[4], float(x[5]) / max(n, 1)))
        elif k == "after":
            out.append("  pull end: %s ms, %s KB" % (x[2], x[3]))
        elif k == "timer":
            out.append("  after the pull: %s timers, %s ms, longest %s ms"
                       % (x[2], x[3], x[4]))
        elif k == "draw" and draws < 5:
            draws += 1
            out.append("  draw %s: %s ms, %s new frames, %s new regions"
                       % (x[2], x[4], x[5], x[6]))
        elif k == "sv" and x[2] == "HindsightCharDB":
            out.append("  HindsightCharDB after the pull: %s bytes" % x[3])
    return out


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    addon = sys.argv[1]
    pats = sys.argv[2:] or DEFAULT
    cmd, work = S.lua_cmd(), S.workspace(addon)
    try:
        for pat in pats:
            for fp in sorted(glob.glob(os.path.join(S.FIXTURES, "*", pat))):
                r = subprocess.run(cmd + ["perf.lua", fp, S.FIXTURES], cwd=work,
                                   capture_output=True, text=True,
                                   encoding="utf-8", errors="replace",
                                   env=dict(os.environ, TZ="UTC"))
                lines = r.stdout.splitlines()
                print("#", os.path.basename(fp))
                for line in lines:
                    print(line)
                for line in summary(lines):
                    print(line)
                if r.stderr.strip():
                    print("  stderr:", r.stderr.strip().splitlines()[-1])
    finally:
        shutil.rmtree(work, ignore_errors=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
