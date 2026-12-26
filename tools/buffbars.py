#!/usr/bin/env python3
"""Buff bars from Warcraft Logs buff events (--timelines, Dec 25).

The cooldown timelines draw a bar for each of the player's own cooldowns
and defensives: from the buff's Apply to its real Remove. These read the
event list (the one a log's Buffs events view exports):

  * a bar starts at Apply Buff; Refresh Buff and Apply / Remove Buff Stack
    keep it going (a refresh is not a new bar); it ends at Remove Buff;
  * a shield ends at its real Remove, which can be early: the export says
    "Shield Strength: 0" (the API's removebuff carries absorb 0), and the
    bar is marked early;
  * a buff up before the first event (a Remove with no Apply) starts at 0;
    one still up at the end ends at the fight's end;
  * a buff another player cast on the player (the source isn't the player)
    is never one of the player's bars: it goes to a separate list of
    externals received, with who cast it.

Two inputs, one form: the API's events (dicts with timestamp, type,
abilityGameID, sourceID, targetID, absorb), and the owner's CSV export
(read_csv), where an ability is a name and a unit is a name. Offline:
stdlib only, no network.
"""
import csv
import re
from collections import Counter

# event types, the API's and the CSV export's
APPLY = {"applybuff", "apply buff"}
REFRESH = {"refreshbuff", "refresh buff", "applybuffstack", "apply buff stack",
           "removebuffstack", "remove buff stack"}
REMOVE = {"removebuff", "remove buff"}

_STACK = re.compile(r"^\[\d+\]\s+")                 # "[2]  Brainstorm"
_SHIELD = re.compile(r"\s+Shield Strength: (\d+)$")  # "Chi Cocoon Shield Strength: 0"


def clock_ms(s):
    """"00:27.801" or "1:02:03.5" -> milliseconds"""
    parts = [float(p) for p in str(s).strip().split(":")]
    sec = 0.0
    for p in parts:
        sec = sec * 60 + p
    return int(round(sec * 1000))


def read_csv(path):
    """(events, player) from a Buffs events export: "Time","Type","Ability",
    "Source → Target". The player is the unit most events are on."""
    events = []
    with open(path, encoding="utf-8-sig", newline="") as f:
        for row in csv.DictReader(f):
            st = row.get("Source → Target") or ""
            src, _, tgt = st.partition(" → ")
            name = _STACK.sub("", (row.get("Ability") or "").strip())
            absorb = None
            m = _SHIELD.search(name)
            if m:
                name, absorb = name[:m.start()], int(m.group(1))
            events.append({"timestamp": clock_ms(row.get("Time") or 0), "type": (row.get("Type") or "").strip().lower(),
                           "ability": name, "sourceID": src.strip(), "targetID": tgt.strip(), "absorb": absorb})
    player = Counter(e["targetID"] for e in events).most_common(1)
    return events, (player[0][0] if player else None)


def bars(events, player, start_ms=0, end_ms=None):
    """{"own": {ability: [[on ms, off ms, early], ...]},
        "ext": {ability: [[on ms, off ms, early, source], ...]}}
    on the fight's clock (ms from start_ms), in time order. ability is the
    event's abilityGameID, else its name; early is True when a shield's
    Remove says it broke (absorb 0). Only buffs on the player count."""
    open_, done = {}, []
    last = start_ms
    for e in sorted((e for e in events or () if isinstance(e, dict)), key=lambda e: e.get("timestamp") or 0):
        if e.get("targetID") != player:
            continue
        t = e.get("timestamp")
        if not isinstance(t, (int, float)):
            continue
        last = max(last, t)
        kind = str(e.get("type") or "").lower()
        aid = e.get("abilityGameID") or e.get("ability")
        key = (aid, e.get("sourceID"))
        if kind in APPLY:
            if key in open_:            # an Apply on a bar already up: the old one ended
                done.append((key, open_.pop(key), t, False))
            open_[key] = t
        elif kind in REFRESH:
            open_.setdefault(key, start_ms)     # up before the first event
        elif kind in REMOVE:
            on = open_.pop(key, start_ms)
            done.append((key, on, t, e.get("absorb") == 0))
    end = end_ms if end_ms is not None else last
    for key, on in open_.items():
        done.append((key, on, end, False))
    out = {"own": {}, "ext": {}}
    for (aid, src), on, off, early in sorted(done, key=lambda d: (d[1], str(d[0][0]))):
        row = [int(round(on - start_ms)), int(round(off - start_ms)), bool(early)]
        if src == player:
            out["own"].setdefault(aid, []).append(row)
        else:
            out["ext"].setdefault(aid, []).append(row + [src])
    return out


def seconds(bar):
    """a bar's length in seconds, to a tenth"""
    return round((bar[1] - bar[0]) / 1000.0, 1)
