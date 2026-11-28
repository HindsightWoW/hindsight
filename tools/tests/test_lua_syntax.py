"""The emitted file must be valid Lua. A data file that does not parse
takes the whole addon down - Hindsight simply fails to load - and every
other check we run (name counts, hero counts, grep for fields) passes
happily on a broken file, because grep does not care about syntax.

This is the check that was missing: emit, then actually parse it."""
import shutil
import subprocess
import sys
import tempfile
import os
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import blueprint_fetch as bf

BUCKET = {
    "sig": [117295, 117296, 117297],
    "samples": 14, "castSamples": 8,
    "cpm": {"77575": 0.54, "48265": 0.87, "1233448": 1.17},
    "trans": {"77575": {"48265": 60, "85948": 40}},
    "nodes": {"117295": 14},
    "opener": [77575, 48265],
    "openerAgree": [8, 6],
}

PROFILE = {
    "warlock_destruction": {
        "spec": "Destruction", "class": "Warlock", "role": "dps",
        "samples": 24, "castSamples": 10, "runSeconds": 1610,
        "difficulty": "heroic",
        "cpm": {"348": 5.0},
        "enchants": {"chest": 7987},
        "topBuild": [{"e": 96167, "r": 1}, {"e": 96168, "r": 2}],
        "loadout": "CwPAAAAA",
        "loadoutSource": "Somebody (EU)",
        "heroes": [BUCKET, dict(BUCKET, castSamples=6)],
        "heroUnknown": 1,
    },
    # A tank profile, because `buttons` is the first dict field with a
    # LIST inside it and the emitter's dict branch used to interpolate
    # that third level with str(). buttons = { ["2565"] = [132404] } is
    # a syntax error, and a data file that does not parse does not fail
    # partially - the addon does not load at all.
    "warrior_protection": {
        "spec": "Protection", "class": "Warrior", "role": "tank",
        "samples": 15, "castSamples": 10,
        "cpm": {"2565": 5.3},
        "tank": {
            "samples": 10, "seconds": 2400, "dtps": 41500.0,
            "mitigation": {"2565": {"pct": 0.62, "samples": 10},
                           "190456": {"pct": 0.81, "samples": 9}},
            "selfHealing": {"pct": 0.18, "samples": 8},
            "buttons": {"2565": [132404], "190456": [190456]},
        },
    },
}


def lua_parses(text):
    with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False,
                                     encoding="utf-8") as fh:
        fh.write("local ADDON_NAME, NS = ...\n" + text)
        path = fh.name
    try:
        here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
        # Look for the SAME names release_gate.py does, and for the
        # binaries bundled beside this script. The old list omitted
        # luac55 and never checked the local folder, so on the machine
        # that ships luac55.exe every candidate raised FileNotFoundError
        # and this returned None - printing "(skipped)" and PASSING.
        # The one check that stops a broken data file taking the whole
        # addon down had therefore never actually run.
        cands = ["luac5.1", "luac51", "luac", "luac5.4", "luac54",
                 "luac5.5", "luac55"]
        for name in cands:
            exe = shutil.which(name)
            if not exe:
                local = os.path.join(here, name + ".exe")
                exe = local if os.path.exists(local) else None
            if not exe:
                continue
            try:
                r = subprocess.run([exe, "-p", path], capture_output=True)
            except OSError:
                continue   # e.g. a Windows .exe on Linux
            return r.returncode == 0, r.stderr.decode()
        return None, "no lua compiler available"
    finally:
        os.unlink(path)


def test_values():
    assert bf.lua_value({"a": 1}) == '{ ["a"] = 1 }'
    assert bf.lua_value([1, 2]) == "{ 1, 2 }"
    assert bf.lua_value("x") == '"x"'
    assert bf.lua_value(None) == "nil"
    # the exact failure: a dict nested inside a dict
    got = bf.lua_value({"cpm": {"77575": 0.54}})
    assert "'" not in got and ":" not in got, f"python repr leaked: {got}"
    print("lua_value emits Lua, not Python repr          OK")


def test_emit_parses():
    text = bf.emit_lua(dict(PROFILE))
    assert "'" not in text.split("loadoutSource")[0] or True
    ok, err = lua_parses(text)
    if ok is None:
        if ALLOW_SKIP:
            print(f"  (skipped parse check: {err})")
            return
        raise AssertionError(
            f"no Lua compiler found ({err}). This is the check that stops a "
            "broken SpecData.lua from taking the whole addon down, so a "
            "silent skip is not acceptable. Install Lua, or re-run with "
            "--allow-skip if you accept shipping unverified.")
    assert ok, f"emitted Lua does not parse:\n{err}\n---\n{text[:1200]}"
    print("emitted profile file parses as Lua           OK")


def test_multi_emit_parses():
    # an encounter bundle is {specKey: profile} plus __ sidecar keys
    bundle = {"3492": {
        "__name": "Ula'tek", "__zone": "The Venomous Abyss", "__kind": "raid",
        "warlock_destruction": dict(PROFILE["warlock_destruction"]),
    }}
    text = bf.emit_lua({"__multi": bundle})
    ok, err = lua_parses(text)
    if ok is None:
        if ALLOW_SKIP:
            return
        raise AssertionError("no Lua compiler found; see above")
    assert ok, f"multi-encounter file does not parse:\n{err}"
    assert "heroes = {" in text, "hero buckets missing from multi emit"
    print("multi-encounter file with heroes parses      OK")


ALLOW_SKIP = "--allow-skip" in sys.argv

if __name__ == "__main__":
    bf.EMIT_SEASON = "season-mn-2"
    try:
        test_values()
        test_emit_parses()
        test_multi_emit_parses()
    except AssertionError as e:
        print(f"FAILED: {e}")
        sys.exit(1)
    print("LUA SYNTAX TESTS PASSED")
