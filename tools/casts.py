"""The client's cast rule, once (ruling 15.3, castRule 2).

An event is COUNTED unless the previous counted event has the same
abilityGameID and is less than 150 ms earlier: of any id, measured from
the last counted event, "<" not "<=". Rotation.lua's NoteCast drops it with
`if p.lastID == spellID and p.lastAt and (t - p.lastAt) < 0.15 then return end`
before anything else sees it. blueprint_fetch.fetch_casts_for calls this, so
the reference counts presses the way the client counts the player's.
"""
CAST_RULE = 2
REPEAT_MS = 150


def count_presses(events):
    """[True/False per event]: whether each cast event is counted. Events
    are dicts with "abilityGameID" and "timestamp" (ms), in log order."""
    out, last_id, last_t = [], None, None
    for e in events:
        aid, t = e.get("abilityGameID"), e.get("timestamp")
        drop = (last_id is not None and aid == last_id and t is not None and last_t is not None
                and (t - last_t) < REPEAT_MS)
        out.append(not drop)
        if not drop:
            last_id, last_t = aid, t
    return out
