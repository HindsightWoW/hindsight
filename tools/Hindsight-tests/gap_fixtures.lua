-- gap_fixtures.lua - shared by harness_gapparity.lua (the client) and
-- test_gaps.py (gaps.py). A .lua file so the release gate copies it with
-- the harnesses; the fixtures are the long string below.
return [[
# Fixtures for the client (harness_gapparity.lua) and gaps.py (test_gaps.py).
# One fixture per "= name" line; then "seconds EVENT spell".
# EVENT: START STOP CHSTART CHSTOP EMPSTART EMPSTOP SUCC (UNIT_SPELLCAST_*).
= instants back to back
0.5 SUCC 101
1.5 SUCC 102
2.6 SUCC 101
6.0 SUCC 103
6.9 SUCC 101
= a hardcast closes its own gap
0.2 START 201
1.7 SUCC 201
1.7 STOP 201
5.0 SUCC 101
= an instant during a hardcast is not a gap
1.0 START 201
1.4 SUCC 101
2.5 SUCC 201
2.5 STOP 201
6.5 SUCC 101
= a channel, with its ticks and an instant inside it
1.0 SUCC 101
2.0 CHSTART 301
2.0 SUCC 301
3.0 SUCC 301
3.5 SUCC 102
4.0 STOP 999
5.0 CHSTOP 301
9.0 SUCC 101
= a cancelled cast
0.5 START 201
1.0 STOP 201
4.5 SUCC 101
4.6 SUCC 101
= a long pause is not kept
1.0 SUCC 101
75.0 SUCC 101
78.5 SUCC 102
= an empowered cast is held, not idle
1.0 SUCC 101
2.0 EMPSTART 355936
2.0 SUCC 355936
4.5 EMPSTOP 355936
5.6 SUCC 101
9.0 SUCC 102
= two channels in a row
1.0 CHSTART 301
1.0 SUCC 301
3.0 CHSTOP 301
3.2 CHSTART 301
3.2 SUCC 301
5.2 CHSTOP 301
8.0 SUCC 101
]]
