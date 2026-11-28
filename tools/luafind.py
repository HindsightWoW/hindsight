#!/usr/bin/env python3
"""Find a Lua that can actually run here.

`shutil.which` and `Path.exists` answer "is there a file called this",
which is not the question. A bundled `lua55.exe` exists on Linux and CI
and cannot execute: handing it to subprocess raises

    OSError: [Errno 8] Exec format error

which killed `test_reference_consumption` outright, and the gate simply
hung. Both had their own search, and the gate's had learned to probe
while the test's had not - two copies of a rule are two rules, and only
one of them knew.

So: ask each candidate its version before adopting it. A binary that
will not run is not an interpreter, whatever it is called.

    from luafind import find_lua
    lua, version = find_lua()          # prefers 5.1, the game's runtime
    lua, version = find_lua(prefer=None)   # any working Lua
"""

import os
import re
import shutil
import subprocess

# Windows builds are named half a dozen ways and the name says nothing
# reliable about the version, which is why every candidate is probed.
CANDIDATES = ("lua5.1", "lua51", "lua", "lua5.4", "lua54",
              "lua5.3", "lua53", "lua5.5", "lua55")

PROBE_TIMEOUT = 30


def _version_of(path):
    """The version a binary reports, or None if it will not run here."""
    try:
        r = subprocess.run([path, "-v"], capture_output=True, text=True,
                           timeout=PROBE_TIMEOUT)
    except (OSError, subprocess.SubprocessError):
        # Exec format error, permission denied, or a hang. All of them
        # mean "not usable", and none of them should reach the caller
        # as an exception - a missing interpreter is not a failure of
        # the thing under test.
        return None
    out = (r.stdout or "") + (r.stderr or "")
    # "Lua 5.1.5  Copyright (C) 1994-2012 Lua.org" - MAJOR.MINOR, since
    # the patch level is not what anything here decides on. A first
    # version looked for a token with exactly one dot and found none,
    # so a perfectly good 5.1 reported its version as "?".
    m = re.search(r"Lua\s+(\d+\.\d+)", out)
    if m:
        return m.group(1)
    return "?" if out.strip() else None


def find_lua(prefer="5.1", extra_dirs=()):
    """(path, version), or (None, None).

    `prefer` wins if a working interpreter of that version exists;
    otherwise the first working one is returned. WoW runs 5.1, so a
    harness verified under 5.4 is weaker evidence - the caller is told
    which it got rather than being left to assume.
    """
    dirs = [None] + [os.path.abspath(d) for d in extra_dirs]
    best = (None, None)
    for name in CANDIDATES:
        for d in dirs:
            if d is None:
                path = shutil.which(name)
            else:
                path = None
                for suffix in ("", ".exe"):
                    cand = os.path.join(d, name + suffix)
                    if os.path.exists(cand):
                        path = cand
                        break
            if not path:
                continue
            ver = _version_of(path)
            if ver is None:
                continue                  # exists, cannot run: keep looking
            if prefer and ver == prefer:
                return path, ver
            if best[0] is None:
                best = (path, ver)
    return best


if __name__ == "__main__":
    p, v = find_lua()
    print("lua: %s (%s)" % (p or "not found", v or "-"))
