#!/usr/bin/env python3
"""Stamp and verify the reference artifact's checksum.

Every discrepancy report about the reference data so far has begun with
two people looking at different files. The 39-bucket finding was the
clearest case: a reviewer counted 202 hero buckets in an artifact that
has 212, and the first hour went into reconciling an interpretation
rather than an identity. A checksum makes "which file did you inspect?"
answerable in one line.

THE CANONICAL FORM
------------------
Stamping the file changes the file, so a naive hash of the bytes can
never match itself once written. The hash is therefore defined over the
artifact with its own stamp line REMOVED:

    canonical = every line of SpecData.lua except the one matching
                ^\\s*sha256 = "..."

That is verifiable before stamping and after, by anyone, without
knowing the order operations were performed in. It is also stable
against re-stamping: stamping twice produces the same digest.

WHAT IT DOES NOT DO
-------------------
This is an identity check, not a security measure. Anyone editing the
file can re-stamp it. It answers "is this the artifact I validated?",
which is the question that actually costs time.
"""
import argparse
import hashlib
import re
import sys
from pathlib import Path

STAMP = re.compile(r'^\s*sha256 = "[0-9a-f]*",?\s*$')
META = re.compile(r'^NS\.ReferenceMeta = \{\s*$')


def canonical_lines(text):
    """The artifact with any existing stamp line removed."""
    return [ln for ln in text.split("\n") if not STAMP.match(ln)]


def digest(text):
    body = "\n".join(canonical_lines(text))
    return hashlib.sha256(body.encode("utf-8")).hexdigest()


def stamp(text, sha):
    """Insert or replace the stamp as the first field of ReferenceMeta."""
    lines = canonical_lines(text)
    for i, ln in enumerate(lines):
        if META.match(ln):
            lines.insert(i + 1, '    sha256 = "%s",' % sha)
            return "\n".join(lines)
    raise SystemExit("NS.ReferenceMeta table not found - is this SpecData.lua?")


def read_stamp(text):
    for ln in text.split("\n"):
        m = STAMP.match(ln)
        if m:
            got = re.search(r'"([0-9a-f]*)"', ln)
            return got.group(1) if got else None
    return None


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("path", help="SpecData.lua")
    ap.add_argument("--verify", action="store_true",
                    help="check the stamp instead of writing one")
    ap.add_argument("--print", dest="show", action="store_true",
                    help="print the digest and exit")
    args = ap.parse_args()

    p = Path(args.path)
    if not p.exists():
        sys.exit("no such file: %s" % p)
    text = p.read_text(encoding="utf-8")
    want = digest(text)

    if args.show:
        print(want)
        return 0

    if args.verify:
        have = read_stamp(text)
        if have is None:
            print("UNSTAMPED  %s" % p.name)
            print("  computed  %s" % want)
            print("  run without --verify to stamp it")
            return 1
        if have != want:
            print("MISMATCH   %s" % p.name)
            print("  stamped   %s" % have)
            print("  computed  %s" % want)
            print("  the file has changed since it was stamped")
            return 1
        print("OK         %s" % p.name)
        print("  sha256    %s" % have)
        return 0

    out = stamp(text, want)
    p.write_text(out, encoding="utf-8", newline="\n")
    # Re-read and verify, because a stamp that does not verify is worse
    # than none: it would make every later comparison wrong in a way
    # that looks authoritative.
    back = p.read_text(encoding="utf-8")
    if read_stamp(back) != digest(back):
        sys.exit("stamp did not verify after writing - refusing to claim success")
    print("stamped    %s" % p.name)
    print("  sha256    %s" % want)
    return 0


if __name__ == "__main__":
    sys.exit(main())
