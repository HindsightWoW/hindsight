#!/usr/bin/env python3
"""Recount the installed reference (ruling 005's offline sitting).

Local and read-only: no Warcraft Logs calls. Runs recount_reference.lua
on a SpecData.lua and prints the sample sizes the council's skeptic
measured on an older file - cast logs per hero-tree bucket, opener
agreement, how concentrated "after A, top players press B" is - so the
gates in rulings 005 and 006 are judged on the file players have.

    py recount_reference.py "$ad\\Hindsight\\SpecData.lua"
"""
import os
import subprocess
import sys

from luafind import find_lua

HERE = os.path.dirname(os.path.abspath(__file__))


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    if not argv:
        print(__doc__)
        return 2
    path = argv[0]
    if os.path.isdir(path):
        path = os.path.join(path, "SpecData.lua")
    if not os.path.isfile(path):
        print("no SpecData.lua at", path)
        return 2
    lua, ver = find_lua(prefer=None, extra_dirs=[HERE])
    if not lua:
        print("no Lua interpreter found (the gate uses the same search)")
        return 2
    r = subprocess.run([lua, os.path.join(HERE, "recount_reference.lua"), path],
                       capture_output=True, text=True)
    sys.stdout.write(r.stdout)
    if r.returncode != 0:
        sys.stdout.write(r.stderr)
    return r.returncode


if __name__ == "__main__":
    sys.exit(main())
