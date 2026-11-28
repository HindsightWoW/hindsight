#!/usr/bin/env python3
"""1.10.3 T9 (ruling 009, section 10): the docs describe 1.10.3, not 1.10.2.

A removal-and-presence check on the text, which WORKING_RULES allows for
docs: DECISIONS records 009 with the amendment and the chair's own words;
UI_PRINCIPLES' colour table has gold for "outside top players' range" and
no green; the lead and fold rules are written down; READERS.md exists with
1.7's columns; the changelog carries 1.7's reader line word for word.
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DOCS = os.path.join(HERE, "..", "docs")
if not os.path.exists(os.path.join(DOCS, "DECISIONS.md")):
    print("skipped: private docs not in this checkout")
    sys.exit(0)
failed = 0


def check(name, cond, got=None):
    global failed
    if cond:
        print("  ok    " + name)
    else:
        failed += 1
        print("  FAIL  %s%s" % (name, "" if got is None else "  (got %r)" % (got,)))


def read(name):
    p = os.path.join(DOCS, name)
    return open(p, encoding="utf-8").read() if os.path.exists(p) else ""


READER_LINE = ("The first card on each tab says one thing in a sentence. If one read to you as a grade or an "
               "instruction, or you couldn't tell what it compares, tell me which tab and what it said.")

print("DECISIONS 009")
dec = read("DECISIONS.md")
d9 = dec[dec.find("## 009"):] if "## 009" in dec else ""
check("records 009", bool(d9))
check("009 records the amendment to 007 section 5, 008 ruling 5 and 006's not-funded list",
      all(x in d9 for x in ("007", "008 ruling 5", "006")), None)
check("009 quotes the chair", "Lets crank out a major visual overhaul." in d9 and
      "The goal being an easily understandable ui" in d9)
check("009 keeps 'one reader, the author'", "one reader, the author" in d9)
check("009 keeps the gate on interpretive sentences", "interpret" in d9)

print("UI_PRINCIPLES: colour, leads, folds")
ui = read("UI_PRINCIPLES.md")
table = ui[ui.find("| Colour | Meaning |"):]
table = table[:table.find("\n\n")] if "\n\n" in table else table
check("the colour table names gold as outside top players' range",
      re.search(r"\| Gold \|[^\n]*outside top players' range", table, re.I) is not None, table[:400])
check("no green row in the colour table", "Green" not in table, table[:400])
check("coral is deaths, violet is controls",
      re.search(r"\| Coral \|[^\n]*death", table, re.I) is not None and re.search(r"\| Violet \|[^\n]*control", table, re.I) is not None)
check("the lead rules: one card, closed templates, 8 in 10, the one-cast rule",
      all(x in ui for x in ("closed set", "8 in 10", "one cast", "180 s")))
check("the fold rules: names what it hides, never a caveat, persists",
      all(x in ui for x in ("names what it hides", "never hides a caveat", "persist")))
check("no line still says 'in line' is green", "Kill, or in line" not in ui)

print("READERS.md")
rd = read("READERS.md")
check("exists, with 1.7's columns", all(x in rd for x in ("date", "source", "template", "what the reader said")),
      rd[:200])
check("with 1.7's four outcomes", all(x in rd for x in ("restated correctly", "read as a grade",
                                                         "read as an instruction", "confused")))
check("silence is not evidence", "Silence is not evidence" in rd)

print("the changelog")
cl = read("CHANGELOG-1.10.3.md")
check("exists", bool(cl))
check("carries 1.7's reader line word for word", READER_LINE in cl)
check("coaching voice: no 'wrong', 'bad' or 'fix' as a verdict",
      not re.search(r"\b(wrong|bad|fix|fixes|fixed)\b", cl, re.I), re.findall(r"\b(wrong|bad|fix|fixes|fixed)\b", cl, re.I))
check("Preservation's gap row stays off, and says why", "Preservation" in cl and "gap" in cl)

print("DOCS 1.10.3 %s" % ("PASSED" if failed == 0 else "FAILED (%d)" % failed))
sys.exit(1 if failed else 0)
