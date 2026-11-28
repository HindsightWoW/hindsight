#!/usr/bin/env python3
"""What the hero trees ARE, so an artifact can be measured against it.

Specs come from the API - `list_specs` asks gameData rather than
hardcoding, which is how Devourer and Augmentation arrived without a
code change. Hero trees never had an equivalent. They are discovered
from whichever sampled builds happen to contain them, so "204 hero
buckets" has never been comparable to a target, and "15% coverage" is a
ratio whose denominator nobody wrote down.

This is the denominator. 40 specs, each with exactly two hero trees.

Deliberately hardcoded, unlike specs. A wrong hero tree name is not a
missing row, it is a bucket attributed to the wrong population, and the
only way to catch that is to know the answer in advance. The table
self-checks on import against an invariant that would break if a tree
were mistyped or misfiled.

    py hero_trees.py                      # validate the table itself
    py hero_trees.py <SpecData.lua>       # coverage and contamination
"""

import os
import re
import sys

# class -> spec -> the two hero trees available to it.
HERO_TREES = {
    "Death Knight": {
        "Blood":  ["Deathbringer", "San'layn"],
        "Frost":  ["Deathbringer", "Rider of the Apocalypse"],
        "Unholy": ["San'layn", "Rider of the Apocalypse"],
    },
    "Demon Hunter": {
        "Havoc":     ["Aldrachi Reaver", "Void-Scarred"],
        "Vengeance": ["Aldrachi Reaver", "Annihilator"],
        "Devourer":  ["Void-Scarred", "Annihilator"],
    },
    "Druid": {
        "Balance":     ["Keeper of the Grove", "Elune's Chosen"],
        "Feral":       ["Wildstalker", "Druid of the Claw"],
        "Guardian":    ["Elune's Chosen", "Druid of the Claw"],
        "Restoration": ["Keeper of the Grove", "Wildstalker"],
    },
    "Evoker": {
        "Devastation":  ["Flameshaper", "Scalecommander"],
        "Preservation": ["Flameshaper", "Chronowarden"],
        "Augmentation": ["Scalecommander", "Chronowarden"],
    },
    "Hunter": {
        "Beast Mastery": ["Dark Ranger", "Pack Leader"],
        "Marksmanship":  ["Dark Ranger", "Sentinel"],
        "Survival":      ["Pack Leader", "Sentinel"],
    },
    "Mage": {
        "Arcane": ["Spellslinger", "Sunfury"],
        "Fire":   ["Frostfire", "Sunfury"],
        "Frost":  ["Frostfire", "Spellslinger"],
    },
    "Monk": {
        "Brewmaster": ["Master of Harmony", "Shado-Pan"],
        "Mistweaver": ["Conduit of the Celestials", "Master of Harmony"],
        "Windwalker": ["Conduit of the Celestials", "Shado-Pan"],
    },
    "Paladin": {
        "Holy":        ["Herald of the Sun", "Lightsmith"],
        "Protection":  ["Lightsmith", "Templar"],
        "Retribution": ["Herald of the Sun", "Templar"],
    },
    "Priest": {
        "Discipline": ["Oracle", "Voidweaver"],
        "Holy":       ["Archon", "Oracle"],
        "Shadow":     ["Archon", "Voidweaver"],
    },
    "Rogue": {
        "Assassination": ["Deathstalker", "Fatebound"],
        "Outlaw":        ["Fatebound", "Trickster"],
        "Subtlety":      ["Deathstalker", "Trickster"],
    },
    "Shaman": {
        "Elemental":   ["Farseer", "Stormbringer"],
        "Enhancement": ["Stormbringer", "Totemic"],
        "Restoration": ["Farseer", "Totemic"],
    },
    "Warlock": {
        "Affliction":  ["Hellcaller", "Soul Harvester"],
        "Demonology":  ["Diabolist", "Soul Harvester"],
        "Destruction": ["Diabolist", "Hellcaller"],
    },
    "Warrior": {
        "Arms":       ["Colossus", "Slayer"],
        "Fury":       ["Mountain Thane", "Slayer"],
        "Protection": ["Colossus", "Mountain Thane"],
    },
}

EXPECTED_SPECS = 40


def validate_table():
    """The table checks itself, because a typo here is silent.

    The invariant is structural, not a count: within a class, every hero
    tree is shared by EXACTLY TWO specs. Three specs and three trees,
    each tree in two of them; Druid has four and four. A mistyped name
    breaks it immediately - "San'Layn" beside "San'layn" gives two trees
    appearing once each - which a spec count or a total would not catch.
    """
    problems = []
    specs = sum(len(v) for v in HERO_TREES.values())
    if specs != EXPECTED_SPECS:
        problems.append("%d specs, expected %d" % (specs, EXPECTED_SPECS))

    for cls, byspec in sorted(HERO_TREES.items()):
        counts = {}
        for spec, trees in byspec.items():
            if len(trees) != 2:
                problems.append("%s %s has %d trees, expected 2"
                                % (cls, spec, len(trees)))
            if len(set(trees)) != len(trees):
                problems.append("%s %s lists a tree twice" % (cls, spec))
            for t in trees:
                counts[t] = counts.get(t, 0) + 1
        for tree, n in sorted(counts.items()):
            if n != 2:
                problems.append("%s: %s appears in %d spec(s), expected 2"
                                % (cls, tree, n))
    return problems


def solve_tree_ids(ids_by_spec):
    """Name every hero subtree id, using this table as the constraint.

    The artifact stores hero buckets as `subTree = 38` and a talent
    `sig`. Both numeric, no names anywhere - which is deliberate, and
    load-bearing: WCL mislabels at least one Demon Hunter tree, so a
    name taken from the API would be a name taken on trust. The ids are
    reliable; the names are not.

    They do not need to be. Every tree is shared by exactly two specs of
    its class, so the id common to Discipline and Shadow MUST be
    Voidweaver - there is no other tree those two share. One pairwise
    intersection names an id outright, and naming one id in a spec names
    the other by elimination, which names another spec's id, and so on.
    The table is the authority and the data supplies only numbers.

    Returns (names, predicted, conflicts):
      names      id -> "Class:Tree"
      predicted  "Class:Spec" -> [ids] for specs with no data whose
                 trees are both already known elsewhere
      conflicts  ids that resolved to more than one tree, which means
                 either the table is wrong or a bucket is contaminated
    """
    names, conflicts = {}, {}

    def assign(tree_id, cls, tree):
        label = "%s:%s" % (cls, tree)
        prev = names.get(tree_id)
        if prev and prev != label:
            # A contradiction is recorded and REFUSED, not overwritten.
            # Keeping the last write would turn a data fault into a
            # confidently wrong name, which is worse than a gap.
            #
            # It is also what makes this function terminate. Without the
            # refusal, two rules that disagree about one id each report
            # "changed" forever and the fixpoint loop never closes -
            # removing this guard does not fail a test, it hangs. Found
            # by mutation, at the cost of a stalled command.
            conflicts.setdefault(tree_id, set()).update([prev, label])
            return False
        names[tree_id] = label
        return prev != label

    for cls, byspec in HERO_TREES.items():
        specs = sorted(byspec)
        changed = True
        # BOUNDED. Each pass can only name ids it has not named, and a
        # class has at most four, so four passes is already generous -
        # the cap exists because an unbounded fixpoint loop in a build
        # tool is a hang waiting for the one input nobody tried. The
        # conflict guard is what currently prevents it; a mutation that
        # removed the guard did not fail a test, it stalled the command.
        # Two independent reasons to terminate is the right number.
        rounds = 0
        while changed and rounds < len(specs) * 2 + 4:
            rounds += 1
            changed = False

            # A tree shared by two specs is the id their sets share.
            # Only when the shared tree is unique to the pair and the
            # intersection is a single id; anything else is ambiguous
            # and left for elimination to settle.
            for i in range(len(specs)):
                for j in range(i + 1, len(specs)):
                    a, b = specs[i], specs[j]
                    ia = ids_by_spec.get(spec_key(cls, a), set())
                    ib = ids_by_spec.get(spec_key(cls, b), set())
                    common = set(ia) & set(ib)
                    shared = set(byspec[a]) & set(byspec[b])
                    if len(common) == 1 and len(shared) == 1:
                        if assign(next(iter(common)), cls, next(iter(shared))):
                            changed = True

            # Elimination. Two ids, one named, two trees, one named:
            # the leftovers pair up.
            for spec in specs:
                ids = sorted(ids_by_spec.get(spec_key(cls, spec), set()))
                trees = byspec[spec]
                if len(ids) != 2:
                    continue
                known = [names.get(x) for x in ids]
                have = [k.split(":", 1)[1] for k in known if k]
                if len(have) == 1:
                    unknown_id = ids[0] if known[0] is None else ids[1]
                    rest = [t for t in trees if t != have[0]]
                    if len(rest) == 1:
                        if assign(unknown_id, cls, rest[0]):
                            changed = True

    # A spec with no data whose two trees are both named elsewhere has a
    # known answer before it is fetched. That is a prediction the next
    # build can be checked against, which is worth more than a gap.
    by_label = {}
    for tree_id, label in names.items():
        by_label[label] = tree_id
    predicted = {}
    for cls, byspec in HERO_TREES.items():
        for spec, trees in byspec.items():
            key = spec_key(cls, spec)
            if ids_by_spec.get(key):
                continue
            got = [by_label.get("%s:%s" % (cls, t)) for t in trees]
            if all(g is not None for g in got):
                predicted[key] = sorted(got)

    return names, predicted, {k: sorted(v) for k, v in conflicts.items()}


def spec_key(cls, spec):
    """The artifact's profile key: "Class:Spec"."""
    return "%s:%s" % (cls, spec)


def all_spec_keys():
    return {spec_key(c, s) for c, byspec in HERO_TREES.items()
            for s in byspec}


def trees_for(key):
    """Hero trees for a "Class:Spec" key, or None if unknown."""
    cls, _, spec = key.partition(":")
    return HERO_TREES.get(cls, {}).get(spec)


def read_artifact(path):
    """Per-profile hero subtree ids, keyed by (encounter, spec).

    Buckets carry `subTree` and `sig`, both numeric. Nothing in the
    artifact names a hero tree, which is why an earlier version of this
    reader looked for `name = "..."` inside the heroes table and found
    zero buckets in a file the gate reports 212 for.

    Profiles are bounded by the NEXT profile opener rather than by a
    fixed window - the heroes table is one very long line and a window
    of 40 lines found nothing while a window of 400 would reach into
    the following profile.
    """
    with open(path, encoding="utf-8", errors="replace") as fh:
        lines = fh.read().split("\n")

    prof_re = re.compile(r'^\s*\["([A-Za-z \'-]+):([A-Za-z \'-]+)"\] = \{')
    starts = [(n, "%s:%s" % (m.group(1), m.group(2)))
              for n, ln in enumerate(lines)
              for m in [prof_re.match(ln)] if m]

    profiles, seen = [], set()
    for idx, (n, key) in enumerate(starts):
        end = starts[idx + 1][0] if idx + 1 < len(starts) else len(lines)
        blob = "\n".join(lines[n:end])
        # Content check: "Class:Spec" also keys ReferenceMeta's
        # spellRelations, which carries no heroes. Counting those as
        # profiles made verify_hero_contract report 760 where 720 exist.
        if not re.search(r"\b(samples|castSamples|appearances)\s*=", blob):
            continue
        seen.add(key)
        ids = {int(x) for x in re.findall(r'\["subTree"\]\s*=\s*(\d+)', blob)}
        # CAST SAMPLES PER BUCKET, not per profile.
        #
        # --cast-samples is a total, not a per-tree budget, so on a
        # spec split 25/25 every cast log can land in one bucket: build
        # scored for both trees, execution for one. Paired by ORDER
        # because each bucket emits its keys alphabetically, so
        # castSamples always precedes subTree within the same bucket.
        casts = [int(x) for x in
                 re.findall(r'\["castSamples"\]\s*=\s*(\d+)', blob)]
        subs = [int(x) for x in
                re.findall(r'\["subTree"\]\s*=\s*(\d+)', blob)]
        buckets = list(zip(subs, casts)) if len(subs) == len(casts) else []
        profiles.append((key, ids, buckets))
    return profiles, seen


def report(path):
    profiles, seen = read_artifact(path)
    expected = all_spec_keys()
    problems = 0

    ids_by_spec = {}
    for key, ids, _b in profiles:
        ids_by_spec.setdefault(key, set()).update(ids)

    print("\n%s" % path)
    print("  profiles                %d" % len(profiles))
    print("  spec keys               %d of %d" % (len(seen), len(expected)))

    missing = sorted(expected - seen)
    if missing:
        problems += len(missing)
        print("  MISSING SPECS (%d): %s" % (len(missing), ", ".join(missing)))
    unknown = sorted(seen - expected)
    if unknown:
        problems += len(unknown)
        print("  SPECS NOT IN THE TABLE (%d) - new, or renamed: %s"
              % (len(unknown), ", ".join(unknown)))

    # More than two distinct ids for a spec means a bucket is attributed
    # to a tree that spec cannot have. verify_specdata checks
    # cross-CLASS spells; nothing has ever checked this, which is the
    # same error one level finer and invisible to a spell check.
    over = {k: sorted(v) for k, v in ids_by_spec.items() if len(v) > 2}
    if over:
        problems += len(over)
        print("  SPECS WITH MORE THAN TWO TREES (%d):" % len(over))
        for k, v in sorted(over.items()):
            print("      %-28s %s" % (k, v))

    names, predicted, conflicts = solve_tree_ids(ids_by_spec)
    print("  subtree ids named       %d of %d"
          % (len(names), len(expected) * 2))
    if conflicts:
        problems += len(conflicts)
        print("  IDS RESOLVING TO TWO TREES (%d) - table wrong or bucket"
              " contaminated:" % len(conflicts))
        for tid, labels in sorted(conflicts.items()):
            print("      %-6s %s" % (tid, " / ".join(labels)))
    if predicted:
        print("  ids predicted for specs with no data: %d" % len(predicted))

    # THE INVARIANT THE ROADMAP ASKS FOR.
    #
    # Every spec in this table has hero trees, so a profile with no
    # identifiable tree can never be scored on hero talents - and today
    # that surfaces as a silent "not scored" a user has to report.
    # Counted rather than listed: at 15% coverage the list is most of
    # the file, and a warning nobody can read is not a warning.
    blind = [k for k, ids, _b in profiles if not ids]
    single = [k for k, ids, _b in profiles if len(ids) == 1]
    both = [k for k, ids, _b in profiles if len(ids) >= 2]
    print("  hero coverage           %d of %d profiles have both trees"
          " (%.0f%%)" % (len(both), len(profiles),
                         100.0 * len(both) / max(len(profiles), 1)))
    print("                          %d have one tree, %d have none"
          % (len(single), len(blind)))

    # A DOUBLE-EMIT IS NOT A HEALTHY FILE AND MUST NOT READ AS ONE.
    #
    # This reported "no problems" on the 97 MB artifact: 1360 profiles,
    # which is exactly 2 x 680, and 0 of 80 ids named. Those two numbers
    # together are impossible in a real build - every spec duplicated by
    # the `__acc_` cache keys leaking into the emit, and the duplicates
    # carrying no hero data. Each number alone is survivable, so the
    # check is the pair.
    #
    # `__acc_` is looked for directly as well, because it is the cause
    # rather than a symptom and costs one scan.
    # IDS PRESENT IS NOT THE SAME QUESTION AS IDS NAMED.
    #
    # This tested `not names` - the SOLVER's output - and so fired on a
    # single-spec artifact whose buckets carried perfectly good subTree
    # ids, because naming needs two specs of a class to intersect
    # against. It reported a healthy Devourer build with both trees
    # split 25/25 as a problem.
    #
    # The real defect is ids missing from the FILE, so that is what is
    # checked. Naming is reported separately and is not a fault.
    _any_ids = any(ids for _, ids, _b in profiles)
    if profiles and not _any_ids:
        problems += 1
        print("  NO SUBTREE ID IN %d PROFILES - the hero buckets carry"
              " no subTree, which a real build always has"
              % len(profiles))
    elif _any_ids and not names and len(seen) < 2:
        print("  (ids present but unnamed: naming needs two specs of a"
              " class to intersect against, and this artifact has %d"
              " spec%s)" % (len(seen), "" if len(seen) == 1 else "s"))
    if len(seen) and len(profiles) % len(seen) == 0:
        per_spec = len(profiles) // len(seen)
        if per_spec > 1 and not _any_ids:
            print("  %d profiles over %d specs is %d each with no hero"
                  " data at all - check for a double-emit"
                  % (len(profiles), len(seen), per_spec))
    with open(path, encoding="utf-8", errors="replace") as fh:
        head = fh.read(2_000_000)
    if "__acc_" in head:
        problems += 1
        print("  DOUBLE-EMIT: __acc_ cache keys are in the file. The"
              " emitter must filter __ keys at BOTH levels; one artifact"
              " shipped at 97 MB this way.")

    # A bucket with no cast log is scored on build and silent on
    # execution, which reads to the player as "not enough data" when the
    # truth is the budget went to the other tree.
    starved = [(k, sub) for k, _ids, bl in profiles for sub, n in bl
               if n == 0]
    withcast = [(k, sub, n) for k, _ids, bl in profiles for sub, n in bl
                if n > 0]
    # FIVE, because that is where cpmDist stops being emitted. A bucket
    # with one cast log is not "has cast data" - it is build compared
    # and execution silent, which is the starved case wearing a
    # disguise. "2 of 2" hid a 7-and-1 split.
    THIN = 5
    thin = [(k, sub, n) for k, sub, n in withcast if n < THIN]
    if starved or withcast:
        counts = sorted((n for _k, _s, n in withcast), reverse=True)
        print("  buckets with cast data    %d of %d%s"
              % (len(withcast), len(withcast) + len(starved),
                 ("   per bucket: " + ", ".join(str(c) for c in counts[:8]))
                 if counts else ""))
        if thin:
            print("  BUCKETS UNDER %d CAST LOGS (%d) - no distributions,"
                  " so execution is shown but not scored:" % (THIN, len(thin)))
            for k, sub, n in thin[:8]:
                print("      %-28s tree %-5s %d log%s"
                      % (k, sub, n, "" if n == 1 else "s"))
        if starved:
            print("  BUCKETS WITH ZERO CAST LOGS (%d) - build compares,"
                  " execution cannot:" % len(starved))
            for k, sub in starved[:8]:
                print("      %-28s tree %s" % (k, sub))

    print("  %s" % ("PROBLEMS: %d" % problems if problems else "no problems"))
    return problems


def main(argv):
    problems = validate_table()
    print("\nhero tree table")
    print("  classes %d   specs %d" % (
        len(HERO_TREES), sum(len(v) for v in HERO_TREES.values())))
    if problems:
        print("  TABLE IS WRONG:")
        for p in problems:
            print("      %s" % p)
        return 1
    print("  every tree appears in exactly two specs of its class")

    rc = 0
    for path in argv:
        if os.path.exists(path):
            if report(path):
                rc = 1
        else:
            print("  no such file: %s" % path, file=sys.stderr)
            rc = 2
    return rc


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
