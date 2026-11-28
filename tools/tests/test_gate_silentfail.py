"""The gate reads a harness's output, not only its exit code: a FAIL
line with exit 0 is a failure (harness_castfilter and harness_defensives
did exactly that for a release)."""
import sys
sys.path.insert(0, '.')
import release_gate as g

assert g.silent_fail(0, "  ok    a\n  FAIL  b is wrong\nharness_x: all passed\n") == "FAIL  b is wrong"
assert g.silent_fail(0, "  ok    a\nharness_x: all passed\n") is None
assert g.silent_fail(1, "  FAIL  b\n") is None          # the exit code already says so
assert g.silent_fail(0, "  ok    names a FAILED thing\n") is None   # FAIL must lead the line
assert g.silent_fail(0, None) is None
print("test_gate_silentfail: PASS")
