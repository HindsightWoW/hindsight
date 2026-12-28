-- harness_pullsessions.lua
--
-- DEATH HISTORY 1 (owner, Dec 27): pulls are numbered within their
-- session ("Monday, pull 21"), never by where they sit in the saved list,
-- and Deep dive's "Every pull" groups them by session, newest first.
--
-- Checked:
--   * NS.PullSessions: a 3-hour gap starts a session; numbers restart in
--     each; a pull with no time joins the session after it; the session's
--     name is NS.SessionName's ("Tonight", a weekday, a date);
--   * Every pull lists every saved pull on this boss and difficulty,
--     newest session first, a line naming each session above its pulls,
--     each pull numbered within its session;
--   * its answer still counts the session the page reads, and says which;
--   * the session line is a subheading (owner, Dec 27 evening): brighter
--     than the rows, semibold, with a divider under it, never a row;
--   * the "Counted" tag fits the row: 18 px high, inside its 26 px row;
--   * Stay Alive numbers the same pull the same way.

local P = dofile("b_prelude.lua")
local S, NS, T, check, plain = P.S, P.NS, P.T, P.check, P.plain
if NS.Frame then NS.Frame:Show() end
local quiet = function() end
local H = 3600
local NOW = os.time({ year = 2026, month = 12, day = 27, hour = 21, min = 0, sec = 0 })
S.M.set("time", function(t) if t then return os.time(t) end return NOW end)

print("NS.PullSessions: numbered within each session")
do
    local list = {
        { ts = NOW - 50 * H }, { ts = NOW - 50 * H + 300 }, { ts = NOW - 50 * H + 600 },   -- one session
        { ts = NOW - 26 * H },                                                           -- the next day
        { ts = nil },                                                                    -- no time: joins tonight
        { ts = NOW - 600 }, { ts = NOW - 300 },                                          -- tonight
    }
    local at, sessions = NS.PullSessions(list)
    check("three sessions", #sessions == 3, #sessions)
    local ns = {}
    for i = 1, #list do ns[i] = at[i].s .. "." .. at[i].n end
    check("numbers restart in each session", table.concat(ns, " ") == "1.1 1.2 1.3 2.1 3.1 3.2 3.3",
        table.concat(ns, " "))
    check("a pull with no time joins the session after it", at[5].s == 3)
    check("tonight's session is called Tonight", sessions[3].head == "Tonight", sessions[3].head)
    check("an earlier one by its day", sessions[1].head == os.date("%A", NOW - 50 * H), sessions[1].head)
    check("the label names the session", NS.PullLabel(at, sessions, 2) == sessions[1].head .. ", pull 2",
        NS.PullLabel(at, sessions, 2))
    check("and the short one only the number", NS.PullLabel(at, sessions, 7, true) == "Pull 3")
    local at2 = NS.PullSessions({})
    check("an empty list", #at2 == 0)
end

-- a boss's saved history: 4 pulls two days ago, then 3 tonight
local function history(sel)
    local id = tostring(sel and sel.id)
    local pulls = {}
    local function pull(ts, deathAt, name)
        pulls[#pulls + 1] = { ts = ts, date = os.date("%Y-%m-%d %H:%M", ts), duration = 200, success = false,
            deaths = deathAt and { { t = deathAt, causeID = 77, spellName = name, cause = name } } or {},
            groupDeaths = {} }
    end
    pull(NOW - 50 * H, 40, "Old Cleave"); pull(NOW - 50 * H + 400, 50, "Old Cleave")
    pull(NOW - 50 * H + 800, nil); pull(NOW - 50 * H + 1200, 60, "Old Burn")
    pull(NOW - 1200, 70, "Venom Rupture"); pull(NOW - 800, nil); pull(NOW - 400, 90, "Venom Rupture")
    return { encounters = { [id .. "-16"] = { name = sel.name, pulls = pulls } }, runs = {}, sessionLog = {} }
end

print("Every pull groups by session, newest first")
do
    print = quiet; NS.DemoToggle("tank"); print = P.realPrint
    HindsightCharDB.view = "deep"
    local MM = NS.MM
    local sel = NS.SelectedEncounter()
    local hist = history(sel)
    local realH, realSP = MM.Hist, NS.SelectedPull
    local lp = realSP and realSP()
    MM.Hist = function() return hist end
    NS.SelectedPull = function()
        local c = {}
        for k, v in pairs(lp or {}) do c[k] = v end
        c.difficultyID = 16
        return c
    end
    local realFO = T.FoldOpen
    T.FoldOpen = function(key, def) if key == "deep.pulls" then return true end return realFO(key, def) end
    local txt = P.draw("OVERVIEW")
    T.FoldOpen = realFO
    local dd = NS.UI.ddDrawn or {}
    local ev = dd.pulls or {}
    local got = {}
    for _, e in ipairs(ev) do got[#got + 1] = tostring(e.label) end
    local day = os.date("%A", NOW - 50 * H)
    check("every saved pull, newest first, numbered within its session",
        table.concat(got, " | ") == table.concat({ "Tonight, pull 3", "Tonight, pull 2", "Tonight, pull 1",
            day .. ", pull 4", day .. ", pull 3", day .. ", pull 2", day .. ", pull 1" }, " | "),
        table.concat(got, " | "))
    check("each row reads its number within the session", ev[1] and ev[1].pull == 3 and ev[4] and ev[4].pull == 4)
    local heads = dd.pullSessions or {}
    check("a line names each session above its pulls",
        heads[1] == "Tonight  \194\183  3 pulls" and heads[2] == day .. "  \194\183  4 pulls",
        table.concat(heads, " / "))
    check("and is drawn", txt:find("Tonight  \194\183  3 pulls", 1, true) ~= nil
        and txt:find(day .. "  \194\183  4 pulls", 1, true) ~= nil)
    -- the session line: a subheading, not a row
    local hexText = T.hex(T.text, ""):sub(1, 10)
    local headW, rules, tags = {}, {}, {}
    for _, w in ipairs(S.widgets) do
        if w.__shown and rawget(w, "hindsightSessionHead") then headW[#headW + 1] = w end
        if w.__shown and rawget(w, "hindsightSessionRule") then rules[#rules + 1] = w end
        if w.__shown and rawget(w, "hindsightPullTag") then tags[#tags + 1] = w end
    end
    local bright = #headW == 2
    for _, w in ipairs(headW) do
        if tostring(w.__text):sub(1, 10) ~= hexText or w.__weight ~= "semibold" then bright = false end
    end
    check("each session line is brighter and semibold", bright, #headW)
    local ruled = #rules == #headW and #rules > 0
    for _, h in ipairs(headW) do
        local under = false
        for _, r in ipairs(rules) do
            if r.__y < h.__y - 14 and r.__y > h.__y - 26 and (r.__h or 0) <= 1 and (r.__w or 0) > 600 then under = true end
        end
        if not under then ruled = false end
    end
    check("with a divider under it", ruled, #rules)
    local small = #tags > 0
    for _, t in ipairs(tags) do if (t.__h or 99) > 18 then small = false end end
    check("the Counted tag is 18 px high at most, inside its 26 px row", small, tags[1] and tags[1].__h)
    check("no pull is numbered by its place in the saved list", not txt:find("\nPull 7\n", 1, true)
        and not txt:find("\nPull 5\n", 1, true))
    -- the answer counts tonight's pulls, the page's session
    local sec
    for _, x in ipairs(dd.sections or {}) do if x.question == NS.UI.DD_Q.pulls then sec = x end end
    check("the answer counts the session and says which",
        sec and plain(sec.answer or "") == "Your death counted on 2 of 3 Mythic pulls tonight.", sec and sec.answer)
    -- an earlier session's death is judged as the summary judges one
    check("an earlier session's death is counted or not like tonight's",
        ev[4] and ev[4].tag == "Counted" and ev[5] and ev[5].tag == nil, ev[4] and tostring(ev[4].tag))
    -- folded: the newest 6, the button counts every pull
    T.FoldOpen = function(key, def) if key == "deep.pulls" then return false end return realFO(key, def) end
    P.draw("OVERVIEW")
    T.FoldOpen = realFO
    dd = NS.UI.ddDrawn or {}
    check("folded: the newest 6 pulls", #(dd.pulls or {}) == 6, #(dd.pulls or {}))
    check("and the button counts every saved pull", dd.showAll == "Show all 7 pulls", dd.showAll)

    print("Stay Alive numbers the same pull the same way")
    local sv = P.draw("SURVIVAL")
    check("Stay Alive names tonight's pull 3", sv:find("\nPull 3\n", 1, true) ~= nil)
    check("and never its place in the saved list", not sv:find("\nPull 7\n", 1, true))

    MM.Hist, NS.SelectedPull = realH, realSP
    print = quiet; NS.DemoToggle("off"); print = P.realPrint
end

P.done("harness_pullsessions")
