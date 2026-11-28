"""audit_cast_rates: a flagged cast log is explained by the build's own
links when one press logs two ids, and is NOT explained away when the
spec simply casts fast."""
import sys
sys.path.insert(0, '.')
import audit_cast_rates as ar

def row(cpm, cofire=None, dur=240):
    r = {"cpm": {str(k): v for k, v in cpm.items()}, "dur": dur}
    if cofire is not None:
        r["cofire"] = cofire
    return r

# Spec A: id 2 lands in the same millisecond straight after id 1, every
# time - one press, two ids. 100 + 100 a minute reads as 200.
echo_cf = {"n": {"1": 400, "2": 400, "3": 10}, "after": {"2": {"1": 400}}, "any": {"2": 400}}
spec_a = {"parses": [row({1: 100, 2: 100, 3: 2.5}, echo_cf) for _ in range(8)]}
# Spec B: genuinely fast, no same-millisecond partners at all.
fast_cf = {"n": {"4": 400, "5": 400}, "after": {}, "any": {}}
spec_b = {"parses": [row({4: 100, 5: 95}, fast_cf) for _ in range(8)]}
# Spec C: normal rates, never flagged.
spec_c = {"parses": [row({6: 30, 7: 20}, {"n": {}, "after": {}, "any": {}}) for _ in range(8)]}
cache = {"__acc_3420": {"X:Echo": spec_a, "X:Fast": spec_b, "X:Calm": spec_c},
         "__meta": {"ignored": True}}

rows = ar.audit(cache)
by = {}
for r in rows:
    by.setdefault(r["spec"], []).append(r)
assert set(by) == {"X:Echo", "X:Fast"}, set(by)
print("flags only the logs over 180 a minute            OK")

e = by["X:Echo"][0]
assert abs(e["total"] - 202.5) < 0.01, e["total"]
assert e["after_links"] < 180, e["after_links"]
assert 2 in e["gone"], e["gone"]
assert abs(e["same_ms"] - 100) < 0.01, e["same_ms"]
print("one press logging two ids is explained by the links  OK")

f = by["X:Fast"][0]
assert f["after_links"] > 180 and f["gone"] == [] and f["same_ms"] == 0, f
print("a fast spec is not explained away                   OK")

only = ar.audit(cache, "X:Fast")
assert {r["spec"] for r in only} == {"X:Fast"}
print("--spec narrows to one spec                          OK")

# output runs end to end on a file
import json, os, tempfile, io, contextlib
d = tempfile.mkdtemp(); p = os.path.join(d, "build_test.json")
open(p, "w").write(json.dumps(cache))
buf = io.StringIO()
with contextlib.redirect_stdout(buf):
    rc = ar.main(["--cache", p])
out = buf.getvalue()
assert rc == 0 and "X:Echo: 8 logs flagged; 0 still over 180" in out and "X:Fast: 8 logs flagged; 8 still over 180" in out, out
print("the report says which are still over after the links  OK")
print("test_audit_cast_rates: PASS")
