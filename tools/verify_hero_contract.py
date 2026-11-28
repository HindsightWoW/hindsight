"""Audit the Hero-segmented data contract in a generated SpecData.lua.

verify_specdata.py is the release gate: syntax, names, contamination,
stamps. It counts hero buckets but never looks inside them, so a build
could emit 167 buckets that are structurally empty and still report
SAFE TO INSTALL.

This is the deeper audit. It reads only - it never writes - and it
reports concrete failures, not opinions. Silence on a field means that
field is present and plausible everywhere it should be.

Run:  py verify_hero_contract.py [path]

Exit 0 = contract holds. Non-zero = concrete failures listed.
"""
import re
import sys
from collections import defaultdict

HEALER_SPECS = {
    "Priest:Discipline", "Priest:Holy", "Paladin:Holy", "Druid:Restoration",
    "Shaman:Restoration", "Monk:Mistweaver", "Evoker:Preservation",
}


def read(path):
    with open(path, encoding="utf-8", errors="replace") as fh:
        return fh.read()


def blocks(text, opener_re):
    """Yield (header_match, body) using brace matching. A lazy regex
    stops at the first '}' and silently truncates nested tables, which
    is precisely how an auditor ends up passing a broken file."""
    for m in re.finditer(opener_re, text):
        i, depth = m.end(), 1
        while i < len(text) and depth:
            ch = text[i]
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
            i += 1
        yield m, text[m.end():i - 1]


def _key(field):
    """Match both `field =` and `["field"] =`."""
    return rf'(?:\b{field}\s*=|\[\s*"{field}"\s*\]\s*=)'


def num(body, field):
    m = re.search(_key(field) + r"\s*([\d.]+)", body)
    return float(m.group(1)) if m else None


def has_table(body, field):
    m = re.search(_key(field) + r"\s*\{", body)
    if not m:
        return False
    i, depth = m.end(), 1
    while i < len(body) and depth:
        if body[i] == "{":
            depth += 1
        elif body[i] == "}":
            depth -= 1
        i += 1
    return len(body[m.end():i - 1].strip()) > 0


def strip_table(body, field):
    """The body with a named table removed, so outer-scope lookups
    cannot accidentally read an inner value."""
    m = re.search(_key(field) + r"\s*\{", body)
    if not m:
        return body
    i, depth = m.end(), 1
    while i < len(body) and depth:
        if body[i] == "{":
            depth += 1
        elif body[i] == "}":
            depth -= 1
        i += 1
    return body[:m.start()] + body[i:]


def nodes_max(bucket_body):
    """The largest count in a bucket's `nodes` histogram, or None."""
    m = re.search(_key("nodes") + r"\s*\{", bucket_body)
    if not m:
        return None
    i, depth = m.end(), 1
    while i < len(bucket_body) and depth:
        if bucket_body[i] == "{":
            depth += 1
        elif bucket_body[i] == "}":
            depth -= 1
        i += 1
    vals = [int(v) for v in
            re.findall(r"\]\s*=\s*(\d+)", bucket_body[m.end():i - 1])]
    return max(vals) if vals else None


def outer_only(body):
    """The profile's OWN fields: every nested table removed, not just a
    named one.

    strip_table("heroes") was not enough and the failure it produced
    looked exactly like a data bug. `samples` is a field name at three
    depths - the profile's player count, `firstUse[id].samples`, and
    `phases[id].samples` - and the emitter sorts fields
    alphabetically, so firstUse arrives ~5 KB before the profile's own
    `samples =`. A plain search for the first match therefore read a
    firstUse cohort size (6) and called it the spec total, then
    reported every bucket sum above it: 24 fabricated "bucket players
    exceed spec total" failures against a file where the real total was
    15 and nothing exceeded anything.

    That is the same mistake this file's own comment warned about one
    level up. Naming the one table that collided was a fix for the
    instance; removing all of them is a fix for the class.
    """
    out, depth, i, n = [], 0, 0, len(body)
    while i < n:
        ch = body[i]
        if ch == '"':                       # skip strings whole: a brace
            j = i + 1                       # inside one is not structure
            while j < n and body[j] != '"':
                j += 2 if body[j] == "\\" else 1
            if depth == 0:
                out.append(body[i:j + 1])
            i = j + 1
            continue
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
        elif depth == 0:
            out.append(ch)
        i += 1
    return "".join(out)


def hero_buckets(profile_body):
    """The buckets inside a profile's `heroes = { {...}, {...} }`."""
    m = re.search(_key("heroes") + r"\s*\{", profile_body)
    if not m:
        return None
    i, depth, start = m.end(), 1, m.end()
    while i < len(profile_body) and depth:
        if profile_body[i] == "{":
            depth += 1
        elif profile_body[i] == "}":
            depth -= 1
        i += 1
    inner = profile_body[start:i - 1]
    out, j = [], 0
    while j < len(inner):
        if inner[j] == "{":
            d, k = 1, j + 1
            while k < len(inner) and d:
                if inner[k] == "{":
                    d += 1
                elif inner[k] == "}":
                    d -= 1
                k += 1
            out.append(inner[j + 1:k - 1])
            j = k
        else:
            j += 1
    return out


def build_ids(bucket_body):
    """The entry ids inside a bucket's topBuild."""
    m = re.search(_key("topBuild") + r"\s*\{", bucket_body)
    if not m:
        return set()
    i, depth = m.end(), 1
    while i < len(bucket_body) and depth:
        if bucket_body[i] == "{":
            depth += 1
        elif bucket_body[i] == "}":
            depth -= 1
        i += 1
    return {int(x) for x in re.findall(r'(?:\be\s*=|\[\s*"e"\s*\]\s*=)\s*(\d+)',
                                       bucket_body[m.end():i - 1])}


def table_text(body, field):
    """Raw text of a named table, for identity comparison between
    buckets. Comparing rendered text is crude but it is exactly what
    catches a generator that copied the parent profile into every
    child - which is the failure this cannot afford to miss."""
    m = re.search(_key(field) + r"\s*\{", body)
    if not m:
        return None
    i, depth = m.end(), 1
    while i < len(body) and depth:
        if body[i] == "{":
            depth += 1
        elif body[i] == "}":
            depth -= 1
        i += 1
    return re.sub(r"\s+", "", body[m.end():i - 1])


def sig_ids(bucket_body):
    m = re.search(_key("sig") + r"\s*\{([^}]*)\}", bucket_body)
    if not m:
        return set()
    return {int(x) for x in re.findall(r"\d+", m.group(1))}


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else "SpecData.lua"
    try:
        text = read(path)
    except OSError as e:
        print(f"cannot read {path}: {e}")
        sys.exit(2)

    print(f"auditing {path}  ({len(text) / 1024 / 1024:.1f} MB)\n")

    fails = defaultdict(list)
    blend_hits = defaultdict(list)
    wrong_hero_label = "topBuild carries the OTHER hero's entries"
    profiles = segmented = buckets_seen = 0
    healer_segmented = healer_specs_seen = 0

    for m, body in blocks(text, r'\["([A-Za-z ]+):([A-Za-z ]+)"\]\s*=\s*\{'):
        # "Class:Spec" is not unique to a profile. ReferenceMeta's
        # spellRelations table is keyed the same way, so this scanner
        # counted relation tables as profiles and reported 760 where the
        # population is 720. verify_specdata.py already hit this and
        # moved to content-based identification; this file never got the
        # same fix.
        #
        # The contract itself was unharmed - relation tables carry no
        # heroes, so every hero assertion still held - but "profiles
        # checked" is the number the release gate prints as evidence,
        # and a count nobody can reconcile against the artifact is worse
        # than printing none. Someone diagnosing a generation problem
        # would have trusted it.
        if not re.search(r"\b(samples|castSamples|spec)\s*=", body[:400]):
            continue
        cls, spec = m.group(1), m.group(2)
        key = f"{cls}:{spec}"
        profiles += 1
        bl = hero_buckets(body)
        if key in HEALER_SPECS:
            healer_specs_seen += 1
        if bl is None:
            continue                      # unsegmented is legitimate
        segmented += 1

        # ONE BUCKET IS LEGITIMATE WHEN ITS TREE IS DECLARED (2026-09-27).
        # majority_tree_split emits a lone bucket for a field that is
        # mostly one tree, and consensus() keeps it only when subTree
        # comes from trait data. Requiring two here would refuse the
        # install of every build made since. An undeclared lone bucket
        # is still a failure: inference alone never earns one.
        lone_ok = (len(bl) == 1
                   and num(outer_only(bl[0]), "subTree") is not None)
        if len(bl) < 2 and not lone_ok:
            fails["heroes with fewer than two buckets"].append(
                f"{key} has {len(bl)} (a lone bucket must declare subTree)")
            continue

        # Read the spec's OWN fields from the body with the heroes
        # table removed. `heroes` sorts before `samples` in the emitted
        # output, so a plain search found the first bucket's count and
        # called it the spec total - then reported the buckets as
        # exceeding it. Scoping beats ordering luck.
        outer = strip_table(body, "heroes")
        own = outer_only(body)
        spec_samples = num(own, "samples")
        spec_cast = num(own, "castSamples")
        spec_has_opener = has_table(outer, "opener")
        spec_has_overheal = has_table(outer, "overheal")

        sigs, sample_sum, cast_sum = [], 0, 0
        build_by_bucket = {}
        for bi, b in enumerate(bl):
            buckets_seen += 1
            tag = f"{key} bucket {bi}"

            # DEPTH 0 OF THE BUCKET, for the same reason as the spec.
            #
            # A bucket carries firstUse and overheal, both of which have
            # a nested `samples`, and both sort before the bucket's own
            # `samples` in the emitted output. num() takes the first
            # match, so this read a firstUse cohort size and called it
            # the bucket's player count - 6 where the real figure was
            # 11 - and then reported the bucket for having fewer players
            # than its own node histogram.
            #
            # That produced every "bucket nodes exceed declared players"
            # and every "cast parses exceed players" failure in this
            # file. The generator was right; the auditor was reading the
            # wrong number. Third instance of this exact trap: spec
            # level, then here, and the comment above records the first.
            b_own = outer_only(b)
            s = num(b_own, "samples")
            cs = num(b_own, "castSamples")
            if not s:
                fails["bucket missing player count"].append(tag)
            else:
                sample_sum += s
            if not cs:
                fails["bucket missing cast count"].append(tag)
            else:
                cast_sum += cs
            if s and cs and cs > s:
                fails["cast parses exceed players"].append(
                    f"{tag}: {cs} casts from {s} players")

            # THE BUCKET AUDITS ITSELF. `nodes` is a histogram over this
            # bucket's members - entry id to how many of them took it -
            # so no count in it can exceed the member count the bucket
            # declares. When it does, `samples` was measured over a
            # different (smaller) population than the evidence beside
            # it, and every "N of 15" the addon draws from that bucket
            # is quoting a denominator nothing else in the file agrees
            # with. Both numbers are derived from one tally in one loop,
            # so they cannot disagree in a single consistent run; a
            # disagreement means the file was not built by one.
            nmax = nodes_max(b)
            if s and nmax and nmax > s:
                fails["bucket nodes exceed declared players"].append(
                    f"{tag}: {s} players declared, node held by {nmax}")

            sig = sig_ids(b)
            if not sig:
                fails["bucket missing sig (addon cannot match it)"].append(tag)
            sigs.append(sig)

            if not has_table(b, "cpm"):
                fails["bucket missing cpm"].append(tag)
            if spec_has_opener:
                if not has_table(b, "openerAgree"):
                    fails["bucket missing openerAgree"].append(tag)
                if not num(b, "openerSamples") and not cs:
                    fails["bucket has no opener evidence count"].append(tag)
            if has_table(body, "trans") and not has_table(b, "trans"):
                fails["bucket missing trans (spec has one)"].append(tag)
            if not num(b, "runSeconds"):
                fails["bucket missing runSeconds"].append(tag)
            if spec_has_opener and not has_table(b, "opener"):
                fails["bucket missing opener (spec has one)"].append(tag)
            if not has_table(b, "topBuild"):
                fails["bucket missing topBuild (import string)"].append(tag)
            elif not re.search(_key("topBuildSource") + r'\s*"', b):
                fails["bucket has topBuild but no source"].append(tag)
            else:
                # The build must come from a parse that played THIS
                # tree. A build carrying the sibling's hero entries is
                # the exact bug the per-hero topBuild work fixed, and
                # the only way to prove it landed is to look.
                # Positive evidence only. "Contains none of its own
                # sig" can happen legitimately - a sig holds the
                # DISCRIMINATING entries, not every hero entry. What is
                # never legitimate is a build carrying the sibling's
                # exclusive entries, so the sibling comparison happens
                # after all buckets are read, below.
                build_by_bucket[bi] = build_ids(b)
            if key in HEALER_SPECS:
                if has_table(b, "overheal"):
                    healer_segmented += 1
                elif spec_has_overheal:
                    fails["healer bucket missing overheal"].append(tag)

        for bi, bids in build_by_bucket.items():
            for other, osig in enumerate(sigs):
                if other == bi or not bids or not osig:
                    continue
                stolen = bids & osig
                own = bids & (sigs[bi] or set())
                if stolen and not own:
                    fails[wrong_hero_label].append(
                        f"{key} bucket {bi}: build carries bucket {other}'s"
                        f" entries {sorted(stolen)[:3]}")

        for a in range(len(sigs)):
            for c in range(a + 1, len(sigs)):
                shared = sigs[a] & sigs[c]
                if shared:
                    fails["hero sigs overlap (matching is ambiguous)"].append(
                        f"{key}: buckets {a}/{c} share {sorted(shared)[:4]}")
                if sigs[a] and sigs[a] == sigs[c]:
                    fails["hero sigs identical (buckets are the same set)"].append(
                        f"{key}: buckets {a}/{c}")

        # Identical payloads across buckets. Two trees CAN coincide on a
        # single field, but identical cpm AND identical topBuild is the
        # signature of a generator that copied the parent profile into
        # every child rather than segmenting anything.
        for field in ("cpm", "topBuild", "opener"):
            texts = [table_text(b, field) for b in bl]
            present = [t for t in texts if t]
            if len(present) > 1 and len(set(present)) == 1:
                blend_hits[key].append(field)

        if spec_samples and sample_sum > spec_samples:
            fails["bucket players exceed spec total"].append(
                f"{key}: {sample_sum:.0f} vs {spec_samples:.0f}")
        if spec_cast and cast_sum > spec_cast:
            fails["bucket cast parses exceed spec total"].append(
                f"{key}: {cast_sum:.0f} vs {spec_cast:.0f}")

    unknown = sum(int(x) for x in re.findall(r"heroUnknown\s*=\s*(\d+)", text))

    def n(label):
        return len(fails.get(label, ()))

    print("HINDSIGHT SPEC DATA CONTRACT")
    print("=" * 46)
    print(f"  profiles checked          {profiles}")
    print(f"  hero-segmented profiles   {segmented}")
    print(f"  hero buckets              {buckets_seen}")
    print()
    print("  Buckets")
    print(f"    missing sig             {n('bucket missing sig (addon cannot match it)')}")
    print(f"    missing player count    {n('bucket missing player count')}")
    print(f"    missing cast count      {n('bucket missing cast count')}")
    print()
    print("  Execution")
    print(f"    missing cpm             {n('bucket missing cpm')}")
    print(f"    missing opener          {n('bucket missing opener (spec has one)')}")
    print(f"    missing openerAgree     {n('bucket missing openerAgree')}")
    print(f"    missing trans           {n('bucket missing trans (spec has one)')}")
    print(f"    missing runSeconds      {n('bucket missing runSeconds')}")
    print()
    print("  Build")
    print(f"    missing topBuild        {n('bucket missing topBuild (import string)')}")
    print(f"    missing source          {n('bucket has topBuild but no source')}")
    print(f"    build from wrong hero   {n(wrong_hero_label)}")
    print()
    print("  Healer")
    print(f"    healer specs            {healer_specs_seen}")
    print(f"    segmented overheal      {healer_segmented}")
    print(f"    missing hero overheal   {n('healer bucket missing overheal')}")
    print()
    print("  Population")
    print(f"    unknown-hero parses     {unknown}")
    print(f"    sigs overlapping        {n('hero sigs overlap (matching is ambiguous)')}")
    print(f"    identical payloads      {len(blend_hits)}")
    print()
    if blend_hits:
        print("  SUSPECTED BLENDING - buckets sharing identical data.")
        print("  Two trees can coincide on one field; identical cpm AND")
        print("  topBuild means the parent profile was copied into both.")
        for k2, flds in list(blend_hits.items())[:8]:
            print(f"    {k2}: {', '.join(flds)}")
        if len(blend_hits) > 8:
            print(f"    ... and {len(blend_hits) - 8} more")
        print()

    if profiles == 0:
        print("GUARD BROKEN: matched no profiles - the parser is wrong,")
        print("not the data. Do not read this run as a pass.")
        sys.exit(2)

    if segmented == 0:
        print("NO SEGMENTED DATA - the contract is absent, not satisfied.")
        print("A file with zero hero buckets cannot pass an audit of hero")
        print("buckets; reporting a pass here would be the same silent")
        print("success this tool exists to catch. Either the generator")
        print("emitted none, or this data predates segmentation.")
        sys.exit(1)

    hard_blend = [k2 for k2, f in blend_hits.items()
                  if "cpm" in f and "topBuild" in f]
    if hard_blend:
        fails["buckets share both cpm and topBuild (copied, not segmented)"] \
            .extend(hard_blend)

    if not fails:
        print("RESULT: PASS - no concrete failures found")
        return

    total = sum(len(v) for v in fails.values())
    print(f"RESULT: FAIL - {total} concrete failure(s)\n")
    for label in sorted(fails, key=lambda k: -len(fails[k])):
        rows = fails[label]
        print(f"  {label}  ({len(rows)})")
        for r in rows[:6]:
            print(f"      {r}")
        if len(rows) > 6:
            print(f"      ... and {len(rows) - 6} more")
        print()
    sys.exit(1)


if __name__ == "__main__":
    main()
