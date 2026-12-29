"""Hindsight release gate.

One command, one binary answer, run against the artifact you are about
to ship - not a workspace copy, not the source tree you were editing.

Every bad release this project has had came from the same gap: the
thing that got verified was not the thing that got uploaded. So this
takes a path, and if that path is a .zip it unpacks it and audits what
is actually inside.

    py release_gate.py Hindsight-0.8.2.zip
    py release_gate.py "C:\\...\\Interface\\AddOns\\Hindsight"

Two severities, deliberately:

  BLOCKER   the addon breaks, misleads, or exposes someone.
            Never ship past one.
  ADVISORY  a known, contained data-quality issue that degrades
            honestly. Ship if you have decided to.

A gate you routinely override stops being a gate, so the two are kept
apart and only BLOCKERs set the exit code.
"""
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

BLOCKERS, ADVISORIES, NOTES = [], [], []

# Restores the 5.1 globals and semantics the addon legitimately relies
# on, injected with -e so it reaches harnesses that build their own
# environment. Lives here, in the gate, and never in the addon: the
# addon is correct for its target and shipping a shim would paper over
# a real incompatibility. Providing 5.1 semantics to test a 5.1 target
# is just supplying the right runtime.
#
# Getting Lua 5.1 on Windows means navigating luabinaries, and the
# practical result was that the harnesses went unrun. A suite too
# awkward to run is a suite that does not exist.
LUA51_SHIM = (
    "unpack = unpack or table.unpack "
    "loadstring = loadstring or load "
    "math.pow = math.pow or function(a,b) return a^b end "
    "table.getn = table.getn or function(t) return #t end "
    "string.gfind = string.gfind or string.gmatch "
    # 5.1 truncates a float passed to %d; 5.4 raises. Read the format
    # string so only integer conversions are floored - blanket rounding
    # corrupts %s and %.1f, which several panels format money and rates
    # with.
    "local _f = string.format "
    "string.format = function(s, ...) "
    "  local n = select('#', ...) local a = { ... } "
    "  if type(s) == 'string' and n > 0 then local i = 0 "
    "    for spec in s:gmatch('%%[-+ #0-9.]*([%a%%])') do "
    "      if spec ~= '%' then i = i + 1 if i > n then break end "
    "        local v = a[i] "
    "        if type(v) == 'number' and spec:match('[diuxXoc]') then "
    "          v = v >= 0 and math.floor(v) or math.ceil(v) "
    "          a[i] = math.tointeger and math.tointeger(v) or v end end end end "
    "  return _f(s, table.unpack(a, 1, n)) end "
)




# ---- one definition of "how long is too long" ------------------------
#
# Not one subprocess call in this file had a timeout. A reviewer running
# the gate on a machine without a usable Lua watched it hang inside the
# test phase and had to kill it, which leaves no verdict at all - the
# one outcome a release gate must never produce. A hung gate is worse
# than a failing one: a failure tells you something, a hang tells you
# to try again.
#
# Generous, because these are real workloads: the consumption test reads
# an 8 MB artifact three times. The numbers are a backstop against
# hanging, not a performance budget.
TIMEOUT_TEST = 180       # one generator test
# (owner, Dec 29) a test that rebuilds the data from both caches by design,
# a few minutes each (about 6 min on the owner's PC); every other test keeps 180 s
TIMEOUT_TEST_LONG = {"test_reemit.py": 600}
TIMEOUT_HARNESS = 60     # one Lua harness
TIMEOUT_TOOL = 300       # a validator over the whole artifact
TIMEOUT_QUICK = 60       # version probes, syntax checks, lint


def run(cmd, timeout, **kw):
    """subprocess.run that cannot hang, and says so when it would have.

    Returns (result, timed_out). A timeout is NOT folded into a failure:
    a test that fails has told you something, and a test that never
    finished has not. Callers report them differently.
    """
    kw.setdefault("capture_output", True)
    kw.setdefault("text", True)
    try:
        return subprocess.run(cmd, timeout=timeout, **kw), False
    except subprocess.TimeoutExpired:
        return None, True
    except OSError:
        # A binary that cannot execute here - a Windows .exe on Linux,
        # typically. Not a failure of the thing under test.
        return None, False


_CAPTURED = {}


# WHICH KIND OF CHECK SAID IT.
#
# "We could not run the test" and "the test passed" are different
# statements and must not look alike. The gate already appended "(with
# checks skipped)" to RELEASE READY, but that is one parenthetical at
# the bottom of a green wall - and this month a green wall is exactly
# how an artifact advisory got read past, twice.
#
# Three domains, because they fail for unrelated reasons and a reader
# needs to know which one is uncertain:
#   DATA     the reference artifact - population, capability, contract
#   STATIC   the package - syntax, globals, media, lint
#   RUNTIME  the harnesses and generator tests, which need interpreters
#            that may not exist on the build machine
_DOMAIN = "STATIC"


def domain(name):
    global _DOMAIN
    _DOMAIN = name


def blocker(what, detail=""):
    BLOCKERS.append((what, detail, _DOMAIN))


def advisory(what, detail=""):
    ADVISORIES.append((what, detail, _DOMAIN))


def note(what):
    NOTES.append((what, _DOMAIN))


ARTIFACT = ""


def find_addon(path):
    """Return a directory containing Hindsight.toc, unpacking a zip if
    needed. The point of this tool is to audit the shipped artifact, so
    it must accept the artifact's real form."""
    tmp = None
    if path.lower().endswith(".zip"):
        tmp = tempfile.mkdtemp(prefix="hindsight_gate_")
        with zipfile.ZipFile(path) as z:
            z.extractall(tmp)
        path = tmp
    for root, _dirs, files in os.walk(path):
        if "Hindsight.toc" in files:
            return root, tmp
    return None, tmp


def read(p):
    with open(p, encoding="utf-8", errors="replace") as fh:
        return fh.read()


# ------------------------------------------------------------------
# Phase 1 - the package is what it claims to be
# ------------------------------------------------------------------
def check_toc_files(d):
    """Every file the TOC loads must exist, checked before anything reads one.

    A live install lost seven files (Theme.lua, Core.lua, UI.lua, ...) and
    the gate died in check_media with FileNotFoundError: a stack trace
    where the operator needed a sentence. Returns the missing names.
    """
    toc_path = os.path.join(d, "Hindsight.toc")
    if not os.path.exists(toc_path):
        blocker("Hindsight.toc is missing",
                "this is not an addon folder, or the install is incomplete")
        return ["Hindsight.toc"]
    toc = read(toc_path) or ""
    files = [ln.strip() for ln in toc.splitlines()
             if ln.strip() and not ln.lstrip().startswith("#")]
    missing = [f for f in files if not os.path.exists(os.path.join(d, f))]
    if missing:
        blocker("files the TOC loads are missing",
                ", ".join(missing) + " - the addon will not load until the"
                " whole folder is restored")
    else:
        note(f"all {len(files)} files the TOC loads are present")
    return missing


def check_package(d):
    toc = read(os.path.join(d, "Hindsight.toc"))

    m = re.search(r"^##\s*Version:\s*(.+)$", toc, re.M)
    version = m.group(1).strip() if m else None
    if not version:
        blocker("TOC has no Version")
    else:
        note(f"version {version}")
        fname = os.path.basename(ARTIFACT)
        # UNDERSCORES TOO. Every zip this project has ever produced is
        # named Hindsight-1_8_0.zip, and this looked for dots - so the
        # regex never matched, the comparison never ran, and a guard
        # against shipping a package whose filename disagrees with its
        # TOC has been dead since it was written. Found by the gate's
        # own self-tests on their first run.
        fver = re.search(r"(\d+)[._](\d+)[._](\d+)", fname)
        fver = ".".join(fver.groups()) if fver else None
        if fver and fver != version:
            blocker("filename and TOC version disagree",
                    f"file says {fver}, TOC says {version}"
                    " - the package is not the build you think it is")

    m = re.search(r"^##\s*Interface:\s*(\d+)$", toc, re.M)
    if not m:
        blocker("TOC has no Interface number")
    else:
        note(f"interface {m.group(1)}")

    for field in ("Title", "SavedVariables", "SavedVariablesPerCharacter",
                  "X-License"):
        if not re.search(rf"^##\s*{field}:", toc, re.M):
            blocker(f"TOC is missing {field}")

    if not os.path.exists(os.path.join(d, "LICENSE")):
        blocker("LICENSE is not in the package",
                "the addon ships GPL-3.0 and must carry the text")

    _CAPTURED["version"] = version

    # every file the TOC loads must exist, and every lua file present
    # should be loaded - a file that is packaged but never loaded is
    # either dead weight or a load-order bug waiting to happen
    listed = [ln.strip() for ln in toc.splitlines()
              if ln.strip().lower().endswith((".lua", ".xml"))]
    for f in listed:
        if not os.path.exists(os.path.join(d, f)):
            blocker(f"TOC loads {f} but it is not in the package")
    on_disk = {f for f in os.listdir(d) if f.endswith(".lua")}
    import split_specdata
    for f in sorted(on_disk - set(listed)):
        if f in split_specdata.FULL_FILES:
            # the full data files (task 9c): kept for the tools, never
            # loaded, left out of the zip by .pkgmeta (check_split)
            continue
        advisory(f"{f} is packaged but not loaded by the TOC")

    for junk in (".git", ".vscode", "__pycache__", ".DS_Store"):
        if os.path.exists(os.path.join(d, junk)):
            blocker(f"development artifact packaged: {junk}")
    for f in os.listdir(d):
        if f.endswith((".py", ".bak", ".orig", ".rej", ".zip")):
            blocker(f"non-addon file packaged: {f}")

    return version


# ------------------------------------------------------------------
# Phase 2 - the Lua actually compiles
# ------------------------------------------------------------------
def check_lua(d):
    here2 = os.path.dirname(os.path.abspath(__file__))
    exe = None
    for cand in ("luac5.1", "luac51", "luac", "luac5.4", "luac54",
                 "luac5.5", "luac55"):
        cand_exe = shutil.which(cand)
        if not cand_exe:
            local = os.path.join(here2, cand + ".exe")
            if os.path.exists(local):
                # Confirm it actually runs here before adopting it; a
                # Windows .exe on Linux exists but cannot execute.
                try:
                    run([local, "-v"], TIMEOUT_QUICK)
                    cand_exe = local
                except OSError:
                    cand_exe = None
        if cand_exe:
            exe = cand_exe
            break
    if exe and "5.1" not in os.path.basename(exe):
        note("syntax checked with " + os.path.basename(exe)
             + " - later versions accept syntax 5.1 rejects,"
               " so this is weaker than it looks")
    if not exe:
        advisory("Lua syntax NOT checked - no luac on this machine",
                 "install Lua 5.1 (winget install DEVCOM.Lua) or this gate "
                 "cannot tell a broken file from a working one")
        return
    bad = 0
    for f in sorted(os.listdir(d)):
        if f.endswith(".lua"):
            r, _to = run([exe, "-p", os.path.join(d, f)],
                         TIMEOUT_QUICK,
                               capture_output=True)
            if r.returncode != 0:
                bad += 1
                blocker(f"{f} does not compile",
                        r.stderr.decode().strip()[:160])
    if not bad:
        note(f"all Lua compiles ({exe})")


# ------------------------------------------------------------------
# Phase 3 - the data, via the existing validators
# ------------------------------------------------------------------
def run_validator(script, target, label, extra=None):
    here = os.path.dirname(os.path.abspath(__file__))
    path = os.path.join(here, script)
    if not os.path.exists(path):
        # note() is the OK channel, so a missing validator rendered
        # identically to a passing one. Skipped is not passed.
        advisory(f"{script} not found next to this gate - {label} not run",
                 "put it beside release_gate.py, or this check is absent "
                 "rather than green")
        return None
    r, _to = run([sys.executable, path, target] + list(extra or []),
                 TIMEOUT_TOOL,
                       capture_output=True, text=True)
    return r


def check_tooling_package(here):
    """A tooling package must not carry a reference artifact.

    BlueprintTool-updated.zip shipped a SpecData.lua for weeks. Anyone
    extracting the tools over their working folder silently replaced the
    artifact they had just spent four hours generating with a stale one,
    and nothing said so: the file has the right name, the right shape,
    and a valid checksum. It is simply the wrong data.

    Tools and data travel separately or this happens again.
    """
    stray = [f for f in os.listdir(here)
             if f.lower().startswith("specdata") and f.lower().endswith(".lua")]
    if stray:
        advisory("tooling folder contains a reference artifact",
                 ", ".join(sorted(stray))
                 + " - do not ship these with the tools; extracting them "
                   "overwrites the operator's own build")


def x0_results_path():
    """The x0 results kept across nights (x0_gaps.py), beside this script."""
    import x0_gaps
    return x0_gaps.RESULTS


def check_gapcheck(d, results_path=None):
    # GAPCHECK (ruling 007, F2): which specs show top players' casting-gap
    # range. Generated by x0_gaps.py --write-gapcheck from the author's own
    # pulls checked against their combat logs; a hand edit would show a
    # range nobody checked, so a missing, unstamped or changed file stops
    # the release.
    gc = os.path.join(d, "GapCheck.lua")
    if not os.path.exists(gc):
        blocker("GapCheck.lua is not in the package",
                "run x0_gaps.py --write-gapcheck <addon folder>")
        return
    r = run_validator("stamp_checksum.py", gc, "GapCheck checksum", extra=["--verify"])
    if r is not None:
        if "OK" in r.stdout:
            note("GapCheck.lua verifies (generated, not edited)")
        else:
            blocker("GapCheck.lua does not match its stamp",
                    "it was edited by hand or not generated; run "
                    "x0_gaps.py --write-gapcheck <addon folder>")
    # 1.10.3, RULING SECTION 6. The stamp says the file was generated, not
    # WHEN: a GapCheck generated before a disagreeing pull was added still
    # verifies. On 2026-11-15 the results held four Preservation pulls
    # where Hindsight read 4.9 to 14.8 s under the log, and the package
    # still listed the spec 5 of 5. A figure wrong in one direction is a
    # wrong number, so the list is checked against the results as they
    # are now. Read-only: the results file is never written here.
    import x0_gaps
    listed = x0_gaps.read_gapcheck_specs(gc) or {}
    path = results_path or x0_results_path()
    if not listed:
        note("GapCheck.lua lists no spec: no casting-gap range is shown, nothing to check against the x0 results")
        return
    names = ", ".join(sorted(listed))
    if not os.path.exists(path):
        blocker("GapCheck.lua lists %s and there are no x0 results to check it against" % names,
                "%s is not there; run x0_gaps.py on the nights' logs, then "
                "x0_gaps.py --write-gapcheck <addon folder>" % path)
        return
    try:
        results = x0_gaps.load_results(path)
    except x0_gaps.ResultsUnreadable as e:
        blocker("GapCheck.lua lists %s and the x0 results cannot be read" % names, str(e)[:300])
        return
    bad = x0_gaps.disagreeing(results)
    hit = [s_ for s_ in sorted(listed) if s_ in bad]
    for s_ in hit:
        rows, n = bad[s_]
        worst = max(rows, key=lambda r_: abs((r_.get("log") or 0) - (r_.get("recorded") or 0)))
        blocker("GapCheck.lua lists %s, and %d of %d of its pulls in the x0 results disagree with the "
                "combat log" % (s_, len(rows), n),
                "e.g. Hindsight %.1f s, log %.1f s (pull started %s). The spec comes off the list until "
                "the cause is known (ruling 007): x0_gaps.py --write-gapcheck <addon folder>"
                % (worst.get("recorded") or 0, worst.get("log") or 0, worst.get("startedAt")))
    if not hit:
        counted = x0_gaps.counted_pulls(results)
        note("GapCheck.lua against the x0 results: %s" % "; ".join(
            "%s %d of %d pulls agree" % (s_, sum(1 for r_ in counted.get(s_, []) if r_.get("agrees")),
                                         len(counted.get(s_, []))) for s_ in sorted(listed)))


def check_gapref_version(d):
    # RULING 6.3, severity confirmed by the judge (4.1): the client shows
    # the Preservation casting-gap range only when ReferenceMeta.gapRefVersion
    # equals the addon's NS.GAP_REF_VERSION; a --fresh rebuild writes it when
    # every cast log was judged by the current rule (gaps.GAP_REF_VERSION).
    # Reference lower or missing: the range stays withheld, which is safe,
    # so it advises. Higher: built by newer tools than this package: blocks.
    # The addon's NS.GAP_REF_VERSION (Rotation.lua) must equal the tools'
    # (J6): otherwise a range from another gap rule shows with no warning.
    here = os.path.dirname(os.path.abspath(__file__))
    if here not in sys.path:
        sys.path.insert(0, here)
    try:
        import gaps
        want = gaps.GAP_REF_VERSION
    except Exception as e:                                    # noqa: BLE001
        advisory("casting-gap reference version unchecked: gaps.py unreadable",
                 "%s: %s" % (type(e).__name__, e))
        return
    rot = os.path.join(d, "Rotation.lua")
    addon_v = None
    if os.path.exists(rot):
        m = re.search(r"^\s*NS\.GAP_REF_VERSION\s*=\s*(\d+)\b", read(rot), re.M)
        addon_v = int(m.group(1)) if m else None
    if addon_v != want:
        blocker("the addon's NS.GAP_REF_VERSION is %s, the tools' gaps.GAP_REF_VERSION is %d"
                % ("missing" if addon_v is None else addon_v, want),
                "Rotation.lua and gaps.py must name the same gap rule; otherwise the addon "
                "shows or withholds top players' range by the wrong rule")
    else:
        note("the addon's NS.GAP_REF_VERSION %d equals gaps.GAP_REF_VERSION" % addon_v)
    spec = os.path.join(d, "SpecData.lua")
    if not os.path.exists(spec):
        return
    head = ""
    with open(spec, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            head += line
            if line.startswith("NS.Reference ="):
                break
    m = re.search(r"^\s*gapRefVersion\s*=\s*(\d+)\s*,", head, re.M)
    have = int(m.group(1)) if m else None
    # JUDGE 4.4, GUARD 2: every top log with a death was left out for "no
    # death time" - the range rests on survivors only. Advised, never silent.
    m = re.search(r"^\s*gapNoDeathTime\s*=\s*(\d+)\s*,", head, re.M)
    if m:
        advisory("Warcraft Logs sent no death times: every top log with a death (%s) was left out "
                 "of the casting-gap range" % m.group(1),
                 "the range rests on top players who survived; send the build log to the developer")
    if have is None or have < want:
        advisory("casting-gap reference on gap rule %s, below %d: the Preservation gap range "
                 "stays withheld until a --fresh rebuild" % ("none" if have is None else have, want),
                 "rebuild with --fresh; its last line reads 'gap rule %d'" % want)
    elif have > want:
        blocker("casting-gap reference on gap rule %d, newer than these tools (%d)" % (have, want),
                "built by a newer blueprint_fetch.py than this package's tools")
    else:
        note("casting-gap reference on gap rule %d" % have)


def check_split(d):
    """ONE DATA FILE PER CLASS (release 1, task 9c).

    The game loads SpecData_Shared.lua and the 13 SpecData_<CLASS>.lua
    files, never the full SpecData.lua (or SpecData_Heroic.lua) the build
    writes and the tools read. Blocks unless the toc loads the split files
    and not the full ones, the split files add up exactly to the full files
    (every value), and every class passes a load test: its own profiles
    only, and a class with no file none. When the repo's .pkgmeta is here,
    the zip it describes must hold every class file and not the full file.
    """
    import split_specdata as ss
    toc = read(os.path.join(d, "Hindsight.toc")) or ""
    listed = [ln.strip() for ln in toc.splitlines() if ln.strip() and not ln.lstrip().startswith("#")]
    for f in ss.FULL_FILES:
        if f in listed:
            blocker(f"the TOC loads the full data file {f}",
                    "list SpecData_Shared.lua and the class files instead (split_specdata.py)")
    absent = [f for f in ss.SPLIT_FILES if f not in listed]
    if absent:
        blocker("the TOC does not load every split data file", ", ".join(absent))
    if not os.path.exists(os.path.join(d, ss.FULL)):
        return          # check_data says so
    ok, lines = ss.verify(d)
    if ok:
        note("the split data files add up exactly to the full file"
             + (" (Mythic and Heroic)" if os.path.exists(os.path.join(d, ss.FULL_HEROIC)) else ""))
        per = [ln.split() for ln in lines if ln.startswith("VERIFY OK ")]
        note("every class passes the load test (profiles loaded): "
             + ", ".join(p[2] + " " + p[4] for p in per if len(p) > 4 and p[2] in ss.TOKENS)
             + "; a class with no file loads none")
    else:
        blocker("the split data files do not match the full file",
                "; ".join(ln for ln in lines if "FAIL" in ln)[:400]
                + " - run: py split_specdata.py <addon folder>")
    repo = os.path.dirname(os.path.dirname(os.path.abspath(d)))
    if os.path.exists(os.path.join(repo, ".pkgmeta")):
        import package_check
        problems, notes, _size, _data = package_check.check(repo)
        for p in problems:
            blocker(p)
        for n in notes:
            note(n)


def check_data(d):
    spec = os.path.join(d, "SpecData.lua")
    if not os.path.exists(spec):
        if os.path.exists(os.path.join(d, "SpecData_Shared.lua")):
            # a packaged zip (task 9c): it ships the split files only
            blocker("SpecData.lua is not here: this is a package, which ships the split files only",
                    "run the gate on the addon folder (addon/Hindsight); package_check.py checks the zip")
            return
        blocker("SpecData.lua is not in the package")
        return

    size = os.path.getsize(spec) / 1024 / 1024
    note(f"SpecData.lua {size:.1f} MB")

    txt = read(spec)
    for field in ("season", "generated", "encounters"):
        if not re.search(rf"{field}\s*=", txt):
            blocker(f"SpecData is missing the {field} stamp")

    # a source field naming a real player is an exposure issue, always
    # a blocker, never advisory
    leaked = [v for v in re.findall(
        r'(?:loadoutSource|topBuildSource)\s*=\s*"([^"]*)"', txt)
        if not (v.startswith("a top ") or v.startswith("a parse from "))]
    if leaked:
        blocker(f"{len(leaked)} source fields name a player",
                ", ".join(sorted(set(leaked))[:3]))

    # the game font cannot draw these; they render as boxes
    nonascii = [v for v in re.findall(
        r'(?:loadoutSource|topBuildSource)\s*=\s*"([^"]*)"', txt)
        if not v.isascii()]
    if nonascii:
        blocker(f"{len(nonascii)} source fields are not ASCII",
                "the default font draws these as boxes: "
                + ", ".join(sorted(set(nonascii))[:2]))

    r = run_validator("verify_specdata.py", spec, "data validation")
    if r is not None:
        out = r.stdout
        # contamination degrades honestly - scores exclude it - so it is
        # advisory. Everything else verify_specdata reports is a blocker.
        for line in out.splitlines():
            if line.strip().startswith("FAIL"):
                if "contamination" in line:
                    advisory("cross-class reference contamination",
                             "excluded from scoring; clears on the next "
                             "--fresh rebuild")
                else:
                    blocker("verify_specdata: " + line.strip())
        m = re.search(r"profiles with hero data:\s*(\d+)\s+buckets:\s*(\d+)"
                      r"\s+declaring a subTree:\s*(\d+)"
                      r"\s+runSeconds fields:\s*(\d+)", out)
        if m:
            note(f"{m.group(1)} profiles with hero data, {m.group(2)} buckets"
                 f" ({m.group(3)} declared), {m.group(4)} runSeconds")
            # Every bucket should now declare its tree. An inferred one
            # is not a hero bucket - it is a class-talent cluster
            # wearing the name, which is what the last build shipped 103
            # of.
            if m.group(2) != m.group(3):
                advisory("some hero buckets were inferred, not declared",
                         f"{int(m.group(2)) - int(m.group(3))} of "
                         f"{m.group(2)} carry no subTree")
        else:
            m = re.search(r"heroes buckets:\s*(\d+)\s+runSeconds fields:"
                          r"\s*(\d+)", out)
            if m:
                note(f"{m.group(1)} profiles with hero data,"
                     f" {m.group(2)} runSeconds (old verifier)")

    # Undefined globals. luac compiles them and no harness renders a
    # frame, so a missed rename reaches a player's screen as a blank tab.
    # Two shipped in one session before this existed.
    # ...against THIS artifact. Without the argument the check compiled
    # the snapshot bundled beside it, so the gate's verdict was about a
    # different copy of the addon than the one being shipped.
    g, _gto = run([sys.executable, "check_globals.py",
                   os.path.abspath(d)], TIMEOUT_TOOL,
                  cwd=os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                   "Hindsight-tests"))
    if _gto:
        advisory("global surface check TIMED OUT",
                 "GLOBAL SURFACE NOT CHECKED")
        g = None
    # One place decides what the output was, so a None result cannot
    # reach a branch that reads .stdout off it.
    gout = (g.stdout or "") if g is not None else ""
    if g is None:
        pass                          # already reported above
    elif "GLOBAL SURFACE PASSED" in gout:
        note("no undefined globals in the addon")
    elif "GLOBAL SURFACE FAILED" in gout:
        bad = [l.strip() for l in gout.splitlines()
               if l.strip().startswith("FAIL") or
               (l.startswith("        ") and l.strip())]
        blocker("undefined global in the addon", "; ".join(bad[:6]))
    else:
        # Say WHY. This read g.stderr, which is empty when the script
        # declines cleanly, so the gate printed "no output" for a guard
        # that had just explained itself on stdout.
        why = [l.strip() for l in gout.splitlines()
               if "NOT CHECKED" in l or l.strip().startswith("winget")]
        advisory("global surface check did not run",
                 "; ".join(why) or (g.stderr or "").strip()[:120] or
                 "no output")

    r = run_validator("verify_hero_contract.py", spec, "hero contract")
    if r is not None:
        if "RESULT: FAIL" in r.stdout:
            first = [l.strip() for l in r.stdout.splitlines()
                     if l.strip() and l.startswith("  ") and "(" in l]
            blocker("hero contract failed",
                    first[0] if first else "see verify_hero_contract.py")
        elif "NO SEGMENTED DATA" in r.stdout:
            advisory("no hero-segmented data in this build")
        else:
            note("hero contract holds")

    # THE ARTIFACT'S IDENTITY.
    #
    # Advisory, not a blocker. An unstamped artifact is a build from
    # before stamping existed, and refusing to ship it would make this
    # gate reject the very release it was added in. A MISMATCH is
    # different: it means the file changed after validation, and that is
    # the one case worth stopping for.
    r = run_validator("stamp_checksum.py", spec, "artifact checksum",
                      extra=["--verify"])
    if r is not None:
        if "MISMATCH" in r.stdout:
            blocker("SpecData checksum does not match its stamp",
                    "the file changed after it was stamped")
        elif "UNSTAMPED" in r.stdout:
            advisory("SpecData carries no checksum",
                     "run stamp_checksum.py to give it an identity")
        else:
            sha = ""
            for ln in r.stdout.splitlines():
                if "sha256" in ln:
                    sha = ln.split()[-1][:12]
            note("artifact checksum verifies" + (("  " + sha) if sha else ""))

    check_gapcheck(d)
    check_gapref_version(d)


# ------------------------------------------------------------------
# Phase 4 - the test suites
# ------------------------------------------------------------------
# ---------------------------------------------------------------------
# 1.10.3 T11: THE REFERENCE AGAINST THE ONE IT REPLACES, AND ITS BUILD LOG.
# The 2026-11-16 --fresh build lost 6 specs on Nymrissa and 38 of 40 on
# Kith'ix to Warcraft Logs 503s; the generator wrote them as "no
# rankings", installed the file, and this gate printed `ok` throughout.
# ---------------------------------------------------------------------
def reference_shape(path):
    """{encounters: {eid: set(spec keys)}, names: {eid: name}, hero:
    (profiles with hero data, buckets) or None}, read from a SpecData.lua."""
    import qa_report
    text = read(path)
    enc = {}
    for eid, key, _b in qa_report.profile_blocks(text):
        enc.setdefault(eid, set()).add(key)
    names = {eid: v[0] for eid, v in qa_report.encounters(text).items()}
    hero = None
    here = os.path.dirname(os.path.abspath(__file__))
    if os.path.exists(os.path.join(here, "verify_specdata.py")):
        r, _to = run([sys.executable, os.path.join(here, "verify_specdata.py"), path], 600, cwd=here)
        m = re.search(r"profiles with hero data:\s*(\d+)\s+buckets:\s*(\d+)", (r.stdout if r else "") or "")
        if m:
            hero = (int(m.group(1)), int(m.group(2)))
    return {"encounters": enc, "names": names, "hero": hero}


def compare_references(prev, now):
    """[(level, message)]: 'block' when an encounter the previous reference
    had is missing or holds fewer specs; 'advisory' for fewer hero
    profiles or buckets, or for an encounter set with nothing in common
    (a new tier: not compared); 'note' otherwise."""
    out = []
    pe, ne = prev["encounters"], now["encounters"]
    common = set(pe) & set(ne)
    if not common:
        return [("advisory", "reference against the previous one NOT compared: no encounter in common"
                 " (a new tier?)")]
    nm = lambda e: "%s (%s)" % (now["names"].get(e) or prev["names"].get(e) or "encounter", e)
    for e in sorted(set(pe) - set(ne), key=str):
        out.append(("block", "%s is missing from the new reference (the previous had %d specs)" % (nm(e), len(pe[e]))))
    for e in sorted(common, key=str):
        lost = sorted(pe[e] - ne[e])
        if lost:
            out.append(("block", "%s lost specs against the previous reference: %d to %d, missing %s%s" % (
                nm(e), len(pe[e]), len(ne[e]), ", ".join(lost[:6]),
                " and %d more" % (len(lost) - 6) if len(lost) > 6 else "")))
    ph, nh = prev.get("hero"), now.get("hero")
    if ph and nh and (nh[0] < ph[0] or nh[1] < ph[1]):
        out.append(("advisory", "fewer hero-tree profiles or buckets than the previous reference: %d profiles"
                    " and %d buckets, against %d and %d" % (nh[0], nh[1], ph[0], ph[1])))
    if not out:
        out.append(("note", "reference against the previous one: every encounter keeps its specs (%d encounters)"
                    % len(common)))
    return out


def decode_log(raw):
    """A build log's text, UTF-8 or UTF-16 (owner, Dec 29: PowerShell's
    `>` writes UTF-16, and read as UTF-8 with errors replaced such a log
    matched no failure and passed as clean). By its byte-order mark, else
    UTF-16 when the bytes hold NULs (ASCII in UTF-16 is NUL-interleaved and
    still valid UTF-8), else strict UTF-8. None when none of them reads."""
    for bom, enc in ((b"\xef\xbb\xbf", "utf-8-sig"), (b"\xff\xfe", "utf-16"), (b"\xfe\xff", "utf-16")):
        if raw.startswith(bom):
            try:
                return raw.decode(enc)
            except UnicodeDecodeError:
                return None
    if b"\x00" in raw:
        # ASCII in UTF-16: the NUL is the high byte, after it (LE) or before it (BE)
        enc = "utf-16-le" if raw[1::2].count(0) >= raw[0::2].count(0) else "utf-16-be"
        try:
            text = raw.decode(enc)
        except UnicodeDecodeError:
            return None
        return None if "\x00" in text else text
    try:
        return raw.decode("utf-8")
    except UnicodeDecodeError:
        return None


def read_build_log(path):
    """(level, message) from a blueprint_fetch build log: 'block' when a
    Warcraft Logs query failed (the FAILED QUERIES block since 1.10.3; the
    old code's [HTTP 5xx] lines on warcraftlogs.com, or 'could not resolve
    encounter'); 'advisory' for Raider.io 5xx alone (build strings, not
    profiles); 'note' for a clean log."""
    try:
        raw = open(path, "rb").read()
    except OSError as e:
        return "block", "build log unreadable: %s" % e
    text = decode_log(raw)
    if text is None:
        return "block", "build log unreadable: %s is neither UTF-8 nor UTF-16" % os.path.basename(path)
    # every blueprint_fetch build log opens with its trait data line; a file
    # without one is not a build log, so it is never read as a clean one
    if "trait data:" not in text:
        return "block", "build log unreadable: %s has no build output (no \"trait data:\" line)" % os.path.basename(path)
    if "FAILED QUERIES" in text:
        i = text.index("FAILED QUERIES")
        return "block", "the build log reports failed queries: " + text[i:i + 300].replace("\n", " ")
    per, rio, unresolved, enc = {}, 0, set(), "?"
    for line in text.splitlines():
        m = re.match(r"-- encounter (\d+) --", line)
        if m:
            enc = m.group(1)
        if re.search(r"\[HTTP 5\d\d\] https://www\.warcraftlogs\.com", line):
            per[enc] = per.get(enc, 0) + 1
        elif re.search(r"\[HTTP 5\d\d\] https://raider\.io", line):
            rio += 1
        m = re.search(r"could not resolve encounter (\d+)", line)
        if m:
            unresolved.add(m.group(1))
    if per or unresolved:
        return "block", ("Warcraft Logs failed during the build: %s server errors (%s)%s" % (
            sum(per.values()), ", ".join("%s: %d" % kv for kv in sorted(per.items())),
            "; " + ", ".join("could not resolve encounter %s" % e for e in sorted(unresolved)) if unresolved else ""))
    if rio:
        return "advisory", "Raider.io returned %d server errors during the build (build strings may be missing)" % rio
    return "note", "build log: no failed queries"


def find_previous(package_specdata, env=None):
    """The newest stamped copy in %USERPROFILE%/hindsight-builds (or
    $HOME) whose bytes differ from the package's own SpecData.lua."""
    env = os.environ if env is None else env
    home = env.get("USERPROFILE") or env.get("HOME")
    if not home:
        return None
    d = os.path.join(home, "hindsight-builds")
    if not os.path.isdir(d):
        return None
    try:
        own = open(package_specdata, "rb").read()
    except OSError:
        own = None
    cands = sorted((os.path.join(d, f) for f in os.listdir(d) if re.match(r"SpecData-.*\.lua$", f)),
                   key=os.path.getmtime, reverse=True)
    for c in cands:
        if open(c, "rb").read() != own:
            return c
    return None


def check_reference_history(d, previous=None, build_log=None, env=None):
    """1.10.3 T11: the package's reference against the one it replaces,
    and the build log when one is given."""
    spec = os.path.join(d, "SpecData.lua")
    prev = previous or find_previous(spec, env)
    if not prev:
        advisory("reference against the previous one NOT compared: no previous reference",
                 "pass --previous <SpecData-*.lua>, or keep stamped copies in %USERPROFILE%\\hindsight-builds")
    elif not os.path.exists(spec):
        pass                      # check_data has already blocked
    else:
        for lvl, msg in compare_references(reference_shape(prev), reference_shape(spec)):
            {"block": blocker, "advisory": advisory, "note": note}[lvl](msg)
    if build_log:
        lvl, msg = read_build_log(build_log)
        {"block": blocker, "advisory": advisory, "note": note}[lvl](msg)


# ---------------------------------------------------------------------
# 1.10.4, RULING 14.15 AND 14.18: A NEW REFERENCE IS GATED AS ONE.
# The package's reference is new when its ReferenceMeta.sha256 differs
# from the last release's (released.txt beside this script). A new one
# needs --previous and --build-log, and with them the simulation's 5.4
# double run covers every set A fixture (14.16d), the reference-rows line
# must show no "other" (14.16a), and set B must run and pass (14.17).
# ---------------------------------------------------------------------
def package_reference(d):
    """(package sha256, last released sha256, last released version)."""
    import specsim
    ver, rel = specsim.last_release(os.path.join(os.path.dirname(os.path.abspath(__file__)), "released.txt"))
    return specsim.reference_sha(os.path.join(d, "SpecData.lua")), rel, ver


def ships_heroic(d):
    """True when the package carries Heroic top players: the full Heroic file
    in a working folder, or its meta in SpecData_Shared.lua (the zip leaves
    the full file out)."""
    if os.path.exists(os.path.join(d, "SpecData_Heroic.lua")):
        return True
    shared = os.path.join(d, "SpecData_Shared.lua")
    return os.path.exists(shared) and 'NS.ReferenceByDifficulty["heroic"] = { meta' in read(shared)


def check_heroic_log(d, heroic_log=None, new_ref=False):
    """(owner, Dec 29) the Heroic build's log, read as Mythic's is: given, it
    is checked; a new reference whose package carries Heroic data needs it,
    as it needs --build-log."""
    if not ships_heroic(d):
        if heroic_log:
            advisory("--heroic-build-log given, but the package carries no Heroic data: not read")
        return
    if not heroic_log:
        if new_ref:
            blocker("BLOCKED: a new reference with Heroic data needs --heroic-build-log <the Heroic build's log>")
        return
    lvl, msg = read_build_log(heroic_log)
    {"block": blocker, "advisory": advisory, "note": note}[lvl]("Heroic " + msg)


def check_new_reference(d, previous=None, build_log=None):
    """True when the package installs a new reference. Blocks when it does
    and --previous or --build-log is missing, or when --previous is not the
    last released reference."""
    import specsim
    sha, rel, ver = package_reference(d)
    if not sha or not rel or sha == rel:
        if sha and rel:
            note("reference %s is the last release's (%s)" % (sha[:12], ver))
        return False
    if not previous or not build_log:
        blocker("BLOCKED: a new reference (%s) needs --previous <last released SpecData.lua> and --build-log "
                "<the build's log>" % sha[:12])
        return True
    psha = specsim.reference_sha(previous)
    if psha != rel:
        blocker("--previous is reference %s; the last release (%s) shipped %s" % (
            (psha or "unknown")[:12], ver, rel[:12]),
            "pass the SpecData.lua that %s shipped" % ver)
    else:
        note("a new reference, %s, against %s's %s" % (sha[:12], ver, rel[:12]))
    return True


def check_cast_rule(d):
    """Ruling 15.3: the reference must count presses the way the client
    does (ReferenceMeta.castRule 2, casts.count_presses). Anything else
    blocks, whatever else passes."""
    import specsim
    spec = os.path.join(d, "SpecData.lua")
    try:
        head = open(spec, encoding="utf-8", errors="replace").read(400000)
    except OSError:
        return
    m = re.search(r"\bcastRule\s*=\s*(\d+)", head)
    v = int(m.group(1)) if m else None
    sha = (specsim.reference_sha(spec) or "unknown")[:12]
    if v is None or v < 2:
        blocker("BLOCKED: reference %s counts same-id repeats the client drops (castRule %s); rebuild with "
                "--recount-from-cache" % (sha, "missing" if v is None else v))
    else:
        note("castRule %d" % v)


def package_digest(d):
    """sha256 over every file of an addon folder (path and bytes, sorted):
    what released.txt records for a released package."""
    h = hashlib.sha256()
    for root, _dirs, files in os.walk(d):
        for f in sorted(files):
            p = os.path.join(root, f)
            rel = os.path.relpath(p, d).replace(os.sep, "/")
            h.update(rel.encode() + b"\0")
            with open(p, "rb") as fh:
                h.update(fh.read())
            h.update(b"\0")
        _dirs.sort()
    return h.hexdigest()


def check_version_bumped(d, released=None):
    """Ruling 15.2: a package that is not the last release's must not carry
    the last release's version."""
    released = released or os.path.join(os.path.dirname(os.path.abspath(__file__)), "released.txt")
    try:
        rows = [l.split() for l in open(released, encoding="utf-8") if l.strip() and not l.startswith("#")]
    except OSError:
        return
    if not rows:
        return
    ver, pkg = rows[-1][0], (rows[-1][2] if len(rows[-1]) > 2 else None)
    m = re.search(r"^##\s*Version:\s*(.+)$", read(os.path.join(d, "Hindsight.toc")) or "", re.M)
    mine = m.group(1).strip() if m else None
    if mine == ver and pkg and package_digest(d) != pkg:
        blocker("BLOCKED: version %s is the last release's; bump Hindsight.toc" % ver)


def check_reference_rows(d, previous):
    """Ruling 14.16a: the same (last released) code on the previous and the
    new reference. Read from reference_rows.py's record for the pair; any
    "other" blocks, the rest is an advisory."""
    import reference_rows
    import specsim
    sha = specsim.reference_sha(os.path.join(d, "SpecData.lua"))
    psha = specsim.reference_sha(previous) if previous else None
    if not (sha and psha):
        blocker("reference rows NOT computed: a reference states no ReferenceMeta.sha256")
        return
    line = reference_rows.read_result(psha[:12], sha[:12])
    if line is None:
        blocker("reference rows NOT computed for %s -> %s" % (psha[:12], sha[:12]),
                "py reference_rows.py <last released Hindsight> --previous <its SpecData.lua> --candidate "
                "<this package's SpecData.lua>")
    elif not line.endswith(" 0 other)"):
        blocker(line, "an id placed differently for no reason the references give: see reference_rows-%s-%s.txt"
                % (psha[:12], sha[:12]))
    else:
        advisory(line, "the record: reference_rows-%s-%s.txt (goes in the release folder)" % (psha[:12], sha[:12]))


TIMEOUT_CALIB = 3600


def report_calibration(lines, returncode, new_reference):
    """Set B's line as the gate reads it (ruling 14.17): "-> PASS" with exit
    0 is a note; anything else blocks. NOT run blocks only for a new
    reference; otherwise it is an advisory."""
    line = next((l for l in lines if l.startswith("calibration (set B)")), None)
    rest = [l.strip() for l in lines if l.startswith("  ") and l.strip()]
    if line is None:
        (blocker if new_reference else advisory)("calibration (set B) did not report")
        return
    if " NOT run" in line:
        (blocker if new_reference else advisory)(line)
        return
    if returncode == 0 and line.endswith("-> PASS"):
        note(line)
        for r in rest:
            if r.startswith("advisory: "):
                advisory("set B: " + r[len("advisory: "):])
        return
    blocker(line, "; ".join(r for r in rest if not r.startswith("advisory: "))[:600])


def check_calibration(addon_dir, new_reference):
    here = os.path.dirname(os.path.abspath(__file__))
    import specsim
    if not new_reference:
        advisory(specsim.calibration_status()[1] + " (the package keeps the released reference: an advisory, 14.18)")
        return
    try:
        import blueprint_fetch as bf
        default = str(bf.CACHE)
    except Exception:                                    # noqa: BLE001
        default = None
    cache = os.environ.get("BLUEPRINT_CACHE") or default
    st, text = specsim.calibration_status(cache)
    if st != "ready":
        blocker(text, "a new reference ships only with set B run on it (ruling 14.17)")
        return
    r, to = run([sys.executable, os.path.join(here, "specsim.py"), os.path.abspath(addon_dir),
                 # the whole cache: 11,714 logs ran in 10.9 min on a 2-CPU box (14.17's
                 # budget is 15 min on the owner's PC); the 10-per-pair sample stays
                 # specsim.py's default for a slower machine
                 "--calibration", cache, "--calibration-full"], TIMEOUT_CALIB, cwd=here)
    if to:
        blocker("calibration (set B) TIMED OUT after %ds" % TIMEOUT_CALIB)
        return
    if r is None:
        blocker("calibration (set B) NOT run - Python could not start it")
        return
    report_calibration((r.stdout or "").splitlines(), r.returncode, True)


def parse_args(argv):
    import argparse
    ap = argparse.ArgumentParser(description="Hindsight release gate")
    ap.add_argument("target", nargs="?", default="Hindsight")
    ap.add_argument("--previous", default=None,
                    help="the SpecData.lua this package replaces (default: the newest stamped copy in "
                         "%%USERPROFILE%%/hindsight-builds that differs from the package's)")
    ap.add_argument("--build-log", default=None, help="blueprint_fetch's log of the build that made this reference")
    ap.add_argument("--heroic-build-log", default=None,
                    help="blueprint_fetch's log of the Heroic build (needed with a new reference that carries Heroic data)")
    return ap.parse_args(argv)


def check_capability(d):
    """Can this artifact actually RUN the code in this package?

    Every other data check asks whether the artifact is well formed.
    All of them pass on a file that is perfectly valid and two versions
    stale, because a missing `cpmDist` is not damage - it is the state
    the addon is written to tolerate, and it falls back silently by
    design. That is the correct behaviour in game and it is exactly
    what made this invisible in a release.

    1.8.0 shipped carrying the 1.0 artifact. The checksum verified, the
    hero contract held, 33 harnesses passed, and every analytical
    feature added since 1.4.0 was dormant: no distributions, no band
    rule, no VARIABLE, no fight-determined marks. The gate said RELEASE
    READY and was not wrong about anything it checked.

    The requirement is capped at the highest version the capability
    table knows about, so shipping 1.9.0 does not block on a field that
    does not exist yet. A guard that cries wolf on every release is a
    guard someone turns off.
    """
    here = os.path.dirname(os.path.abspath(__file__))
    reader = os.path.join(here, "identify_artifact.py")
    if not os.path.exists(reader):
        # Skipped is not passed. install_specdata refuses without its
        # auditor for the same reason, and this file has shipped three
        # guards that read green while switched off.
        blocker("capability NOT checked - identify_artifact.py is not "
                "beside this script",
                "without it the gate cannot tell a current artifact from "
                "one two versions stale; put it back")
        return

    version = _CAPTURED.get("version")
    if not version:
        return          # check_package already blocked on the missing TOC

    spec = os.path.join(d, "SpecData.lua")
    if not os.path.exists(spec):
        return          # check_data already blocked on the missing file

    sys.path.insert(0, here)
    try:
        import identify_artifact as ia
    except Exception as e:
        blocker("capability NOT checked - identify_artifact.py did not "
                "import", str(e))
        return
    finally:
        sys.path.pop(0)

    info = ia.read_artifact(spec)
    best = ia.drives(info)
    missing = ia.unsatisfied(info, version)

    if missing:
        blocker(f"artifact cannot drive {version} - it drives {best}",
                f"{info['meta'].get('sha256', '?')[:12]} generated "
                f"{info['meta'].get('generated', '?')}, dormant: "
                f"{'; '.join(what for _, what in missing)}"
                f" - the package is not the build you think it is")
    else:
        note(f"artifact drives {best}, package declares {version}")


def check_media(d):
    """Fonts the code can never ask for, and fonts it asks for in vain.

    The package shipped 56 Inter faces, 19.5 MB, of which four are
    reachable: the variable font and the three static 18pt weights the
    fallback chain resolves to. The rest arrived because that is what
    the Inter download contains - italics, nine weights, the 24pt and
    28pt optical sizes - and every user pays for them on every update.

    An advisory, not a blocker: shipping them is waste, not a lie.

    The blocker is the other direction. Theme's chain lists names that
    deliberately do not exist, covering a renamed download, and falls
    through to whichever one is present. If NONE are present the text
    silently uses the game's default font and the addon looks subtly
    wrong with nothing anywhere saying why - which is the failure a
    check is actually for.
    """
    media = os.path.join(d, "Media")
    # A missing Media folder is not "nothing to check" either. Two
    # guards in a row each looked like a reasonable "no data" exit and
    # between them they made the blocker unreachable by exactly the
    # input it exists to catch.
    fonts = []
    for root, _, files in os.walk(media) if os.path.isdir(media) else []:
        for f in files:
            if f.lower().endswith((".ttf", ".otf")):
                p = os.path.join(root, f)
                fonts.append((os.path.relpath(p, media), os.path.getsize(p)))
    # NO EARLY RETURN ON AN EMPTY LIST. An empty Media folder is the
    # strongest form of the failure this blocks, not a reason to skip:
    # the first draft returned here, so deleting every font produced a
    # silent pass. Found by mutation, which is the only way it would
    # ever have been found.
    theme = read(os.path.join(d, "Theme.lua")) or ""
    # Backslashes in the Lua literals are escaped for the game's own
    # path syntax; compare on basenames so "static\\X.ttf" and "X.ttf"
    # are the same file.
    wanted = set()
    for m in re.finditer(r'"([^"]*\.(?:ttf|otf))"', theme, re.I):
        wanted.add(os.path.basename(m.group(1).replace("\\", "/")).lower())
    if not wanted:
        advisory("media check did not run - no font names found in Theme.lua")
        return

    present = {os.path.basename(rel).lower() for rel, _ in fonts}
    resolved = wanted & present
    if not resolved:
        blocker("no font in Theme.lua's chain is in the package",
                "every label falls back to the game's default font and "
                "nothing says so; names asked for: "
                + ", ".join(sorted(wanted)))
        return
    # Task 10c: Outfit is not a chain but three weights, and the addon
    # uses it only when all three load (T.CanUseOwnFont); one missing
    # file silently drops every label to the game's font.
    absent = sorted(wanted - present)
    if absent:
        blocker("Theme.lua asks for font file(s) the package does not hold: " + ", ".join(absent),
                "the look's font is used only when every weight loads; without "
                "these every label falls back to the game's font")
    # A font under the SIL Open Font License ships with its licence.
    lic = [f for f in (os.listdir(media) if os.path.isdir(media) else [])
           if f.lower().endswith(".txt") and "ofl" in f.lower()]
    if not lic:
        blocker("the package ships fonts without their licence",
                "put the font's OFL text in Media/ beside it (Outfit-OFL.txt)")
    else:
        note("the fonts' licence ships: " + ", ".join(sorted(lic)))

    unreachable = [(rel, n) for rel, n in fonts
                   if os.path.basename(rel).lower() not in wanted]
    if unreachable:
        mb = sum(n for _, n in unreachable) / (1024.0 * 1024.0)
        advisory("%d font file(s) the code cannot ask for, %.1f MB"
                 % (len(unreachable), mb),
                 "%d of %d faces are reachable; the rest ship to every "
                 "user on every update. Reachable: %s"
                 % (len(resolved), len(fonts), ", ".join(sorted(resolved))))
    else:
        note("every font in the package is reachable")


def check_pyflakes():
    """Static check on the generator, run by the gate rather than by
    memory.

    pyflakes caught three undefined-name bugs in one session that a
    syntax check and every one of the test harnesses missed, each of
    which would have died hours into a rebuild. It was standing
    discipline and it was never actually enforced - it was not even
    installed on the build machine, so the only times it ran were the
    times someone remembered to run it. A check that depends on
    remembering is not a check.

    Undefined names and unused imports are BLOCKERS: an undefined name
    is a crash waiting for the branch that reaches it. Everything else
    pyflakes reports - f-strings without placeholders, chiefly - is
    style, and blocking a release on style would teach people to skip
    the gate.
    """
    here = os.path.dirname(os.path.abspath(__file__))
    files = sorted(f for f in os.listdir(here) if f.endswith(".py"))
    files += sorted(os.path.join("tests", f) for f in os.listdir(os.path.join(here, "tests"))
                    if f.endswith(".py"))
    if not files:
        return
    r, _to = run([sys.executable, "-m", "pyflakes"] + files,
                 TIMEOUT_TOOL,
                       capture_output=True, text=True, cwd=here)
    # Return code 1 means findings; anything else means pyflakes itself
    # could not run, and "no output" from a tool that never started
    # reads identically to a clean pass.
    if r.returncode not in (0, 1) or "No module named" in (r.stderr or ""):
        advisory("pyflakes NOT run - not installed",
                 "py -m pip install pyflakes")
        return
    serious, style = [], []
    for line in (r.stdout or "").splitlines():
        if not line.strip():
            continue
        if ("undefined name" in line or "imported but unused" in line
                or "redefinition of unused" in line
                or "local variable" in line):
            serious.append(line.strip())
        else:
            style.append(line.strip())
    if serious:
        blocker(f"pyflakes: {len(serious)} undefined/unused names",
                "; ".join(serious[:4]))
    if style:
        advisory(f"pyflakes: {len(style)} style findings", style[0])
    if not serious and not style:
        note(f"pyflakes clean across {len(files)} generator files")
    elif not serious:
        note(f"pyflakes: no undefined names across {len(files)} files")


def silent_fail(returncode, stdout):
    """The first FAIL line of a harness that exited 0, else None.

    harness_castfilter and harness_defensives each printed four FAIL
    lines and then "all passed", exiting 0 (found 2026-10-17). A gate
    that reads only the exit code passed them for a release.
    """
    if returncode != 0:
        return None
    for line in (stdout or "").splitlines():
        if re.match(r"\s*FAIL\b", line):
            return line.strip()
    return None


def check_suites(addon_dir):
    here = os.path.dirname(os.path.abspath(__file__))


    # Generator tests import blueprint_fetch. Without it beside them
    # they all fail on ImportError, which would report eleven blockers
    # that say nothing about the release. A check that cannot run must
    # say so, not fail.
    tests_dir = os.path.join(here, "tests")
    gen = sorted(f for f in os.listdir(tests_dir) if re.match(r"test_.*\.py$", f))
    if gen and not os.path.exists(os.path.join(here, "blueprint_fetch.py")):
        advisory("generator tests NOT run - blueprint_fetch.py not beside "
                 "this script")
        gen = []
    failed = []
    # Tests that read the ADDON get told which addon. Without this,
    # test_reference_consumption falls back to searching, and a search
    # can find a stale snapshot instead of the package being gated -
    # which is how a deliberately broken reader passed once already.
    env = dict(os.environ)
    env["HINDSIGHT_DIR"] = os.path.abspath(addon_dir)
    # Same reason, second variable. test_hero_segmentation defaults to
    # "SpecData.lua" relative to the CWD, which is THIS folder - so an
    # artifact left lying beside the tools got scanned instead of the
    # one being gated. A gate that reads the operator's working copy is
    # not gating the release; it blocked a clean package because of a
    # 97 MB double-emit sitting in the same directory.
    env["SPECDATA"] = os.path.join(os.path.abspath(addon_dir),
                                   "SpecData.lua")
    timedout = []
    for t in gen:
        r, to = run([sys.executable, os.path.join(tests_dir, t)],
                    TIMEOUT_TEST_LONG.get(t, TIMEOUT_TEST), cwd=here, env=env)
        if to:
            timedout.append("%s (%ds)" % (t, TIMEOUT_TEST_LONG.get(t, TIMEOUT_TEST)))
        elif r is None or r.returncode != 0:
            failed.append(t)
    if gen:
        if timedout:
            # A TIMEOUT IS ITS OWN OUTCOME. A test that failed has told
            # you something; a test that never finished has not, and
            # before this the whole gate simply stopped there with no
            # verdict at all.
            blocker(f"{len(timedout)} generator test(s) TIMED OUT", ", ".join(timedout))
        if failed:
            blocker(f"{len(failed)} generator tests failed", ", ".join(failed))
        if not failed and not timedout:
            note(f"{len(gen)} generator tests pass")

    # Lua harnesses run against THIS package: the harnesses expect a
    # ./Hindsight directory, so point them at the artifact rather than
    # whatever copy happens to be lying around.
    # 5.1 specifically, because that is what WoW runs. Under 5.4 the
    # harnesses fail on `unpack` - a global in 5.1, moved to
    # table.unpack in 5.2 - which is a difference between interpreters,
    # not a defect in the addon. Reporting that as a blocker would make
    # the gate cry wolf about its own environment.
    # Windows Lua builds are named half a dozen ways - lua5.1, lua51,
    # lua, lua54, lua55 - and a gate that fails to find an interpreter
    # sitting in its own folder reports "not run" when the truth is
    # "not found". Look for all of them, then ask the binary its
    # version rather than trusting the filename.
    # One definition, shared with test_reference_consumption. Both had
    # their own search and only this one had learned to probe before
    # adopting a binary; the other handed back a Windows .exe on Linux
    # and died with "Exec format error".
    from luafind import find_lua
    lua, lua_ver = find_lua(prefer="5.1", extra_dirs=[here])
    lua_is_51 = (lua_ver == "5.1")
    lua_ver = lua_ver or "?"
    tests = os.path.join(here, "Hindsight-tests")
    if not lua:
        advisory("Lua harnesses NOT run - no lua interpreter on this machine",
                 "this is the largest check the gate performs; without it "
                 "RELEASE READY means only that the data is sound")
        return
    if not os.path.isdir(tests):
        advisory("Lua harnesses NOT run - Hindsight-tests folder not found",
                 "unzip Hindsight-tests beside this script")
        return
    work = tempfile.mkdtemp(prefix="hindsight_harness_")
    try:
        shutil.copytree(addon_dir, os.path.join(work, "Hindsight"))
        for f in os.listdir(tests):
            if f.endswith(".lua"):
                shutil.copy(os.path.join(tests, f), work)
        hs = sorted(f for f in os.listdir(work) if f.startswith("harness"))
        # An EXISTING but empty Hindsight-tests folder produced hs == [],
        # bad == [], and therefore "0 Lua harnesses pass" reported through
        # the OK channel - a green RELEASE READY on zero tests. The isdir
        # check above cannot catch that. This is the largest check the gate
        # performs; finding none of it is a blocker, not a pass.
        if not hs:
            blocker("Hindsight-tests contains no harness*.lua files",
                    "the folder exists but is empty - unzip the harnesses "
                    "into it, or the gate is testing nothing")
            return
        bad = []
        cmd_base = [lua] if lua_is_51 else [lua, "-e", LUA51_SHIM]
        hung = []
        for h in hs:
            r, to = run(cmd_base + [h], TIMEOUT_HARNESS, cwd=work)
            if to:
                hung.append(h)
                continue
            if r is None:
                bad.append(f"{h}: interpreter could not run it")
                continue
            # A harness that prints FAIL and still exits 0 hid four
            # failures each in harness_castfilter and harness_defensives
            # (found 2026-10-17): both printed "all passed" after the
            # counter. The exit code is not enough; the output is read.
            sf = silent_fail(r.returncode, r.stdout)
            if sf:
                bad.append(f"{h}: printed FAIL but exited 0 - {sf[:90]}")
                continue
            if r.returncode != 0:
                msg = ""
                # The first FAIL line says which check; an error line
                # says where it crashed. This used to look only for a line
                # with "lua" and ":", which a failed check never has, so
                # the gate printed the harness name and nothing else.
                for line in (r.stdout or "").splitlines():
                    if re.match(r"\s*FAIL\b", line):
                        msg = line.strip()
                        break
                if not msg:
                    for line in (r.stderr or r.stdout or "").splitlines():
                        if "lua" in line and ":" in line:
                            msg = line.strip()
                            break
                bad.append(f"{h}: {msg[:110]}")
        if hung:
            blocker(f"{len(hung)} Lua harness(es) TIMED OUT after "
                    f"{TIMEOUT_HARNESS}s", ", ".join(hung))
        if bad and not lua_is_51:
            # With the shim in place a failure here is probably real,
            # but "probably" is not "certainly" - so it blocks AND says
            # which interpreter produced it.
            blocker(f"{len(bad)} of {len(hs)} Lua harnesses failed"
                    f" (under Lua {lua_ver} + 5.1 shim)", bad[0])
            for extra in bad[1:4]:
                blocker("", extra)
        elif bad:
            blocker(f"{len(bad)} of {len(hs)} Lua harnesses failed", bad[0])
            for extra in bad[1:4]:
                blocker("", extra)
        elif not lua_is_51:
            note(f"{len(hs)} Lua harnesses pass (Lua {lua_ver} + 5.1 shim)")
            advisory("harnesses ran under a 5.1 compatibility shim,"
                     f" not real 5.1 (found Lua {lua_ver})",
                     "close enough to trust for a patch; drop lua5.1.exe"
                     " beside this script when you want the exact runtime")
        else:
            # len(hs) - hung, not len(hs). "37 harnesses pass" printed
            # directly above "1 harness TIMED OUT" counts the hung one
            # as a pass, which is the precise confusion the timeout work
            # exists to remove.
            note(f"{len(hs) - len(hung)} Lua harnesses pass against "
                 f"this package")
    finally:
        shutil.rmtree(work, ignore_errors=True)


def report_simulation(lines, returncode):
    """The simulation's headline, as the gate reads it (1.10.3 T7, ruling
    9.2: "per-spec simulation: 34 of 40 specs, F fixtures, all pass").
    A note only when it says all pass, exits 0 and no check awaits A's or
    B's work; otherwise a blocker naming what fails and what awaits.
    Awaiting A/B is never a pass."""
    head = next((l for l in lines if l.startswith("per-spec simulation:")), None)
    if head is None:
        blocker("per-spec simulation did not report")
        return
    unsim = [l.split(None, 2)[2].strip() for l in lines if l.startswith("not simulated")]
    counts = next((l for l in lines if l.startswith("checks:")), "")
    m = re.search(r"(\d+) awaiting A/B", counts)
    n_await = int(m.group(1)) if m else 0
    sections = {"failing checks:": [], "awaiting A/B:": []}
    grab = None
    for l in lines:
        if l.strip() in sections:
            grab = l.strip()
            continue
        if grab and l.startswith("  ") and l.strip():
            sections[grab].append(l.strip())
        elif grab and l.strip() and not l.startswith("  "):
            grab = None
    failing, awaiting = sections["failing checks:"], sections["awaiting A/B:"]
    shown = head + ("; not simulated: " + ", ".join(unsim) if unsim else "")
    if returncode == 0 and head.endswith("all pass") and not n_await and not awaiting:
        note(shown)
        return
    detail = []
    if failing:
        detail.append("failing now: " + "; ".join(failing[:4]) + ("  [+%d more]" % (len(failing) - 4) if len(failing) > 4 else ""))
    if awaiting or n_await:
        detail.append("awaiting A/B: " + "; ".join(awaiting[:4]) + ("  [+%d more]" % (len(awaiting) - 4) if len(awaiting) > 4 else ""))
    blocker(shown + ("; " + counts if counts else ""),
            "  ".join(detail) + "  (full report: py specsim.py <addon> --out report.txt)")


def report_second_run_54(lines):
    """The simulation's "second run ... Lua 5.4" line, as the gate reads it:
    yes is a note, NO a blocker, NOT run an advisory (a skipped check, never
    a pass), and no line at all a blocker."""
    rep54 = next((l for l in lines if l.startswith(("second run identical under Lua 5.4",
                                                    "second run under Lua 5.4"))), "")
    if rep54.startswith("second run identical under Lua 5.4: yes"):
        note("per-spec simulation " + rep54)
    elif rep54.startswith("second run identical under Lua 5.4"):
        blocker("per-spec simulation " + rep54,
                "an order or a figure the addon leaves to table iteration: give the sort a last tie-break "
                "(spell id), or sum in a fixed order")
    elif rep54:
        advisory("per-spec simulation " + rep54)
    else:
        blocker("per-spec simulation did not report its second run under Lua 5.4")


TIMEOUT_SIM = 2400      # the per-spec simulation, every fixture


def check_simulation(addon_dir, new_reference=False):
    """PER-SPEC SIMULATION (roadmap 1.14, ruling 7.3).

    Every fixture from make_spec_fixtures.py - set A, each raid member's
    own pull from the owner's logs, anonymised; set C, perturbations with
    known answers - replayed as that player through this package, every
    tab drawn and checked (specsim.py). One line: "per-spec simulation:
    S of 40 specs, F fixtures, all pass". A spec with no fixture is
    printed as not simulated and never counted as passed. Calibration
    (set B) is printed as not run until the --fresh build cache carries
    each log's lifecycle; it is never counted as passed either.

    A failure blocks: ruling 7.2 ships each item only when the per-spec
    simulation passes for every simulated spec. A prediction under rule
    7: the owner's files and screenshots still decide the real client.
    """
    here = os.path.dirname(os.path.abspath(__file__))
    fx = os.path.join(here, "spec_fixtures")
    if not os.path.exists(os.path.join(fx, "MANIFEST.txt")):
        advisory("per-spec simulation NOT run - no fixtures",
                 "py make_spec_fixtures.py --logs \"<WoW>/Logs/WoWCombatLog-*.txt\" --out spec_fixtures "
                 "--sv <character Hindsight.lua> --specdata <addon>/SpecData.lua")
        return
    if not os.path.exists(os.path.join(here, "specsim.py")):
        advisory("per-spec simulation NOT run - specsim.py not beside this script")
        return
    report = os.path.join(tempfile.mkdtemp(prefix="hindsight_sim_"), "specsim.txt")
    # 1.10.4, ruling 14.16d: a new reference runs every set A fixture twice under Lua 5.4
    r, to = run([sys.executable, os.path.join(here, "specsim.py"), os.path.abspath(addon_dir),
                 "--fixtures", fx, "--repeat-set-a" if new_reference else "--repeat-sample", "--out", report],
                TIMEOUT_SIM, cwd=here)
    if to:
        blocker("per-spec simulation TIMED OUT after %ds" % TIMEOUT_SIM)
        return
    if r is None:
        advisory("per-spec simulation NOT run - Python could not start it")
        return
    lines = (r.stdout or "").splitlines()
    head = next((l for l in lines if l.startswith("per-spec simulation:")), None)
    if head is None:
        blocker("per-spec simulation did not report", ((r.stderr or "").strip().splitlines() or [""])[-1][:200])
        return
    report_simulation(lines, r.returncode)
    calib = next((l for l in lines if l.startswith("calibration (set B)")), None)
    rep_line = next((l for l in lines if l.startswith("second run identical:")), "")
    if rep_line:
        (note if "yes" in rep_line else blocker)("per-spec simulation " + rep_line)
    # 1.10.3 T7 (ruling 9.2): the second run under Lua 5.4, where a table
    # is walked in a different order on every run. A difference there is an
    # order (or a figure) the addon leaves to table iteration; it blocks.
    report_second_run_54(lines)
    # set B is its own check (check_calibration, ruling 14.17)
    del calib
    shutil.rmtree(os.path.dirname(report), ignore_errors=True)


TIMEOUT_COACH = 600


def check_coach(addon_dir):
    """THE COACH ON EVERY SET A PULL (release 1, task 4; owner, task 5).

    coach_report.py replays the 96 set A fixtures through this package and
    asks NS.Coach() what to work on. It blocks if any pull returns no item,
    says "I don't know", "not compared" or "too few", or has a title over
    8 words or a proof with more than two numbers. The headline rung of
    each pull is printed as a note.
    """
    here = os.path.dirname(os.path.abspath(__file__))
    fx = os.path.join(here, "spec_fixtures")
    if not os.path.isdir(os.path.join(fx, "A")):
        advisory("coach report NOT run - no set A fixtures")
        return
    if not os.path.exists(os.path.join(here, "coach_report.py")):
        advisory("coach report NOT run - coach_report.py not beside this script")
        return
    r, to = run([sys.executable, os.path.join(here, "coach_report.py"), os.path.abspath(addon_dir),
                 "--fixtures", fx], TIMEOUT_COACH, cwd=here,
                encoding="utf-8", errors="replace", env=dict(os.environ, PYTHONIOENCODING="utf-8"))
    if to:
        blocker("coach report TIMED OUT after %ds" % TIMEOUT_COACH)
        return
    if r is None:
        advisory("coach report NOT run - Python could not start it")
        return
    lines = (r.stdout or "").splitlines()
    head = next((l for l in lines if l.startswith("coach report:")), None)
    if head is None:
        blocker("coach report did not report", ((r.stderr or "").strip().splitlines() or [""])[-1][:200])
        return
    if r.returncode != 0:
        bad = [l.strip() for l in lines if l.startswith("FAIL") or l.startswith("      ")]
        blocker(head, "; ".join(bad[:6]))
        return
    note(head)


def print_status():
    """One line per domain, above the verdict.

    PASS, FAIL and UNVERIFIED are three states, not two. A domain whose
    checks could not run is not passing - it is unknown - and the whole
    reason for this block is that "we could not run the test" must not
    read like "the test passed". The README already says a suite too
    awkward to run is a suite that does not exist; this says so at the
    only moment anyone is looking.
    """
    for dom, what in (("DATA", "reference artifact"),
                      ("STATIC", "package and tooling"),
                      ("RUNTIME", "harnesses and generator tests")):
        fails = [w for w, _d, dm in BLOCKERS if dm == dom]
        unrun = [w for w, _d, dm in ADVISORIES
                 if dm == dom and "NOT " in w]
        if fails:
            mark, word = "X", "FAIL       "
        elif unrun:
            mark, word = "?", "UNVERIFIED "
        else:
            mark, word = "+", "PASS       "
        extra = ""
        if fails:
            extra = "  (%d blocker%s)" % (len(fails),
                                          "" if len(fails) == 1 else "s")
        elif unrun:
            extra = "  (%s)" % unrun[0]
        print("  [%s] %s%-32s%s" % (mark, word, what, extra))
    print()


def main():
    global ARTIFACT
    args = parse_args(sys.argv[1:])
    target = args.target
    ARTIFACT = target
    d, tmp = find_addon(target)
    if not d:
        print(f"no Hindsight.toc found under {target}")
        sys.exit(2)

    print("=" * 62)
    print("HINDSIGHT RELEASE GATE")
    print("=" * 62)
    print(f"  artifact  {target}")
    print()

    try:
        domain("STATIC")
        # Pre-flight: nothing below may read a file that is not there.
        if not check_toc_files(d):
            domain("STATIC")
            check_package(d)
            domain("STATIC")
            check_lua(d)
            domain("DATA")
            check_split(d)
            domain("DATA")
            check_data(d)
            domain("DATA")
            check_reference_history(d, args.previous, args.build_log)
            domain("DATA")
            new_ref = check_new_reference(d, args.previous, args.build_log)
            check_heroic_log(d, args.heroic_build_log, new_ref)
            check_cast_rule(d)
            check_version_bumped(d)
            if new_ref and args.previous:
                check_reference_rows(d, args.previous)
            domain("DATA")
            check_capability(d)
            domain("STATIC")
            check_media(d)
            domain("STATIC")
            check_pyflakes()
            domain("RUNTIME")
            check_suites(d)
            domain("RUNTIME")
            check_simulation(d, new_ref)
            domain("RUNTIME")
            check_coach(d)
            domain("RUNTIME")
            check_calibration(d, new_ref)
            domain("STATIC")
            check_tooling_package(os.path.dirname(os.path.abspath(__file__)))
    finally:
        if tmp:
            shutil.rmtree(tmp, ignore_errors=True)

    for n, _dom in NOTES:
        print(f"  ok    {n}")
    print()

    if ADVISORIES:
        print(f"  ADVISORY ({len(ADVISORIES)}) - known, contained, ships if you say so")
        for w, d2, _dom in ADVISORIES:
            print(f"    {w}")
            if d2:
                print(f"        {d2}")
        print()

    if BLOCKERS:
        print(f"  BLOCKERS ({len(BLOCKERS)})")
        for w, d2, _dom in BLOCKERS:
            if w:
                print(f"    {w}")
            if d2:
                print(f"        {d2}")
        print()
        print("=" * 62)
        print_status()
        print("BLOCKED")
        print("=" * 62)
        sys.exit(1)

    print("=" * 62)
    print_status()
    skipped = [w for w, _d, _dom in ADVISORIES if "NOT " in w]
    if skipped:
        print("RELEASE READY  (with checks skipped - see ADVISORY above)")
    else:
        print("RELEASE READY")
    print("=" * 62)
    print()
    print("  Machine checks are done. In the game, in this order:")
    print("    /reload")
    print("    /hind selftest        16 checks, expect 0 failed")
    print("    /hind                 open it; Overview reads sensibly")
    print("    BUILD                 names your hero tree + parse count")
    print("    EXECUTION             cast rates plausible, no foreign spells")
    print("    SURVIVAL              deaths listed, timeline readable")
    print("    /hind demo key        panels look intentional without real data")
    print("    /hind demo off")
    print()
    print("  Then one real pull, reopen, and check the numbers moved.")


if __name__ == "__main__":
    main()
