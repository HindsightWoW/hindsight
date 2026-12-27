-- harness_importwarn.lua
--
-- A HERO-TREE ENTRY ON A CHARACTER WITHOUT HERO TALENTS IS NOT A MISSING
-- POINT (2026-09-30).
--
-- "1 logged talent didn't match your tree" showed on every reference build
-- on a levelling Monk. The entry (125027) is the Shado-Pan hero-tree
-- selection: no spell, first in the hero signature. Below hero-talent
-- level the client lists no hero-tree section at all (/hind treecheck:
-- "selection nodes in the tree: 0"), so it can never match - and the
-- import cannot set a hero tree there anyway. On a max-level Evoker the
-- same audit read 0 unmatched. Rule: an unmatched entry that belongs to a
-- hero tree is not counted when the client has no hero section; every
-- other unmatched entry still warns.

dofile("sweepstub.lua")
-- Release 1, task 9: this harness pins the 1.10.4 Execution or Build tab,
-- which Deep dive draws unchanged; Quick Wins in Focus is harness_quickwins'.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S = SWEEP
local NS = S.NS
NS.Print = function() end
local failed = 0
local function check(name, cond, got)
    if cond then print("  ok    " .. name)
    else
        failed = failed + 1
        print(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end

print("the rule")
local F = NS.ImportWarnEntries
check("ImportWarnEntries is reachable", type(F) == "function")
if type(F) == "function" then
    local hero = { [125027] = true }
    local real, skipped = F({ 125027 }, hero, false)
    check("no hero section: a hero entry is not a missing point", #real == 0 and skipped == 1,
        #real .. "/" .. skipped)
    real, skipped = F({ 125027 }, hero, true)
    check("with a hero section it still warns", #real == 1 and skipped == 0)
    real, skipped = F({ 99999 }, hero, false)
    check("a non-hero entry always warns", #real == 1 and skipped == 0)
end

print("the Build tab")
do
    NS.DemoToggle("tank")
    NS.lastEncodeAudit = { unmatched = { 125027 }, folded = {}, partial = {}, matched = 70 }
    local realHS = NS.ClientHasHeroSection
    NS.ClientHasHeroSection = function() return false end
    local realAll = NS.AllHeroEntrySet
    NS.AllHeroEntrySet = function() return { [125027] = true } end
    if NS.DemoScene then NS.DemoScene.noTree = nil end
    local function build()
        for _, w in ipairs(S.widgets) do if w.__kind == "FontString" then w.__text = "" end end
        NS.activeTab = "BUILD"
        pcall(NS.RefreshInner)
        local t = {}
        for _, w in ipairs(S.widgets) do
            if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
                t[#t + 1] = (w.__text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
            end
        end
        return table.concat(t, "\n")
    end
    -- The draw re-encodes and replaces the audit, so pin it for the draw.
    local realEnc = NS.EncodeLoadout
    if realEnc then
        NS.EncodeLoadout = function(...)
            local a, b = realEnc(...)
            NS.lastEncodeAudit = { unmatched = { 125027 }, folded = {}, partial = {}, matched = 70 }
            return a, b, NS.lastEncodeAudit
        end
    end
    local t = build()
    check("no missing-points warning for a hero-tree entry on a levelling character",
        not t:find("didn't match your tree", 1, true))
    -- UPDATED the Deep dive cleanup (owner, Dec 26): no paragraphs on the
    -- page; the line is in section 3's "?" help. UPDATED (owner, Dec 27):
    -- section 2 now, the tree a fold above it
    local h3 = table.concat((((NS.UI.ddDrawn or {}).sections or {})[2] or {}).help or {}, "\n")
    check("a quiet line says why instead", h3:find("Hero talents aren't unlocked", 1, true) ~= nil, h3)
    NS.ClientHasHeroSection = realHS
    NS.AllHeroEntrySet = realAll
    NS.EncodeLoadout = realEnc
    NS.DemoOff()
end

print(failed == 0 and "harness_importwarn: all passed"
    or ("harness_importwarn: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
