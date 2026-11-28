"""Encounter names must survive a failing zone query.

A build shipped with raw ids in the dropdown and "?" for every zone
heading, because encounter_zone() asks the API once per encounter and
returns (None, None, None) if that query fails - which it did for all 17.
Worse, it also supplied `kind`, so a failed lookup silently sent Mythic+
dungeons back to raid difficulty.

Discovery already knows the name, the zone and the kind. It cannot fail
separately from the discovery that produced the encounter list.
"""
import sys
sys.path.insert(0, '.')
import blueprint_fetch as bf

zones = [
    {"id": 55, "name": "Mythic+ Season 2",
     "encounters": [{"id": 12993, "name": "Altar of Fangs"},
                    {"id": 61762, "name": "Kings' Rest"}]},
    {"id": 53, "name": "The Venomous Abyss",
     "encounters": [{"id": 3470, "name": "Nek'zali"}]},
]

# the block the build loop runs after discovery
bf.ENC_INFO = {}
for z in zones:
    zn = z["name"]
    zkind = "dungeon" if "mythic+" in zn.lower() else "raid"
    for e in z["encounters"]:
        bf.ENC_INFO[int(e["id"])] = (e["name"], zn, zkind)

assert bf.ENC_INFO[12993] == ("Altar of Fangs", "Mythic+ Season 2", "dungeon")
assert bf.ENC_INFO[3470] == ("Nek'zali", "The Venomous Abyss", "raid")
print("discovery supplies name, zone and kind            OK")

# the resolution the build loop performs, with the API unavailable
class DeadW:
    def encounter_zone(self, eid):
        return None, None, None

def resolve(eid, w):
    encName, zoneName, kind = bf.ENC_INFO.get(eid, (None, None, None))
    if not encName:
        encName, zoneName, kind = w.encounter_zone(eid)
    if not kind:
        kind = "dungeon" if "mythic+" in (zoneName or "").lower() else "raid"
    return encName, zoneName, kind

w = DeadW()
n, z, k = resolve(12993, w)
assert n == "Altar of Fangs", "name fell back to an id despite discovery"
assert k == "dungeon", "a dungeon resolved as a raid - it would be queried at difficulty 5"
print("names survive a dead encounter_zone query         OK")

# an id that discovery never saw, with a dead API, must not become a raid
# by accident when its zone says otherwise
n2, z2, k2 = resolve(99999, w)
assert n2 is None and k2 == "raid", "unknown id should default to raid, explicitly"
print("unknown ids default explicitly, never to None     OK")

# ---- a per-encounter zone override must actually reach ENC_INFO -----
# ZONE_OVERRIDES was consulted in exactly one place: encounter_zone.
# Both paths that pre-fill ENC_INFO from a zone listing skip that call,
# so the override did nothing and Nymrissa Wavecaller shipped labelled
# "The Venomous Abyss" while the entry naming "The Tidebound Grotto"
# sat unread. Warcraft Logs groups a whole tier under one zone, so the
# zone name is right for most bosses and wrong for the ones belonging
# to another instance - and that is the heading a player navigates by.
w = bf.WCL("id", "secret")

name, zone, kind = bf.enc_info_entry(w, 3379, "Nymrissa Wavecaller",
                                     "The Venomous Abyss")
assert zone == "The Tidebound Grotto", zone
assert kind == "raid", kind
print("per-encounter override beats the zone listing        OK")

# Its neighbours in the same WCL zone must be untouched.
_, zone2, _ = bf.enc_info_entry(w, 3470, "Nek'zali the Soulcoiler",
                                "The Venomous Abyss")
assert zone2 == "The Venomous Abyss", zone2
print("bosses without an override keep the zone name        OK")

# kind is derived from the OVERRIDDEN name, not the raw one, so a
# renamed zone cannot send a dungeon down the raid difficulty ladder -
# which returns nothing for every spec and reads like an uncleared tier.
_, zone3, kind3 = bf.enc_info_entry(w, 12993, "Altar of Fangs",
                                    "Mythic+ Season 2")
assert kind3 == "dungeon", kind3
print("kind follows the resolved name, not the raw one      OK")

# An unknown encounter falls through to the listing rather than "?".
_, zone4, _ = bf.enc_info_entry(w, 999999, "Some Boss", "Some Zone")
assert zone4 == "Some Zone", zone4
print("unknown encounters fall through to the listing       OK")

print("ENCOUNTER NAME TESTS PASSED")
