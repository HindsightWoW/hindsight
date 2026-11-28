#!/usr/bin/env python3
"""One parse per player, and a filter that never empties the cohort.

Rankings list parses, not people. A guild that killed a boss eleven
times can occupy most of a spec's top ten, and the reference then
describes one player's habits with the authority of ten. Every
confidence number in the addon is computed from that count, so
"15 reference players" has to mean fifteen people.

The second half matters as much as the first. Every filter here can
make a thin field thinner, and a cohort filtered down to two is worse
than an unfiltered cohort of eight. Each one declines to run rather
than empty the sample, and says so in the provenance.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import blueprint_fetch as bf

failed = 0


def check(label, got, want):
    global failed
    if got != want:
        failed += 1
        print("  FAIL %s: got %r, wanted %r" % (label, got, want))
    else:
        print("  ok   %-52s %s" % (label, got))


def entry(name="Someone", server="Ravencrest", guid=None, dur=300, code="abc",
          fight=1):
    e = {"name": name, "server": server, "duration": dur,
         "report": {"code": code, "fightID": fight}}
    if guid is not None:
        e["guid"] = guid
    return e


print("identity needs more than a name")
# The scar this file already carries: a Shaman and an Arcane Mage with
# the same name put Lava Burst into the Mage's profile.
check("name alone is not an identity",
      bf._entry_player({"name": "Bob"}), None)
check("name plus realm is",
      bf._entry_player({"name": "Bob", "server": "Ravencrest"}),
      "ns:bob@ravencrest")
check("a numeric id wins",
      bf._entry_player({"name": "Bob", "server": "X", "guid": 7}), "id:7")
check("same name, different realm, different people",
      bf._entry_player({"name": "Bob", "server": "A"})
      != bf._entry_player({"name": "Bob", "server": "B"}), True)
check("case does not create a second person",
      bf._entry_player({"name": "BOB", "server": "Ravencrest"}),
      bf._entry_player({"name": "bob", "server": "ravencrest"}))

print("one guild farming a boss does not become the reference field")
# Eleven parses, three players. Without deduplication this reports as
# a cohort of ten.
rows = ([entry(guid=1, fight=i) for i in range(5)]
        + [entry(guid=2, fight=i) for i in range(4)]
        + [entry(guid=3, fight=i) for i in range(2)])
kept, rep = bf.select_cohort(rows, keep=10)
check("kept", len(kept), 3)
check("unique players", rep["uniquePlayers"], 3)
check("duplicates recorded", rep["dropped"]["duplicate_player"], 8)

print("distinct players are all kept")
rows = [entry(guid=i, fight=1) for i in range(12)]
kept, rep = bf.select_cohort(rows, keep=10)
check("kept", len(kept), 10)
check("unique players", rep["uniquePlayers"], 10)
check("nothing dropped as duplicate",
      "duplicate_player" in rep.get("dropped", {}), False)

print("the best-ranked parse of a player is the one kept")
# Entries arrive in rank order, so the first occurrence is the one the
# ranking already selected for.
rows = [entry(guid=9, fight=100), entry(guid=9, fight=200),
        entry(guid=8, fight=300)]
kept, _ = bf.select_cohort(rows, keep=5)
check("first occurrence wins", kept[0]["report"]["fightID"], 100)

print("an unidentifiable parse is kept, and counted as unchecked")
# Recorded OUTSIDE `dropped`, because it was not dropped. Provenance
# that files a kept parse under "dropped" describes something that did
# not happen.
# Dropping every anonymous parse would thin the cohort hardest on the
# fights where anonymity is most common.
rows = [{"name": "A", "report": {"code": "x", "fightID": 1}, "duration": 300}
        for _ in range(6)]
kept, rep = bf.select_cohort(rows, keep=5)
check("kept", len(kept), 5)
check("counted as unidentified", rep["unidentified"], 6)
check("unique players reported as zero", rep["uniquePlayers"], 0)

print("deduplication never empties a thin cohort")
# Two players, three parses, asking for three. Deduplicating leaves two,
# below what was asked for - but two real players still beat three rows
# from two people, so dedupe applies whenever it can still fill `keep`.
rows = [entry(guid=1, fight=1), entry(guid=1, fight=2), entry(guid=2, fight=1)]
kept, rep = bf.select_cohort(rows, keep=3)
check("does not return duplicates padded to keep", len(kept), 2)
check("unique players", rep["uniquePlayers"], 2)

print("unfetchable parses go before they cost an API call")
rows = [entry(guid=1), {"name": "NoReport"}, entry(guid=2)]
kept, rep = bf.select_cohort(rows, keep=5)
check("kept", len(kept), 2)
check("recorded", rep["dropped"]["unfetchable"], 1)

print("provenance travels with the cohort")
# The report is written into the data, not logged, so a reader can see
# what the population was made from without re-running anything.
rows = [entry(guid=i) for i in range(4)]
_, rep = bf.select_cohort(rows, keep=3)
check("offered", rep["offered"], 4)
check("kept", rep["kept"], 3)
check("policy version present", isinstance(rep.get("policy"), int), True)

print("the provenance survives consensus and reaches the artifact")
# Four fields have now been computed correctly and then lost between
# select_cohort and the emitted file, because consensus() rebuilds
# profiles field by field. select_cohort's own docstring claimed the
# report was "written into the data" while the shipped artifact
# contained zero occurrences of it. This pins the whole chain.
acc = {
    "Priest:Shadow": {
        "samples": 15, "castSamples": 9,
        "cohort": {"policy": 3, "offered": 30, "kept": 15,
                   "uniquePlayers": 15},
        "nodes": {"112839": 15, "112841": 14},
        "cpm": {"8092": [6.0] * 9},
        # consensus() reads these unconditionally, so a fixture that
        # omits them fails on a KeyError rather than on the thing being
        # tested.
        "class": "Priest", "spec": "Shadow", "role": "dps",
        "loadouts": {}, "hero": {}, "enchants": {}, "gems": {},
        "items": {}, "runs": 15, "seen": set(),
    },
}
ref = bf.consensus(acc, min_samples=2)
prof = ref.get("Priest:Shadow") or {}
check("cohort survives consensus", "cohort" in prof, True)
check("unique player count survives",
      (prof.get("cohort") or {}).get("uniquePlayers"), 15)

lua = bf.emit_lua(ref)
check("and reaches the emitted Lua", "cohort" in lua, True)
check("with the count in it", "uniquePlayers" in lua, True)

print("%s test_cohort_unique (%d failures)"
      % ("PASSED" if failed == 0 else "FAILED", failed))
sys.exit(1 if failed else 0)
