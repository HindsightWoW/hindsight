#!/usr/bin/env python3
"""Realm slug normalisation.

A live build logged:

    [HTTP 400] .../characters/profile?region=eu&realm=cho%E2%80%99gall
    {"message":"Failed to find realm cho’gall in region eu"}

WCL returns realm names with the TYPOGRAPHIC apostrophe (U+2019). The
old slug stripped only the ASCII one, so every apostrophe realm lost
its loadout string silently - the run completed, the data was just
thinner than it looked. Accented realms had the same problem.
"""
import unicodedata

import os
import sys
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from blueprint_fetch import realm_slug
import blueprint_fetch as bf

CASES = [
    # the exact failure from the build log, both apostrophe forms
    ("Cho\u2019gall", "chogall"),
    ("Cho'gall", "chogall"),
    # other apostrophe realms that were failing the same way
    ("Kel\u2019Thuzad", "kelthuzad"),
    ("Mal\u2019Ganis", "malganis"),
    ("Zul\u2019jin", "zuljin"),
    ("Drak\u2019thul", "drakthul"),
    ("Anub\u2019arak", "anubarak"),
    ("Al\u2019Akir", "alakir"),
    # accents decompose rather than being sent through
    ("\u00c9onar", "eonar"),
    ("\u00c1rea 52", "area-52"),
    ("Malfurion", "malfurion"),
    # spaces and parentheses
    ("Twisting Nether", "twisting-nether"),
    ("Argent Dawn", "argent-dawn"),
    ("Aggra (Portugu\u00eas)", "aggra-portugues"),
    ("Burning Blade", "burning-blade"),
    # a slug handed back in is unchanged (idempotent)
    ("chogall", "chogall"),
    ("twisting-nether", "twisting-nether"),
    # NON-LATIN SCRIPTS MUST SURVIVE INTACT.
    #
    # Blanket accent-stripping invented realms that do not exist:
    # Cyrillic "\u0439" is "\u0438" + combining breve, so "\u0420\u0435\u0432\u0443\u0449\u0438\u0439 \u0444\u044c\u043e\u0440\u0434" was sent to the
    # wire as "\u0440\u0435\u0432\u0443\u0449\u0438\u0438-\u0444\u044c\u043e\u0440\u0434". Hangul was exploded into
    # Jamo by NFKD, turning a canonical name non-canonical.
    ("\u0420\u0435\u0432\u0443\u0449\u0438\u0439 \u0444\u044c\u043e\u0440\u0434", "\u0440\u0435\u0432\u0443\u0449\u0438\u0439-\u0444\u044c\u043e\u0440\u0434"),
    ("\uc544\uc988\uc0e4\ub77c", "\uc544\uc988\uc0e4\ub77c"),
    ("\ud558\uc774\uc798", "\ud558\uc774\uc798"),
    # degenerate input must not raise
    (None, None),
    ("", None),
    ("   ", None),
]


def main():
    failed = 0
    for src, want in CASES:
        got = realm_slug(src)
        ok = got == want
        if not ok:
            failed += 1
        # ascii() not %r: repr() leaves non-ASCII intact, so this line
        # crashed under capture on a cp1252 console - the very failure
        # this test exists to characterise.
        print("  %s %-30s -> %-22s want %s"
              % ("ok " if ok else "FAIL", ascii(src), ascii(got), ascii(want)))

    # Every slug must be in composed form. Decomposed output is how the
    # Hangul regression reached the wire.
    for src, _ in CASES:
        got = realm_slug(src)
        if got is None:
            continue
        if got != unicodedata.normalize("NFC", got):
            print("  FAIL not NFC-composed: %s -> %s"
                  % (ascii(src), ascii(got)))
            failed += 1

    # The function must never invent a realm name. Anything non-ASCII
    # has to come back byte-identical to what went in (lowercased),
    # since only the override table may translate it.
    for src in ("\u0420\u0435\u0432\u0443\u0449\u0438\u0439 \u0444\u044c\u043e\u0440\u0434", "\uc544\uc988\uc0e4\ub77c"):
        got = realm_slug(src)
        expect = unicodedata.normalize("NFC", src).lower().replace(" ", "-")
        if got != expect:
            print("  FAIL mangled non-Latin: %s -> %s want %s"
                  % (ascii(src), ascii(got), ascii(expect)))
            failed += 1

    print("the slug now comes from Warcraft Logs, not from the name")
    # Raider.IO indexes Korean, Russian, Chinese and Taiwanese realms by
    # their ENGLISH slug. No normalisation derives "azshara" from
    # "\uc544\uc988\uc0e4\ub77c", and the last build logged that warning hundreds of
    # times and lost the loadout every time. A hand-typed table was the
    # alternative, and the comment above it was right to refuse: a wrong
    # entry matching another real realm silently attributes a stranger's
    # build to the reference. worldData.server(id:) answers it directly.
    class FakeWCL(bf.WCL):
        def __init__(self, slug):
            super().__init__("i", "s")
            self._slug, self.calls = slug, 0

        def gql(self, q, variables=None):
            self.calls += 1
            return {"data": {"worldData": {"server": {"slug": self._slug}}}}

    w = FakeWCL("azshara")
    if w.server_slug(1234) != "azshara":
        print("  FAIL slug not read from the API"); failed += 1
    if w.server_slug(1234) != "azshara" or w.calls != 1:
        print("  FAIL slug not cached"); failed += 1
    if w.server_slug(None) is not None:
        print("  FAIL a bad id should ask nothing"); failed += 1
    # The derivation still runs as a cross-check and must stay silent
    # while doing so.
    if bf.realm_slug("\uc544\uc988\uc0e4\ub77c", quiet=True) != "\uc544\uc988\uc0e4\ub77c":
        print("  FAIL quiet derivation changed"); failed += 1
    print("  ok  authoritative slug, cached, quiet cross-check")

    print("the slug query is valid against the schema")
    # The fake client overrides gql, so the QUERY STRING was the one
    # untested part - and it shipped malformed. "region" is an object
    # type in this schema, selecting it bare is an error, and a whole
    # build ran with every lookup failing and falling back: 107 GraphQL
    # errors, 234 lost loadouts, and no summary line to say so.
    #
    # This walks the real schema dump: every field selected on Server
    # must exist and must be a scalar, because the query selects no
    # sub-fields. A field added to the query later that needs a
    # sub-selection fails here before it fails in a six-hour run.
    import json as _json
    import re as _re
    _src = open("blueprint_fetch.py", encoding="utf-8").read()
    _m = _re.search(r'q = """query\(\$id: Int!\) \{ worldData \{ server\(id: \$id\) \{'
                    r'([^}]*)\}', _src)
    if not _m:
        print("  FAIL could not find the server_slug query"); failed += 1
    else:
        _fields = _m.group(1).split()
        _schema = _json.load(open("wcl_schema.json"))
        _server = {}
        def _walk(o):
            if isinstance(o, dict):
                if o.get("name") == "Server" and o.get("fields"):
                    for f in o["fields"]:
                        t = f.get("type") or {}
                        while t.get("ofType"):
                            t = t["ofType"]
                        _server[f["name"]] = t.get("kind")
                for v in o.values():
                    _walk(v)
            elif isinstance(o, list):
                for v in o:
                    _walk(v)
        _walk(_schema)
        _bad = [f for f in _fields
                if _server.get(f) not in ("SCALAR", "ENUM")]
        if _bad:
            print("  FAIL non-scalar or unknown field(s) in the slug query: "
                  + ", ".join(_bad))
            failed += 1
        else:
            print("  ok  every selected field is a scalar ("
                  + ", ".join(_fields) + ")")

    print("REALM SLUG TESTS " + ("PASSED" if failed == 0
                                 else "%d FAILED" % failed))
    raise SystemExit(0 if failed == 0 else 1)


if __name__ == "__main__":
    main()
