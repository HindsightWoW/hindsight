#!/usr/bin/env python3
"""What the packaged zip holds (release 1, task 9c).

The release workflow packages the addon with the BigWigs packager, from
.pkgmeta: the repo's addon/Hindsight folder becomes the zip's one folder,
Hindsight/, without the paths .pkgmeta ignores. The packager runs only in
CI, on a pushed tag, so this builds the same zip here, offline, and checks
it before anything is tagged:

  - every file the toc loads is in it, the shared data file and all 13
    class files among them
  - the full data files (SpecData.lua, SpecData_Heroic.lua) are not: the
    tools read them, the game never does
  - nothing but Hindsight/ is at the top
  - every file in Media/ (the addon's art, task 10) is in it

    py package_check.py [repo root]           check, print the zip's size
    py package_check.py [repo root] --keep Z  also write the zip to Z

It never reads a file outside the addon folder except .pkgmeta.
"""
import argparse
import fnmatch
import io
import os
import sys
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import split_specdata as ss  # noqa: E402


def read_pkgmeta(path):
    """{'package-as': str, 'move-folders': {src: dst}, 'ignore': [paths]}
    from the small subset of YAML .pkgmeta uses."""
    out = {"package-as": None, "move-folders": {}, "ignore": []}
    section = None
    with open(path, encoding="utf-8") as fh:
        for raw in fh:
            line = raw.split("#", 1)[0].rstrip()
            if not line.strip():
                continue
            if not line.startswith((" ", "\t")):
                key, _, val = line.partition(":")
                section = key.strip()
                if section == "package-as":
                    out["package-as"] = val.strip()
                continue
            item = line.strip()
            if section == "ignore" and item.startswith("- "):
                out["ignore"].append(item[2:].strip().strip("\"'"))
            elif section == "move-folders" and ":" in item:
                src, _, dst = item.partition(":")
                out["move-folders"][src.strip()] = dst.strip()
    return out


def ignored(rel, patterns):
    """A repo-relative path (forward slashes) that .pkgmeta leaves out."""
    for p in patterns:
        p = p.rstrip("/")
        if rel == p or rel.startswith(p + "/") or fnmatch.fnmatch(rel, p):
            return True
    return False


def build(repo):
    """(zip bytes, [names in it], meta): the zip the packager would make
    from the addon folder."""
    meta = read_pkgmeta(os.path.join(repo, ".pkgmeta"))
    pkg = meta["package-as"] or "Hindsight"
    # move-folders: "Hindsight/addon/Hindsight: Hindsight" - the source is
    # under the package's own folder name, the repo path after it
    src_rel = None
    for src, dst in meta["move-folders"].items():
        if dst == pkg and src.startswith(pkg + "/"):
            src_rel = src[len(pkg) + 1:]
    src_rel = src_rel or "addon/Hindsight"
    src = os.path.join(repo, *src_rel.split("/"))
    buf = io.BytesIO()
    names = []
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        for dp, dn, fn in os.walk(src):
            dn.sort()
            for f in sorted(fn):
                p = os.path.join(dp, f)
                rel_in = os.path.relpath(p, src).replace(os.sep, "/")
                if ignored(src_rel + "/" + rel_in, meta["ignore"]):
                    continue
                name = pkg + "/" + rel_in
                z.write(p, name)
                names.append(name)
    return buf.getvalue(), names, meta


def check(repo):
    """(problems, notes, size in bytes)."""
    problems, notes = [], []
    data, names, meta = build(repo)
    pkg = meta["package-as"] or "Hindsight"
    inside = {n[len(pkg) + 1:] for n in names if n.startswith(pkg + "/")}
    tops = sorted({n.split("/", 1)[0] for n in names})
    if tops != [pkg]:
        problems.append("the zip's top level is not just %s/: %s" % (pkg, ", ".join(tops)))
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        toc = z.read(pkg + "/Hindsight.toc").decode("utf-8", "replace") if pkg + "/Hindsight.toc" in names else ""
    listed = [ln.strip() for ln in toc.splitlines()
              if ln.strip() and not ln.lstrip().startswith("#") and ln.strip().lower().endswith((".lua", ".xml"))]
    if not listed:
        problems.append("the zip has no Hindsight.toc, or it loads nothing")
    missing = [f for f in listed if f not in inside]
    if missing:
        problems.append("the toc loads files the zip does not hold: " + ", ".join(missing))
    for f in ss.SPLIT_FILES:
        if f not in inside:
            problems.append("the zip does not hold %s" % f)
        if f not in listed:
            problems.append("the toc does not load %s" % f)
    for f in ss.FULL_FILES:
        if f in inside:
            problems.append("the zip holds the full data file %s: add addon/Hindsight/%s to .pkgmeta's ignore" % (f, f))
        if f in listed:
            problems.append("the toc loads the full data file %s" % f)
    # the addon's art (task 10): every file in Media/ ships
    src = os.path.join(repo, "addon", "Hindsight", "Media")
    media = sorted(f for f in (os.listdir(src) if os.path.isdir(src) else []) if os.path.isfile(os.path.join(src, f)))
    in_zip = sorted(n.split("/", 2)[2] for n in names if n.startswith(pkg + "/Media/"))
    if not media:
        problems.append("there is no Media folder in the addon: the art does not ship")
    missing_media = [f for f in media if f not in in_zip]
    if missing_media:
        problems.append("the zip leaves out Media files: " + ", ".join(missing_media))
    elif media:
        notes.append("the zip holds Media/, all %d files: %s" % (len(media), ", ".join(media)))
    # the look's font (task 10c) ships with its licence, or not at all
    fonts = [f for f in media if f.lower().endswith((".ttf", ".otf"))]
    if fonts:
        lic = [f for f in in_zip if f.lower().endswith("-ofl.txt") or f.upper() == "OFL.TXT"]
        if not lic:
            problems.append("the zip holds fonts (%s) without their licence (Media/Outfit-OFL.txt)" % ", ".join(fonts))
        else:
            notes.append("the fonts ship with their licence: %s, %s" % (", ".join(fonts), ", ".join(lic)))
    if not problems:
        notes.append("the zip holds the shared data file and all %d class files, and not the full file"
                     % (len(ss.SPLIT_FILES) - 1))
    notes.append("zip %.2f MB, %d files" % (len(data) / 1024 / 1024, len(names)))
    return problems, notes, len(data), data


def main(argv=None):
    ap = argparse.ArgumentParser(description="check what the packaged zip holds")
    ap.add_argument("repo", nargs="?", default=os.path.dirname(HERE))
    ap.add_argument("--keep", help="also write the zip here")
    a = ap.parse_args(argv)
    if not os.path.exists(os.path.join(a.repo, ".pkgmeta")):
        print("no .pkgmeta in " + a.repo)
        return 2
    problems, notes, _size, data = check(a.repo)
    if a.keep:
        with open(a.keep, "wb") as fh:
            fh.write(data)
    for n in notes:
        print("  ok   " + n)
    for p in problems:
        print("  FAIL " + p)
    print("PACKAGE " + ("PASSED" if not problems else "FAILED"))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
