"""--fix-names keeps the instance overrides, and both in-place rewrites
restamp the artifact.

Warcraft Logs lists Nymrissa Wavecaller and Kith'ix under zone 53 with
the rest of The Venomous Abyss, but in game each is its own instance
(The Tidebound Grotto; The Unbinding of Kith'ix). The build applied
ZONE_OVERRIDES; the label repair read the raw zone name and would have
put both back under "The Venomous Abyss".

And --fix-names / --drop-encounters rewrote SpecData.lua without a fresh
checksum stamp, so the release gate's "artifact checksum verifies" would
fail on the repaired file.
"""
import os
import re
import subprocess
import sys
import tempfile
sys.path.insert(0, '.')
import blueprint_fetch as bf

w = bf.WCL("id", "secret")

zones = [
    {"id": 53, "name": "The Venomous Abyss",
     "encounters": [{"id": 3420, "name": "Sszorak"},
                    {"id": 3379, "name": "Nymrissa Wavecaller"},
                    {"id": 3513, "name": "Kith'ix"}]},
    {"id": 55, "name": "Mythic+ Season 2",
     "encounters": [{"id": 12993, "name": "Altar of Fangs"}]},
]

text = "\n".join([
    'NS.Reference.__byEncounter["3420"] = { __name = "3420", __zone = "?", __kind = "raid", __partition = 2, __logsPatch = "12.1.5" }',
    'NS.Reference.__byEncounter["3379"] = { __name = "Nymrissa Wavecaller", __zone = "The Venomous Abyss", __kind = "raid", __partition = 2 }',
    'NS.Reference.__byEncounter["3513"] = { __name = "Kith\'ix", __zone = "The Venomous Abyss", __kind = "raid", __partition = 2, __logsPatch = "12.1.5" }',
    'NS.Reference.__byEncounter["12993"] = { __name = "12993", __zone = "?", __kind = "raid", __mapID = 9001, __partition = 1 }',
    'NS.Reference.__byEncounter["777"] = { __name = "Gone", __zone = "Old", __kind = "raid" }',
    'for k, v in pairs({["Mage:Fire"] = {samples = 25}}) do NS.Reference.__byEncounter["3420"][k] = v end',
])

out, ids, fixed, missing = bf.repair_sidecars(w, text, zones)
side = {m.group(1): m.group(0) for m in
        re.finditer(r'__byEncounter\["(\d+)"\] = \{[^\n]*\}', out)}

assert ids == [777, 3379, 3420, 3513, 12993], ids
assert fixed == 4 and missing == [777], (fixed, missing)
assert '__zone = "The Tidebound Grotto"' in side["3379"], side["3379"]
assert '__zone = "The Unbinding of Kith\'ix"' in side["3513"], side["3513"]
print("repair keeps Nymrissa and Kith'ix in their own instances   OK")

assert '__name = "Sszorak", __zone = "The Venomous Abyss", __kind = "raid"' in side["3420"], side["3420"]
# the build files dungeons under one heading; the repair must agree
assert '__zone = "Mythic+ Dungeons", __kind = "dungeon"' in side["12993"], side["12993"]
print("neighbours keep the zone listing; dungeons stay dungeons     OK")

# everything after __kind is untouched
assert side["3420"].endswith('__partition = 2, __logsPatch = "12.1.5" }'), side["3420"]
assert side["12993"].endswith('__mapID = 9001, __partition = 1 }'), side["12993"]
assert side["777"] == '__byEncounter["777"] = { __name = "Gone", __zone = "Old", __kind = "raid" }'
assert out.splitlines()[-1] == text.splitlines()[-1]
print("mapID, partition, logsPatch and profiles left byte for byte   OK")

# the override, alone
_, z, k = bf.enc_info_entry(w, 3513, "Kith'ix", "The Venomous Abyss")
assert (z, k) == ("The Unbinding of Kith'ix", "raid"), (z, k)
print("enc_info_entry: Kith'ix is its own instance                 OK")

# ---- both in-place rewrites restamp ---------------------------------
src = open("blueprint_fetch.py", encoding="utf-8").read()
fx = src[src.index("if args.fix_names:"):]
fx = fx[:fx.index("if args.dry_run:")]
assert "stamp_artifact(path)" in fx and "repair_sidecars(" in fx
assert fx.index("stamp_artifact(path)") < fx.index("install_specdata(")
dr = src[src.index("if args.drop_encounters:"):]
dr = dr[:dr.index("if args.selftest or not")]
assert "path.write_text(" not in dr, "drop wrote with platform line endings"
assert "write_lua(path, out_text)" in dr and "stamp_artifact(path)" in dr
assert dr.index("stamp_artifact(path)") < dr.rindex("install_specdata(")
print("--fix-names and --drop-encounters restamp before installing   OK")

# and the stamp it applies verifies (the gate's own check)
if os.path.exists("stamp_checksum.py"):
    d = tempfile.mkdtemp()
    p = os.path.join(d, "SpecData.lua")
    bf.write_lua(p, "local ADDON_NAME, NS = ...\nNS.ReferenceMeta = {\n"
                    '    generated = "x",\n}\n' + out + "\n")
    bf.stamp_artifact(p)
    r = subprocess.run([sys.executable, "stamp_checksum.py", "--verify", p],
                       capture_output=True, text=True)
    assert r.returncode == 0, (r.stdout, r.stderr)
    print("a repaired file's stamp verifies                            OK")

print("test_fix_names: PASS")
