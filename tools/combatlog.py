#!/usr/bin/env python3
"""Read WoW's own combat log (WoWCombatLog-*.txt) for probe_report.py.

No Warcraft Logs upload needed: the raw file the game writes with
/combatlog holds every fight's boss casts, your casts, your empowered
releases, your deaths and the hits you took. This reads exactly those,
per boss encounter, in the same shape probe_report's Warcraft Logs path
produces, so the analysis is the same either way.

    fights = read_log(path, "Psychostep")

Each fight: encounterID, name, kill, startTime/endTime (epoch ms), and
lists of events with "_t" = seconds from the encounter start:
    own      your SPELL_CAST_SUCCESS ("cast") and SPELL_EMPOWER_END
             ("empowerend")
    life     your cast lifecycle for gaps.py: SPELL_CAST_START
             ("begincast"), SPELL_CAST_SUCCESS ("cast"), SPELL_CAST_FAILED
             ("castfailed"), SPELL_EMPOWER_START/END ("empowerstart",
             "empowerend"), and SPELL_EMPOWER_INTERRUPT as an
             "empowerend" marked interrupted=True (the hold ends there)
    enemy    hostile non-player SPELL_CAST_START ("begincast") and
             SPELL_CAST_SUCCESS ("cast")
    deaths   your UNIT_DIED, with killingAbilityGameID = the last hit
             before it, and unconscious=True when the log marks it
             unconscious-on-death (not a death)
    res      your SPELL_RESURRECT times (a res cast on you)
    taken    hostile damage to you
plus names {spell id: name}. One pass over the file; lines outside a
boss encounter are skipped before they are split.
"""
import csv
from datetime import datetime, timedelta, timezone

CAST_EVENTS = ("SPELL_CAST_START", "SPELL_CAST_SUCCESS")
LIFE_EVENTS = ("SPELL_CAST_FAILED", "SPELL_EMPOWER_START", "SPELL_EMPOWER_INTERRUPT")
LIFE_TYPE = {"SPELL_CAST_START": "begincast", "SPELL_CAST_SUCCESS": "cast",
             "SPELL_CAST_FAILED": "castfailed", "SPELL_EMPOWER_START": "empowerstart",
             "SPELL_EMPOWER_END": "empowerend", "SPELL_EMPOWER_INTERRUPT": "empowerend"}
DAMAGE_EVENTS = ("SPELL_DAMAGE", "SPELL_PERIODIC_DAMAGE", "SWING_DAMAGE",
                 "RANGE_DAMAGE")
HOSTILE = 0x40
PLAYER_TYPE = 0x400


def parse_time(stamp):
    """'10/12/2026 22:15:12.626-4' -> epoch seconds (the suffix is the UTC offset)."""
    stamp = stamp.strip()
    off = 0
    for i in range(len(stamp) - 1, 10, -1):
        if stamp[i] in "+-" and stamp[i - 1].isdigit() and "." in stamp[:i]:
            try:
                off = float(stamp[i:])
                stamp = stamp[:i]
            except ValueError:
                pass
            break
    dt = datetime.strptime(stamp, "%m/%d/%Y %H:%M:%S.%f")
    return (dt - timedelta(hours=off)).replace(tzinfo=timezone.utc).timestamp()


def _flags(x):
    try:
        return int(x, 16)
    except (TypeError, ValueError):
        return 0


def _int(x):
    try:
        return int(x)
    except (TypeError, ValueError):
        return 0


def read_log(path, player, lines=None):
    """Every boss encounter in the log, as fights (see the module docstring).

    `player` is your character's name; the realm suffix in the log
    ("Psychostep-Area52-US") is ignored. `lines` (an iterable) replaces
    the file, for tests.
    """
    want = player.lower()
    me = None
    fights, cur = [], None
    names = {}
    last_hit = None
    last_stamp = None
    src = lines if lines is not None else open(path, encoding="utf-8", errors="replace")
    try:
        for line in src:
            stamp, sep, rest = line.partition("  ")
            if not sep:
                continue
            ev = rest[:rest.find(",")] if "," in rest else rest.strip()
            if ev == "ENCOUNTER_START":
                f = next(csv.reader([rest]))
                t0 = parse_time(stamp)
                cur = {"id": len(fights) + 1, "encounterID": _int(f[1]), "name": f[2],
                       "difficulty": _int(f[3]), "startTime": t0 * 1000.0, "endTime": None,
                       "kill": False, "own": [], "enemy": [], "deaths": [], "taken": [],
                       "life": [], "res": []}
                fights.append(cur)
                last_hit = None
                continue
            if ev == "ENCOUNTER_END":
                if cur is not None:
                    f = next(csv.reader([rest]))
                    cur["endTime"] = parse_time(stamp) * 1000.0
                    cur["kill"] = _int(f[5]) == 1 if len(f) > 5 else False
                cur = None
                continue
            if cur is None:
                continue
            last_stamp = stamp
            is_cast = ev in CAST_EVENTS
            is_emp = ev == "SPELL_EMPOWER_END"
            is_life = ev in LIFE_EVENTS
            is_died = ev == "UNIT_DIED"
            is_dmg = ev in DAMAGE_EVENTS
            is_res = ev == "SPELL_RESURRECT"
            if not (is_cast or is_emp or is_life or is_died or is_dmg or is_res):
                continue
            # Cheap pre-checks before a full split.
            if (is_emp or is_died or is_life or is_res) and not is_cast and want not in rest.lower():
                continue
            if is_dmg and (me is None or me not in rest):
                if want not in rest.lower():
                    continue
            f = next(csv.reader([rest]))
            if len(f) < 9:
                continue
            src_guid, src_name, src_flags = f[1], f[2], _flags(f[3])
            dst_guid, dst_name = f[5], f[6]
            mine_src = src_name.lower().split("-")[0] == want
            mine_dst = dst_name.lower().split("-")[0] == want
            if me is None and mine_src and src_guid.startswith("Player-"):
                me = src_guid
            if me is None and mine_dst and dst_guid.startswith("Player-"):
                me = dst_guid
            t = parse_time(stamp) - cur["startTime"] / 1000.0
            sid = _int(f[9]) if len(f) > 9 and not ev.startswith("SWING") else 0
            if sid and len(f) > 10:
                names.setdefault(sid, f[10])
            # an event this table does not map is left out of the
            # lifecycle (never a crash): the tests then say which one
            if mine_src and (is_life or is_emp or is_cast) and ev in LIFE_TYPE:
                cur["life"].append({"type": LIFE_TYPE[ev], "abilityGameID": sid, "_t": t})
                if ev == "SPELL_EMPOWER_INTERRUPT":
                    cur["life"][-1]["interrupted"] = True
            if is_cast:
                typ = "begincast" if ev == "SPELL_CAST_START" else "cast"
                if mine_src:
                    if typ == "cast":
                        cur["own"].append({"type": "cast", "abilityGameID": sid, "_t": t})
                elif src_flags & HOSTILE and not src_flags & PLAYER_TYPE and sid:
                    cur["enemy"].append({"type": typ, "abilityGameID": sid, "_t": t,
                                         "sourceName": src_name})
            elif is_emp and mine_src:
                cur["own"].append({"type": "empowerend", "abilityGameID": sid, "_t": t})
            elif is_died and mine_dst:
                cur["deaths"].append({"_t": t, "killingAbilityGameID": last_hit})
                if len(f) > 9 and f[9].strip() not in ("", "0"):
                    cur["deaths"][-1]["unconscious"] = True
                last_hit = None
            elif is_res and mine_dst:
                cur["res"].append(t)
            elif is_dmg and mine_dst and src_flags & HOSTILE:
                cur["taken"].append({"abilityGameID": sid, "_t": t})
                last_hit = sid or None
    finally:
        if lines is None:
            src.close()
    # A log that stops mid-fight: the fight ends at its last line.
    if cur is not None and cur["endTime"] is None:
        cur["endTime"] = parse_time(last_stamp) * 1000.0 if last_stamp else cur["startTime"]
        cur["open"] = True
    for fi in fights:
        fi["names"] = names
    return fights


def enemy_index_from(fight):
    out = {}
    for e in fight["enemy"]:
        out.setdefault(e["abilityGameID"], {"begincast": [], "cast": []})[e["type"]].append(e["_t"])
    return out
