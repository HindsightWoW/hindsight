"""The gate and the package, with the data split by class (release 1, task 9c).

Offline, on a small made-up addon folder and repo:

  - package_check builds the zip .pkgmeta describes: the shared file and
    all 13 class files in it, the full data files left out, one top folder
  - it fails when .pkgmeta does not leave the full file out, or a class
    file is missing
  - the gate's check_split blocks when the toc loads the full file, when it
    misses a split file, and when the split does not add up; passes, with
    every class's load test, when it does
  - the gate does not call the full file "packaged but not loaded"
"""
import contextlib
import io
import os
import shutil
import sys
import tempfile
import zipfile

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import package_check as pc  # noqa: E402
import release_gate as G  # noqa: E402
import split_specdata as ss  # noqa: E402
from luafind import find_lua  # noqa: E402

failed = 0


def check(label, cond, got=""):
    global failed
    if not cond:
        failed += 1
    print("  %-4s %s%s" % ("ok" if cond else "FAIL", label, "" if cond else "  (got %s)" % (str(got)[:300],)))


def run_check(fn, *a):
    G.BLOCKERS.clear(); G.ADVISORIES.clear(); G.NOTES.clear()
    with contextlib.redirect_stdout(io.StringIO()):
        fn(*a)
    return [b[0] for b in G.BLOCKERS], [x[0] for x in G.ADVISORIES], [n[0] for n in G.NOTES]


FULL = '''local ADDON_NAME, NS = ...
NS.ReferenceMeta = { sha256 = "ab", generated = "2026-11-27", season = "s", encounters = 1 }
NS.Reference = { __byEncounter = {} }
NS.Reference.__contextual = {}
NS.Reference.__byEncounter["3492"] = { __name = "Ula'tek", __kind = "raid" }
for k, v in pairs({ ["Monk:Windwalker"] = { samples = 25 }, ["Mage:Fire"] = { samples = 20 } }) do
    NS.Reference.__byEncounter["3492"][k] = v end
'''
PKGMETA = '''package-as: Hindsight

move-folders:
    Hindsight/addon/Hindsight: Hindsight

ignore:
    - tools
    - docs
    - addon/Hindsight/SpecData.lua
    - addon/Hindsight/SpecData_Heroic.lua
'''


def toc(lines):
    return "\r\n".join(["## Interface: 120105", "## Title: Hindsight", ""] + lines + ["Core.lua", ""])


def make_repo(root, pkgmeta=PKGMETA, toc_lines=None):
    addon = os.path.join(root, "addon", "Hindsight")
    os.makedirs(addon)
    os.makedirs(os.path.join(root, "tools"))
    with open(os.path.join(root, "tools", "x.py"), "w") as fh:
        fh.write("# tools never ship\n")
    with open(os.path.join(root, ".pkgmeta"), "w") as fh:
        fh.write(pkgmeta)
    with open(os.path.join(addon, "SpecData.lua"), "w", newline="\n") as fh:
        fh.write(FULL)
    with open(os.path.join(addon, "Core.lua"), "w") as fh:
        fh.write("local _, NS = ...\n")
    # the art ships too (task 10): package_check now requires Media/
    os.makedirs(os.path.join(addon, "Media"))
    with open(os.path.join(addon, "Media", "logo-64.png"), "wb") as fh:
        fh.write(b"\x89PNG")
    with open(os.path.join(addon, "Hindsight.toc"), "w", newline="") as fh:
        fh.write(toc(list(ss.SPLIT_FILES) if toc_lines is None else toc_lines))
    return addon


if not find_lua(prefer="5.1", extra_dirs=[HERE])[0]:
    print("  (no Lua found: skipped)")
    print("PACKAGE SPLIT TESTS SKIPPED")
    sys.exit(0)

print("1. the zip .pkgmeta describes")
with tempfile.TemporaryDirectory() as root:
    addon = make_repo(root)
    code, lines = ss.split(addon)
    check("split runs", code == 0, lines)
    problems, notes, size, data = pc.check(root)
    check("passes", problems == [], problems)
    names = zipfile.ZipFile(io.BytesIO(data)).namelist()
    check("one top folder, Hindsight/", {n.split("/")[0] for n in names} == {"Hindsight"}, names)
    check("the shared file and all 13 class files", all("Hindsight/" + f in names for f in ss.SPLIT_FILES))
    check("not the full file", "Hindsight/SpecData.lua" not in names)
    check("no tools", not any("x.py" in n for n in names))
    check("Media ships (task 10)", "Hindsight/Media/logo-64.png" in names, names)
    check("its size is said", any(n.startswith("zip ") and "MB" in n for n in notes) and size > 0, notes)

    print("2. the gate on the split")
    b, a, n = run_check(G.check_split, addon)
    check("a good split passes", b == [], b)
    check("... with every class's load test",
          any("every class passes the load test" in x and "MONK 1" in x and "MAGE 1" in x and "EVOKER 0" in x for x in n), n)
    check("... and the zip holds every class file", any("all 13 class files" in x for x in n), n)
    b, a, n = run_check(G.check_package, addon)
    check("the full file is not \"packaged but not loaded\"", not any("SpecData.lua" in x for x in a), a)

    with open(os.path.join(addon, "SpecData_MONK.lua"), encoding="utf-8") as fh:
        monk = fh.read()
    with open(os.path.join(addon, "SpecData_MONK.lua"), "w", encoding="utf-8", newline="\n") as fh:
        fh.write(monk.replace('["samples"]=25', '["samples"]=26'))
    b, _, _ = run_check(G.check_split, addon)
    check("a split that does not add up blocks", any("do not match the full file" in x for x in b), b)
    with open(os.path.join(addon, "SpecData_MONK.lua"), "w", encoding="utf-8", newline="\n") as fh:
        fh.write(monk)

    with open(os.path.join(addon, "Hindsight.toc"), "w", newline="") as fh:
        fh.write(toc(["SpecData.lua"] + list(ss.SPLIT_FILES)))
    b, _, _ = run_check(G.check_split, addon)
    check("a toc that loads the full file blocks", any("loads the full data file SpecData.lua" in x for x in b), b)
    problems, _, _, _ = pc.check(root)
    check("... and the package check fails", any("toc loads the full data file" in p for p in problems), problems)
    with open(os.path.join(addon, "Hindsight.toc"), "w", newline="") as fh:
        fh.write(toc(list(ss.SPLIT_FILES[:-1])))
    b, _, _ = run_check(G.check_split, addon)
    check("a toc missing a class file blocks", any("does not load every split data file" in x for x in b), b)

print("3. a .pkgmeta that ships the full file, a missing class file")
with tempfile.TemporaryDirectory() as root:
    addon = make_repo(root, pkgmeta=PKGMETA.replace("    - addon/Hindsight/SpecData.lua\n", ""))
    ss.split(addon)
    problems, _, _, _ = pc.check(root)
    check("the full file in the zip fails", any("holds the full data file SpecData.lua" in p for p in problems), problems)
with tempfile.TemporaryDirectory() as root:
    addon = make_repo(root)
    ss.split(addon)
    os.remove(os.path.join(addon, "SpecData_WARRIOR.lua"))
    problems, _, _, _ = pc.check(root)
    check("a missing class file fails", any("does not hold SpecData_WARRIOR.lua" in p for p in problems), problems)

with tempfile.TemporaryDirectory() as root:
    addon = make_repo(root)
    ss.split(addon)
    shutil.rmtree(os.path.join(addon, "Media"))
    problems, _, _, _ = pc.check(root)
    check("no Media folder fails (task 10)", any("no Media folder" in p for p in problems), problems)
with tempfile.TemporaryDirectory() as root:
    addon = make_repo(root, pkgmeta=PKGMETA + "    - addon/Hindsight/Media\n")
    ss.split(addon)
    problems, _, _, _ = pc.check(root)
    check("a .pkgmeta that leaves Media out fails", any("leaves out Media files: logo-64.png" in p for p in problems),
          problems)

print("4. the shipped repo")
repo = os.path.dirname(HERE)
if os.path.exists(os.path.join(repo, ".pkgmeta")) and os.path.exists(os.path.join(repo, "addon", "Hindsight", ss.SHARED)):
    problems, notes, _, _ = pc.check(repo)
    check("this repo's zip holds every class file and not the full file", problems == [], problems)
    check("... and Media, every file", any(n.startswith("the zip holds Media/") for n in notes), notes)
else:
    print("  (not run from the repo: skipped)")

print("PACKAGE SPLIT TESTS " + ("PASSED" if failed == 0 else "%d FAILED" % failed))
sys.exit(1 if failed else 0)
