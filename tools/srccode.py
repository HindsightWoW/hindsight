#!/usr/bin/env python3
"""Read a source file as CODE, for tests that assert on its text.

Several generator tests check the source rather than the behaviour -
that a rule is defined once, that a guard sits inside a branch, that a
constant reaches a hash. Those checks are worth having: they catch the
shape of a change, not just its result.

They also keep failing against correct code.

Four times in one session a source assertion fired on a file that was
right, because it matched PROSE. test_refetch_spec twice in ten minutes:
once because a new comment pushed the word it wanted past a
400-character window, and once because that same comment quoted the
call it was counting and registered as a second call site. The author of
the comment was documenting the very rule the check guards.

A check that fails on correct code is worse than no check. It protects
nothing and it teaches you to ignore the suite - which is exactly what
you must not learn about a suite that also catches real faults.

So: strip COMMENTS before asserting. Both real failures were comments.

STRING LITERALS ARE DELIBERATELY KEPT. A first version removed them too
and immediately broke a correct assertion: test_refetch_spec looks for
"schema" near the digest call, and it lives inside an f-string.
test_cast_rates asserts a quoted event name is ABSENT from the source,
which is also a literal. In this codebase the string literals are
frequently the thing being checked, so removing them would trade four
false failures for a different set.

Docstrings are kept for a narrower version of the same reason: the
triple-quoted strings here are not only docstrings, they also hold the
GraphQL queries, and a test may legitimately assert on a query field.
If a docstring ever causes a false match, reword the prose rather than
widening this.

    from srccode import code_of
    src = code_of("blueprint_fetch.py")
    assert src.count("hashlib.md5(") == 1
"""

import io


def code(text):
    """Source with `#` comments blanked out, everything else intact.

    Hand-rolled rather than tokenize, so it works on a file that does
    not parse - the state a source assertion is most likely to meet.
    Comments are replaced by spaces of the same length and newlines are
    preserved, so offsets, line numbers and window-based assertions all
    still line up with the original file.

    String literals are TRACKED but not removed, so that a `#` inside a
    string is not mistaken for a comment - which would blank the rest of
    a line of real code.
    """
    out = []
    i, n = 0, len(text)
    quote = None
    while i < n:
        ch = text[i]

        if quote:
            if ch == "\\" and i + 1 < n:
                out.append(text[i:i + 2])
                i += 2
                continue
            if text.startswith(quote, i):
                out.append(quote)
                i += len(quote)
                quote = None
                continue
            out.append(ch)
            i += 1
            continue

        if ch == "#":
            j = text.find("\n", i)
            j = n if j < 0 else j
            out.append(" " * (j - i))
            i = j
            continue

        opened = False
        for q in ('"""', "'''", '"', "'"):
            if text.startswith(q, i):
                quote = q
                out.append(q)
                i += len(q)
                opened = True
                break
        if not opened:
            out.append(ch)
            i += 1
    return "".join(out)


def code_of(path):
    with io.open(path, encoding="utf-8") as fh:
        return code(fh.read())


if __name__ == "__main__":
    # Self-check, because a stripper that removed too much would make
    # every assertion built on it pass.
    sample = (
        'x = 1  # hashlib.md5( in a comment\n'
        'def f():\n'
        '    s = "a # hash inside a string"\n'
        '    t = "keep hashlib.md5( here"   # and drop this one\n'
        '    return hashlib.md5(b"x")\n'
    )
    got = code(sample)
    # Two survive: the string literal and the real call. The two that
    # were in comments are gone.
    assert got.count("hashlib.md5(") == 2, got.count("hashlib.md5(")
    assert "x = 1" in got, "real code was stripped"
    assert "a # hash inside a string" in got, "a # in a string ended the line"
    assert "return hashlib" in got
    assert got.count("\n") == sample.count("\n"), "line count changed"
    assert len(got) == len(sample), "offsets changed"
    print("srccode: self-check passed")
