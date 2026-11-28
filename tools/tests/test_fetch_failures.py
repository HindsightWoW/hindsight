#!/usr/bin/env python3
"""1.10.3 T11: a Warcraft Logs query that FAILS is never "no rankings".

The owner's --fresh build of 2026-11-16 met 329 HTTP 503s and 171 502s.
blueprint_fetch logged the failed specs as "no rankings for 6 of 40
specs" (Nymrissa, Preservation among them) and "no rankings for 38 of 40"
(Kith'ix, "could not resolve encounter 3513"), wrote the file and
installed it. Here, with http() stubbed to answer 503 for one spec:
  * the failure is recorded as FAILED, named by encounter and spec, and
    the spec is not listed under "no rankings";
  * a 503 on the Mythic rung that is followed by Heroic data is still a
    failure (the spec silently changed difficulty);
  * a failed encounter lookup is a failure;
  * 5xx answers are retried before giving up;
  * the run's summary names every failure, and the install is refused;
  * a --refetch-spec splice keeps the cached profile when the refetch
    itself failed (a failure must not delete good data);
  * --refetch-encounters limits a refetch to the encounters named.
No network: every call goes through the stub.
"""
import io
import json
import os
import sys
import contextlib
import urllib.error

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, HERE)
import blueprint_fetch as bf  # noqa: E402

failed = 0


def check(name, cond, got=None):
    global failed
    if cond:
        print("  ok    " + name)
    else:
        failed += 1
        print("  FAIL  %s%s" % (name, "" if got is None else "  (got %r)" % (got,)))


def stub_http(answer):
    """Replace bf.http: answer(url, payload) -> dict, or None for a 503."""
    calls = []

    def fake(url, data=None, headers=None, method=None, retries=3):
        q = json.loads(data.decode()) if isinstance(data, (bytes, bytearray)) else {}
        calls.append(q)
        res = answer(url, q)
        bf.HTTP_LAST["failed"] = res is None
        bf.HTTP_LAST["code"] = 503 if res is None else 200
        return res, {}
    bf.http = fake
    return calls


def rankings_answer(fail_spec=None, fail_diff=None, empty=()):
    def answer(url, q):
        v = q.get("variables", {})
        if "characterRankings" in q.get("query", ""):
            if v.get("spec") == fail_spec and (fail_diff is None or v.get("diff") == fail_diff):
                return None
            if v.get("spec") in empty:
                return {"data": {"worldData": {"encounter": {"name": "Kith'ix", "characterRankings": {"rankings": []}}}}}
            return {"data": {"worldData": {"encounter": {"name": "Kith'ix", "characterRankings": {"rankings": []}}}}}
        if "encounter(id" in q.get("query", ""):
            return {"data": {"worldData": {"encounter": {"name": "Kith'ix", "zone": {"id": 53, "name": "The Venomous Abyss"}}}}}
        return {"data": {}}
    return answer


def quiet(fn, *a, **k):
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        out = fn(*a, **k)
    return out, buf.getvalue()


def new_wcl():
    w = bf.WCL("id", "secret")
    w.token = "t"
    w.partition_for = lambda eid: 3       # no partition query in these tests
    return w


print("a ranking query that fails is FAILED, not 'no rankings'")
stub_http(rankings_answer(fail_spec="Preservation", empty=("Augmentation",)))
w = new_wcl()
_, out = quiet(bf.build_reference_wcl, w, 3513, [("Evoker", "Preservation"), ("Evoker", "Augmentation")],
               difficulty=5)
names = [f["spec"] for f in w.failures]
check("the 503 spec is recorded as failed", "Evoker:Preservation" in names, w.failures)
check("with its encounter", any(f["encounter"] == 3513 for f in w.failures), w.failures)
check("the spec with genuinely no rankings is not a failure", "Evoker:Augmentation" not in names, names)
nr = [l for l in out.splitlines() if "no rankings for" in l]
check("'no rankings' does not name the failed spec", nr and not any("Preservation" in l for l in nr), nr)
check("the encounter's log says FAILED and names it",
      any("FAILED" in l and "Evoker Preservation" in l for l in out.splitlines()), out[-600:])

print("a failed Mythic rung followed by Heroic data is still a failure")


def heroic_only(url, q):
    v = q.get("variables", {})
    if "characterRankings" in q.get("query", ""):
        if v.get("diff") == 5:
            return None
        return {"data": {"worldData": {"encounter": {"name": "Nymrissa", "characterRankings": {"rankings": []}}}}}
    return {"data": {}}


stub_http(heroic_only)
w = new_wcl()
quiet(bf.build_reference_wcl, w, 3379, [("Evoker", "Preservation")], difficulty=5)
check("recorded, with the difficulty that failed", any(f["spec"] == "Evoker:Preservation" and f.get("difficulty") == 5
                                                       for f in w.failures), w.failures)

print("a failed encounter lookup is a failure")
stub_http(lambda url, q: None)
w = new_wcl()
_, out = quiet(w.encounter_zone, 3513)
check("recorded against the encounter", any(f["encounter"] == 3513 and f["what"] == "encounter" for f in w.failures),
      w.failures)

print("http() retries a 5xx before giving up, and says it failed")
import importlib  # noqa: E402
bf2 = importlib.reload(bf)      # the real http(), back from the stub
tries = []


class Resp503(urllib.error.HTTPError):
    def __init__(self):
        super().__init__("https://x", 503, "Service Unavailable", {}, io.BytesIO(b"<html>503</html>"))


def urlopen_503(req, timeout=None, context=None):
    tries.append(1)
    raise Resp503()


bf2.urllib.request.urlopen = urlopen_503
bf2.time.sleep = lambda s: None
res, out = quiet(bf2.http, "https://www.warcraftlogs.com/api/v2/client", b"{}", retries=3)
check("three tries", len(tries) == 3, len(tries))
check("returns nothing", res[0] is None, res)
check("and records the failure", bf2.HTTP_LAST.get("failed") is True and bf2.HTTP_LAST.get("code") == 503, bf2.HTTP_LAST)
bf = bf2

print("the run's summary names every failure, and the install is refused")
fails = [{"what": "rankings", "encounter": 3513, "spec": "Evoker:Devastation", "difficulty": 5},
         {"what": "rankings", "encounter": 3513, "spec": "Mage:Fire", "difficulty": 5},
         {"what": "rankings", "encounter": 3379, "spec": "Evoker:Preservation", "difficulty": 5},
         {"what": "encounter", "encounter": 3513, "spec": None, "difficulty": None}]
lines = bf.failure_summary(fails, {3513: "Kith'ix", 3379: "Nymrissa Wavecaller"})
text = "\n".join(lines)
check("loud", lines[0].startswith("FAILED QUERIES"), lines[:1])
check("per encounter, with its specs", "Kith'ix (3513): 2 specs failed: Evoker:Devastation, Mage:Fire" in text, text)
check("and the lookup", "encounter lookup failed" in text, text)
check("names Nymrissa's Preservation", "Nymrissa Wavecaller (3379): 1 spec failed: Evoker:Preservation" in text, text)
installed = []
bf.install_specdata = lambda arg, txt: installed.append(arg)
_, out = quiet(bf.finish_install, "C:/AddOns", "x", fails)
check("not installed", installed == [], installed)
check("says so", "NOT INSTALLED" in out, out)
_, out = quiet(bf.finish_install, "C:/AddOns", "x", [])
check("a clean run still installs", installed == ["C:/AddOns"], installed)

print("a refetch that fails keeps the cached profile")
cached = {"Evoker:Preservation": {"samples": 25}, "Mage:Fire": {"samples": 25}, "__name": "Kith'ix"}
merged = bf.splice_refetch(cached, {}, [("Evoker", "Preservation"), ("Mage", "Fire")],
                           failed={"Evoker:Preservation"})
check("the failed spec's cached profile is kept", merged.get("Evoker:Preservation") == {"samples": 25}, merged)
check("a spec that truly returned nothing is removed, as before", "Mage:Fire" not in merged, merged)
merged = bf.splice_refetch(cached, {"Mage:Fire": {"samples": 20}}, [("Mage", "Fire")], failed=set())
check("a fetched spec replaces the cached one", merged.get("Mage:Fire") == {"samples": 20}, merged)

print("--refetch-encounters limits a refetch")
check("parsed", bf.refetch_encounter_filter("3513, 3379") == {3513, 3379}, bf.refetch_encounter_filter("3513, 3379"))
check("empty means every cached encounter", bf.refetch_encounter_filter("") is None)

print("FETCH FAILURES %s" % ("PASSED" if failed == 0 else "FAILED (%d)" % failed))
sys.exit(1 if failed else 0)
