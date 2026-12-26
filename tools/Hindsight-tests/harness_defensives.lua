-- Personal vs group defensives.
--
-- The death panel's "N defensives were ready when you died" is a claim
-- about tools the player was expected to spend ON THEMSELVES. Counting
-- Pain Suppression and Power Word: Barrier in that number states a
-- personal miss the data does not support: those cooldowns are normally
-- budgeted for the group, and pressing one on yourself is a judgement
-- call, not an obligation. This harness pins the classification so the
-- distinction cannot quietly collapse back into one list.

local M = dofile("wowstub.lua")
local ROOT = M.mustLoad({ "MM_Core.lua" })
local MM = ROOT.MM
assert(MM, "MM namespace missing - MM_Core did not attach to ROOT.MM")

local fails = 0
local function check(name, cond)
    if cond then
        print("  ok    " .. name)
    else
        print("  FAIL  " .. name)
        fails = fails + 1
    end
end

assert(type(MM.IsExternalDefensive) == "function",
    "IsExternalDefensive is missing - the personal/group split is gone")

-- Group cooldowns: on the tracked list because they CAN save the
-- caster, but never counted as a personal miss.
local GROUP = {
    [33206]  = "Pain Suppression",
    [62618]  = "Power Word: Barrier",
    [47788]  = "Guardian Spirit",
    [15286]  = "Vampiric Embrace",
    [6940]   = "Blessing of Sacrifice",
    [116849] = "Life Cocoon",
    [102342] = "Ironbark",
    [97462]  = "Rallying Cry",
    [98008]  = "Spirit Link Totem",
    [51052]  = "Anti-Magic Zone",
}
for sid, nm in pairs(GROUP) do
    check(nm .. " is a group tool", MM.IsExternalDefensive(sid) == true)
end

-- Personal survival cooldowns. A false positive here is worse than a
-- false negative: it would silently drop a real defensive out of the
-- count the panel leads with.
local PERSONAL = {
    [19236]  = "Desperate Prayer",
    [47585]  = "Dispersion",
    [586]    = "Fade",
    [871]    = "Shield Wall",
    [498]    = "Divine Protection",
    [22812]  = "Barkskin",
    [104773] = "Unending Resolve",
    [45438]  = "Ice Block",
    [48792]  = "Icebound Fortitude",
    [20594]  = "Stoneform",
}
for sid, nm in pairs(PERSONAL) do
    check(nm .. " is personal", MM.IsExternalDefensive(sid) == false)
end

-- Ids arrive from saved death records, where they may be strings.
check("string ids are tolerated", MM.IsExternalDefensive("33206") == true)
check("nil id is not a group tool", MM.IsExternalDefensive(nil) == false)
check("unknown id is not a group tool", MM.IsExternalDefensive(999999) == false)

-- Records written before the split carry a name but no usable id.
if MM.IsExternalDefensiveByName then
    check("name fallback exists and is callable",
        type(MM.IsExternalDefensiveByName) == "function")
    check("unknown name is not a group tool",
        MM.IsExternalDefensiveByName("Not A Real Spell") == false)
    check("nil name is not a group tool",
        MM.IsExternalDefensiveByName(nil) == false)
else
    print("  FAIL  IsExternalDefensiveByName missing"
        .. " - old death records lose their group labels")
    fails = fails + 1
end

-- 14.10 (judge 2026-11-20): one flag covered raid-wide tools and
-- single-target ones, and Survival called Time Dilation a "raid
-- cooldown". The table keeps its entries; each value is now its kind.
print("14.10: each group tool has a kind, 'raid' or 'ally'")
check("NS.ExternalKind exists", type(MM.ExternalKind) == "function")
if type(MM.ExternalKind) == "function" then
    local ALLY = { 33206, 47788, 1022, 6940, 3411, 116849, 102342, 357170, 53480 }
    local RAID = { 62618, 271466, 15286, 97462, 98008, 207399, 51052, 740, 363534, 374227 }
    local badA, badR = {}, {}
    for _, sid in ipairs(ALLY) do if MM.ExternalKind(sid) ~= "ally" then badA[#badA + 1] = sid end end
    for _, sid in ipairs(RAID) do if MM.ExternalKind(sid) ~= "raid" then badR[#badR + 1] = sid end end
    check("Time Dilation (357170) is 'ally'", MM.ExternalKind(357170) == "ally")
    check("the nine 'ally' entries", #badA == 0)
    check("the ten 'raid' entries, Rewind and Zephyr among them", #badR == 0)
    check("a personal tool has no kind", MM.ExternalKind(22812) == nil)
    check("string ids are tolerated", MM.ExternalKind("357170") == "ally")
    check("IsExternalDefensive is still true for both kinds",
        MM.IsExternalDefensive(357170) == true and MM.IsExternalDefensive(363534) == true)
end

if fails > 0 then
    print(("harness_defensives: %d FAILED"):format(fails))
    os.exit(1)
end
print("the death row names what was available")
-- The damage window and the defensive states were two tables side by
-- side with a sentence underneath asking the reader to cross-reference
-- them. "661K Calcified Corpse" on the left and "Dispersion READY
-- unused" on the right is the most coachable fact this addon produces,
-- and it was split across six inches of screen.
do
    local raw = io.open("Hindsight/UI_Survival.lua"):read("*a")
    local code = {}
    for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
        local cut = line:find("%-%-")
        code[#code + 1] = cut and line:sub(1, cut - 1) or line
    end
    code = table.concat(code, "\n")

    -- The death row used to append "N were ready: ..." to the killing
    -- blow's cell. It overflowed its 20 px row and drew over the rows
    -- beneath (live screenshot), so it was removed: YOUR DEFENSIVES AT
    -- DEATH sits beside the death row at the same height and carries
    -- every tool. These checks pinned the removed code and failed
    -- silently for a release, because this file always printed "all
    -- passed" (found 2026-10-17). They now pin the design that replaced it.
    check("the death row carries no ready list (it overflowed its row)",
        code:find("readyNames", 1, true) == nil)
    check("the panel beside it lists the defensives",
        code:find("YOUR DEFENSIVES AT DEATH", 1, true) ~= nil)
    -- PERSONAL FIRST. Group cooldowns answering "what could I have
    -- pressed for myself" first is how "you died with Barrier up"
    -- reads as a personal miss.
    check("personal tools before group tools",
        code:find("personal, grp = {}, {}", 1, true) ~= nil)
    -- Unknown stays unknown: a tool the addon could not read is not
    -- evidence that something was available.
    check("unreadable tools are not shown as available",
        code:find('state = "NOT IN BAGS"', 1, true) ~= nil
        -- UPDATED 1.10.3 (ruling 009 section 8 row 6): "STATE UNKNOWN" is
        -- now the plain "can't tell"; same state, same intent.
        and code:find('state = "can\'t tell"', 1, true) ~= nil)
end

-- ---- 14.10, drawn: the detail cell and the sentence -------------------
local P = dofile("b_prelude.lua")
-- Release 1, task 8: this harness pins the 1.10.4 Stay Alive tab, which
-- Deep dive draws unchanged; Stay Alive in Focus is harness_stayalive's.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S2, NS2, T2 = P.S, P.NS, P.T
if NS2.Frame then NS2.Frame:Show() end
local quiet = function() end
local function drawTools(tools)
    print = quiet; NS2.DemoToggle("tank"); print = P.realPrint
    local MM2 = NS2.MM
    local realB = MM2.BuildEncounterSummary
    MM2.BuildEncounterSummary = function(...)
        local s = realB(...)
        if type(s) == "table" and s.lastPullDeaths and s.lastPullDeaths[#s.lastPullDeaths] then
            s.lastPullDeaths[#s.lastPullDeaths].tools = tools
        end
        return s
    end
    local txt = P.draw("SURVIVAL")
    MM2.BuildEncounterSummary = realB
    print = quiet; NS2.DemoToggle("off"); print = P.realPrint
    return txt
end
print("14.10: Time Dilation reads 'external'; the sentence names each kind")
do
    local txt = drawTools({
        { name = "Obsidian Scales", sid = 363916, ready = true, external = false },
        { name = "Renewing Blaze", sid = 374348, ready = true, external = false },
        { name = "Time Dilation", sid = 357170, ready = true, external = true },
    })
    -- UPDATED the Deep dive cleanup (owner, Dec 26): the table is the right
    -- column of "Your last death that counted: could you have lived?", a
    -- row each: the name, its state, then its kind
    local function def(name)
        for _, r in ipairs((NS2.UI.ddDrawn or {}).defs or {}) do if r.name == name then return r end end
        return {}
    end
    check("Time Dilation's detail reads 'external'", def("Time Dilation").detail == "external"
        and txt:find("\nexternal\n", 1, true) ~= nil, def("Time Dilation").detail)
    check("and not 'raid cooldown'", not txt:find("raid cooldown", 1, true))
    local want = "2 personal defensives were ready when you died. Whether they fit this damage is your call."
        .. " 1 external was also ready: a call for the group, not just you."
    check("the owner's sentence, word for word", txt:find(want, 1, true) ~= nil,
        txt:match("\n([^\n]*ready when you died[^\n]*)"))
    txt = drawTools({
        { name = "Obsidian Scales", sid = 363916, remain = 40, external = false },
        { name = "Rewind", sid = 363534, ready = true, external = true },
    })
    check("Rewind's detail reads 'raid cooldown'", def("Rewind").detail == "raid cooldown"
        and txt:find("\nraid cooldown\n", 1, true) ~= nil, def("Rewind").detail)
    check("Rewind ready alone: '1 raid cooldown was ready when you died: a call for the group, not just you.'",
        txt:find("\n1 raid cooldown was ready when you died: a call for the group, not just you.\n", 1, true) ~= nil,
        txt:match("\n([^\n]*ready when you died[^\n]*)"))
    txt = drawTools({
        { name = "Rewind", sid = 363534, ready = true, external = true },
        { name = "Time Dilation", sid = 357170, ready = true, external = true },
    })
    check("both kinds: '1 raid cooldown and 1 external were ready when you died: ...'",
        txt:find("\n1 raid cooldown and 1 external were ready when you died: a call for the group, not just you.\n", 1, true) ~= nil,
        txt:match("\n([^\n]*ready when you died[^\n]*)"))
    check("no dash and no double space in the sentence", not txt:find("also ready -", 1, true)
        and not (txt:match("\n([^\n]*ready when you died[^\n]*)") or ""):find("  ", 1, true))
end
fails = fails + P.failed

if fails > 0 then
    print("harness_defensives: " .. fails .. " FAILED")
    os.exit(1)
end
print("harness_defensives: all passed")
