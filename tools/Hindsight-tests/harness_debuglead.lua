-- harness_debuglead.lua
--
-- RULING 009 (1.10.3), B12 and section 1.7 item 2: /hind debug prints each
-- tab's lead template id, so a reader's report can be matched to the
-- template it saw. "lead: Execution E6" on a short pull (Builder A's
-- fixture: 521 s, died at 105 s); one line per tab, and the Overview's
-- line names the tab it quotes.

local P = dofile("b_prelude.lua")
local S, NS, check = P.S, P.NS, P.check
local F = dofile("a_execfix.lua")
local function debugOut()
    local lines = {}
    local realPrint, realNP = print, NS.Print
    print = function(...) local t = {} for i = 1, select("#", ...) do t[#t + 1] = tostring((select(i, ...))) end lines[#lines + 1] = table.concat(t, " ") end
    NS.Print = function(m) lines[#lines + 1] = tostring(m) end
    pcall(SlashCmdList.HINDSIGHT, "debug")
    print, NS.Print = realPrint, realNP
    local plain = {}
    for _, l in ipairs(lines) do plain[#plain + 1] = P.plain(l) end
    return "\n" .. table.concat(plain, "\n") .. "\n"
end
local function has(out, line) return out:find("\n[^\n]-" .. line:gsub("%p", "%%%0") .. "\n") ~= nil end

print("a demo scene: one lead line per tab, matching each tab's lead")
for _, scene in ipairs({ "healer", "tank" }) do
    print = function() end; NS.DemoToggle(scene); print = P.realPrint
    local out = debugOut()
    local B, E, Sv = NS.BuildLead(), (NS.ExecutionSummary() or {}).lead, NS.SurvivalLead()
    check(scene .. ": lead: Build", B and has(out, "lead: Build " .. B.template), B and B.template)
    check(scene .. ": lead: Execution", E and has(out, "lead: Execution " .. E.template), E and E.template)
    check(scene .. ": lead: Survival", Sv and has(out, "lead: Survival " .. Sv.template), Sv and Sv.template)
    local L, a = NS.OverviewLead()
    local name = a and (a:sub(1, 1) .. a:sub(2):lower())
    check(scene .. ": lead: Overview names the tab it quotes",
        L and has(out, "lead: Overview (" .. name .. " " .. L.template .. ")"), name)
    print = function() end; NS.DemoToggle("off"); print = P.realPrint
end

print("the short pull: lead: Execution E6")
do
    F.install(S.M, NS, F.prof(20))
    F.run(F.inside(), { duration = 521, diedAt = 105 })
    local out = debugOut()
    check("lead: Execution E6", has(out, "lead: Execution E6"), out:match("\n(lead: Execution[^\n]*)"))
end
P.done("harness_debuglead")
