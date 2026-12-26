#!/usr/bin/env python3
"""The addon's hand-kept lists, read from addon/Hindsight/GameLists.lua
(task 16): specs, defensives, group tools, items, raid buffs, the tank
mitigation lists, SITUATIONAL and the utility list.

The addon loads that file as NS.GameLists; the generators read the same
file here, so the two can't disagree. The file is one Lua table literal
(NS.GameLists = { ... }), which this reads with a small parser: numbers,
strings, true and false, [key] = value, name = value and list items;
comments are skipped.

    load(addon=ADDON) -> dict      every list, Lua tables as dicts/lists
    defensive_ids(addon) -> set    class, racial and group defensives

Stdlib only; offline.
"""
import re
from pathlib import Path

ADDON = Path(__file__).resolve().parent.parent / "addon" / "Hindsight"
FILE = "GameLists.lua"

_TOKEN = re.compile(r"""
    (?P<ws>\s+)
  | (?P<comment>--\[(?P<eq>=*)\[.*?\](?P=eq)\]|--[^\n]*)
  | (?P<num>-?0x[0-9a-fA-F]+|-?\d+(?:\.\d+)?)
  | (?P<str>"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')
  | (?P<name>[A-Za-z_][A-Za-z0-9_]*)
  | (?P<sym>[{}\[\]=,;])
""", re.S | re.X)


def _tokens(text):
    pos, out = 0, []
    while pos < len(text):
        m = _TOKEN.match(text, pos)
        if not m:
            raise ValueError("GameLists.lua: can't read %r" % text[pos:pos + 30])
        pos = m.end()
        k = m.lastgroup
        if k in ("ws", "comment", "eq"):
            continue
        out.append((k, m.group(k)))
    return out


def _scalar(kind, v):
    if kind == "num":
        return int(v, 16) if "x" in v.lower() else (float(v) if "." in v else int(v))
    if kind == "str":
        return re.sub(r"\\(.)", r"\1", v[1:-1])      # plain text only: \" and \\ 
    if v == "true":
        return True
    if v == "false":
        return False
    if v == "nil":
        return None
    raise ValueError("GameLists.lua: a name where a value goes: %s" % v)


def _value(toks, i):
    kind, v = toks[i]
    if (kind, v) != ("sym", "{"):
        return _scalar(kind, v), i + 1
    i += 1
    keyed, items = {}, []
    while toks[i] != ("sym", "}"):
        if toks[i] == ("sym", "["):
            key, i = _value(toks, i + 1)
            assert toks[i] == ("sym", "]") and toks[i + 1] == ("sym", "="), "GameLists.lua: [key] = value"
            keyed[key], i = _value(toks, i + 2)
        elif toks[i][0] == "name" and toks[i + 1] == ("sym", "=") and toks[i][1] not in ("true", "false", "nil"):
            keyed[toks[i][1]], i = _value(toks, i + 2)
        else:
            x, i = _value(toks, i)
            items.append(x)
        if toks[i] in (("sym", ","), ("sym", ";")):
            i += 1
    if keyed and items:
        for n, x in enumerate(items, 1):
            keyed[n] = x
        return keyed, i + 1
    return (keyed if keyed or not items else items), i + 1


def load(addon=ADDON):
    """every list in GameLists.lua, as Python values"""
    text = (Path(addon) / FILE).read_text(encoding="utf-8")
    m = re.search(r"NS\.GameLists\s*=\s*\{", text)
    if not m:
        raise ValueError("GameLists.lua: no NS.GameLists = { ... }")
    toks = _tokens(text[m.end() - 1:])
    out, _ = _value(toks, 0)
    return out


def defensive_ids(addon=ADDON):
    """the class, racial and group defensives, as one set of spell ids"""
    g = load(addon)
    out = set()
    for ids in g["defensives"].values():
        out.update(ids)
    out.update(g["racials"])
    out.update(g["externals"])
    return out
