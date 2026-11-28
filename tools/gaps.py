#!/usr/bin/env python3
"""Casting gaps, counted the way Hindsight's client counts them.

Ruling 005's X1 compares a player's time in gaps over 2 s with top
players'. That needs the SAME counter on both sides: the client
(Rotation.lua NoteGapBefore/Busy, driven by UNIT_SPELLCAST_* events) and
the generator (Warcraft Logs events, or WoW's own combat log). This is
the client's state machine, transcribed, with one engine both sides feed:

    START      a cast with a cast time begins      -> gap before it closes
    CHSTART    a channel begins                    -> gap before it closes
    STOP       the cast ended (not while channelling)
    CHSTOP     the channel ended
    EMPSTART   an empowered cast (Evoker) begins: held like a channel
    EMPSTOP    the empowered cast was released
    SUCC       a cast succeeded: the hardcast or channel already open (no
               change), or an instant (gap before it closes; busy for one
               assumed 1.0 s global cooldown)

A gap is the time from the end of the last busy period to the next cast
start; one under 60 s is kept, and one over 2 s is a "gap over 2 s"
(DEAD_GCD). GCD_ASSUMED and DEAD_GCD are the client's own constants.

The client also asks UnitChannelInfo/UnitCastingInfo, which no log can;
the engine takes "not channelling" there, which is what the offline
stubs answer too. harness_gapparity runs the real Lua and this on the
same events and requires the same answer.

The log side cannot see a channel ending (neither Warcraft Logs nor the
combat log records it), so a channel reads as an instant. Empowered
casts (Evoker) are held like a channel since 1.10.1 - the probe night
put Hindsight's cast time at the empower's START, so before 1.10.1 the
hold read as idle time. `empower="as_cast"` is the client's rule;
`empower="as_instant"` reproduces 1.10.0, for comparing old pulls.

An empower that is interrupted has no release in Warcraft Logs (no
empowerend), and WoW's combat log writes SPELL_EMPOWER_INTERRUPT, which
combatlog.py reads as the end of the hold. An empower left with no end
is closed just before the player's next cast event (close_unended), so
it never becomes one long gap (DE1); `unended="open"` is the 1.10.1 log
rule, kept for x0's comparison.
"""

GCD_ASSUMED = 1.0
DEAD_GCD = 2.0
GAP_MAX = 60.0
# The reference's gap rule (ReferenceMeta.gapRefVersion). 2: interrupted
# or unended empowers closed (DE1), and top players' gaps until their own
# first death (ruling 6.1). The client turns the Preservation range back
# on at this version (ruling 6.3).
GAP_REF_VERSION = 2
GAP_MIN_ALIVE = 30.0   # the client's 30 s minimum, on time to death (ruling 6.1)


class Counter:
    def __init__(self, gcd=GCD_ASSUMED, dead=DEAD_GCD):
        self.gcd, self.dead_cut = gcd, dead
        self.busy = 0.0
        self.state, self.spell = None, None
        self.gaps, self.dead = [], []

    def _note_gap(self, t):
        gap = t - self.busy
        if 0 < gap < GAP_MAX:
            self.gaps.append(gap)
            if gap > self.dead_cut:
                self.dead.append((self.busy, gap))

    def _busy(self, t):
        self.busy = max(self.busy, t)

    def close_at_death(self, t):
        """RULING 6.1, ONE DEFINITION FOR BOTH SIDES (judge, 1.10.2 review
        section 3e): the first death ends the gap open at that moment, as an
        event at the death time would, and that gap meets the same over-2 s
        and under-60 s rules as any other. Mid-cast, no gap is open (the
        client's busyAtDeath = diedAt). Nothing after the death is fed."""
        if self.state is None:
            self._note_gap(t)

    def event(self, kind, t, spell=None):
        if kind == "START":
            self._note_gap(t)
            self.state, self.spell = "HARDCAST", spell
        elif kind in ("CHSTART", "EMPSTART"):
            self._note_gap(t)
            self.state, self.spell = "CHANNEL", spell
        elif kind == "STOP":
            if self.state != "CHANNEL":
                self._busy(t)
                self.state, self.spell = None, None
        elif kind in ("CHSTOP", "EMPSTOP"):
            self._busy(t)
            self.state, self.spell = None, None
        elif kind == "SUCC":
            if self.state in ("HARDCAST", "CHANNEL") and spell == self.spell:
                return
            if self.state is None:
                self._note_gap(t)
                self._busy(t + self.gcd)
        else:
            raise ValueError(kind)

    def summary(self, duration=None, until=None):
        out = {"gaps": len(self.gaps), "dead": len(self.dead),
               "deadSeconds": round(sum(g for _, g in self.dead), 2),
               "spans": [(round(a, 2), round(g, 2)) for a, g in self.dead]}
        if until is not None:
            out["until"] = until
        return out


def client_gaps(events, **kw):
    """events: [(kind, t, spell)] in the client's own vocabulary."""
    c = Counter(**kw)
    for kind, t, spell in sorted(events, key=lambda e: e[1]):
        c.event(kind, t, spell)
    return c.summary()


FAILED_AFTER = 1.0


def infer_failed(life):
    """Warcraft Logs' Casts data has no failed casts (measured on the 152
    cached top-player logs of the E1 run: cast, begincast, empowerstart,
    empowerend, nothing else). A hardcast that never completes then keeps
    the counter "casting" until something else happens, which hides or
    invents gaps. Each begincast with no matching cast before the next
    begincast or empowerstart is taken as stopped FAILED_AFTER seconds
    after it began, or just before that next start if sooner.

    Measured (ruling 007): on 11 of the owner's pulls (7 Preservation,
    4 Shadow Priest) whose combat logs hold the real SPELL_CAST_FAILED,
    this reproduced the count with real failures on 11 of 11, 0.5 s
    summed error; leaving failures out agreed on 8 of 11 (38.1 s).
    x0_gaps.py re-checks it on every logged night.
    """
    ev = sorted([e for e in life if e["type"] != "castfailed"],
                key=lambda e: (e["_t"], e["type"] != "begincast"))
    out = list(ev)
    for i, e in enumerate(ev):
        if e["type"] != "begincast":
            continue
        nxt, done = None, False
        for x in ev[i + 1:]:
            if x["type"] == "cast" and x.get("abilityGameID") == e.get("abilityGameID"):
                done = True
                break
            if x["type"] in ("begincast", "empowerstart"):
                nxt = x
                break
        if done:
            continue
        t = e["_t"] + FAILED_AFTER
        if nxt is not None:
            t = min(t, nxt["_t"] - 0.001)
        out.append({"type": "castfailed", "abilityGameID": e.get("abilityGameID"), "_t": t})
    return out


CLOSE_BEFORE = 0.001


def close_unended(life):
    """An empowerstart with no empowerend of the same spell before the
    next begincast or empowerstart is closed just before the player's
    next cast event: the next begincast or empowerstart, or a cast of
    another spell (casting anything ends a hold). Warcraft Logs logs the
    empower's own `cast` at its start, so a cast of the same spell is not
    that event. Returns life plus one inferred empowerend per unended
    empower; idle time after the inferred end still counts.

    Measured on the E1 cache (52 Preservation logs): 46 of 1335
    empowerstarts have no end; pooled gap s/min p10/p50/p90 goes from
    0.37/1.44/4.08 to 0.04/0.98/2.43 (de_empower_unended.py).
    """
    ev = sorted(life, key=lambda e: (e["_t"], e["type"] != "begincast"))
    out = list(life)
    for i, e in enumerate(ev):
        if e["type"] != "empowerstart":
            continue
        sid = e.get("abilityGameID")
        ended = False
        for x in ev[i + 1:]:
            if x["type"] == "empowerend" and x.get("abilityGameID") == sid:
                ended = True
                break
            if x["type"] in ("begincast", "empowerstart"):
                break
        if ended:
            continue
        nxt = next((x for x in ev[i + 1:]
                    if x["type"] in ("begincast", "empowerstart")
                    or (x["type"] == "cast" and x.get("abilityGameID") != sid)), None)
        if nxt is None:
            continue           # nothing after it: trailing time is never a gap
        out.append({"type": "empowerend", "abilityGameID": sid, "inferred": True,
                    "_t": max(e["_t"], nxt["_t"] - CLOSE_BEFORE)})
    return out


def log_gaps(life, empower="as_cast", failed="log", unended="close", until=None, **kw):
    """Gaps from a log's own-cast lifecycle, in time order.

    life: [{"type": begincast|cast|castfailed|empowerstart|empowerend,
            "abilityGameID": id, "_t": seconds}]
    failed: "log" uses the castfailed events given (WoW's combat log);
            "infer" ignores them and infers failures (Warcraft Logs has
            none; see infer_failed).
    unended: "close" ends an empower that has no end just before the
            player's next cast event (close_unended); "open" leaves it
            held until the next start (the 1.10.1 log rule).
    until:  seconds; when given (a first death), only events before it
            are fed, and the death closes the gap open then
            (Counter.close_at_death): the client's GapSecondsToDeath.
    """
    if empower not in ("as_instant", "as_cast"):
        raise ValueError(empower)
    if failed not in ("log", "infer"):
        raise ValueError(failed)
    if unended not in ("close", "open"):
        raise ValueError(unended)
    if unended == "close" and empower == "as_cast":
        life = close_unended(life)
    if failed == "infer":
        life = infer_failed(life)
    c = Counter(**kw)
    for e in sorted(life, key=lambda e: (e["_t"], e["type"] != "begincast")):
        t, s, typ = e["_t"], e.get("abilityGameID"), e["type"]
        if until is not None and t >= until:
            break
        if typ == "begincast":
            c.event("START", t, s)
        elif typ == "cast":
            if c.state == "HARDCAST" and s == c.spell:
                c.event("SUCC", t, s)
                c.event("STOP", t, s)
            else:
                c.event("SUCC", t, s)
        elif typ == "castfailed":
            if c.state == "HARDCAST" and s == c.spell:
                c.event("STOP", t, s)
        elif typ == "empowerstart":
            if empower == "as_cast":
                c.event("EMPSTART", t, s)
        elif typ == "empowerend":
            if empower == "as_cast":
                c.event("EMPSTOP", t, s)
    if until is not None:
        c.close_at_death(until)
    return c.summary(until=until)


def agrees(a_seconds, b_seconds, abs_tol=2.0, rel_tol=0.10):
    """X0's tolerance: within 2 s or 10%, whichever is larger."""
    tol = max(abs_tol, rel_tol * max(abs(a_seconds), abs(b_seconds)))
    return abs(a_seconds - b_seconds) <= tol
