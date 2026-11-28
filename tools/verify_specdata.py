"""Verify a generated SpecData.lua without needing a Lua interpreter.

Why this exists: the checks that actually inspect the data file were
written to shell out to `lua`, which is not installed on Windows. They
printed "(skipped)" and then "TESTS PASSED" - a guard that silently
does nothing and reports success is worse than no guard, because it
buys false confidence. Every check here is pure Python and fails loudly
if it cannot do its job.

Run:  py verify_specdata.py [path]      (defaults to SpecData.lua)
Exit code 0 = safe to install. Anything else = do not install.
"""
import re
import sys

# Spells only one class can cast. Not exhaustive - it does not need to
# be. It needs to catch a profile that has absorbed a different class's
# rotation, and any one of these is enough to prove that happened.
CLASS_EXCLUSIVE = {
    "Evoker":       [356995, 361469, 358267, 359073, 357208, 433874, 361469],
    "Priest":       [8092, 335467, 589, 32379, 34914, 341263],
    "Warlock":      [348, 17962, 29722, 30108, 316099],
    "Mage":         [30455, 11366, 108853, 116],
    "Death Knight": [49020, 55090, 47541, 43265],
    "Rogue":        [185763, 196819, 27576, 1329],
    "Druid":        [8921, 192081, 5221, 33917, 8936],
    "Monk":         [100780, 107428, 115175, 116670, 101546],
    "Paladin":      [408385, 415388, 53600, 24275],
    "Hunter":       [34026, 193455, 19434, 217200],
    "Shaman":       [188196, 188389, 51505, 61882],
    "Warrior":      [12294, 184367, 23922, 1464],
    "Demon Hunter": [204255, 162794, 198013, 191427],
}


def read(path):
    with open(path, encoding="utf-8", errors="replace") as fh:
        return fh.read()


def profiles(text):
    """Yield (class, spec, body) for every profile block, using brace
    matching rather than a regex for the closing brace - nested tables
    make a lazy regex silently truncate the body, which would let
    contamination inside `heroes` slip past."""
    for m in re.finditer(r'\["([A-Za-z ]+):([A-Za-z ]+)"\]\s*=\s*\{', text):
        cls, spec = m.group(1), m.group(2)
        i, depth = m.end(), 1
        while i < len(text) and depth:
            ch = text[i]
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
            i += 1
        body = text[m.end():i - 1]
        # "Class:Spec" is no longer unique to a profile. ReferenceMeta's
        # spellRelations table is keyed the same way, so this matcher
        # counted 36 relation tables as profiles and reported 716 where
        # 17 encounters x 40 specs is 680. The contamination check was
        # unharmed - those blocks hold spell ids and no class names -
        # but the COUNT is what the release gate prints as evidence, and
        # a number nobody can reconcile is worse than no number.
        #
        # Identified by content rather than by key, because the key is
        # exactly the thing that stopped being distinctive.
        if not re.search(r"\b(samples|castSamples|spec)\s*=", body[:400]):
            continue
        yield cls, spec, body


def check_python_repr(text):
    """Python dict repr inside the Lua. This shipped once and made the
    whole file unparseable, which stops the addon loading entirely."""
    bad = []
    for m in re.finditer(r"'\d+':\s*[\d.]", text):
        bad.append(text[max(0, m.start() - 40):m.start() + 40].replace("\n", " "))
    if re.search(r"\{\s*'", text):
        bad.append("table opening with a single-quoted key")
    return bad


def check_balance(text):
    o, c = text.count("{"), text.count("}")
    return [] if o == c else [f"unbalanced braces: {o} open, {c} close"]


def check_contamination(text):
    seen, bad = 0, []
    for cls, spec, body in profiles(text):
        seen += 1
        ids = {int(x) for x in re.findall(r'\["(\d+)"\]\s*=\s*[\d.]', body)}
        for other, spells in CLASS_EXCLUSIVE.items():
            if other == cls:
                continue
            hit = sorted(ids & set(spells))
            if hit:
                bad.append(f"{cls}:{spec} carries {other} spell(s) {hit}")
    if seen == 0:
        bad.append("GUARD BROKEN: matched no profiles at all")
    return seen, bad


def check_names(text):
    """No character name in a source field. Real names shipped twice -
    once because only one of the two fields was covered, once because
    "realm" mode kept the name and dropped the realm. Both times the
    file looked fine by every other measure."""
    bad, seen = [], 0
    for m in re.finditer(r'(loadoutSource|topBuildSource)\s*=\s*"([^"]*)"', text):
        seen += 1
        val = m.group(2)
        if not (val.startswith("a top ") or val.startswith("a parse from ")):
            bad.append(f'{m.group(1)} = "{val}"')
    if seen == 0:
        bad.append("GUARD BROKEN: found no source fields to check")
    return seen, bad


def check_stamps(text):
    bad = []
    for field in ("generated", "season", "encounters"):
        if not re.search(rf"{field}\s*=", text):
            bad.append(f"ReferenceMeta is missing {field}")
    ids = re.findall(r'__name = "(\d+)"', text)
    if ids:
        bad.append(f"encounters named by raw id: {ids[:5]}")
    return bad


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else "SpecData.lua"
    try:
        text = read(path)
    except OSError as e:
        print(f"cannot read {path}: {e}")
        sys.exit(2)

    print(f"verifying {path}  ({len(text) / 1024 / 1024:.1f} MB)\n")

    # Sanity on the ARTIFACT, before any check on its contents. A file
    # this small is not a season's reference data, and auditing it
    # produces confident findings about something nobody will ship.
    import re as _re
    m_enc = _re.search(r"encounters\s*=\s*(\d+)", text)
    n_enc = int(m_enc.group(1)) if m_enc else 0
    if len(text) < 2 * 1024 * 1024 or n_enc < 5:
        print("  !! This does not look like a shipped build:")
        print(f"     {len(text) / 1024 / 1024:.1f} MB, {n_enc} encounters.")
        print("     A season's data is several MB across 15+ encounters.")
        print("     Check you are verifying the file you think you are -")
        print("     a stale copy in the working directory will be audited")
        print("     just as thoroughly as a real one.")
        print()
    failures = []

    for label, found in (
        ("Python repr leaked into the Lua", check_python_repr(text)),
        ("brace balance", check_balance(text)),
        ("data stamps", check_stamps(text)),
    ):
        if found:
            failures.extend(found)
            print(f"  FAIL  {label}")
            for f in found[:5]:
                print(f"          {f}")
        else:
            print(f"  ok    {label}")

    nseen, names = check_names(text)
    if names:
        failures.extend(names)
        print(f"  FAIL  character names in source fields ({nseen} checked)")
        for f in names[:5]:
            print(f"          {f}")
        if len(names) > 5:
            print(f"          ... and {len(names) - 5} more")
    else:
        print(f"  ok    no character names ({nseen} source fields checked)")

    seen, contam = check_contamination(text)
    if contam:
        failures.extend(contam)
        print(f"  FAIL  cross-class contamination ({seen} profiles scanned)")
        for f in contam[:10]:
            print(f"          {f}")
        if len(contam) > 10:
            print(f"          ... and {len(contam) - 10} more")
    else:
        print(f"  ok    no cross-class contamination ({seen} profiles scanned)")

    # PROFILES with hero data, and BUCKETS within them. These are
    # different numbers and the label used to claim the first was the
    # second, which sent two people chasing a phantom regression: 218
    # declared subTree keys against a reported "109 hero buckets" reads
    # as two subTrees per bucket, which is impossible. It was 109
    # profiles holding 218 buckets.
    heroes = len(re.findall(r"heroes = \{", text))
    buckets = len(re.findall(r'\["castSamples"\]', text))
    subtrees = len(re.findall(r'\["subTree"\] = \d+', text))
    runsec = len(re.findall(r"runSeconds", text))
    print(f"\n  profiles with hero data: {heroes}   buckets: {buckets}"
          f"   declaring a subTree: {subtrees}   runSeconds fields: {runsec}")

    print()
    if failures:
        print(f"NOT SAFE TO INSTALL - {len(failures)} problem(s)")
        sys.exit(1)
    print("SAFE TO INSTALL")


if __name__ == "__main__":
    main()
