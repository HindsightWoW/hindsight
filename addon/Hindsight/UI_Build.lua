-- Hindsight UI_Build.lua
-- The BUILD tab: what differs from the reference build, the split
-- decisions the reference does not agree on, and the talent tree as
-- evidence beneath them. Extracted from UI.lua in the 2026-09-05
-- split; the body is unchanged, only the shared names below are now
-- bound from the surface UI.lua publishes (it loads first).

local ADDON_NAME, NS = ...
local T = NS.T
local UI = NS.UI

local CONTENT_W, TREE_H = UI.CONTENT_W, UI.TREE_H
local INSET = UI.INSET   -- rows start INSET in from the panel's edge (UI.lua): a full-width line is that much narrower
local content = UI.content
local TakeHeader, TakeRow, TakeTree = UI.TakeHeader, UI.TakeRow, UI.TakeTree
local FitRow, Stripe = UI.FitRow, UI.Stripe

-- the tree fold's line, closed or open (owner, Dec 27; DDTalents2.html)
UI.TREE_LEGEND = "Blue ring: they take it, you don't. White ring: you take it, most of them don't."
    .. " Hover a talent to read it."
local function DrawBuild(y)
    -- ONE lookup path. This gated on MyProfile() while every comparison
    -- below it runs on HeroProfile(), so the empty-state check and the
    -- thing being compared could disagree: MyProfile finds a spec-wide
    -- profile, the screen renders, and HeroProfile then reports nomatch
    -- into a layout that already promised data. Ask the same question
    -- the content asks.
    -- `or` truncates for the same reason `and` does, so key was always
    -- nil on the HeroProfile branch.
    local prof, key
    if NS.HeroProfile then prof, key = NS.HeroProfile()
    else prof, key = NS.MyProfile() end
    if not prof then prof, key = NS.MyProfile() end
    if not prof then
        local r; r, y = TakeRow(y)
        local stubLine = NS.NotInReferenceLine and NS.NotInReferenceLine()
        if stubLine then
            r.left:SetWidth(CONTENT_W - INSET - 10)
            r.left:SetText(T.hex(T.muted, stubLine))
            y = FitRow(r, y, 0)
        else
            r.left:SetText(T.hex(T.text2, "No reference data for " .. tostring(key)))
        end
        return y
    end

    local nProfiles = (NS.ProfileCount and NS.ProfileCount()) or 0
    if nProfiles == 0 then
        y = TakeHeader("NO REFERENCE DATA", y)
        local r; r, y = TakeRow(y)
        r.left:SetText(T.hex(T.text2,
            "Hindsight ships with top-parse data for every spec, and none was found."))
        local r2; r2, y = TakeRow(y)
        r2.left:SetText(T.hex(T.muted,
            "Hindsight's data files are missing. Reinstall the addon."))
        local r3; r3, y = TakeRow(y)
        r3.left:SetText(T.hex(T.muted,
            "The SURVIVAL tab works without it: your own pulls are recorded locally."))
        return y
    end

    -- Two returns, so the `and/or` idiom cannot be used here: it
    -- collapses everything after the first value and would throw the
    -- reason away at the call site that exists to show it.
    local diff, whyNo
    if NS.BuildDiff then diff, whyNo = NS.BuildDiff() end
    if not diff and whyNo then
        -- The player's own talents are the missing half, not the
        -- reference. Saying "no data for Priest:Shadow on this
        -- encounter" here would send them to the dropdown to fix
        -- something that is not broken.
        local r; r, y = TakeRow(y)
        r.left:SetText(T.hex(T.text2, "Your talents could not be read."))
        local r2; r2, y = TakeRow(y)
        r2.left:SetWidth(CONTENT_W - 40)
        r2.left:SetText(T.hex(T.muted, tostring(whyNo)
            .. ".  This usually clears on its own - reopen the window,"
            .. " or /reload if it persists."))
        y = FitRow(r2, y, 0)
        return y
    end
    if not diff then
        -- Not the spec's fault when the boss is newer than the reference.
        local stubLine = NS.NotInReferenceLine and NS.NotInReferenceLine()
        if stubLine then
            local r; r, y = TakeRow(y)
            r.left:SetWidth(CONTENT_W - INSET - 10)
            r.left:SetText(T.hex(T.muted, stubLine))
            y = FitRow(r, y, 0)
            return y
        end
        local _, key = NS.MyProfile()
        local r; r, y = TakeRow(y)
        r.left:SetText(T.hex(T.text2,
            string.format("No data for %s on this encounter.", tostring(key))))
        local r2; r2, y = TakeRow(y)
        r2.left:SetText(T.hex(T.muted,
            "Pick another encounter from the dropdown, or this spec may have too few"
            .. " logged parses to draw from yet."))
        return y
    end

    -- ================================================================
    -- QUICK WINS > TALENTS, DEEP DIVE (the Deep dive cleanup, Dec 26;
    -- look/screens/deepdive/DDTalents.html). Three questions:
    --   1 "Is your build right?" (owner, Dec 27; DDTalents2.html)  TAKE
    --     THESE and POINTS TO FREE UP side by side; folded under it, the
    --     talents top players split on
    --   then the tree, a fold closed by default (owner, Dec 27): "Your
    --     tree against theirs · the whole tree", the legend its line
    --   2 "Want to try a top player's build?"  the code and Copy
    -- Explanations are in each "?". Removed from this page: the lead card,
    -- the hero-tree sentence, and the notes that were paragraphs (they are
    -- in the "?" now). TOP PLAYERS SPLIT ON THESE moved into a fold.
    -- ================================================================
    local DD = UI.DD
    local dd = DD.Begin("BUILD")
    local N = diff.samples or 0
    local tal = { missing = {}, extra = {} }
    if NS.CoachBoard then
        local okB, b0 = pcall(NS.CoachBoard)
        if okB and type(b0) == "table" and type(b0.talents) == "table" then tal = b0.talents end
    end
    local missing = tal.missing or {}
    dd.missing = {}

    -- whose talents, and what is left out: the "?" of section 1
    local help1 = { UI.DD_Q.missing,
        "A talent is listed when at least 8 in 10 top players take it and you don't." }
    do
        local src = diff.talentSource
        local p = src and src.pull
        local label = type(p) == "table" and tostring(p.label or "this") or nil
        if src and src.pull and not src.current then
            help1[#help1 + 1] = string.format("Talents saved with your pull on %s.", label)
        elseif src and src.current and not src.demo then
            if src.why == "otherbuild" then
                help1[#help1 + 1] = string.format("Your current talents: your pull on %s used %s, and this compares %s players.",
                    label, tostring(p.heroName or "another hero tree"), tostring(diff.hero and diff.hero.name or "your tree's"))
            elseif src.why == "nosave" then
                help1[#help1 + 1] = string.format("Your current talents: your pull on %s was saved without its talents.", label)
            else
                help1[#help1 + 1] = "Your current talents: no pull recorded for this fight yet."
            end
        end
        local tree = diff.hero and (diff.hero.mode == "hero" or diff.hero.mode == "thin") and tonumber(diff.hero.samples)
        if tree and N > tree then
            help1[#help1 + 1] = string.format("Talents counted across all %d top players, both hero trees.", N)
        end
        if diff.changedLeftOut then
            local built = NS.RefBuiltDate and NS.RefBuiltDate()
            help1[#help1 + 1] = string.format("Left out of this comparison: %s. They changed in %s, after this reference was built%s.",
                table.concat(diff.changedLeftOut, ", "),
                tostring(NS.TalentChanges and NS.TalentChanges.patch or "the latest patch"),
                built and (" (" .. built .. ")") or "")
        end
        local hh = NS.HeroTreeHead and NS.HeroTreeHead()
        if hh then help1[#help1 + 1] = hh end
    end

    -- ---- 1. IS YOUR BUILD RIGHT? (owner, Dec 27; look/screens/deepdive/
    -- DDTalents2.html; was "Which talents are you missing?") ----
    -- Two columns side by side: TAKE THESE, the talents Quick Wins lists
    -- (at least 8 in 10 top players take them, and you don't), and POINTS
    -- TO FREE UP, the talents you take that none or almost none of them do
    -- (TALENT_FREE: 1 in 10 at most). Each row: the icon, the name, its tree
    -- (class, spec or hero) under it, a bar, "n of 25". Where one column is
    -- longer, it stops at the other's length (4 rows at least, 6 at most)
    -- with "+N more, in the tree below". The old folds "More you're
    -- missing" and "You take these, and none of the 25 do" are these
    -- columns now.
    local TALENT_FREE = 0.1
    local free = {}
    for _, x in ipairs(diff.extra or {}) do
        local c = tonumber(type(x) == "table" and x.count) or 0
        if type(x) == "table" and x.name and N > 0 and c / N <= TALENT_FREE then free[#free + 1] = x end
    end
    -- the fewest first (none of them before almost none), else as listed
    local order = {}
    for i, x in ipairs(free) do order[x] = i end
    table.sort(free, function(a, b)
        local ca, cb = tonumber(a.count) or 0, tonumber(b.count) or 0
        if ca ~= cb then return ca < cb end
        return order[a] < order[b]
    end)
    local chip, tone, answer
    if diff.tooFew then
        chip, tone = "Not compared yet", "grey"
        answer = string.format("Only %s in this reference for your spec on this fight, too few to compare talents against.",
            NS.Plural(N, "player"))
    elseif tal.wait then
        chip, tone, answer = "Not compared yet", "grey", tal.wait .. "."
    elseif #missing == 0 then
        chip, tone, answer = "On track", "green", "You take every talent most top players take."
    else
        if tal.optional then chip, tone = "Optional", "grey"
        else chip, tone = string.format("%d to check", #missing), "blue" end
        answer = string.format("%s most top players take that you don't. A swap stays inside one tree:"
            .. " free a point on the right, spend it on the left.", NS.Plural(#missing, "talent"))
        if tal.optional then
            help1[#help1 + 1] = string.format("These are what top players run on %s, not a fix for this difficulty.",
                tostring(tal.optionalOf or "Mythic"))
        end
    end
    if not diff.tooFew then
        help1[#help1 + 1] = string.format("Points to free up: talents you take that at most 1 in 10 of the %d top players do.", N)
    end
    y = DD.Settle(y)   -- an open fold above: its card first (DD.Settle)
    local top = y
    y = DD.Section(y, 1, UI.DD_Q.right, { chip = chip, tone = tone == "blue" and "blue" or tone, help = help1 })
    y = DD.Answer(y, answer)
    if diff.tooFew then return DD.Close(top, y) end
    if tal.wait or (#missing == 0 and #free == 0) then
        y = DD.Close(top, y)
    else
        local of = tonumber(tal.of) or N
        local map = NS.TreeMap and NS.TreeMap()
        if map and UI.SplitClusters then for _, t in ipairs(map.trees or {}) do UI.SplitClusters(t) end end
        -- a talent's tree, from the game's own: "Evoker tree", "Preservation
        -- tree", "Flameshaper tree"; nil when the tree isn't shown
        local function TreeOf(name)
            local hit = map and (map.byName[name] or {})[1]
            local n = hit and hit.node
            if not n then return nil end
            local g = n.group or (n.isHero and 2) or 1
            local t = NS.ColumnTitles and NS.ColumnTitles[g]
            return t and (t .. " tree") or nil
        end
        local W = CONTENT_W - 2 * INSET
        local PADL, GAPC = 38, 28
        local colW = math.floor((W - PADL - GAPC) / 2)
        local xL = INSET + PADL
        local xR = xL + colW + GAPC
        local ROW_H, BAR_W, NUM_W = 44, 120, 70
        local function Rows(nA, nB)
            local lim = math.min(6, math.max(nB, 4))
            if nA <= lim then return nA, 0 end
            return lim - 1, nA - (lim - 1)
        end
        local nTake, moreTake = Rows(#missing, #free)
        local nFree, moreFree = Rows(#free, #missing)
        dd.take, dd.free = {}, {}
        dd.takeMore, dd.freeMore = moreTake, moreFree
        local function Head(x, yy, title, colour, sub)
            local h = DD.Label(12, "semibold")
            h:SetPoint("TOPLEFT", content, "TOPLEFT", x, yy)
            h:SetWidth(colW)
            if h.SetWordWrap then h:SetWordWrap(false) end
            h:SetText(T.hex(colour, title))
            local s2 = DD.Label(13)
            s2:SetPoint("TOPLEFT", content, "TOPLEFT", x, yy - 17)
            s2:SetWidth(colW)
            s2:SetText(T.hex(T.muted, sub))
            return yy - 17 - 18 - 8
        end
        local function Row(x, yy, m, kind)
            local r = DD.Take("talcol", function()
                local f = CreateFrame("Button", nil, content)
                f.hindsightDD = true
                f.rule = T.Fill(f, T.look.barEmpty, 1, "ARTWORK")
                f.rule:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
                f.rule:SetPoint("TOPRIGHT", f, "TOPRIGHT", 0, 0)
                f.rule:SetHeight(1)
                f.icon = T.SpellIcon(f, 28)
                f.icon:SetPoint("LEFT", f, "LEFT", 0, 0)
                f.name = T.Label(f, 16, T.text)
                f.name:SetWordWrap(false)
                f.name.__one = true
                f.name:SetPoint("TOPLEFT", f, "TOPLEFT", 40, -5)
                f.tree = T.Label(f, 12, T.muted)
                f.tree:SetWordWrap(false)
                f.tree.__one = true
                f.tree:SetPoint("TOPLEFT", f, "TOPLEFT", 40, -25)
                f.track = T.Fill(f, T.look.barEmpty, 1, "ARTWORK")
                f.fill = T.Fill(f, T.info, 1, "OVERLAY")
                f.num = T.Label(f, 14, T.text2)
                f.num:SetWordWrap(false)
                f.num.__one = true
                f.num:SetJustifyH("RIGHT")
                f:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
                -- click a row, its node lights up on the tree; again, it clears
                f:SetScript("OnMouseUp", function(s)
                    UI.focusTalent = (UI.focusTalent == s.talentName) and nil or s.talentName
                    if NS.Refresh then NS.Refresh() end
                end)
                return f
            end)
            r:SetPoint("TOPLEFT", content, "TOPLEFT", x, yy)
            r:SetSize(colW, ROW_H)
            r.icon:Set(m.icon or 134400)
            local nameW = colW - 40 - 12 - BAR_W - 12 - NUM_W
            r.name:SetWidth(nameW)
            r.name:SetText(T.hex(T.text, tostring(m.name)))
            local tree = TreeOf(m.name)
            r.tree:SetWidth(nameW)
            r.tree:SetText(tree and T.hex(T.muted, tree) or "")
            if tree then r.tree:Show() else r.tree:Hide() end
            -- the name alone sits at the row's middle when no tree is known
            r.name:ClearAllPoints()
            r.name:SetPoint("TOPLEFT", r, "TOPLEFT", 40, tree and -5 or -13)
            local count = tonumber(m.count) or 0
            local bx = colW - NUM_W - 12 - BAR_W
            r.track:ClearAllPoints(); r.track:SetPoint("TOPLEFT", r, "TOPLEFT", bx, -18); r.track:SetSize(BAR_W, 8)
            local fw = math.floor(BAR_W * count / math.max(1, of) + 0.5)
            local col = (kind == "take") and T.info or T.muted
            r.fill:SetColorTexture(col[1], col[2], col[3], 1)
            r.fill:ClearAllPoints(); r.fill:SetPoint("TOPLEFT", r, "TOPLEFT", bx, -18); r.fill:SetSize(math.max(1, fw), 8)
            if fw > 0 then r.fill:Show() else r.fill:Hide() end
            r.num:ClearAllPoints(); r.num:SetPoint("TOPLEFT", r, "TOPLEFT", colW - NUM_W, -15); r.num:SetWidth(NUM_W)
            r.num:SetText(T.hex(T.text2, string.format("%d of %d", count, of)))
            r.talentName = tostring(m.name)
            r.spellID = m.spellID
            r.hindsightTalentRow = { kind = kind, name = m.name, count = count, of = of, tree = tree, x = x, y = yy }
            r:SetScript("OnEnter", function(s)
                if s.spellID and GameTooltip then
                    T.TipOwner(s, "ANCHOR_RIGHT")
                    if pcall(GameTooltip.SetSpellByID, GameTooltip, s.spellID) then GameTooltip:Show() end
                end
            end)
            return yy - ROW_H
        end
        -- "+N more, in the tree below": a click opens the tree's fold
        local function More(x, yy, n)
            local b = DD.Take("talmore", function()
                local f = CreateFrame("Button", nil, content)
                f.hindsightDD = true
                f.txt = T.Label(f, 14, T.muted)
                f.txt:SetWordWrap(false)
                f.txt.__one = true
                f.txt:SetPoint("LEFT", f, "LEFT", 40, 0)
                f:SetScript("OnClick", function()
                    T.SetFold("dd.build.tree", true)
                    if NS.Refresh then NS.Refresh() end
                end)
                return f
            end)
            b:SetPoint("TOPLEFT", content, "TOPLEFT", x, yy)
            b:SetSize(colW, ROW_H)
            local text = string.format("+%d more, in the tree below", n)
            b.txt:SetWidth(colW - 40)
            b.txt:SetText(T.hex(T.muted, text))
            b.hindsightTreeMore = n
            return yy - ROW_H, text
        end
        local y0 = y
        local allNone = true
        for _, x in ipairs(free) do if (tonumber(x.count) or 0) > 0 then allNone = false end end
        local yl = Head(xL, y0, "TAKE THESE", T.info, "Most top players take them. You don't.")
        local yr = Head(xR, y0, "POINTS TO FREE UP", T.text2, string.format(allNone and "You take them. None of the %d do."
            or "You take them. Almost none of the %d do.", N))
        if #missing == 0 then yl = DD.Line(yl - 12, "Nothing to take.", T.muted, xL, colW) end
        for i = 1, nTake do
            yl = Row(xL, yl, missing[i], "take")
            dd.take[#dd.take + 1] = { name = missing[i].name, count = missing[i].count, of = of, tree = TreeOf(missing[i].name) }
            dd.missing[#dd.missing + 1] = { name = missing[i].name, count = missing[i].count, of = of }
        end
        if moreTake > 0 then yl, dd.takeMoreText = More(xL, yl, moreTake) end
        if #free == 0 then yr = DD.Line(yr - 12, "Nothing to free up.", T.muted, xR, colW) end
        for i = 1, nFree do
            yr = Row(xR, yr, free[i], "free")
            dd.free[#dd.free + 1] = { name = free[i].name, count = tonumber(free[i].count) or 0, of = of, tree = TreeOf(free[i].name) }
        end
        if moreFree > 0 then yr, dd.freeMoreText = More(xR, yr, moreFree) end
        -- the line between the columns
        local yb = math.min(yl, yr)
        local div = DD.Take("talcolrule", function()
            local f = CreateFrame("Frame", nil, content)
            f.tex = T.Fill(f, T.border, 1, "ARTWORK")
            f.tex:SetAllPoints(f)
            return f
        end)
        div:SetPoint("TOPLEFT", content, "TOPLEFT", xL + colW + math.floor(GAPC / 2), y0)
        div:SetSize(1, y0 - yb)
        dd.columns = { xL = xL, xR = xR, w = colW, top = y0, bottom = yb }
        y = yb - 6
        y = DD.Close(top, y)
    end
    -- the talents the field itself splits on (20 to 79%), folded
    local genuine = {}
    for _, m in ipairs(diff.split or {}) do
        if N > 0 and (m.count or 0) / N >= 0.2 then genuine[#genuine + 1] = m end
    end
    if #genuine > 0 then
        help1[#help1 + 1] = string.format("Top players split on these: fewer than 8 in 10 of the %d top players take each of these,"
            .. " and at least 2 in 10 do: both choices are in use. You don't take these;"
            .. " Hindsight isn't pointing either way.", N)
        local nm = {}
        for i = 1, math.min(2, #genuine) do nm[i] = tostring(genuine[i].name) end
        local detail = table.concat(nm, ", ") .. (#genuine > 2 and string.format(" and %d more", #genuine - 2) or "")
        local open
        open, y = DD.Fold(y, "dd.build.split", "Top players split on these", #genuine, detail)
        if open then
            for i, m in ipairs(genuine) do
                local r; r, y = TakeRow(y)
                Stripe(r, i)
                T.EvidenceRow(r, { icon = m.icon or 134400, spellID = m.spellID, spellLabel = m.name,
                    title = T.hex(T.text2, m.name), titleW = CONTENT_W - 140,
                    evidence = T.hex(T.muted, string.format("%d of %d top players take it \194\183 you don't", m.count or 0, N)) })
            end
            y = y - T.gap      -- the fold's inner margin under its rows (DD.Settle)
        end
    end

    -- ---- THE WHOLE TREE, A FOLD (owner, Dec 27; DDTalents2.html; was
    -- section 2) ----
    -- "Your tree against theirs · the whole tree", closed by default, the
    -- legend its line; open, the tree as before. Its notes are in section
    -- 1's "?" (the fold has none): DD.Section keeps help1, so lines added
    -- here show there.
    do
        local help2 = help1
        local hs = diff.heroShare
        if hs and tonumber(hs.samples) and hs.samples ~= N then
            help2[#help2 + 1] = string.format("On hero talents, the number is of the %d who play %s.", hs.samples,
                tostring(hs.name or "this hero tree"))
        end
        local pop = diff.heroPopulation
        if type(pop) == "table" then
            local configID = C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_ClassTalents.GetActiveConfigID()
            local mine = NS.ActiveSubTree and NS.ActiveSubTree(configID)
            local mineN, total = nil, 0
            if mine then
                mineN, total = NS.HeroShare({ heroPopulation = pop }, mine)
                total = total or 0
            end
            if mineN and total > 0 and mineN < total / 2 then
                help2[#help2 + 1] = string.format("Your hero tree is a minority choice: %d of %d reference players run it.%s",
                    mineN, total, (mineN < 5) and (" Too few to compare against, so the"
                        .. " figures here use every top player in the reference.") or "")
            end
        end
        if diff.heroBlind then
            help2[#help2 + 1] = "Hero talents are not compared here: the reference for this fight does not identify"
                .. " a hero tree, so comparing them would invent differences. Class and spec talents"
                .. " are compared normally."
        end
        local map = NS.TreeMap and NS.TreeMap()
        local addN = #diff.missing
        local dropN = #(diff.extra or {})
        local NOTHING = "Nothing to mark: your build and theirs match."
        local open
        open, y = DD.Fold(y, "dd.build.tree", UI.DD_Q.tree, "the whole tree",
            (addN == 0 and dropN == 0) and NOTHING or UI.TREE_LEGEND, false)
        dd.treeOpen = open
        -- a line in the open fold (DD.Answer would be section 1's answer)
        local function Say(yy, text)
            local fs = DD.Label(DD.L.answer)
            fs:SetPoint("TOPLEFT", content, "TOPLEFT", INSET, yy)
            fs:SetWidth(CONTENT_W - 2 * INSET)
            fs:SetText(T.hex(T.text, text))
            return yy - math.max(20, math.ceil(fs:GetStringHeight() or 0)) - 8
        end
        local top2 = y
        if not open then
            -- closed: nothing under it
        elseif addN == 0 and dropN == 0 then
            y = Say(y - 12, NOTHING)
        elseif map and #map.trees > 0 then
            y = Say(y - 12, "Only the differences stand out. Everything else matches.")
            local marks = {}
            for _, m in ipairs(diff.missing) do
                for _, hit in ipairs((map.byName[m.name]) or {}) do
                    marks[hit.node.id] = { kind = "missing", icon = m.icon, name = m.name, count = m.count, total = diff.samples }
                end
            end
            for _, ex in ipairs(diff.extra) do
                local nm = (type(ex) == "table") and ex.name or ex
                for _, hit in ipairs((map.byName[nm]) or {}) do
                    if not marks[hit.node.id] then
                        marks[hit.node.id] = { kind = "extra", name = nm, count = (type(ex) == "table") and ex.count or nil,
                            total = diff.samples }
                    end
                end
            end
            if UI.focusTalent then
                for _, hit in ipairs((map.byName[UI.focusTalent]) or {}) do
                    marks[hit.node.id] = marks[hit.node.id] or { kind = nil }
                    marks[hit.node.id].focus = true
                    marks[hit.node.id].icon = marks[hit.node.id].icon or hit.node.icon
                end
            end
            -- the legend, on one line
            local lg = DD.Label(12)
            lg:SetPoint("TOPLEFT", content, "TOPLEFT", INSET, y)
            lg:SetWidth(CONTENT_W - 2 * INSET)
            local dot = "   \194\183   "
            -- hero nodes are counted over the hero tree's own players
            -- (UI.NodePct), so that n is named too (14.11)
            local num = string.format("Number: how many of %d take it", N)
            local hs = diff.heroShare
            if hs and tonumber(hs.samples) and hs.samples ~= diff.samples then
                num = num .. string.format("; on hero talents, of the %d who play %s", hs.samples, tostring(hs.name or "this hero tree"))
            end
            -- one line, unless the hero tree's count makes it two
            if lg.SetWordWrap then lg:SetWordWrap(num ~= string.format("Number: how many of %d take it", N)) end
            local legend = { "Blue ring: they take it, you don't", "White ring: you take it, most of them don't",
                "Bright: you both do", "Faded: neither", num }
            lg:SetText(T.hex(T.info, legend[1]) .. T.hex(T.muted, dot) .. T.hex(T.mine, legend[2]) .. T.hex(T.muted, dot)
                .. T.hex(T.text2, legend[3]) .. T.hex(T.muted, dot) .. T.hex(T.muted, legend[4]) .. T.hex(T.muted, dot)
                .. T.hex(T.text2, legend[5]))
            dd.legend = legend
            y = y - math.max(22, math.ceil(lg:GetStringHeight() or 0) + 6)
            -- the pull's own talents light the nodes when Build compares a
            -- pull (PX8); the live tree otherwise
            local src = diff.talentSource
            local activeSet = (src and src.pull and not src.current) and diff.mineNodes or nil
            TakeTree(map.trees[1], marks, 0, y, CONTENT_W, nil, activeSet,
                T.text2, diff.rate, diff.samples, diff.heroShare)   -- [B 1.10.3] B1/L8: violet is controls only; chrome is neutral
            y = y - TREE_H - 4
            dd.tree = true
        elseif NS.DemoScene and NS.DemoScene.noTree then
            y = Say(y - 12, string.format("The game draws only your own spec's tree, so this demo's %s tree isn't shown.",
                NS.DemoScene.specName or "Monk"))
        else
            y = Say(y - 12, "The game hasn't shown the talent tree yet. Reopen the window.")
        end
        -- open: the tree draws inside the fold's own card, which grows to
        -- hold it (DD.Settle; owner, Dec 27 evening), not in a panel of
        -- its own under it
        if open then y = y - T.gap end
        local _ = top2
    end

    -- ---- 2. WANT TO TRY A TOP PLAYER'S BUILD? (3 before the tree folded) ----
    do
        y = DD.Settle(y)   -- an open fold above: its card first (DD.Settle)
        local top3 = y
        local help3 = { UI.DD_Q.build,
            "Click Copy build, then press Ctrl+C: addons can't write to the clipboard. Then paste it into the talent window's Import." }
        y = DD.Section(y, 2, UI.DD_Q.build, { help = help3 })
        if not diff.loadout then
            y = DD.Answer(y, "This encounter's data has no sample loadout to copy."
                .. " The talent rows above still show every difference.")
        else
            -- the answer, then the code and Copy build, then how to use it
            -- under the box (owner, Dec 27; DDTalents2.html)
            local line = string.format("One top %splayer's talents.",
                (diff.hero and diff.hero.name) and (diff.hero.name .. " ") or "")
            y = DD.Answer(y, line)
            local matchLine = diff.loadoutHave and diff.loadoutTotal and string.format(
                "%d of %d talents in this string match the talents their log recorded.", diff.loadoutHave, diff.loadoutTotal)
            if matchLine and diff.loadoutStale then
                help3[#help3 + 1] = matchLine:gsub("%.$", "") .. "; they have likely respecced since."
                help3[#help3 + 1] = "This loadout is one sample; the comparison above represents all the top players."
            elseif matchLine then
                help3[#help3 + 1] = matchLine
            end
            -- a logged talent the encoder couldn't place: said, as it changes the import
            local aud = NS.lastEncodeAudit
            if aud and #(aud.unmatched or {}) > 0 and not (NS.DemoScene and NS.DemoScene.noTree) then
                local real, skipped = NS.ImportWarnEntries(aud.unmatched,
                    NS.AllHeroEntrySet and NS.AllHeroEntrySet() or {},
                    NS.ClientHasHeroSection and NS.ClientHasHeroSection())
                if #real > 0 then
                    y = DD.Line(y, string.format("%d logged talent%s didn't match your tree, so the import may leave points unspent. /hind debug names them.",
                        #real, #real == 1 and "" or "s"), T.text2)
                elseif skipped > 0 then
                    help3[#help3 + 1] = "Hero talents aren't unlocked on this character yet; the import sets the hero tree once they are."
                end
            end
            -- Copy build: amber like Copy note (UI.PlanButton), as high as
            -- the code box and level with it, at its right
            local BOX_H = 44
            local btn = DD.Take("copybuild", function()
                local b = UI.PlanButton(content, BOX_H, "amber", 14)
                b.hsTag = "copybuild"   -- a test can tell this amber from gold
                b:SetScript("OnClick", function(s)
                    local bx = s.box
                    if bx and bx.eb then bx.eb:SetFocus(); bx.eb:HighlightText() end
                end)
                return b
            end)
            local bw = btn:Set("Copy build")
            local box = NS.LoadoutBox(diff.loadout)
            box:ClearAllPoints()
            box:SetPoint("TOPLEFT", content, "TOPLEFT", INSET, y)
            box:SetSize(CONTENT_W - 2 * INSET - bw - 12, BOX_H)
            box:Show()
            btn.box = box
            btn:SetHeight(BOX_H)
            btn:SetPoint("TOPLEFT", content, "TOPLEFT", CONTENT_W - INSET - bw, y)
            btn.hindsightCopy = true
            dd.loadout = diff.loadout
            dd.copy = { x = CONTENT_W - INSET - bw, y = y, w = bw, h = BOX_H, boxX = INSET, boxY = y,
                boxW = CONTENT_W - 2 * INSET - bw - 12, boxH = BOX_H }
            y = y - BOX_H - 8
            -- how to use it, under the box
            local how = "Paste it into the talent window's Import. An example to look at, not a recommendation."
            dd.copy.how, dd.copy.howY = how, y
            y = DD.Line(y, how, T.muted)
        end
        y = DD.Close(top3, y)
    end
    return y
end

UI.draws.BUILD = DrawBuild

-- ============================================================
-- QUICK WINS, FOCUS, by role (task 12c; look/screens/quick-wins-healer.png,
-- -dps.png, -tank.png, sizes from QuickWinsHealer.html and its siblings)
-- ============================================================
--
-- What the player pressed and when, judged by role, on the pull shown
-- only. Top to bottom: one line saying what this role is judged on; three
-- numbered blocks (block 1 full width, blocks 2 and 3 side by side), each
-- with a verdict chip, one "why" sentence, its evidence, a link to Deep
-- dive and "Why?"; the talents as one strip. Everything comes from
-- NS.CoachBoard(); this screen chooses nothing. "Why?" swaps a block's
-- evidence for two or three sentences, and back. 120 words at most (as
-- Coach Summary); chart labels (the gap strip's ends, the gaps' times)
-- don't count. No scrolling. Every box is recorded in UI.coachLayout
-- (summary_check.lua). Deep dive keeps UI.draws.EXECUTION and UI.draws.BUILD.

local QB_WORDS = 120
local QB_TALENTS = 4
local QB = {}
-- the look (QuickWinsHealer.html): 16 px between parts, blocks padded
-- 16 / 22, 27 px rows, 24 px icons
local QBL = { gap = 16, padY = 16, padX = 22, disc = 24, head = 13, chipH = 24, why = 15, rowH = 27, rowGap = 3,
    icon = 24, nameW = 190, valW = 120, valHalfW = 120, talNameW = 220, barW = 260, barH = 12, wNameW = 130, wTrackW = 190, wTrackMin = 70, wNameMin = 100,
    wTrackH = 10, dot = 12, useDot = 8, moreH = 20,
    ring = 14, link = 14, strip = 14, talPad = 14, talIcon = 22, talName = 14, talCount = 13, top = 14, inner = 10,
    viewH = 722, minRows = 3 }
local QB_TONE = {
    amber = function() return T.gold, T.look.tileAmber, T.gold end,
    green = function() return T.green, T.look.tileGreen, T.green end,
    grey = function() return T.text2, T.look.tileGrey, T.text2 end,
}
local function QBDim(c, k)
    k = k or 0.6
    return { c[1] * k + T.panel[1] * (1 - k), c[2] * k + T.panel[2] * (1 - k), c[3] * k + T.panel[3] * (1 - k) }
end

-- a name cut to fit `w` px at `size`: whole words first, then letters
-- measure: how wide a string is (default T.SafeWidth)
local function QBFit(s, size, w, measure)
    s = tostring(s or "")
    local W = measure or T.SafeWidth
    if W(s, size) <= w then return s end
    local dots = "\226\128\166"
    local words = {}
    for x in s:gmatch("%S+") do words[#words + 1] = x end
    while #words > 1 do
        table.remove(words)
        local t = table.concat(words, " ") .. dots
        if W(t, size) <= w then return t end
    end
    local t = words[1] or ""
    while #t > 1 and W(t .. dots, size) > w do t = t:sub(1, -2) end
    return t .. dots
end
-- card 2's status, measured on the safe side: the wider of T.SafeWidth and
-- 0.55 em a character (a one-line status never runs into the next row)
local function QBStatusW(s, size)
    local plain = tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    local n = 0
    for _ in plain:gmatch("[%z\1-\127\194-\244][\128-\191]*") do n = n + 1 end
    return math.max(T.SafeWidth(plain, size), math.ceil(n * (size or 12) * 0.55))
end

local function QBTake(list, make)
    list.used = (list.used or 0) + 1
    local x = list[list.used]
    if not x then x = make(); list[list.used] = x end
    return x
end
local function QBHideRest(list)
    for i = (list.used or 0) + 1, #list do
        local x = list[i]
        if x.Hide then x:Hide() end
        if x.SetText then x:SetText("") end
    end
end

-- open Deep dive at a tab: the board's links go to the detail
local function QBOpen(tab)
    if NS.SetViewMode then NS.SetViewMode("deep") end
    if NS.SetTab then NS.SetTab(tab or "EXECUTION") end
end

local function QBBuild(K)
    if QB.box then return end
    local box = CreateFrame("Frame", nil, content)
    QB.box = box
    content.quickWins = box
    UI.quickParts = QB
    QB.top = K.Label(box, QBL.top, true)
    QB.blocks = {}
    for n = 1, 3 do
        local b = CreateFrame("Frame", nil, box)
        b.round = T.Round(b, "round10", T.panel, T.border)
        b.disc = CreateFrame("Frame", nil, b)
        b.disc.round = T.Round(b.disc, "pill", T.look.barEmpty, nil)
        b.disc:SetSize(QBL.disc, QBL.disc)
        b.num = K.Label(b.disc, 13, true, "semibold")
        b.num:SetJustifyH("CENTER")
        b.head = K.Label(b, QBL.head, true, "semibold")
        b.chip = T.Tag(b)
        b.chip.txt.__one = true
        b.chipHit = CreateFrame("Frame", nil, b)
        K.SpellTip(b.chipHit)
        b.why = K.Label(b, QBL.why)
        b.more = {}
        for i = 1, 3 do b.more[i] = K.Label(b, QBL.why) end
        b.link = K.Link(b, QBL.link)
        b.link:SetScript("OnClick", function(s) QBOpen(s.tab) end)
        b.whyLink = K.Link(b, QBL.link)
        b.whyLink:SetScript("OnClick", function(s)
            QB.whyOpen = (QB.whyOpen ~= s.n) and s.n or nil
            if NS.Refresh then NS.Refresh() end
        end)
        b.whyLink.n = n
        -- card 2's "+N more" (owner, Dec 27): to the timeline
        b.moreLink = K.Link(b, QBL.link)
        b.moreLink:SetScript("OnClick", function(s) QBOpen(s.tab) end)
        b.pool = { icons = {}, names = {}, vals = {}, tracks = {}, bands = {}, marks = {}, labels = {}, wraps = {}, rings = {},
            segs = {}, ends = {}, longs = {} }
        QB.blocks[n] = b
    end
    local s = CreateFrame("Frame", nil, box)
    s.round = T.Round(s, "round10", T.panel, T.border)
    s.head = K.Label(s, QBL.head, true, "semibold")
    s.chip = T.Tag(s)
    s.chip.txt.__one = true
    s.line = K.Label(s, QBL.talName, true)
    s.items = {}
    for i = 1, QB_TALENTS do
        local r = CreateFrame("Frame", nil, s)
        r.icon = T.SpellIcon(s, QBL.talIcon)
        K.SpellTip(r.icon)
        r.name = K.Label(s, QBL.talName, true)
        r.count = K.Label(s, QBL.talCount, true)
        s.items[i] = r
    end
    -- "+2 more": a talent that doesn't fit is counted, never dropped
    -- silently (owner, Dec 23)
    s.more = K.Label(s, QBL.talCount, true)
    s.link = K.Link(s, QBL.link)
    s.link:SetScript("OnClick", function() QBOpen("BUILD") end)
    QB.talents = s
end

-- a block's evidence height for `n` rows (rates, windows, uptime) or gaps
-- card 2's rows past those shown (owner, Dec 27: "+N more")
-- the rows not shown, for "+N more": card 2's past its 7; a rates block's
-- below rows its chip counts that aren't shown ("5 below" with 4 shown is
-- "+1 more"; owner, Dec 27), so the chip's count is always reachable
local function QBMore(b, nrows)
    if b.cooldowns then return ((tonumber(b.all) or 0) > nrows) and (b.all - nrows) or 0 end
    local below = tonumber(b.below)
    if not below or below <= 0 or type(b.rows) ~= "table" then return 0 end
    local shown = 0
    for i = 1, math.min(nrows, #b.rows) do if b.rows[i].state == "below" then shown = shown + 1 end end
    return math.max(0, below - shown)
end
-- CARD 2'S COLUMNS (owner, Dec 27: "Obsidian..." was cut off): every
-- name whole, at its own width (100 px at least); the track gives way
-- first, to 70 px; a status that still doesn't fit wraps onto a second
-- line (a third at most) and its row grows. Worked out once, the same for
-- the block's height and its drawing. bw: the block's width.
local QB_LINE = math.ceil(14 * 1.3)
local function QBLines(s, size, w)
    local plain = tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    if QBStatusW(plain, size) <= w then return 1 end
    local glyph, lines, used = (size or 14) * 0.6, 1, 0
    for word in plain:gmatch("%S+") do
        local ww = math.max(QBStatusW(word, size), 1)
        if used == 0 then used = ww
        elseif used + glyph + ww <= w then used = used + glyph + ww
        else lines = lines + 1; used = ww end
    end
    return math.min(3, lines)
end
local function QBWinLayout(b, nrows, bw)
    local P = QBL.padX
    local nameNeed = 0
    -- the wider of SafeWidth and 0.55 em a character (QBStatusW): a name
    -- is never cut, so err wide
    for i = 1, nrows do
        nameNeed = math.max(nameNeed, QBStatusW(tostring(b.rows[i].name or ""), 15))
    end
    local wName = math.max(QBL.wNameMin, nameNeed)
    local need = 0
    for i = 1, nrows do need = math.max(need, QBStatusW(b.rows[i].text or "", 14)) end
    local function room(wn) return bw - P - (P + QBL.icon + 14 + wn + 14) - 14 end
    -- the look's 130 px name column where the statuses still fit beside it
    if wName < QBL.wNameW and room(QBL.wNameW) - QBL.wTrackMin >= need then wName = QBL.wNameW end
    local trW = math.max(QBL.wTrackMin, math.min(QBL.wTrackW, room(wName) - need))
    local statusW = math.max(40, room(wName) - trW)
    local L = { wName = wName, trW = trW, statusW = statusW, h = {}, top = {}, lines = {}, total = 0 }
    for i = 1, nrows do
        local n = QBLines(b.rows[i].text or "", 14, statusW)
        L.lines[i] = n
        L.h[i] = math.max(QBL.rowH, n * QB_LINE + 8)
        L.top[i] = L.total
        L.total = L.total + L.h[i] + ((i < nrows) and QBL.rowGap or 0)
    end
    return L
end
local function QBEvidenceH(b, nrows, bw)
    if b.kind == "gaps" then return QBL.strip + 6 + 16 + 10 + 20 end
    if not b.rows or nrows == 0 then return 0 end
    local h = nrows * QBL.rowH + (nrows - 1) * QBL.rowGap
    if b.kind == "windows" and bw then h = QBWinLayout(b, nrows, bw).total end
    if QBMore(b, nrows) > 0 then h = h + QBL.rowGap + QBL.moreH end
    return h
end

local function DrawQuickWins(y)
    local K = UI.coachKit
    if not K then return DrawBuild(y) end
    QBBuild(K)
    UI.coachLayout = {}
    local box = QB.box
    local CW = CONTENT_W
    local okB, bd = pcall(NS.CoachBoard)
    if not okB or type(bd) ~= "table" then
        bd = { top = "Quick Wins", blocks = {}, talents = { wait = "Talents are compared when there is data for this boss",
            missing = {}, extra = {} } }
    end
    UI.board = bd
    local blocks = bd.blocks or {}
    if QB.whyOpen and not (blocks[QB.whyOpen] and blocks[QB.whyOpen].more) then QB.whyOpen = nil end
    local tal = bd.talents or { missing = {}, extra = {} }

    -- ---- what each part says, and the word count ----
    local rowsShown = {}
    for n, b in ipairs(blocks) do rowsShown[n] = b.rows and #b.rows or 0 end
    local missing = tal.missing or {}
    local talShown = math.min(#missing, QB_TALENTS)
    local talChip, talTone, talLine
    if tal.wait then
        talChip, talTone, talLine = "Not compared yet", "grey", tal.wait
    elseif #missing == 0 then
        talChip, talTone, talLine = "On track", "green", "You take every talent most top players take"
    elseif tal.optional then
        talChip, talTone = "Optional", "grey"
    else
        talChip, talTone = string.format("%d to check", #missing), "blue"
    end
    -- an evidence row is a chart: its name, figures and status are chart
    -- labels, which don't count (task 12c: "chart labels don't count")
    local function rowWords(b, r) return 0 end
    local function blockWords(n, b)
        local w = 1 + K.Words(b.head) + K.Words(b.chip)
        if QB.whyOpen == n then
            for _, m in ipairs(b.more or {}) do w = w + K.Words(K.Rich(m)) end
        else
            w = w + K.Words(b.why and K.Rich(b.why)) + K.Words(b.line and K.Rich(b.line))
            for i = 1, rowsShown[n] or 0 do w = w + rowWords(b, b.rows[i]) end
            if QBMore(b, rowsShown[n] or 0) > 0 then w = w + K.Words("+1 more") end
        end
        if b.tone ~= "grey" and not b.line then
            w = w + K.Words(b.link) + ((b.more and #b.more > 0) and 1 or 0)
        end
        return w
    end
    local function total()
        local n = K.Words(bd.top)
        for i, b in ipairs(blocks) do n = n + blockWords(i, b) end
        n = n + K.Words("TALENTS") + K.Words(talChip) + K.Words(talLine)
        for i = 1, talShown do
            n = n + K.Words(missing[i].name)     -- "25 of 25" is a chart label
        end
        if not talLine and talShown < #missing then n = n + K.Words("+1 more") end
        if talShown > 0 then n = n + K.Words("Open talents") end
        return n
    end
    -- over the limit: block 1's rows first (three stay), then the talents
    -- (two stay), then the side blocks' rows
    while total() > QB_WORDS and (rowsShown[1] or 0) > QBL.minRows do rowsShown[1] = rowsShown[1] - 1 end
    while total() > QB_WORDS and talShown > 2 do talShown = talShown - 1 end
    for n = 2, 3 do
        while total() > QB_WORDS and (rowsShown[n] or 0) > 2 do rowsShown[n] = rowsShown[n] - 1 end
    end
    UI.coachWords = total()

    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
    box:SetWidth(CW)
    box:Show()
    local banner = math.abs(y or 0)      -- demo mode's banner sits above

    -- ---- the line on top ----
    QB.top:SetText(T.hex(T.muted, bd.top or ""))
    K.Centre(QB.top, box, "top", 0, 0, 20, CW)
    local top = 20 + QBL.gap

    -- ---- the blocks: sizes first, then the room, then drawing ----
    local halfW = math.floor((CW - QBL.gap) / 2)
    local function width(n) return (n == 1) and CW or halfW end
    local function textOf(n, b)
        if QB.whyOpen == n then
            local t = {}
            for _, m in ipairs(b.more or {}) do t[#t + 1] = K.Rich(m) end
            return t
        end
        local t = {}
        if b.why then t[#t + 1] = K.Rich(b.why) end
        if b.line then t[#t + 1] = (b.tone == "green") and T.hex(T.green, NS.CoachRichText(b.line)) or K.Rich(b.line) end
        return t
    end
    local function textH(n, b)
        local h, tw = 0, width(n) - QBL.padX * 2
        for i, s in ipairs(textOf(n, b)) do
            local fs = (QB.whyOpen == n) and QB.blocks[n].more[i] or QB.blocks[n].why
            h = h + K.Height(fs, tw, s) + ((i > 1) and 4 or 0)
        end
        return h
    end
    local function blockH(n, b)
        local h = QBL.padY + QBL.chipH + QBL.inner + textH(n, b)
        local ev = (QB.whyOpen == n) and 0 or QBEvidenceH(b, rowsShown[n] or 0, width(n))
        if ev > 0 then h = h + QBL.inner + ev end
        if b.tone ~= "grey" and not b.line then h = h + QBL.inner + 20 end
        return h + QBL.padY
    end
    local talH = QBL.talPad * 2 + QBL.chipH
    local function need()
        local h1 = blocks[1] and blockH(1, blocks[1]) or 0
        local h23 = math.max(blocks[2] and blockH(2, blocks[2]) or 0, blocks[3] and blockH(3, blocks[3]) or 0)
        return top + h1 + QBL.gap + h23 + QBL.gap + talH
    end
    -- no scrolling: rows go, block 1's first, while it doesn't fit
    while need() > QBL.viewH - banner and (rowsShown[1] or 0) > QBL.minRows do rowsShown[1] = rowsShown[1] - 1 end
    for n = 2, 3 do
        while need() > QBL.viewH - banner and (rowsShown[n] or 0) > 2 do rowsShown[n] = rowsShown[n] - 1 end
    end

    local function DrawBlock(n, b, bx, by, bw, bh)
        local f = QB.blocks[n]
        for _, list in pairs(f.pool) do list.used = 0 end
        f.moreLink:Hide(); f.moreLink.txt:SetText(""); f.moreLink.hindsightMore = nil
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", box, "TOPLEFT", bx, -by)
        f:SetSize(bw, bh)
        f:Show()
        UI.coachLayout[#UI.coachLayout + 1] = { key = "block" .. n, x = bx, y = by, w = bw, h = bh, box = true }
        local P = QBL.padX
        local key = "block" .. n
        -- the head row: number, heading, chip
        f.disc:ClearAllPoints()
        f.disc:SetPoint("TOPLEFT", f, "TOPLEFT", P, -QBL.padY)
        f.disc:Show()
        f.num:SetText(T.hex(T.text2, tostring(n)))
        K.Centre(f.num, f, key .. ".num", P, QBL.padY, QBL.disc, QBL.disc, bx, by)
        local tcol, tfill = QB_TONE[b.tone or "grey"]()
        local chipW = f.chip:Set(b.chip or "", tcol, tfill)
        f.chip:ClearAllPoints()
        f.chip:SetPoint("TOPLEFT", f, "TOPLEFT", bw - P - chipW, -(QBL.padY - 1))
        f.chip:Show()
        K.Centre(f.chip.txt, f, key .. ".chip", bw - P - chipW + T.TAG_PAD, QBL.padY - 1, T.TAG_H, chipW - T.TAG_PAD * 2, bx, by)
        f.chipHit:ClearAllPoints()
        f.chipHit:SetPoint("TOPLEFT", f, "TOPLEFT", bw - P - chipW, -(QBL.padY - 1))
        f.chipHit:SetSize(chipW, T.TAG_H)
        f.chipHit.tipLine = (b.tone == "grey") and "Not judged on this pull" or "What this block found on the last pull"
        local hx = P + QBL.disc + 12
        f.head:SetText(T.hex(T.muted, b.head or ""))
        K.Centre(f.head, f, key .. ".head", hx, QBL.padY, QBL.chipH, bw - hx - P - chipW - 12, bx, by)
        local cy = QBL.padY + QBL.chipH + QBL.inner
        -- the sentence(s)
        local tw = bw - P * 2
        local texts = textOf(n, b)
        if QB.whyOpen == n then
            f.why:SetText(""); f.why:Hide()
            for i = 1, 3 do
                local fs = f.more[i]
                if texts[i] then
                    fs:SetText(texts[i])
                    local h = K.Height(fs, tw, texts[i])
                    K.Place(fs, f, key .. ".more" .. i, P, cy, tw, bx, by)
                    fs:SetHeight(h)
                    cy = cy + h + 4
                else
                    fs:SetText(""); fs:Hide()
                end
            end
            cy = cy - 4
        else
            for i = 1, 3 do f.more[i]:SetText(""); f.more[i]:Hide() end
            local s = table.concat(texts, " ")
            f.why:SetText(s)
            local h = K.Height(f.why, tw, s)
            K.Place(f.why, f, key .. ".why", P, cy, tw, bx, by)
            f.why:SetHeight(h)
            cy = cy + h
        end
        -- the evidence
        local nrows = rowsShown[n] or 0
        if QB.whyOpen ~= n and b.kind == "gaps" and b.stop then
            cy = cy + QBL.inner
            local track = QBTake(f.pool.tracks, function()
                local fr = CreateFrame("Frame", nil, f)
                fr.round = T.Round(fr, "pip", T.look.tileGreen, nil)
                return fr
            end)
            track:ClearAllPoints(); track:SetPoint("TOPLEFT", f, "TOPLEFT", P, -cy); track:SetSize(tw, QBL.strip)
            -- not compared: the player's own gaps in grey, nothing amber
            local grey = b.tone == "grey"
            track.round:Paint(grey and T.look.barEmpty or T.look.tileGreen)
            local segCol = grey and T.text2 or T.gold
            track:Show()
            for _, g in ipairs(b.gaps or {}) do
                local seg = QBTake(f.pool.segs, function()
                    local fr = CreateFrame("Frame", nil, f)
                    fr.fill = T.Fill(fr, T.gold, 1, "ARTWORK", 3)
                    fr.fill:SetAllPoints()
                    return fr
                end)
                seg.fill:SetColorTexture(segCol[1], segCol[2], segCol[3], 1)
                local x0 = P + math.floor(tw * math.max(0, g.at) / b.stop)
                local w = math.max(2, math.floor(tw * g.len / b.stop))
                seg:ClearAllPoints(); seg:SetPoint("TOPLEFT", f, "TOPLEFT", x0, -cy); seg:SetSize(w, QBL.strip)
                seg.hindsightGap = { at = g.at, len = g.len }
                seg:Show()
            end
            cy = cy + QBL.strip + 6
            local e0 = QBTake(f.pool.ends, function() return K.Label(f, 12, true) end)
            e0:SetText(T.hex(T.muted, "0:00"))
            K.Centre(e0, f, key .. ".end0", P, cy, 16, 60, bx, by)
            UI.coachLayout[#UI.coachLayout].chart = true
            local e1 = QBTake(f.pool.ends, function() return K.Label(f, 12, true) end)
            e1:SetJustifyH("RIGHT")
            e1:SetText(T.hex(T.muted, (b.died and "Died " or "End ") .. NS.Clock(b.stop)))
            K.Centre(e1, f, key .. ".end1", P + tw - 120, cy, 16, 120, bx, by)
            UI.coachLayout[#UI.coachLayout].chart = true
            cy = cy + 16 + 10
            local lx = P
            for i, g in ipairs(b.longest or {}) do
                local fs = QBTake(f.pool.longs, function() return K.Label(f, 14, true) end)
                local s = T.hex(T.text, string.format("%.1f s", g.len)) .. T.hex(T.text2, " at " .. NS.Clock(g.at))
                fs:SetText(s)
                local w = math.max(T.TextWidth(fs, NS.CoachRichText({ { string.format("%.1f s at %s", g.len, NS.Clock(g.at)) } }), 14),
                    T.SafeWidth(string.format("%.1f s at %s", g.len, NS.Clock(g.at)), 14))
                K.Centre(fs, f, key .. ".gap" .. i, lx, cy, 20, w + 4, bx, by)
                UI.coachLayout[#UI.coachLayout].chart = true
                lx = lx + w + 18
            end
            cy = cy + 20
        elseif QB.whyOpen ~= n and nrows > 0 then
            cy = cy + QBL.inner
            local stop = 0
            -- the track: narrower when a status needs the room (card 2's
            -- "Pressed at 0:50, recharging at 2:10", owner, Dec 27)
            local trW, wName, L = QBL.wTrackW, QBL.wNameW, nil
            if b.kind == "windows" then
                for _, r in ipairs(b.rows) do
                    stop = math.max(stop, r.b or 0, r.t or 0)
                    for _, t in ipairs(r.presses or {}) do stop = math.max(stop, t) end
                end
                stop = math.max(stop + 10, tonumber(b.stop) or 0, tonumber(bd.stop) or 0)
                L = QBWinLayout(b, nrows, bw)
                trW, wName = L.trW, L.wName
            end
            for i = 1, nrows do
                local r = b.rows[i]
                local ry = cy + (L and L.top[i] or (i - 1) * (QBL.rowH + QBL.rowGap))
                local rh = L and L.h[i] or QBL.rowH
                local ic = QBTake(f.pool.icons, function()
                    local x = T.SpellIcon(f, QBL.icon)
                    K.SpellTip(x)
                    return x
                end)
                ic:ClearAllPoints(); ic:SetPoint("TOPLEFT", f, "TOPLEFT", P, -(ry + math.floor((rh - QBL.icon) / 2)))
                ic:Set(r.id and NS.SpellTexture and NS.SpellTexture(r.id) or nil)
                ic.spellID = r.id
                ic:Show()
                local nx = P + QBL.icon + 14
                -- a half-width block takes the narrower name column
                local nameW = (b.kind == "windows") and wName or ((bw < CW - 1) and QBL.wNameW or QBL.nameW)
                local nm = QBTake(f.pool.names, function() return K.Label(f, 15, true) end)
                -- card 2: the whole name, its column sized to it (QBWinLayout)
                nm:SetText(T.hex(T.text, (b.kind == "windows") and tostring(r.name or "")
                    or QBFit(K.Cut(r.name or "", 3), 15, nameW)))
                K.Centre(nm, f, key .. ".name" .. i, nx, ry, rh, nameW, bx, by)
                UI.coachLayout[#UI.coachLayout].chart = true      -- a chart label: not counted
                local x = nx + nameW + 14
                if b.kind == "windows" then
                    local tr = QBTake(f.pool.tracks, function()
                        local fr = CreateFrame("Frame", nil, f)
                        fr.round = T.Round(fr, "pip", T.look.barEmpty, nil)
                        return fr
                    end)
                    local ty = ry + math.floor((rh - QBL.wTrackH) / 2)
                    tr:ClearAllPoints(); tr:SetPoint("TOPLEFT", f, "TOPLEFT", x, -ty); tr:SetSize(trW, QBL.wTrackH)
                    tr.round:Paint(T.look.barEmpty)
                    tr:Show()
                    local function X(t) return x + math.floor(trW * math.max(0, math.min(1, (t or 0) / stop))) end
                    local band = QBTake(f.pool.bands, function()
                        local fr = CreateFrame("Frame", nil, f)
                        fr.round = T.Round(fr, "pip", T.blue, nil)
                        return fr
                    end)
                    if r.a and r.b then
                        local x0 = X(math.max(0, r.a))
                        band:ClearAllPoints(); band:SetPoint("TOPLEFT", f, "TOPLEFT", x0, -ty)
                        band:SetSize(math.max(6, X(r.b) - x0), QBL.wTrackH)
                        band.round:Paint(QBDim(T.blue))
                        band.hindsightBand = { id = r.id, a = r.a, b = r.b }
                        band:Show()
                    else
                        -- a row with no top-player window: no box (card 2's uses rows)
                        band.hindsightBand = nil
                        band:Hide()
                    end
                    -- your presses, small and white, on a row with no window,
                    -- and the earlier press a recharging box waited on
                    local small = {}
                    if not r.a then for _, t in ipairs(r.presses or {}) do small[#small + 1] = t end end
                    if r.recharging then small[#small + 1] = r.recharging end
                    for _, t in ipairs(small) do
                        local pd = QBTake(f.pool.marks, function()
                            local fr = CreateFrame("Frame", nil, f)
                            fr.round = T.Round(fr, "pip", T.green, nil)
                            return fr
                        end)
                        local d0 = QBL.useDot
                        pd:ClearAllPoints()
                        pd:SetPoint("TOPLEFT", f, "TOPLEFT", X(math.max(0, t)) - d0 / 2, -(ry + math.floor((rh - d0) / 2)))
                        pd:SetSize(d0, d0)
                        pd.round:Paint(T.text2)
                        pd.hindsightDot = { id = r.id, t = t, tone = "white", row = i, use = true }
                        pd:Show()
                    end
                    if r.verdict == "not used" and not r.recharging then
                        local ring = QBTake(f.pool.rings, function()
                            local fr = CreateFrame("Frame", nil, f)
                            fr.dash = {}
                            for k = 1, 8 do fr.dash[k] = T.Fill(fr, T.gold, 1, "ARTWORK", 6) end
                            return fr
                        end)
                        local cx = X(((r.a > 0) and r.a or 0) / 2 + (r.b or 0) / 2)
                        local rr = QBL.ring
                        ring:ClearAllPoints()
                        ring:SetPoint("TOPLEFT", f, "TOPLEFT", cx - rr / 2, -(ry + math.floor((rh - rr) / 2)))
                        ring:SetSize(rr, rr)
                        for k, d in ipairs(ring.dash) do
                            local ang = (k - 1) * math.pi / 4
                            d:ClearAllPoints()
                            d:SetPoint("CENTER", ring, "CENTER", math.floor(math.cos(ang) * (rr / 2 - 1.5) + 0.5),
                                math.floor(math.sin(ang) * (rr / 2 - 1.5) + 0.5))
                            d:SetSize(3, 3)
                            d:Show()
                        end
                        ring.hindsightMissed = { id = r.id, row = i }
                        ring:Show()
                    elseif r.t then
                        local dot = QBTake(f.pool.marks, function()
                            local fr = CreateFrame("Frame", nil, f)
                            fr.round = T.Round(fr, "pip", T.green, nil)
                            return fr
                        end)
                        local col = (r.tone == "green") and T.green or ((r.tone == "amber") and T.gold or T.text)
                        local cx = X(math.max(0, r.t))
                        dot:ClearAllPoints()
                        dot:SetPoint("TOPLEFT", f, "TOPLEFT", cx - QBL.dot / 2, -(ry + math.floor((rh - QBL.dot) / 2)))
                        dot:SetSize(QBL.dot, QBL.dot)
                        dot.round:Paint(col)
                        dot.hindsightDot = { id = r.id, t = r.t, tone = r.tone, row = i }
                        dot:Show()
                    end
                    -- the status wraps rather than cut (QBWinLayout gave its row the lines)
                    local st = QBTake(f.pool.wraps, function() return K.Label(f, 14, false, "semibold") end)
                    local scol = (r.tone == "green") and T.green or ((r.tone == "amber") and T.gold
                        or ((r.tone == "grey") and T.muted or T.text))
                    local sx = x + trW + 14
                    st:SetText(T.hex(scol, tostring(r.text or "")))
                    K.Centre(st, f, key .. ".status" .. i, sx, ry, rh, bw - sx - P, bx, by)
                    UI.coachLayout[#UI.coachLayout].chart = true      -- a chart label: not counted
                else
                    -- rates and uptime: you, a bar with their range, their figures
                    local below = r.state == "below"
                    local vcol = below and T.gold or T.green
                    local val = QBTake(f.pool.vals, function() return K.Label(f, 14, true, "semibold") end)
                    local vtext = (r.uptime or b.kind == "uptime") and string.format("you %d%%", math.floor(r.mine * 100 + 0.5))
                        or ("you " .. NS.FmtRate(r.mine) .. " a min")
                    val:SetText(T.hex(vcol, vtext))
                    local valW = (bw < CW - 1) and QBL.valHalfW or QBL.valW
                    K.Centre(val, f, key .. ".val" .. i, x, ry, rh, valW, bx, by)
                    UI.coachLayout[#UI.coachLayout].chart = true      -- a chart label: not counted
                    x = x + valW + 14
                    local ltext = (r.uptime or b.kind == "uptime") and string.format("top typical %d%%", math.floor((r.typical or 0) * 100 + 0.5))
                        or ("top " .. NS.FmtRate(r.lo) .. " to " .. NS.FmtRate(r.hi))
                    -- the bar takes what their figures leave, with room for
                    -- a wider font (harness_fit)
                    local barW = math.min(QBL.barW, math.max(60, bw - x - P - 14 - math.ceil(T.SafeWidth(ltext, 14) * 1.15)))
                    local tr = QBTake(f.pool.tracks, function()
                        local fr = CreateFrame("Frame", nil, f)
                        fr.round = T.Round(fr, "pip", T.look.barEmpty, nil)
                        return fr
                    end)
                    local ty = ry + math.floor((rh - QBL.barH) / 2)
                    tr:ClearAllPoints(); tr:SetPoint("TOPLEFT", f, "TOPLEFT", x, -ty); tr:SetSize(barW, QBL.barH)
                    tr.round:Paint(T.look.barEmpty)
                    tr:Show()
                    local lo = (r.uptime or b.kind == "uptime") and r.typical or r.lo
                    local hi = (r.uptime or b.kind == "uptime") and r.typical or r.hi
                    local maxV = (r.uptime or b.kind == "uptime") and 1 or math.max(hi or 0, r.mine or 0) * 1.25
                    if maxV <= 0 then maxV = 1 end
                    local function X(v) return x + math.floor(barW * math.max(0, math.min(1, (v or 0) / maxV))) end
                    local band = QBTake(f.pool.bands, function()
                        local fr = CreateFrame("Frame", nil, f)
                        fr.round = T.Round(fr, "pip", T.blue, nil)
                        return fr
                    end)
                    local bx0 = X(lo)
                    local bw0 = math.max(6, X(hi) - bx0)
                    band:ClearAllPoints(); band:SetPoint("TOPLEFT", f, "TOPLEFT", bx0, -ty); band:SetSize(bw0, QBL.barH)
                    band.round:Paint(QBDim(T.blue))
                    band.hindsightBand = { id = r.id, lo = lo, hi = hi }
                    band:Show()
                    local mk = QBTake(f.pool.marks, function()
                        local fr = CreateFrame("Frame", nil, f)
                        fr.round = T.Round(fr, "pip", T.green, nil)
                        return fr
                    end)
                    mk:ClearAllPoints(); mk:SetPoint("TOPLEFT", f, "TOPLEFT", X(r.mine) - 2, -(ty - 4)); mk:SetSize(4, QBL.barH + 8)
                    mk.round:Paint(vcol)
                    mk.hindsightMark = { id = r.id, mine = r.mine, below = below }
                    mk:Show()
                    local lab = QBTake(f.pool.labels, function() return K.Label(f, 14, true) end)
                    lab:SetText(T.hex(T.blue, ltext))
                    local lx = x + barW + 14
                    K.Centre(lab, f, key .. ".top" .. i, lx, ry, rh, bw - lx - P, bx, by)
                    UI.coachLayout[#UI.coachLayout].chart = true      -- a chart label: not counted
                end
            end
            cy = cy + QBEvidenceH(b, nrows, bw)
            -- the rows not shown: "+3 more", to the timeline (card 2) or the
            -- block's own tab (a rates block's below rows)
            local hidden = QBMore(b, nrows)
            if hidden > 0 then
                local mw = f.moreLink:Set(string.format("+%d more", hidden), T.text2)
                f.moreLink.tab = b.tab
                local my = cy - QBL.moreH
                f.moreLink:ClearAllPoints(); f.moreLink:SetPoint("TOPLEFT", f, "TOPLEFT", P, -my); f.moreLink:Show()
                K.Centre(f.moreLink.txt, f.moreLink, key .. ".more", 0, 0, QBL.moreH, mw, bx + P, by + my)
                f.moreLink.hindsightMore = hidden
            end
        end
        -- the links: the tab at the left, "Why?" at the right; a block with
        -- nothing to say is its one green line, and a grey one has none
        if b.tone ~= "grey" and not b.line then
            cy = cy + QBL.inner
            local _, _, lcol = QB_TONE[b.tone]()
            f.link.tab = b.tab
            local lw = f.link:Set(b.link or "See every cast", lcol)
            f.link:ClearAllPoints(); f.link:SetPoint("TOPLEFT", f, "TOPLEFT", P, -cy); f.link:Show()
            K.Centre(f.link.txt, f.link, key .. ".link", 0, 0, 20, lw, bx + P, by + cy)
            if b.more and #b.more > 0 then
                local ww = f.whyLink:Set((QB.whyOpen == n) and "Close" or "Why?", T.text2)
                f.whyLink:ClearAllPoints(); f.whyLink:SetPoint("TOPLEFT", f, "TOPLEFT", bw - P - ww, -cy); f.whyLink:Show()
                K.Centre(f.whyLink.txt, f.whyLink, key .. ".whyLink", 0, 0, 20, ww, bx + bw - P - ww, by + cy)
            else
                f.whyLink:Hide(); f.whyLink.txt:SetText("")
            end
        else
            f.link:Hide(); f.link.txt:SetText("")
            f.whyLink:Hide(); f.whyLink.txt:SetText("")
        end
        for _, list in pairs(f.pool) do QBHideRest(list) end
    end

    local h1 = blocks[1] and blockH(1, blocks[1]) or 0
    if blocks[1] then DrawBlock(1, blocks[1], 0, top, CW, h1) else QB.blocks[1]:Hide() end
    top = top + h1 + QBL.gap
    -- side by side, each as tall as its own content (task 12c round 2)
    local h23 = math.max(blocks[2] and blockH(2, blocks[2]) or 0, blocks[3] and blockH(3, blocks[3]) or 0)
    for n = 2, 3 do
        if blocks[n] then DrawBlock(n, blocks[n], (n == 2) and 0 or (halfW + QBL.gap), top, halfW, blockH(n, blocks[n]))
        else QB.blocks[n]:Hide() end
    end
    top = top + h23 + QBL.gap

    -- ---- the talents: one strip ----
    local s = QB.talents
    s:ClearAllPoints()
    s:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -top)
    s:SetSize(CW, talH)
    s:Show()
    UI.coachLayout[#UI.coachLayout + 1] = { key = "tal", x = 0, y = top, w = CW, h = talH, box = true }
    local P = QBL.padX
    s.head:SetText(T.hex(T.muted, "TALENTS"))
    K.Centre(s.head, s, "tal.title", P, QBL.talPad, QBL.chipH, 80, 0, top)
    local ccol, cfill
    if talTone == "blue" then ccol, cfill = T.blue, T.look.tileBlue else ccol, cfill = QB_TONE[talTone]() end
    local cw = s.chip:Set(talChip, ccol, cfill)
    local cx = P + 80 + 14
    s.chip:ClearAllPoints(); s.chip:SetPoint("TOPLEFT", s, "TOPLEFT", cx, -(QBL.talPad - 1)); s.chip:Show()
    K.Centre(s.chip.txt, s, "tal.chip", cx + T.TAG_PAD, QBL.talPad - 1, T.TAG_H, cw - T.TAG_PAD * 2, 0, top)
    local ix = cx + cw + 22
    local linkW = 0
    if talShown > 0 then
        linkW = s.link:Set("Open talents", T.blue)
        s.link:ClearAllPoints(); s.link:SetPoint("TOPLEFT", s, "TOPLEFT", CW - P - linkW, -(QBL.talPad + 2)); s.link:Show()
        K.Centre(s.link.txt, s.link, "tal.link", 0, 0, 20, linkW, CW - P - linkW, top + QBL.talPad + 2)
    else
        s.link:Hide(); s.link.txt:SetText("")
    end
    if talLine then
        s.line:SetText(T.hex(talTone == "green" and T.green or T.text2, talLine))
        K.Centre(s.line, s, "tal.line", ix, QBL.talPad, QBL.chipH, CW - ix - P, 0, top)
    else
        s.line:SetText(""); s.line:Hide()
    end
    local room = CW - P - linkW - 22
    -- EVERY MISSING TALENT IS ON THE STRIP (owner, Dec 23): the names that
    -- fit, in order, then "+N more" for the rest. Sizes first: a name is
    -- kept only when it, and the "+N more" the rest would need, both fit.
    local want = (not talLine) and talShown or 0
    local sizes = {}
    for i = 1, want do
        local r, m = s.items[i], missing[i]
        local nmText = QBFit(m.name or "", QBL.talName, QBL.talNameW)
        local cText = string.format("%d of %d", m.count or 0, tal.of or 0)
        local nw = math.max(T.TextWidth(r.name, nmText, QBL.talName), T.SafeWidth(nmText, QBL.talName)) + 2
        local cw2 = math.max(T.TextWidth(r.count, cText, QBL.talCount), T.SafeWidth(cText, QBL.talCount)) + 2
        sizes[i] = { nm = nmText, c = cText, nw = nw, cw2 = cw2, w = QBL.talIcon + 8 + nw + 8 + cw2 }
    end
    local function moreW(k)
        local t = string.format("+%d more", k)
        return math.max(T.TextWidth(s.more, t, QBL.talCount), T.SafeWidth(t, QBL.talCount)) + 2
    end
    local fit, used = 0, ix
    for i = 1, want do
        local rest = #missing - i
        local need = sizes[i].w + ((rest > 0) and (22 + moreW(rest)) or 0)
        if used + need > room then break end
        fit, used = i, used + sizes[i].w + 22
    end
    s.shownTalents = fit
    for i = 1, QB_TALENTS do
        local r, z, m = s.items[i], sizes[i], missing[i]
        if i <= fit then
            r.icon:ClearAllPoints()
            r.icon:SetPoint("TOPLEFT", s, "TOPLEFT", ix, -(QBL.talPad + math.floor((QBL.chipH - QBL.talIcon) / 2)))
            r.icon:Set(m.icon or (m.spellID and NS.SpellTexture and NS.SpellTexture(m.spellID)) or nil)
            r.icon.spellID = m.spellID
            r.icon:Show()
            r.name:SetText(T.hex(T.text, z.nm))
            K.Centre(r.name, s, "tal.name" .. i, ix + QBL.talIcon + 8, QBL.talPad, QBL.chipH, z.nw, 0, top)
            r.count:SetText(T.hex(T.muted, z.c))
            K.Centre(r.count, s, "tal.count" .. i, ix + QBL.talIcon + 8 + z.nw + 8, QBL.talPad, QBL.chipH, z.cw2, 0, top)
            UI.coachLayout[#UI.coachLayout].chart = true      -- a chart label: not counted
            ix = ix + z.w + 22
        else
            r.icon:Hide(); r.name:SetText(""); r.name:Hide(); r.count:SetText(""); r.count:Hide()
        end
    end
    local rest = (not talLine) and (#missing - fit) or 0
    if rest > 0 then
        local t = string.format("+%d more", rest)
        s.more:SetText(T.hex(T.text2, t))
        K.Centre(s.more, s, "tal.more", ix, QBL.talPad, QBL.chipH, moreW(rest), 0, top)
    else
        s.more:SetText(""); s.more:Hide()
    end
    top = top + talH

    box:SetHeight(math.max(1, top))
    return y - top
end

UI.focusDraws.EXECUTION = DrawQuickWins
UI.focusDraws.BUILD = DrawQuickWins
