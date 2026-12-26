-- harness_buildpull.lua
--
-- BUILD COMPARES THE SELECTED PULL'S OWN TALENTS (PX8).
--
-- Every saved pull stores the build it was pulled on (p.build, a key into
-- MythicMirrorDB.builds, whose `entries` are the purchased talents). Build
-- compared the CURRENT talents instead, so a player who respecced after a
-- pull read that pull's Execution beside a different build's Build tab -
-- two builds on one screen. Rules checked:
--   * with a pull selected, Build compares the talents saved with it, and
--     says so in one muted line;
--   * free (granted) talents, never saved as purchases, still count;
--   * with no pull for the fight, Build uses the current talents and
--     says that instead;
--   * a pull saved on another hero tree is not compared against this
--     tree's players: current talents, and the line says why.

dofile("sweepstub.lua")
-- Release 1, task 9: this harness pins the 1.10.4 Execution or Build tab,
-- which Deep dive draws unchanged; Quick Wins in Focus is harness_quickwins'.
rawset(_G, "HindsightCharDB", rawget(_G, "HindsightCharDB") or {}); HindsightCharDB.view = "deep"
local S = SWEEP
local NS = S.NS
NS.Print = function() end
local emit = print
local failed = 0
local function check(name, cond, got)
    if cond then emit("  ok    " .. name)
    else
        failed = failed + 1
        emit(("  FAIL  %s%s"):format(name,
            got ~= nil and ("  (got " .. tostring(got) .. ")") or ""))
    end
end
S.fire("ADDON_LOADED", "Hindsight"); S.fire("PLAYER_LOGIN")
local function plain(s)
    return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end
local function drawBuild()
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" then w.__text = "" end
    end
    NS.activeTab = "BUILD"
    local ok, err = pcall(NS.RefreshInner)
    if not ok then emit("  draw error: " .. tostring(err)) end
    local all = {}
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__text ~= "" then
            all[#all + 1] = plain(w.__text)
        end
    end
    -- UPDATED the Deep dive cleanup (owner, Dec 26): no paragraphs on the
    -- page; whose talents these are is said in section 1's "?" help, so the
    -- help's text is read with the page's
    for _, s in ipairs(((NS.UI or {}).ddDrawn or {}).sections or {}) do
        for _, h in ipairs(s.help or {}) do all[#all + 1] = plain(h) end
    end
    return "\n" .. table.concat(all, "\n") .. "\n"
end
local function missingNames(d)
    local t = {}
    for _, m in ipairs((d and d.missing) or {}) do t[m.name] = true end
    return t
end

local sel = NS.SelectedEncounter()
local live = NS.MyTalents()
local prof = NS.HeroProfile()
local names = NS.EntryNames()
-- a talent the player has now and most top players take
local dropID, dropName
for _, e in ipairs(NS.RefNodes(prof)) do
    if live.entries[e.id] and (e.count or 0) >= 0.8 * (prof.samples or 1)
       and names[e.id] and names[e.id].name then
        dropID, dropName = e.id, names[e.id].name
        break
    end
end
check("fixture: a talent most top players take, held now", dropID ~= nil)

-- the pull's saved build: the same talents without that one
local snap = {}
for e, r in pairs(live.entries) do if e ~= dropID then snap[e] = r end end
-- a free talent is never saved as a purchase: take one out of the save
-- and make the live tree report it as granted
local freeID
for nid, n in pairs(TALENT.nodes) do
    if n.active and n.active ~= dropID and not n.subTreeID then
        freeID = n.active
        TALENT.nodes[nid].granted = true
        break
    end
end
snap[freeID] = nil
local realGetNodeInfo = C_Traits.GetNodeInfo
C_Traits.GetNodeInfo = function(cfg, nid)
    local info = realGetNodeInfo(cfg, nid)
    local n = TALENT.nodes[nid]
    if info and n and n.granted then info.ranksPurchased = 0; info.activeRank = 1 end
    return info
end
MythicMirrorDB.builds = MythicMirrorDB.builds or {}
MythicMirrorDB.builds["SNAP-1"] = { entries = snap, specKey = "Priest:Shadow",
    buildKey = NS.CurrentBuildKey(), at = 1 }
HindsightCharDB.pulls = HindsightCharDB.pulls or {}
HindsightCharDB.pulls[tostring(sel.id)] = { encounterID = sel.id, label = sel.name,
    kind = "boss", specKey = "Priest:Shadow", buildKey = NS.CurrentBuildKey(),
    build = "SNAP-1", savedAt = 100, stamp = 5, duration = 200, activeDuration = 200,
    castAt = {}, castID = {}, counts = {} }
if NS.InvalidateDiff then NS.InvalidateDiff("harness") end
NS._names, NS._treeMap = nil, nil

print("a selected pull: its own saved talents")
do
    local d = NS.BuildDiff()
    local m = missingNames(d)
    check("the talent dropped from the pull's build reads as missed", m[dropName], dropName)
    local freeName = names[freeID] and names[freeID].name
    check("a free talent is not read as missed", not m[freeName or "?"], freeName)
    local txt = drawBuild()
    -- UPDATED (judge 1.10.2 nit): "your The Twin Fangs pull" read badly;
    -- the line names the fight after the pull: "your pull on The Twin Fangs".
    check("Build says the talents are the pull's",
        txt:find("Talents saved with your pull on " .. sel.name .. ".", 1, true) ~= nil,
        txt:match("\n(Talents saved[^\n]*)\n"))
end

print("no pull for this fight: the current talents, said so")
do
    HindsightCharDB.pulls[tostring(sel.id)] = nil
    local savedLast = HindsightCharDB.lastPull
    HindsightCharDB.lastPull = nil
    if NS.InvalidateDiff then NS.InvalidateDiff("harness") end
    local d = NS.BuildDiff()
    check("the held talent is not missed", not missingNames(d)[dropName], dropName)
    local txt = drawBuild()
    check("Build says these are your current talents",
        txt:find("Your current talents", 1, true) ~= nil)
    HindsightCharDB.lastPull = savedLast
end

print("a pull saved on another hero tree")
do
    HindsightCharDB.pulls[tostring(sel.id)] = { encounterID = sel.id, label = sel.name,
        kind = "boss", specKey = "Priest:Shadow", buildKey = "Priest:Shadow:18",
        heroName = "Voidweaver", build = "SNAP-1", savedAt = 101, stamp = 6,
        duration = 200, activeDuration = 200, castAt = {}, castID = {}, counts = {} }
    if NS.InvalidateDiff then NS.InvalidateDiff("harness") end
    local d = NS.BuildDiff()
    check("its talents are not compared with this tree's players",
        not missingNames(d)[dropName], dropName)
    local txt = drawBuild()
    check("Build says why it shows the current talents",
        txt:find("Your current talents", 1, true) ~= nil and txt:find("Voidweaver", 1, true) ~= nil)
    check("and names the fight after the pull ('your pull on ...')",
        txt:find("your pull on " .. sel.name .. " used Voidweaver", 1, true) ~= nil,
        txt:match("\n(Your current talents[^\n]*)\n"))
end

emit(failed == 0 and "harness_buildpull: all passed"
    or ("harness_buildpull: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
