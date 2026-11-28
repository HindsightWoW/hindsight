"""No unconditional chat output on a path the player did not ask for.

THE BUG THIS EXISTS FOR.

MM_Core grew three chat levels and a Note() helper that respects them,
and the comment above Note states the rule correctly: if the player did
not type a command and nothing is broken, it belongs in the panel. Eight
call sites never got converted and kept calling Print directly, so they
fired on "quiet", which is the default. The worst of them was one line
per death - in a key, where you die to trash, which is hundreds of lines
across an evening into the frame the player is running the group from.

None of the existing suites could see it. Print and Note have the same
signature from Lua's point of view and both are correct code; the defect
is only that a particular call site chose the wrong one, which is a fact
about WHERE the call is, not about what it does.

So this checks location. Functions listed in AUTOMATIC below run from
event handlers and timers - nobody typed anything to reach them - and
may not call Print at all. Everything they want to say goes through
Note(msg, level), which is exactly the choice the levels were added to
give the player.

WHAT IS DELIBERATELY STILL ALLOWED, and why it is not in the list:

  the error handler        something IS broken, which is the one case
                           quiet still prints
  command handlers         the player typed it; answering is the point
  the login banner         one line per session, and it carries the
                           version and data age people paste into bug
                           reports
  the Advanced Combat
  Logging notice           changes a CVar on their client once, ever

An exemption is claimed AT THE CALL SITE, with `-- ungated:` and a
reason, in the comment block directly above the Print. Keeping it there rather than in a
list inside this file means the justification is in front of whoever
next edits that code, and a site that stops deserving it is obvious
where an entry in a distant allowlist would not be.

Run: python3 test_chat_gating.py   (or pytest, or via release_gate.py,
which discovers every test_*.py beside it and sets HINDSIGHT_DIR)
"""

import os
import re
import sys
from pathlib import Path

# Functions reached only from events, timers and the combat log. The
# player did not ask to be here, so nothing in them may print
# unconditionally. Add a function to this list when it becomes automatic
# - that is cheaper than rediscovering this bug from a forum post.
AUTOMATIC = [
    "StartPull",
    "EndPull",
    "StartRun",
    "EndRun",
    "OnChallengeCompleted",
    "OnPlayerDead",
    "ResumeOrFileActive",
    "MaybeAutoLog",
]

FUNC_START = re.compile(r"^(?:local\s+)?function\s+(?:NS\.)?([A-Za-z_]\w*)\s*\(")
# Print("..."), NS.Print(...), and Print(string.format(...)) all count.
# Note( does not, and neither does a line that only mentions Print in a
# comment - hence the comment strip below.
BAD_CALL = re.compile(r"(?<![.\w])(?:NS\.)?Print\s*\(")
# `-- ungated: <reason>`. The reason is not parsed; requiring one is the
# point, because an exemption nobody had to justify is an exemption
# nobody will revisit.
EXEMPT = re.compile(r"--\s*ungated:\s*\S")


def function_spans(lines):
    """Map function name -> (first line, last line), 1-based inclusive.

    Brace matching is not an option in Lua and a real parser is more
    than this needs: every function in this file starts at column 0 and
    ends at the next line that is exactly "end". That is a property of
    the file's own style, so the check asserts it rather than assuming
    it - a nested definition or an indented `end` would make the spans
    wrong, and a silently wrong span is a test that passes for the
    wrong reason.
    """
    spans = {}
    open_name, open_at = None, None
    for i, raw in enumerate(lines, start=1):
        m = FUNC_START.match(raw)
        if m:
            # One-liners: `function NS.CharDB() return X end`. They open
            # and close on the same line, so they never reach the bare
            # `end` branch below and would otherwise be reported as an
            # unclosed function - which is how this check first failed
            # against the real file rather than against a fixture.
            if re.search(r"\bend\s*$", strip_comment(raw).rstrip()):
                spans[m.group(1)] = (i, i)
                continue
            if open_name is not None:
                # A top-level function began before the previous one
                # closed, so the "ends at a bare end" assumption above
                # no longer holds for this file.
                raise AssertionError(
                    f"{open_name} (line {open_at}) never closed at column 0 "
                    f"before {m.group(1)} opened at line {i}")
            open_name, open_at = m.group(1), i
        elif raw.rstrip("\n") == "end" and open_name is not None:
            spans[open_name] = (open_at, i)
            open_name, open_at = None, None
    return spans


def strip_comment(line):
    # Enough for this file: no long strings contain "--". A comment
    # mentioning Print must not fail the check, because the fix for
    # this bug is DOCUMENTED at several of the sites it touched.
    cut = line.find("--")
    return line if cut < 0 else line[:cut]


def check(path):
    lines = path.read_text(encoding="utf-8").splitlines(keepends=True)
    spans = function_spans(lines)

    missing = [name for name in AUTOMATIC if name not in spans]
    if missing:
        # A renamed or deleted function must not quietly stop being
        # checked. That is how an allowlist rots into decoration.
        print(f"FAIL: not found in {path.name}: {', '.join(missing)}")
        print("      renamed or removed - update AUTOMATIC, do not drop it")
        return 1

    failures = []
    for name in AUTOMATIC:
        start, end = spans[name]
        for n in range(start, end + 1):
            code = strip_comment(lines[n - 1])
            if not BAD_CALL.search(code):
                continue
            # An exemption claimed on this line, or anywhere in the
            # comment block immediately above it. Scanning the block
            # rather than a fixed number of lines is what lets the
            # reason be a paragraph - which is how every other decision
            # in this codebase is recorded, and a rule that only
            # accepted one line would push authors to write a worse
            # comment to satisfy a test.
            window = [lines[n - 1]]
            k = n - 1
            while k >= 1 and lines[k - 1].lstrip().startswith("--"):
                window.append(lines[k - 1])
                k -= 1
            if EXEMPT.search("".join(window)):
                continue
            failures.append((n, name, code.strip()))

    if failures:
        print(f"FAIL: {len(failures)} unconditional chat message(s) on an "
              f"automatic path in {path.name}")
        for n, name, code in failures:
            print(f"  {path.name}:{n}  in {name}()")
            print(f"      {code}")
        print()
        print("  These fire on 'quiet', which is the default, so the player")
        print("  cannot turn them off. Use Note(msg, \"normal\") for a pull")
        print("  result, or Note(msg, \"verbose\") for anything finer.")
        return 1

    exempt = sum(1 for n in range(1, len(lines) + 1)
                 if EXEMPT.search(lines[n - 1]))
    print(f"PASS: {len(AUTOMATIC)} automatic paths in {path.name} route all "
          f"chat output through Note()"
          + (f" ({exempt} documented exemption"
             f"{'' if exempt == 1 else 's'})" if exempt else ""))
    return 0


def locate():
    """The addon MM_Core.lua, found the way the rest of the suite finds it.

    HINDSIGHT_DIR first, because release_gate sets it to the package it
    is actually gating. Without that this searched next to itself, found
    nothing in the tooling folder, and PASSED on no file at all - the
    same failure mode test_lua_syntax already has a comment about,
    where an unavailable check reported success instead of saying it
    could not run.

    Then a walk for Hindsight.toc from the usual places, matching
    release_gate.find_addon: the toc is what makes a directory the
    addon, so it is what to look for.
    """
    env = os.environ.get("HINDSIGHT_DIR")
    if env:
        cand = Path(env) / "MM_Core.lua"
        if cand.exists():
            return cand
        # Told where to look and it was not there. Say so rather than
        # quietly searching somewhere else and gating the wrong copy.
        raise FileNotFoundError(f"HINDSIGHT_DIR={env} has no MM_Core.lua")

    here = Path(__file__).resolve().parent
    for base in (here, here / "Hindsight", here.parent,
                 here.parent / "Hindsight", Path.cwd(), Path.cwd() / "Hindsight"):
        if not base.is_dir():
            continue
        for root, _dirs, files in os.walk(base):
            if "Hindsight.toc" in files and "MM_Core.lua" in files:
                return Path(root) / "MM_Core.lua"
    return None


def test_chat_gating():
    """pytest entry point. The suite is run both ways - release_gate
    executes each file as a script, and there is a .pytest_cache in the
    tooling folder - so a file that only works one way is half a test."""
    path = locate()
    assert path is not None, "MM_Core.lua not found; set HINDSIGHT_DIR"
    assert check(path) == 0


def main():
    try:
        path = locate()
    except FileNotFoundError as exc:
        print(f"FAIL: {exc}")
        return 1
    if path is None:
        print("FAIL: MM_Core.lua not found. Set HINDSIGHT_DIR, or run this "
              "from a folder containing the addon.")
        return 1
    return check(path)


if __name__ == "__main__":
    sys.exit(main())
