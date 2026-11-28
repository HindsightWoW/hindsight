#!/usr/bin/env python3
"""validate_logs.py, offline.

The tool exists to catch the model being wrong, so it must not be wrong
in the ways that would hide that:
  - reading the shipped reference: the real SpecData.lua, not a sample
  - choosing logs: a holdout only when the cohort says so, "unknown"
    when it cannot say, never a silent guess
  - reading one log: the same 95% same-millisecond rule as the build,
    and a loud flag wherever one log disagrees with the shipped reading
  - the end-to-end run writes a report per tree and a summary, with the
    log link and no player names
"""
import json
import os
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(HERE))
import blueprint_fetch as bf          # noqa: E402
import validate_logs as vl            # noqa: E402

fails = 0


def check(name, got, want):
    global fails
    ok = got == want
    if not ok:
        fails += 1
    print("  %-4s %-58s got %-22r%s" % ("ok" if ok else "FAIL", name, got,
                                         "" if ok else "  want %r" % (want,)))


bf.load_trait_data(str(HERE / "trait_data.inc"))

print("the Lua reader")
v, _ = vl.read_lua_value('{ a = 1, ["b"] = { 1, 2.5, "x" }, [361195] = 360995,'
                         ' castLinks = { ["echo"] = { ["361195"] = 360995 },'
                         ' ["triggered"] = { 1265991 } }, ok = true, no = nil }')
check("bare key", v["a"], 1)
check("positional list", v["b"], [1, 2.5, "x"])
check("numeric key", v[361195], 360995)
check("nested castLinks", v["castLinks"]["echo"]["361195"], 360995)
check("list inside", v["castLinks"]["triggered"], [1265991])
check("true", v["ok"], True)

print("the real shipped reference")
art = None
for cand in (os.environ.get("HINDSIGHT_DIR"), HERE.parent / "Hindsight",
             HERE.parent.parent / "Hindsight"):
    if cand and (Path(cand) / "SpecData.lua").exists():
        art = Path(cand) / "SpecData.lua"
        break
if art is None:
    check("SpecData.lua located (set HINDSIGHT_DIR)", False, True)
else:
    ref = vl.load_reference(art, 3492)
    pres = ref.get("Evoker:Preservation") or {}
    check("Ula'tek has profiles", len(ref) > 30, True)
    # AGAINST THE FILE, NOT AGAINST A SEASON. These used to assert the
    # 2026-09-14 values (10.675, {"37": 25}) and failed on the first
    # rerun. Now the same profile is read a second, independent way -
    # straight from the text - and the reader must agree with it,
    # whatever this season's numbers are.
    import re
    raw = art.read_text(encoding="utf-8")
    at = raw.index('NS.Reference.__byEncounter["3492"] =')
    at = raw.index('["Evoker:Preservation"] = {', raw.index("pairs({", at))

    def raw_table(field):
        m = re.compile(r"\n        %s = \{([^}]*)\}" % field).search(raw, at)
        return {k: float(v) for k, v in
                re.findall(r'\["(\d+)"\] = (-?[\d.]+)', m.group(1))} if m else None

    got_cpm = {k: float(v) for k, v in (pres.get("cpm") or {}).items()}
    check("every cast rate matches the file's own text", got_cpm, raw_table("cpm"))
    check("and there are some", len(got_cpm) > 5, True)
    got_pop = {k: float(v) for k, v in (pres.get("heroPopulation") or {}).items()}
    check("the hero population matches the file's own text", got_pop,
          raw_table("heroPopulation"))
    check("a distribution reads as a list", isinstance(
        pres.get("cpmDist", {}).get("355913"), list), True)
    check("an unknown encounter is empty, not an error",
          vl.load_reference(art, 999999), {})

# Two real 12.1 hero entries per tree, from the trait data itself.
by_tree = {}
for e, sub in bf.TRAIT_ENTRY_SUBTREE.items():
    by_tree.setdefault(sub, []).append(e)
FS, CW = 37, 38
FS_E, CW_E = sorted(by_tree[FS])[:2], sorted(by_tree[CW])[:2]


def entry(name, tree_entries, code, fight=1):
    return {"name": name, "class": "Evoker",
            "report": {"code": code, "fightID": fight},
            "talents": [{"talentID": x} for x in tree_entries + [1, 2]]}


RANKED = [entry("A", FS_E, "r1"), entry("B", FS_E, "r2"),
          entry("C", CW_E, "r3"), entry("D", FS_E, "r4")]

print("choosing one log per hero tree")
picks = {sub: (cands, state) for sub, cands, state in
         vl.choose_logs(RANKED, bf.TRAIT_ENTRY_SUBTREE, None)}
check("both trees found", sorted(picks), [FS, CW])
check("no cohort: best-ranked, membership unknown",
      (picks[FS][0][0]["name"], picks[FS][1]), ("A", "unknown"))
picks = {sub: (cands, state) for sub, cands, state in
         vl.choose_logs(RANKED, bf.TRAIT_ENTRY_SUBTREE, {"A", "C"})}
check("with a cohort: best-ranked player NOT in it",
      (picks[FS][0][0]["name"], picks[FS][1]), ("B", "holdout"))
check("a tree whose every player is in the cohort says so",
      (picks[CW][0][0]["name"], picks[CW][1]), ("C", "in cohort"))

print("reading the cohort from a build cache")
with tempfile.TemporaryDirectory() as tmp:
    cache = Path(tmp) / "build.json"
    cache.write_text(json.dumps({"__acc_3492": {"Evoker:Preservation": {
        "class": "Evoker", "spec": "Preservation",
        "seen": ["A|r1|1", "C|r3|1"]}}}), encoding="utf-8")
    check("names from name|report|fight", vl.cohort_names(cache, 3492, "Evoker", "Preservation"),
          {"A", "C"})
    check("a spec the cache never saw cannot answer",
          vl.cohort_names(cache, 3492, "Mage", "Frost"), None)
    check("an encounter the cache never saw cannot answer",
          vl.cohort_names(cache, 1, "Evoker", "Preservation"), None)

VE, VE_HEAL, EB, ECHO, TWIN, LF, PET = 360995, 361195, 355913, 364343, 1265991, 361469, 999001


def ev(ts, aid):
    return {"timestamp": ts, "type": "cast", "sourceID": 12, "abilityGameID": aid}


def one_minute():
    out, t = [], 1000
    for _ in range(6):
        out += [ev(t, VE), ev(t, VE_HEAL)]
        t += 1500
        out += [ev(t, EB), ev(t, TWIN)]
        t += 1500
        out += [ev(t, ECHO), ev(t, TWIN)]
        t += 1500
        out.append(ev(t, LF))
        t += 1500
    for i in range(30):                        # a pet hitting 30 times a minute
        out.append(ev(1001 + i * 1990, PET))
    out.sort(key=lambda e: e["timestamp"])
    return out


print("reading one log")
cof = {}
got = bf.fetch_casts_for(type("W", (), {
    "combatant_info": lambda s, c, f, quiet=False: ({"id": 1, "startTime": 0, "endTime": 60000}, {}),
    "resolve_source_id": lambda s, d, n, c: 12,
    "casts": lambda s, c, f, src, quiet=False: one_minute(),
})(), RANKED[0], cofire_out=cof)
NAMES = {VE: "Verdant Embrace", VE_HEAL: "Verdant Embrace", EB: "Emerald Blossom",
         ECHO: "Echo", TWIN: "Twin Flame", LF: "Living Flame", PET: "Pet Bite"}
REF = {"cpm": {str(VE): 6.0, str(VE_HEAL): 6.0, str(EB): 6.0, str(LF): 12.0},
       "cpmDist": {str(LF): [9, 10, 12, 13, 14, 1, 20]},
       "castLinks": {"echo": {}, "triggered": []}}
rows, ref_only = vl.classify_log(got[1], cof, NAMES, "Evoker:Preservation", REF,
                                 {TWIN: FS}, {FS: "Flameshaper"}, {})
by = {r["id"]: r for r in rows}
check("the heal id is logged with Verdant Embrace", (by[VE_HEAL]["verdict"],
      by[VE_HEAL]["partner"]), ("logged with", VE))
check("Verdant Embrace itself is a press", by[VE]["verdict"], "press")
check("Twin Flame is triggered", by[TWIN]["verdict"], "triggered")
check("Twin Flame is labelled a Flameshaper talent",
      "hero: Flameshaper" in by[TWIN]["flags"], True)
# Full live run: Discipline's Void Blast read "above human rate" at 26
# a minute - a real press on a fast GCD. Over 20 a minute is a reason to
# look, not a verdict that nobody pressed it.
check("a 30-a-minute id is marked for a look, not called unpressable",
      by[PET]["verdict"], "over 20/min - check")
check("Living Flame is a press", by[LF]["verdict"], "press")
check("Living Flame 6/min is outside the field's 9-14",
      any(f.startswith("outside field") for f in by[LF]["flags"]), True)
check("Echo is flagged as not in the reference",
      "not in reference" in by[ECHO]["flags"], True)
check("the heal id disagrees with a reference that calls it a press",
      any(f.startswith("DISAGREES") for f in by[VE_HEAL]["flags"]), True)
check("nothing in the reference was left uncast", ref_only, [])

print("the end-to-end run, with a fake Warcraft Logs")


class FakeW:
    last_encounter_name = "Ula'tek"
    spec_top_variants = bf.WCL.spec_top_variants

    def spec_top(self, enc, cls, spec, n=3, metric="dps", difficulty=None):
        return RANKED if (cls, spec) == ("Evoker", "Preservation") else []

    def combatant_info(self, code, fid, quiet=False):
        return {"id": fid, "startTime": 0, "endTime": 60000}, {}

    def resolve_source_id(self, details, name, cls):
        return 12

    def casts(self, code, fight, src, quiet=False):
        return one_minute()

    def gql(self, q, variables=None):
        if "masterData" in q:
            return {"data": {"reportData": {"report": {"masterData": {"abilities": [
                {"gameID": k, "name": v} for k, v in NAMES.items()]}}}}}
        if "includeResources" in q:
            e = ev(1000, VE)
            e.update({"classResources": [{"amount": 3, "max": 5, "type": 19}],
                      "hitPoints": 90, "maxHitPoints": 100})
            return {"data": {"reportData": {"report": {"events": {"data": [e]}}}}}
        return {}


class Args:
    difficulty = "mythic"
    depth = 100
    cache = None
    no_resources = False
    pause = 0


with tempfile.TemporaryDirectory() as tmp:
    out = Path(tmp)
    summary = []
    vl.validate_spec(FakeW(), 3492, "3492", "Evoker", "Preservation", Args(),
                     {"Evoker:Preservation": REF}, {TWIN: FS}, out, summary)
    vl.validate_spec(FakeW(), 3492, "3492", "Mage", "Frost", Args(), {}, {}, out, summary)
    vl.write_summary(out, 3492, "Ula'tek", summary)
    ok_rows = [s for s in summary if s["status"] == "ok"]
    check("one report per hero tree", sorted(s["hero"] for s in ok_rows),
          ["Chronowarden", "Flameshaper"])
    check("a spec with no rankings is listed, not dropped",
          [s["status"] for s in summary if s["spec"] == "Mage:Frost"], ["no rankings"])
    fs = (out / "Evoker_Preservation_Flameshaper.md").read_text(encoding="utf-8")
    check("the report titles the encounter by name", fs.startswith("# Ula'tek"), True)
    check("the report carries the log link",
          "warcraftlogs.com/reports/r1#fight=1" in fs, True)
    check("and no player name", "| A |" in fs or " A " in fs.split("\n")[0], False)
    check("resources found on cast events are named",
          "classResources" in fs and "hitPoints" in fs, True)
    check("membership is stated as unknown without a cache", "unknown" in fs, True)
    js = json.loads((out / "Evoker_Preservation_Flameshaper.json").read_text(encoding="utf-8"))
    check("the JSON has every cast id", len(js["rows"]), 7)
    s = (out / "SUMMARY.md").read_text(encoding="utf-8")
    check("the summary lists both trees and the empty spec",
          ("Flameshaper" in s, "Chronowarden" in s, "no rankings" in s), (True, True, True))

print("fixes from the first live run")
# 1. Same difficulty as the reference unless told otherwise.
class DiffW(FakeW):
    asked = []

    def spec_top(self, enc, cls, spec, n=3, metric="dps", difficulty=None):
        DiffW.asked.append(difficulty)
        return RANKED


class ArgsDefault(Args):
    difficulty = None


with tempfile.TemporaryDirectory() as tmp:
    DiffW.asked = []
    heroic_ref = dict(REF, difficulty="heroic",
                      cpm=dict(REF["cpm"], **{"153595": 1.32}))
    summ = []
    vl.validate_spec(DiffW(), 3492, "3492", "Evoker", "Preservation", ArgsDefault(),
                     {"Evoker:Preservation": heroic_ref}, {TWIN: FS}, Path(tmp), summ,
                     fallback_names={153595: "Comet Storm"})
    check("a heroic reference is checked against heroic logs",
          DiffW.asked[:1], [bf.WCL.DIFF["heroic"]])
    rep = (Path(tmp) / "Evoker_Preservation_Flameshaper.md").read_text(encoding="utf-8")
    check("the report names both difficulties", "heroic (reference: heroic)" in rep, True)
    # 2. Plain ASCII, so Windows PowerShell shows it as written.
    check("the report is plain ASCII", all(ord(ch) < 128 for ch in rep), True)
    # 3. A reference-only id gets a name from trait data.
    check("a reference-only id is named", "Comet Storm (153595)" in rep, True)
    DiffW.asked = []
    vl.validate_spec(DiffW(), 3492, "3492", "Evoker", "Preservation", Args(),
                     {"Evoker:Preservation": heroic_ref}, {TWIN: FS}, Path(tmp), [])
    check("--difficulty still overrides it", DiffW.asked[:1], [bf.WCL.DIFF["mythic"]])

# 4. An id that always comes straight after another, not in the same ms.
A_, B_ = 888001, 888002
rows4, _ = vl.classify_log({A_: 3.0, B_: 3.0}, {"n": {A_: 6, B_: 6}, "after": {}, "any": {}},
                           {A_: "Verdant Embrace", B_: "Verdant Embrace"}, "k", None,
                           {}, {}, {}, trans={A_: {B_: 6}})
b4 = {r["id"]: r for r in rows4}[B_]
check("an always-follows id stays a press", b4["verdict"], "press")
check("but says what it follows",
      "always follows Verdant Embrace (not the same ms)" in b4["flags"], True)
rows5, _ = vl.classify_log({A_: 3.0, B_: 3.0}, {"n": {A_: 6, B_: 6}, "after": {}, "any": {}},
                           {}, "k", None, {}, {}, {}, trans={A_: {B_: 3}})
check("half the time is not always",
      any(f.startswith("always follows") for f in {r["id"]: r for r in rows5}[B_]["flags"]),
      False)

# From the second live run: "Time Spiral always follows Twin Flame" on
# ONE cast. 100% of one or two is not a pattern.
rows6, _ = vl.classify_log({A_: 0.2, B_: 0.2}, {"n": {A_: 2, B_: 2}, "after": {}, "any": {}},
                           {}, "k", None, {}, {}, {}, trans={A_: {B_: 2}})
check("two casts are too few to say 'always'",
      any(f.startswith("always follows") for f in {r["id"]: r for r in rows6}[B_]["flags"]),
      False)

print("multi-word class and spec names")
# Full live run: all three Death Knight and Demon Hunter specs and Beast
# Mastery came back "no rankings". The rankings query wants
# "DeathKnight" / "BeastMastery"; the generator's spec_top_variants
# tries both forms, and the tool must go through it too.
class SpacedW(FakeW):
    def spec_top(self, enc, cls, spec, n=3, metric="dps", difficulty=None):
        return RANKED if (" " not in cls and " " not in spec) else []

    spec_top_variants = bf.WCL.spec_top_variants


with tempfile.TemporaryDirectory() as tmp:
    summ = []
    vl.validate_spec(SpacedW(), 3492, "3492", "Death Knight", "Blood", Args(),
                     {}, {}, Path(tmp), summ)
    check("Death Knight is found through the no-space form",
          [x["status"] for x in summ][:1], ["ok"])
    summ = []
    vl.validate_spec(SpacedW(), 3492, "3492", "Hunter", "Beast Mastery", Args(),
                     {}, {}, Path(tmp), summ)
    check("and Beast Mastery", [x["status"] for x in summ][:1], ["ok"])
with tempfile.TemporaryDirectory() as tmp:
    cache = Path(tmp) / "b.json"
    cache.write_text(json.dumps({"__acc_3492": {"k": {
        "class": "DeathKnight", "spec": "Blood", "seen": ["Z|r|1"]}}}), encoding="utf-8")
    check("the cohort matches a class stored without its space",
          vl.cohort_names(cache, 3492, "Death Knight", "Blood"), {"Z"})

print("startup: log in before any query, stop cleanly if login fails")
# The live run sent every query with no token: main() built the client
# and never called authenticate(), and Warcraft Logs answers that with a
# 404 page. The tests above call validate_spec directly, so none of them
# went through main(). These do.
real_wcl_variants = bf.WCL.spec_top_variants


class LoginW:
    calls = []
    login_ok = True

    def __init__(self, cid, secret):
        self.token = None

    def authenticate(self):
        LoginW.calls.append("authenticate")
        if LoginW.login_ok:
            self.token = "t"
        return LoginW.login_ok

    def check_rate_limit(self):
        LoginW.calls.append("budget")
        return True

    def spec_top(self, *a, **k):
        LoginW.calls.append("query with token" if self.token else "query WITHOUT token")
        return []

    spec_top_variants = real_wcl_variants


real_wcl = bf.WCL
os.environ["WCL_CLIENT_ID"], os.environ["WCL_CLIENT_SECRET"] = "x", "y"
try:
    bf.WCL = LoginW
    LoginW.DIFF = real_wcl.DIFF
    with tempfile.TemporaryDirectory() as tmp:
        LoginW.calls = []
        rc = vl.main(["--encounter", "3492", "--class", "Evoker", "--spec",
                      "Preservation", "--out", tmp, "--artifact", str(art or "none")])
        check("logs in first", LoginW.calls[:1], ["authenticate"])
        check("every query carries the token",
              "query WITHOUT token" in LoginW.calls, False)
        check("and the run succeeds", rc, 0)
        LoginW.calls, LoginW.login_ok = [], False
        rc = vl.main(["--encounter", "3492", "--class", "Evoker", "--spec",
                      "Preservation", "--out", tmp, "--artifact", str(art or "none")])
        check("a failed login stops the run with an error code", rc, 2)
        check("and sends no queries", [c for c in LoginW.calls if c.startswith("query")], [])
finally:
    bf.WCL = real_wcl

# 7. Ula'tek validation: Skull Bash, Holy Word: Chastise, Healthstone -
# one or two casts "logged with" something at 100%, flagged as disagreeing
# with the cohort. One cast in one log is a coincidence, not a link.
REF7 = {"cpm": {A_: 0.1, B_: 0.1}}
rows7, _ = vl.classify_log({A_: 0.1, B_: 0.1},
                           {"n": {A_: 1, B_: 1}, "after": {B_: {A_: 1}}, "any": {B_: 1}},
                           {}, "k", REF7, {}, {}, {})
b7 = {r["id"]: r for r in rows7}[B_]
check("one cast is too few to call a link", b7["verdict"], "too few to tell")
check("and is not a disagreement", any("DISAGREES" in f for f in b7["flags"]), False)
rows8, _ = vl.classify_log({A_: 0.6, B_: 0.6},
                           {"n": {A_: 6, B_: 6}, "after": {B_: {A_: 6}}, "any": {B_: 6}},
                           {}, "k", REF7, {}, {}, {})
b8 = {r["id"]: r for r in rows8}[B_]
check("six casts still read as a link", b8["verdict"], "logged with")
check("and still disagree with a shipped press", any("DISAGREES" in f for f in b8["flags"]), True)

print("VALIDATE_LOGS TESTS " + ("PASSED" if fails == 0 else "%d FAILED" % fails))
raise SystemExit(1 if fails else 0)
