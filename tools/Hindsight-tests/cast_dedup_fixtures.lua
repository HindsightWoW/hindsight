-- cast_dedup_fixtures.lua - shared by harness_castdedup.lua (the client's
-- NoteCast dedup) and test_cast_dedup.py (casts.count_presses), as
-- gap_fixtures.lua pins gaps.py (ruling 15.3). One fixture per "= name"
-- line; then "milliseconds spell", every line a UNIT_SPELLCAST_SUCCEEDED.
return [[
= same id at +0
500 101
500 101
= same id at +50
500 101
550 101
= same id at +149.9
500 101
649.9 101
= same id at +150
500 101
650 101
= same id at +151
500 101
651 101
= another id between two same-id events
500 101
550 102
600 101
= three same-id events at 100 ms steps
500 101
600 101
700 101
= two events per press, five presses
1000 10060
1000 10060
3000 10060
3000 10060
5000 10060
5000 10060
7000 10060
9000 10060
9000 10060
]]
