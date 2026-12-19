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
local content = UI.content
local SectionPanel = UI.SectionPanel
local TakeHeader, TakeRow, TakeTree = UI.TakeHeader, UI.TakeRow, UI.TakeTree
local FitRow, Stripe = UI.FitRow, UI.Stripe
local DrawWhatToChange = UI.DrawWhatToChange

-- [B 1.10.3] B6: Build's lead card. The sentence is NS.BuildLeadOf's
-- (ruling 009's templates B1 to B6, word for word); each missed talent
-- keeps its own row, "{k} of {N} players take it", with the count strip.
-- Up to 12 rows; past that the rest are named with their counts on one
-- line (PX9's rule, kept).
local LEAD_ROWS = 12
local function DrawLead(y, diff)
    local L = NS.BuildLeadOf and NS.BuildLeadOf(diff, NS.HeroTreeHead and NS.HeroTreeHead())
    if not L then return y end
    local rows = {}
    for i = 1, math.min(LEAD_ROWS, #L.rows) do rows[i] = L.rows[i] end
    local _, h = T.LeadCard(content, { x = 0, y = y, w = CONTENT_W,
        sentence = L.text, rows = rows, area = "BUILD", template = L.template })
    y = y - h - 6
    if #L.rows > LEAD_ROWS then
        local rest = {}
        for i = LEAD_ROWS + 1, #L.rows do
            rest[#rest + 1] = string.format("%s (%s)", tostring(L.rows[i].name), L.rows[i].text)
        end
        local r; r, y = TakeRow(y)
        r.left:SetWidth(CONTENT_W - 20)
        r.left:SetText(T.hex(T.muted, string.format("%d more: %s",
            #L.rows - LEAD_ROWS, table.concat(rest, ", "))))
        y = FitRow(r, y, 0)
    end
    return y - T.gap, L
end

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
            r.left:SetWidth(CONTENT_W - 10)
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
            "SpecData.lua is missing from the addon folder; reinstalling the addon restores it."))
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
            r.left:SetWidth(CONTENT_W - 10)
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

    -- one sentence, the thing to fix first
    -- the tree map: where the differences actually are
    -- Who am I being compared against? First line, before anything
    -- else, because every number below it is relative to this
    -- population and a reader who misses it misreads the whole tab.
    -- Same rule as the Overview header: only put the hero name next to
    -- the count when the count IS that hero tree's population.
    local hSeg = diff.hero
        and (diff.hero.mode == "hero" or diff.hero.mode == "thin")
    local hTag
    if hSeg and diff.hero.name then
        hTag = diff.hero.name:upper()
    elseif diff.hero and diff.hero.name
        and diff.hero.mode == "unsegmented" then
        -- "BOTH HERO TREES", not "SPEC-WIDE REFERENCE". The header was
        -- changed because that phrase was read - by the addon's own
        -- author, off a live screenshot - as "the reference is not for
        -- this boss". It is: what is missing is the hero split. This
        -- second copy survived the rename in a file nobody grepped.
        hTag = diff.hero.name:upper() .. "  ·  BOTH HERO TREES"
    end
    -- THE STRIP IS GONE, because the header already says all of it.
    --
    -- It read "BUILD COMPARISON · ARCHON · SPEC-WIDE REFERENCE · 15
    -- REFERENCE PLAYERS" directly under a header line reading "Archon /
    -- Shadow Priest · 15 sampled heroic builds · ... · spec-wide
    -- reference". Three facts, all three already on screen, one of them
    -- in different words for the same number - which is worse than a
    -- plain repeat, because a reader who notices "15 reference players"
    -- and "15 sampled heroic builds" has to work out whether those are
    -- two populations.
    --
    -- The tab's own title is the tab, and the section header below says
    -- TALENT TREE. Nothing here was navigation.
    --
    -- hTag and diff.samples are still computed above: the Overview's
    -- REFERENCE block reads the same facts, and this tab may yet want
    -- them somewhere that is not a fourth restatement.
    local _ = hTag

    -- The tree is a MAP, not the answer.
    --
    -- STALE COMMENT REMOVED. This used to claim the tree was "called
    -- after the differences, so the order is: who am I compared
    -- against, how do I differ, and only then where those talents sit."
    -- It is not, and has not been for a while - the call site further
    -- down argues the opposite case and wins: a player recognises their
    -- own tree by shape, so three lists above it means scrolling past
    -- text to reach the picture that makes the text make sense.
    --
    -- Both comments were true when written, which is exactly why a
    -- comment describing WHERE something is called from rots. This one
    -- describes what the function draws and nothing about the order.
    -- Too few players to compare talents against (ruling 004, R1).
    if diff.tooFew then
        -- [B 1.10.3] B6: the lead says it first; the line below says why
        y = DrawLead(y, diff)
        local tf; tf, y = TakeRow(y)
        tf.left:SetWidth(CONTENT_W - 10)
        tf.left:SetText(T.hex(T.muted, string.format(
            "Only %s in this reference for your spec on this fight, too few to compare talents against.",
            NS.Plural(diff.samples or 0, "player"))))
        y = FitRow(tf, y, 0)
        return y
    end

    -- WHOSE TALENTS (PX8): the selected pull's saved build, or the current
    -- one when there is no pull to take them from - said in one line.
    do
        local src = diff.talentSource
        local p = src and src.pull
        local label = type(p) == "table" and tostring(p.label or "this") or nil
        local line
        if src and src.pull and not src.current then
            -- "your pull on The Twin Fangs", never "your The Twin Fangs pull".
            line = string.format("Talents saved with your pull on %s.", label)
        elseif src and src.current and not src.demo then
            if src.why == "otherbuild" then
                line = string.format("Your current talents: your pull on %s used %s, and this"
                    .. " compares %s players.", label, tostring(p.heroName or "another hero tree"),
                    tostring(diff.hero and diff.hero.name or "your tree's"))
            elseif src.why == "nosave" then
                line = string.format("Your current talents: your pull on %s was saved without its talents.",
                    label)
            else
                line = "Your current talents: no pull recorded for this fight yet."
            end
        end
        -- The header names the hero tree's population; talents may be
        -- counted across every top player. Say so, or "43 of 43" under
        -- "vs 25 players" reads as a contradiction (re-derived, R6).
        local tree = diff.hero and (diff.hero.mode == "hero" or diff.hero.mode == "thin")
            and tonumber(diff.hero.samples)
        if tree and (diff.samples or 0) > tree then
            local pop = string.format("Talents counted across all %d top players, both hero trees.",
                diff.samples)
            line = line and (line .. "  " .. pop) or pop
        end
        if line then
            local wl; wl, y = TakeRow(y)
            wl.left:SetWidth(CONTENT_W - 10)
            wl.left:SetText(T.hex(T.muted, line))
            y = FitRow(wl, y, 0)
        end
    end

    -- Talents that changed since the reference's logs (ruling 004): left
    -- out of everything below, named here so the gap is not silent.
    if diff.changedLeftOut then
        local built = NS.RefBuiltDate and NS.RefBuiltDate()
        local cl; cl, y = TakeRow(y)
        cl.left:SetWidth(CONTENT_W - 10)
        cl.left:SetText(T.hex(T.muted, string.format(
            "Left out of this comparison: %s. They changed in %s, after this reference was built%s.",
            table.concat(diff.changedLeftOut, ", "),
            tostring(NS.TalentChanges and NS.TalentChanges.patch or "the latest patch"),
            built and (" (" .. built .. ")") or "")))
        y = FitRow(cl, y, 0)
    end

    local function DrawTree()
    -- SAY WHEN HERO TALENTS ARE NOT IN THE PICTURE.
    --
    -- When the reference cannot be matched to a hero tree, the
    -- comparison withholds every hero talent - correctly, since
    -- comparing against a tree the player may not even be
    -- running would invent differences. But withholding them
    -- looks exactly like having no data: a Demon Hunter user
    -- reported "no build data for Ula'tek" for a profile that
    -- resolved perfectly and compared its class and spec
    -- talents normally.
    --
    -- An honest refusal that cannot be distinguished from a
    -- failure is not yet honest. One line, next to the tree
    -- where the hero panel is visibly empty.
    --
    -- ABOVE the tree guard, not inside it. The tree only draws when
    -- NS.TreeMap returns trees, which needs C_Traits; on any client or
    -- moment where it does not, the explanation would vanish along with
    -- the tree - and a missing tree is precisely when the reader most
    -- needs to know why. Found by forcing the blinded path offline,
    -- where the tree never renders and the line silently never ran.
    -- YOUR TREE IS A MINORITY CHOICE, AND THAT IS THE USEFUL FACT.
    --
    -- The generator refuses to build a bucket from fewer than five
    -- parses, because two people are not a reference. Without this
    -- line that refusal is indistinguishable from the reference simply
    -- not being segmented - and the player most affected, the one
    -- playing the rare tree, learns nothing at all.
    --
    -- 25 Archon to 2 Voidweaver is real: it is the live field on The
    -- Lost Explorers. Stated as counts, not as advice. A minority
    -- TALENT choice is reported as a minority choice rather than an
    -- error, and a minority hero tree gets the same treatment - the
    -- addon does not know whether those two are underperforming or
    -- simply rare, so it does not say which tree to play.
    --
    -- Drawn ABOVE the tree guard for the same reason as the hero-blind
    -- line below it: the tree needs C_Traits, and this is exactly the
    -- moment a reader needs the explanation most.
    local pop = diff.heroPopulation
    if type(pop) == "table" then
        -- Resolved the way every other caller resolves it. An earlier
        -- draft called NS.ActiveConfigID(), which does not exist - so
        -- configID was nil forever and this whole block would have
        -- looked like working code that silently never drew.
        local configID = C_ClassTalents and C_ClassTalents.GetActiveConfigID
            and C_ClassTalents.GetActiveConfigID()
        local mine = NS.ActiveSubTree and NS.ActiveSubTree(configID)
        -- Counted by NS.HeroShare, the same count Execution uses to
        -- decide whether an unsplit reference is yours to be scored
        -- against (it also does the string/number key comparison this
        -- loop used to). A tree the population does not list is zero.
        local mineN, total = nil, 0
        if mine then
            mineN, total = NS.HeroShare({ heroPopulation = pop }, mine)
            total = total or 0
        end
        if mineN and total > 0 and mineN < total / 2 then
            local hp; hp, y = TakeRow(y)
            hp.left:SetWidth(CONTENT_W - 10)
            hp.left:SetText(T.hex(T.text2,
                "Your hero tree is a minority choice:")
                .. T.hex(T.muted, string.format(
                    " %d of %d reference players run it.%s",
                    mineN, total,
                    (mineN < 5)
                        and (" Too few to compare against, so the"
                             .. " figures here use every top player in the reference.")
                        or "")))
            y = FitRow(hp, y, 0)
        end
    end

    if diff.heroBlind then
        local hb; hb, y = TakeRow(y)
        hb.left:SetWidth(CONTENT_W - 10)
        hb.left:SetText(T.hex(T.text2,
            "Hero talents are not compared here:")
            .. T.hex(T.muted,
                " the reference for this fight does not identify"
                .. " a hero tree, so comparing them would invent"
                .. " differences. Class and spec talents below"
                .. " are compared normally."))
        y = FitRow(hb, y, 0)
    end

    local map = NS.TreeMap and NS.TreeMap()
        if map and #map.trees > 0 then
            local marks = {}
            for _, m in ipairs(diff.missing) do
                for _, hit in ipairs((map.byName[m.name]) or {}) do
                    marks[hit.node.id] = { kind = "missing", icon = m.icon,
                        name = m.name, count = m.count, total = diff.samples }
                end
            end
            for _, ex in ipairs(diff.extra) do
                -- extras carry {name, count, icon} now, not a bare string
                local nm = (type(ex) == "table") and ex.name or ex
                for _, hit in ipairs((map.byName[nm]) or {}) do
                    if not marks[hit.node.id] then
                        marks[hit.node.id] = { kind = "extra", name = nm,
                            count = (type(ex) == "table") and ex.count or nil,
                            total = diff.samples }
                    end
                end
            end
            -- The tree says WHERE. It gets a plain label and a line
            -- explaining its own grammar, so the reader is not decoding
            -- ring colours to discover findings the lists above already
            -- stated in words.
            -- Mark the focused talent even when it is NOT a difference:
        -- clicking a field split, or a talent you and the reference
        -- agree on, must still point at something. Without this the
        -- click silently did nothing on exactly the rows a curious
        -- reader is most likely to try.
        if UI.focusTalent then
            for _, hit in ipairs((map.byName[UI.focusTalent]) or {}) do
                marks[hit.node.id] = marks[hit.node.id] or { kind = nil }
                marks[hit.node.id].focus = true
                marks[hit.node.id].icon = marks[hit.node.id].icon
                    or hit.node.icon
            end
        end

        y = TakeHeader("TALENT TREE", y)
            local ts; ts, y = TakeRow(y)
            ts.left:SetWidth(CONTENT_W - 10)
            -- "The differences BELOW", not "those differences". The
            -- tree renders first, so "those" pointed backwards at a
            -- list the reader had not reached yet - the caption was
            -- written when the lists came first and survived the move.
            ts.left:SetText(T.hex(T.muted,
                "Where the differences sit. Shared choices are"
                .. " de-emphasised so divergence carries the picture."))


            -- The legend renders BEFORE the tree. Buried under a
            -- 400px panel it was read last, after the reader had
            -- already guessed at the ring grammar; a legend the eye
            -- meets after the data is an answer key, not a legend.
            local legend; legend, y = TakeRow(y)
            legend.left:SetWidth(CONTENT_W - 10)
            -- Three words, three colours, in the order the eye meets them.
            -- The old legend was three full sentences explaining a
            -- four-channel grammar; a legend that needs a paragraph is a
            -- sign the grammar is too complicated, not that the wording
            -- was bad. With the glow gone there are only three states left
            -- and they can be named in three words each.
            -- FOUR states are drawn, and the legend named three - one of
            -- them wrongly. "DIM = you agree" described the faded tier, but
            -- that tier is every talent NEITHER of you takes: on a tree of
            -- sixty nodes where you spend thirty points, most of the screen
            -- is dim, so the legend told the reader they agreed with the
            -- reference about almost everything. Agreement is the SOLID
            -- tier; faded is nobody's pick.
            --
            -- Each line now states the full condition, because half a
            -- condition ("the reference takes it") is true of the agreed
            -- nodes too, and those are not blue.
            -- Four coloured segments; wraps on a narrower window, so it
            -- needs its real height like the other full-width captions.
            legend.left:SetWidth(CONTENT_W - 10)
            legend.left:SetJustifyV("TOP")
            -- T.info for the missing ring, not T.reference: the ring
            -- colour matches the rings actually drawn below, which
            -- were lifted from the grey-blue reference token because
            -- at 1px against the tree's native node art they vanished.
            -- "WHITE RING", because that is what is on screen. The ring
            -- for your own picks is drawn in T.mine - #F4F5F7, the same
            -- value as T.text - and the legend called it violet. A
            -- legend exists to map a colour to a meaning, so naming a
            -- colour the reader cannot find is worse than having no
            -- legend: they go looking for violet rings, and the violet
            -- on this screen is the section ticks and the window rail.
            --
            -- The ring itself is right and stays: T.mine is the "yours"
            -- token everywhere else in the addon, and against the
            -- tree's own purple node art a violet ring would be the one
            -- colour that disappears.
            -- The node percentages say what they are (rule 3), over the
            -- population's own n; hero nodes are counted over the hero
            -- tree's own players (UI.NodePct), so that n is named too.
            local hs = diff.heroShare
            -- [B 1.10.4] 14.11: counts, not percentages, as the lists say them
            local pctKey = string.format("x/%d = how many of the %d top players take it",
                diff.samples or 0, diff.samples or 0)
            if hs and tonumber(hs.samples) and hs.samples ~= diff.samples then
                pctKey = pctKey .. string.format("; on hero talents, of the %d who play %s",
                    hs.samples, tostring(hs.name or "this hero tree"))
            end
            legend.left:SetText(string.format("%s     %s     %s     %s     %s",
                T.hex(T.info, "BLUE RING = they take it, you don't"),
                T.hex(T.mine, "WHITE RING = you take it, they mostly don't"),
                T.hex(T.text2, "SOLID = you both take it"),
                T.hex(T.muted, "FADED = neither"),
                T.hex(T.text2, pctKey)))
            local lh = legend.left:GetStringHeight() or 0
            if lh > 20 then
                legend:SetHeight(math.ceil(lh) + 6)
                y = y - (math.ceil(lh) + 6 - 20)
            end
            y = y - 4
            -- The pull's own talents light the nodes when Build compares
            -- a pull (PX8); the live tree otherwise.
            local src = diff.talentSource
            local activeSet = (src and src.pull and not src.current) and diff.mineNodes or nil
            TakeTree(map.trees[1], marks, 0, y, CONTENT_W, nil, activeSet,
                T.text2, diff.rate, diff.samples, diff.heroShare)   -- [B 1.10.3] B1/L8: violet is controls only; chrome is neutral
            y = y - TREE_H - 4
        elseif NS.DemoScene and NS.DemoScene.noTree then
            -- A demo scene for a class or spec other than the player's:
            -- the game draws only your own current spec's tree. The
            -- lists below compare the scene's loadout in full.
            y = TakeHeader("TALENT TREE", y)
            local ts; ts, y = TakeRow(y)
            ts.left:SetWidth(CONTENT_W - 10)
            ts.left:SetText(T.hex(T.muted, string.format(
                "The game draws only your own current spec's tree, so this"
                .. " demo's %s tree shows only on a %s character. Every"
                .. " comparison on this tab is complete.",
                NS.DemoScene.specName or "Monk",
                NS.DemoScene.specName or "Monk")))
        end
    end

    -- TWO SECTIONS, NOT TWO COLUMNS.
    --
    -- This was one table where row i showed missing[i] on the left and
    -- extra[i] on the right: two items with no relationship to each
    -- other, sharing a line. The layout implied a pairing that does not
    -- exist - "Mental Decay" opposite "Collapsing Void" reads as though
    -- one trades for the other - and it forced both lists to the same
    -- length, so ten of one and two of the other left eight half-empty
    -- rows. Each side also got half the width, which is why the right
    -- column had no icons and its counts were bolted on as text.
    --
    -- Separate sections cost nothing but vertical space and let each
    -- list say what it is, at full width, with the same grammar:
    -- icon, name, how many of the reference did this.
    local addN, dropN = #diff.missing, #diff.extra

    local function DiffRow(entry, i, isAdd)
        local r; r, y = TakeRow(y)
        Stripe(r, i)
        local name = (type(entry) == "table") and entry.name or entry
        local count = (type(entry) == "table") and entry.count or nil
        local icon = (type(entry) == "table") and entry.icon or nil
        local unanimous = isAdd and count and diff.samples
            and count >= diff.samples

        T.EvidenceRow(r, {
            icon = icon or 134400,
            accent = unanimous and T.reference or T.border,
            title = tostring(name),
            titleW = CONTENT_W - 140,
        })

        -- Every row carries its count, on both lists. A bare name
        -- cannot be judged: "3 of 24" and "11 of 24" are different
        -- findings, and 0/24 - nobody does this - is the strongest
        -- finding of all. The row says what it counts (rule 3): "21 of 25
        -- players take it", the words WHERE TOP PLAYERS SPLIT uses.
        if diff.samples then
            r.right:SetText(T.hex(unanimous and T.reference or T.muted,
                string.format("%d of %d players take it", count or 0, diff.samples)))
        end
        if type(entry) == "table" and entry.spellID then
            r.spellID = entry.spellID
            r:SetScript("OnEnter", function(s)
                s.hl:Show()
                if s.spellID then
                    GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
                    if pcall(GameTooltip.SetSpellByID, GameTooltip, s.spellID) then
                        GameTooltip:Show()
                    end
                end
            end)
        end

        -- Click a row, the node lights up. Clicking the same row again
        -- clears it, so the highlight is never something the reader has
        -- to work out how to dismiss.
        r.talentName = tostring(name)
        r:SetScript("OnMouseUp", function(s)
            UI.focusTalent = (UI.focusTalent == s.talentName) and nil or s.talentName
            if NS.Refresh then NS.Refresh() end
        end)
    end

    -- [B 1.10.3] B6, ruling 009 option A. The lead card replaces WHERE
    -- YOU DIFFER and REFERENCE CHOICES YOU MISSED: it is those findings
    -- in one sentence, and each missed talent keeps its own row and
    -- count. Then what you take that most of them don't (a fold that
    -- names what it holds), the split, one example build, and the tree
    -- with its legend, unchanged. Nothing 1.10.2 drew is lost: every
    -- talent row is in the card or the fold.
    local lead
    y, lead = DrawLead(y, diff)
    -- The hero-tree sentence (a row of 1.10.2's WHERE YOU DIFFER) stays
    -- on the tab when it is not the lead.
    if lead and lead.template ~= "B3" then
        local hh = NS.HeroTreeHead and NS.HeroTreeHead()
        if hh then
            local hr; hr, y = TakeRow(y)
            hr.left:SetWidth(CONTENT_W - 10)
            hr.left:SetText(T.hex(T.text2, hh))
            y = FitRow(hr, y, 0) - 4
        end
    end

    local N = diff.samples or 0
    -- YOU TAKE THESE: a T.Fold, folded by default (the evidence for a
    -- count the reader can see in its header). A player who opened
    -- 1.10.2's YOUR UNIQUE CHOICES finds it open.
    if dropN > 0 then
        local none = true
        for _, x in ipairs(diff.extra) do
            if (tonumber(type(x) == "table" and x.count) or 0) > 0 then none = false end
        end
        local nm = {}
        for i = 1, math.min(2, dropN) do
            local x = diff.extra[i]
            nm[i] = tostring(type(x) == "table" and x.name or x)
        end
        local detail = table.concat(nm, ", ")
            .. (dropN > 2 and string.format(" and %d more", dropN - 2) or "")
        local legacy = type(HindsightCharDB) == "table" and type(HindsightCharDB.buildFolds) == "table"
            and HindsightCharDB.buildFolds.unique == false
        local _, open, fh = T.Fold(content, { x = 0, y = y, w = CONTENT_W, key = "build.unique",
            -- "players": the count says what it counts (rule 3)
            title = none and string.format("You take these, and none of the %d players do", N)
                or string.format("You take these, and fewer than half of the %d players do", N),
            count = dropN, detail = detail, default = legacy })
        y = y - fh - 4
        if open then
            -- [B 1.10.3] L6: the fold holds every talent it counts, each a
            -- row of cells (name, its count); no overflow line inside a fold
            for i = 1, dropN do
                local x = diff.extra[i]
                local r; r, y = TakeRow(y)
                Stripe(r, i)
                UI.Cells(r, nil, { 0.6, 0.4 }, {
                    T.hex(T.text, tostring(type(x) == "table" and x.name or x)),
                    T.hex(T.muted, string.format("%d of %d players take it",
                        (type(x) == "table" and x.count) or 0, N)) }, { "LEFT", "RIGHT" })
            end
            y = y - 4
        end
    end

    -- Coin-flip picks: the field itself disagrees, so nothing is being
    -- recommended, and the panel says so above the rows.
    -- [B 1.10.3 fix2] D2: only genuine splits, 20 to 79% (the 80% rule
    -- already took the rest to MISSED). Fewer than 20% is not "both
    -- choices are in use". diff.split holds only talents the player
    -- doesn't take (BuildDiff: not mineKeys[k]), so each row says so.
    local genuine = {}
    for _, m in ipairs(diff.split or {}) do
        if N and N > 0 and (m.count or 0) / N >= 0.2 then genuine[#genuine + 1] = m end
    end
    if #genuine > 0 then
        y = y - 4
        y = TakeHeader("TOP PLAYERS SPLIT ON THESE", y)
        local topFS = y
        local fsn; fsn, y = TakeRow(y)
        fsn.left:SetWidth(CONTENT_W - 20)
        -- [B 1.10.4] 14.11: the note says what the split is, in the
        -- lead's own measure
        fsn.left:SetText(T.hex(T.muted, string.format(
            "Fewer than 8 in 10 of the %d top players take each of these,"
            .. " and at least 2 in 10 do: both choices are in use. You don't take these;"
            .. " Hindsight isn't pointing either way.", N or 0)))
        y = FitRow(fsn, y, 0)
        for i = 1, math.min(6, #genuine) do
            local m = genuine[i]
            local r; r, y = TakeRow(y)
            Stripe(r, i)
            T.EvidenceRow(r, {
                icon = m.icon or 134400,
                spellID = m.spellID, spellLabel = m.name,
                title = T.hex(T.text2, m.name),
                titleW = CONTENT_W - 140,
                evidence = T.hex(T.muted, string.format("%d of %d players take it \194\183 you don't",
                    m.count or 0, N)),
            })
        end
        SectionPanel(topFS, y, nil)
        y = y - T.margin
    end

    -- ONE TOP PLAYER'S BUILD: one observed loadout, never the consensus.
    if not diff.loadout then
        y = y - T.gap
        y = TakeHeader("ONE TOP PLAYER'S BUILD, AS AN EXAMPLE", y)
        local r; r, y = TakeRow(y)
        r.left:SetText(T.hex(T.muted,
            "This encounter's data has no sample loadout to copy."
            .. " The talent rows above still show every difference."))
    else
        y = y - T.gap
        y = TakeHeader("ONE TOP PLAYER'S BUILD, AS AN EXAMPLE", y)
        local r; r, y = TakeRow(y)
        r.left:SetWidth(CONTENT_W - 20)
        r.left:SetText(T.hex(T.muted, string.format(
            "A single %sbuild, from %s. It isn't the consensus and it isn't a recommendation.",
            (diff.hero and diff.hero.name) and (diff.hero.name .. " ") or "",
            tostring(diff.loadoutSource or "a top log"))))
        y = FitRow(r, y, 0)
        -- If the encoder couldn't place every logged talent, say so here
        -- rather than letting the user discover unspent points in the
        -- talent frame with no explanation.
        local aud = NS.lastEncodeAudit
        -- Not in a demo scene for another spec: the tree note above
        -- already says the client holds a different tree, and this line
        -- would count that difference as unmatched talents.
        if aud and #(aud.unmatched or {}) > 0
           and not (NS.DemoScene and NS.DemoScene.noTree) then
            -- A hero-tree entry on a character without hero talents is not
            -- a missing point (NS.ImportWarnEntries); say why instead.
            local real, skipped = NS.ImportWarnEntries(aud.unmatched,
                NS.AllHeroEntrySet and NS.AllHeroEntrySet() or {},
                NS.ClientHasHeroSection and NS.ClientHasHeroSection())
            if #real > 0 then
                local ra; ra, y = TakeRow(y)
                ra.left:SetWidth(CONTENT_W - 20)
                ra.left:SetText(T.hex(T.text2, string.format(
                    "%d logged talent%s didn't match your tree - the import may leave points unspent. /hind debug names them.",
                    #real, #real == 1 and "" or "s")))
            elseif skipped > 0 then
                local ra; ra, y = TakeRow(y)
                ra.left:SetWidth(CONTENT_W - 20)
                ra.left:SetText(T.hex(T.muted,
                    "Hero talents aren't unlocked on this character yet; the import"
                    .. " sets the hero tree once they are."))
            end
        end
        -- Provenance, said as a count (judge 1.10.2 item 9): "97% match"
        -- in green read as a grade of the player's build. It measures the
        -- import string against the talents the top player's log recorded.
        local matchLine = diff.loadoutHave and diff.loadoutTotal and string.format(
            "%d of %d talents in this string match the talents their log recorded.",
            diff.loadoutHave, diff.loadoutTotal)
        if matchLine and diff.loadoutStale then
            local r3; r3, y = TakeRow(y)
            r3.left:SetWidth(CONTENT_W - 20)
            r3.left:SetText(T.hex(T.muted, matchLine:gsub("%.$", "")
                .. "; they have likely respecced since."))
            y = FitRow(r3, y, 0)
            local r4; r4, y = TakeRow(y)
            r4.left:SetText(T.hex(T.muted,
                "This loadout is one sample; the comparison above"
                .. " represents all the top players."))
        elseif matchLine then
            local r3; r3, y = TakeRow(y)
            r3.left:SetText(T.hex(T.muted, matchLine))
        end
        local box = NS.LoadoutBox(diff.loadout)
        box:ClearAllPoints()
        box:SetPoint("TOPLEFT", 0, y)
        box:SetSize(CONTENT_W, 44)
        box:Show()
        y = y - 52
        -- HOW TO TAKE IT (2026-10-01). The box selected itself on a click
        -- and was read-only, but nothing said so - a raw string under a
        -- polished page reads as a debug field. Addons cannot write the
        -- clipboard, so this is the whole affordance: say the two steps.
        local hint; hint, y = TakeRow(y)
        hint.left:SetText(T.hex(T.muted, "Click the code to select it, press ")
            .. T.hex(T.action, "Ctrl+C")
            .. T.hex(T.muted, ", then paste it into the talent window's Import."))
    end

    -- The tree: the map of where the rows above sit. Unchanged.
    if addN > 0 or dropN > 0 then
        y = y - T.gap
        DrawTree()
    else
        local rt; rt, y = TakeRow(y)
        rt.left:SetWidth(CONTENT_W - 20)
        rt.left:SetText(T.hex(T.muted,
            "Tree map hidden - nothing to mark. It returns when your"
            .. " build and the reference diverge."))
    end

    return y
end

UI.draws.BUILD = DrawBuild

-- ============================================================
-- QUICK WINS, FOCUS (release 1, task 9)
-- ============================================================
--
-- One screen for casting and talents, drawn for both EXECUTION and BUILD
-- (the rail's Casting and Talents sub-rows show only in Deep dive; the
-- old slash commands still open this). Top to bottom:
--
--   CASTING   at most two fixes, then "n others look good" - clicking it
--             opens them in Deep dive. Not compared: one grey line saying
--             when it will be ("Casting is compared after 3 minutes alive").
--   TALENTS   each missing one with its icon and "x of y take it", four at
--             most, then "and n more"; one line naming the talents you take
--             that none of them do, the points to move; then one top
--             player's build in a selected text box, "Press Ctrl+C". Hover
--             a talent for the game's own tooltip.
--
-- Nothing to change: a calm card says so first. Everything comes from
-- NS.CoachQuickWins(); this screen chooses nothing. 90 words at most
-- without the talent string, 12 px or larger, every box recorded in
-- UI.coachLayout (summary_check.lua). Deep dive keeps UI.draws.EXECUTION
-- and UI.draws.BUILD.

local QW_WORDS = 90
local QW_TALENTS = 4
local QW_EXTRA = 3
local QW_ROW_H = 22
local QW = {}

local function QWBuild(K)
    if QW.box then return end
    local box = CreateFrame("Frame", nil, content)
    QW.box = box
    content.quickWins = box
    UI.quickParts = QW
    local function panel(parent)
        local p = CreateFrame("Frame", nil, parent or box)
        p.bg = T.Fill(p, T.panel, 1)
        p.bg:SetAllPoints()
        T.Border(p, T.border, 1)
        return p
    end
    local card = K.Box(box, T.card)
    card.accent = T.Fill(card, T.green, 1, "ARTWORK")
    card.label = K.Label(card, K.SIZE.label, true)
    card.title = K.Label(card, K.SIZE.title)
    card.proof = K.Label(card, K.SIZE.proof)
    QW.card = card
    QW.castHead = K.Label(box, K.SIZE.head, true)
    QW.fixes = {}
    for i = 1, 2 do
        local b = K.Box(box, T.panel)
        b.title = K.Label(b, K.SIZE.item)
        b.sub = K.Label(b, K.SIZE.sub, true)
        QW.fixes[i] = b
    end
    -- "n others look good": a link to Deep dive's Execution, where they are
    local good = CreateFrame("Button", nil, box)
    good.txt = K.Label(good, K.SIZE.link, true)
    good.txt:SetPoint("TOPLEFT", good, "TOPLEFT", 0, 0)
    good:SetScript("OnClick", function()
        if NS.SetViewMode then NS.SetViewMode("deep") end
        if NS.SetTab then NS.SetTab("EXECUTION") end
    end)
    good:SetScript("OnEnter", function(s)
        if GameTooltip then
            GameTooltip:SetOwner(s, "ANCHOR_TOP")
            GameTooltip:SetText("Click to see them in Deep dive", 1, 1, 1)
            GameTooltip:Show()
        end
    end)
    good:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    QW.good = good
    QW.castWait = K.Label(box, K.SIZE.follow)
    QW.talHead = K.Label(box, K.SIZE.head, true)
    QW.talWait = K.Label(box, K.SIZE.follow)
    local tp = panel()
    tp.rows = {}
    for i = 1, QW_TALENTS do
        local r = CreateFrame("Button", nil, tp)
        r.icon = r:CreateTexture(nil, "ARTWORK")
        r.icon:SetSize(16, 16)
        r.icon:SetPoint("LEFT", r, "LEFT", 0, 0)
        r.name = K.Label(tp, K.SIZE.row, true)
        r.count = K.Label(tp, K.SIZE.row, true)
        r.count:SetJustifyH("RIGHT")
        -- the game's own talent tooltip
        r:SetScript("OnEnter", function(s)
            if s.spellID and GameTooltip then
                GameTooltip:SetOwner(s, "ANCHOR_RIGHT")
                if pcall(GameTooltip.SetSpellByID, GameTooltip, s.spellID) then GameTooltip:Show() end
            end
        end)
        r:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
        tp.rows[i] = r
    end
    tp.more = K.Label(tp, K.SIZE.row, true)
    QW.talents = tp
    QW.extra = K.Label(box, K.SIZE.follow)
    QW.buildHead = K.Label(box, K.SIZE.head, true)
    local bp = panel()
    -- a read-only box: click it and the whole string is selected
    local eb = CreateFrame("EditBox", nil, bp)
    eb:SetMultiLine(true)
    eb:SetFontObject("GameFontHighlightSmall")
    local path, flags = T.LabelFont and T.LabelFont()
    if path then pcall(eb.SetFont, eb, path, 12, flags or "") end
    eb.__size = 12
    eb:SetAutoFocus(false)
    eb:SetMaxLetters(0)          -- no length cap: a full loadout runs past 255
    eb:SetScript("OnMouseUp", function(s) s:SetFocus(); s:HighlightText() end)
    eb:SetScript("OnEscapePressed", function(s) s:ClearFocus() end)
    eb:SetScript("OnEditFocusGained", function(s) s:HighlightText() end)
    eb:SetScript("OnTextChanged", function(s, user)
        if user and s.__locked and s:GetText() ~= s.__locked then
            s:SetText(s.__locked)
            s:HighlightText()
        end
    end)
    eb:SetScript("OnEnter", function(s)
        if GameTooltip and s.__source then
            GameTooltip:SetOwner(s, "ANCHOR_TOP")
            GameTooltip:SetText("One top player's build", 1, 1, 1)
            GameTooltip:AddLine("From " .. tostring(s.__source), nil, nil, nil, true)
            GameTooltip:Show()
        end
    end)
    eb:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
    bp.eb = eb
    bp.hint = K.Label(bp, K.SIZE.sub)
    QW.build = bp
end


local function DrawQuickWins(y)
    local K = UI.coachKit
    if not K then return DrawBuild(y) end
    QWBuild(K)
    UI.coachLayout = {}
    local box = QW.box
    local CW = CONTENT_W
    local okQ, q = pcall(NS.CoachQuickWins)
    if not okQ or type(q) ~= "table" then q = { casting = { fixes = {}, good = 0 }, talents = { missing = {}, extra = {} } } end
    local cast, tal = q.casting or { fixes = {}, good = 0 }, q.talents or { missing = {}, extra = {} }

    -- what each part says, before any of it is placed
    local cardLabel, cardTitle, cardProof, cardColour
    if q.nothing then
        local both = cast.compared and not tal.wait and not tal.optional
        cardColour = cast.compared and T.green or T.muted
        cardLabel = cast.compared and "ON TRACK" or "QUICK WINS"
        cardTitle = "Nothing to change"
        -- what was compared: healers and tanks are compared on cooldowns only
        local what = (q.role == "HEALER" or q.role == "TANK") and "cooldowns" or "casting"
        if both then
            cardProof = "Your " .. what .. " and talents are in line with top players"
        elseif cast.compared then
            cardProof = "Your " .. what .. (what == "cooldowns" and " are" or " is") .. " in line with top players"
        else
            cardProof = "Your talents are in line with top players"
        end
    end
    local fixes = {}
    for i, it in ipairs(cast.fixes or {}) do if i <= 2 then fixes[#fixes + 1] = it end end
    local goodText
    if cast.compared and (cast.good or 0) > 0 then
        if #fixes > 0 then
            goodText = string.format("%d %s", cast.good, cast.good == 1 and "other looks good" or "others look good")
        else
            goodText = string.format("%d %s", cast.good, cast.good == 1 and "ability looks good" or "abilities look good")
        end
    end
    local talHeadText
    if tal.wait or #(tal.missing or {}) == 0 then
        talHeadText = "TALENTS"
    elseif tal.optional then
        talHeadText = "OPTIONAL: WHAT " .. tostring(tal.optionalOf or "Mythic"):upper() .. " PLAYERS RUN"
    else
        talHeadText = "MISSING TALENTS"
    end
    local missing = tal.missing or {}
    local shown = math.min(#missing, QW_TALENTS)
    local talNone
    if not tal.wait and #missing == 0 then
        talNone = tal.optional and "You take every talent most of them take"
            or "You take every talent most top players take"
    end
    -- the points to move, only when there is somewhere to move them
    local extraNames = {}
    if #missing > 0 and not tal.optional then
        for _, x in ipairs(tal.extra or {}) do extraNames[#extraNames + 1] = K.Cut(x.name, 4) end
    end
    local extraN = math.min(#extraNames, QW_EXTRA)
    local function extraText()
        if extraN == 0 then return nil end
        local names = {}
        for i = 1, extraN do names[i] = extraNames[i] end
        local rest = #extraNames - extraN
        if rest > 0 then names[#names + 1] = "+" .. rest .. " more" end
        return "Points to move: " .. table.concat(names, " \194\183 ") .. ". None of them take these."
    end
    local buildText = (#missing > 0 and tal.loadout) or nil
    local hintText = "Click it, press Ctrl+C, then paste it into the talent window's Import"
    local function rowText(m) return string.format("%d of %d take it", m.count or 0, tal.of or 0) end
    local function total()
        local n = K.Words(cardLabel) + K.Words(cardTitle) + K.Words(cardProof)
        n = n + K.Words("CASTING") + K.Words(cast.wait) + K.Words(goodText)
        for _, it in ipairs(fixes) do n = n + K.Words(it.title) + K.Words(it.proof) end
        n = n + K.Words(talHeadText) + K.Words(tal.wait) + K.Words(talNone)
        for i = 1, shown do n = n + K.Words(K.Cut(missing[i].name, 4)) + K.Words(rowText(missing[i])) end
        if #missing > shown then n = n + K.Words("and " .. (#missing - shown) .. " more") end
        n = n + K.Words(extraText())
        if buildText then n = n + K.Words("ONE TOP PLAYER'S BUILD") + K.Words(hintText) end
        return n
    end
    -- the word limit shortens the lists, never a fix
    while total() >= QW_WORDS and extraN > 1 do extraN = extraN - 1 end
    while total() >= QW_WORDS and shown > 2 do shown = shown - 1 end
    if total() >= QW_WORDS then hintText = "Press Ctrl+C to copy it" end
    UI.coachWords = total()

    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", content, "TOPLEFT", 0, y)
    box:SetWidth(CW)
    box:Show()
    local top, PAD = 0, K.PAD
    local innerW = CW - PAD * 2

    -- nothing to change: said calmly, first
    local card = QW.card
    if q.nothing then
        card:ClearAllPoints()
        card:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -top)
        card.accent:ClearAllPoints()
        card.accent:SetPoint("TOPLEFT", card, "TOPLEFT", 0, 0)
        card.accent:SetPoint("BOTTOMLEFT", card, "BOTTOMLEFT", 0, 0)
        card.accent:SetWidth(4)
        card.accent:SetColorTexture(cardColour[1], cardColour[2], cardColour[3], 1)
        local ty = 20
        card.label:SetText(T.hex(cardColour, cardLabel))
        ty = ty + K.Place(card.label, card, "card.label", PAD, ty, innerW, 0, top) + 8
        card.title:SetText(T.hex(T.text, cardTitle))
        ty = ty + K.Place(card.title, card, "card.title", PAD, ty, innerW, 0, top) + 8
        card.proof:SetText(T.hex(T.text2, cardProof))
        ty = ty + K.Place(card.proof, card, "card.proof", PAD, ty, innerW, 0, top) + 6
        local ch = ty + 14
        card:SetSize(CW, ch)
        card.tab, card.tip = nil, q.basis and { "Compared with: " .. q.basis } or nil
        card:Show()
        UI.coachLayout[#UI.coachLayout + 1] = { key = "card", x = 0, y = top, w = CW, h = ch, box = true }
        top = top + ch + T.margin
    else
        card:Hide()
    end

    -- CASTING
    QW.castHead:SetText(T.hex(T.muted, "CASTING"))
    top = top + K.Place(QW.castHead, box, "cast.head", 2, top, CW - 4) + 6
    local fixKeys = { "fixA", "fixB" }
    for i = 1, 2 do
        local b, it = QW.fixes[i], fixes[i]
        if it then
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -top)
            local k = fixKeys[i]
            local by = 12
            b.title:SetText(T.hex(T.text, it.title))
            by = by + K.Place(b.title, b, k .. ".title", 16, by, CW - 32, 0, top) + 4
            b.sub:SetText(T.hex(T.text2, it.proof or ""))
            by = by + K.Place(b.sub, b, k .. ".sub", 16, by, CW - 32, 0, top) + 12
            b:SetSize(CW, by)
            b.tab = nil
            b.tip = {}
            if it.check then b.tip[#b.tip + 1] = "Checked by: " .. it.check end
            if it.basis then b.tip[#b.tip + 1] = "Compared with: " .. it.basis end
            b:Show()
            UI.coachLayout[#UI.coachLayout + 1] = { key = k, x = 0, y = top, w = CW, h = by, box = true }
            top = top + by + T.gap
        else
            b:Hide()
        end
    end
    if goodText then
        QW.good.txt:SetText(T.hex(T.action, goodText))
        QW.good:ClearAllPoints()
        QW.good:SetPoint("TOPLEFT", box, "TOPLEFT", 2, -top)
        local h = K.Place(QW.good.txt, QW.good, "good", 0, 0, CW - 4, 2, top)
        QW.good:SetSize(math.min(CW - 4, math.ceil(QW.good.txt:GetStringWidth() or (CW - 4))), math.max(h, 16))
        QW.good:Show()
        top = top + math.max(h, 16) + T.margin
    else
        QW.good:Hide()
    end
    if cast.wait then
        QW.castWait:SetText(T.hex(T.muted, cast.wait))
        top = top + K.Place(QW.castWait, box, "castWait", 2, top, CW - 4) + T.margin
    else
        QW.castWait:SetText(""); QW.castWait:Hide()
    end
    top = top + 6

    -- TALENTS
    QW.talHead:SetText(T.hex(T.muted, talHeadText))
    top = top + K.Place(QW.talHead, box, "tal.head", 2, top, CW - 4) + 6
    local tw = tal.wait or talNone
    if tw then
        QW.talWait:SetText(T.hex(tal.wait and T.muted or T.text2, tw))
        top = top + K.Place(QW.talWait, box, "talWait", 2, top, CW - 4) + T.margin
    else
        QW.talWait:SetText(""); QW.talWait:Hide()
    end
    local tp = QW.talents
    if shown > 0 then
        tp:ClearAllPoints()
        tp:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -top)
        local py = 10
        local countW = 150
        for i = 1, QW_TALENTS do
            local r, m = tp.rows[i], (i <= shown) and missing[i] or nil
            if m then
                r:ClearAllPoints()
                r:SetPoint("TOPLEFT", tp, "TOPLEFT", 16, -py)
                r:SetSize(CW - 32, QW_ROW_H)
                if m.icon then r.icon:SetTexture(m.icon); r.icon:Show() else r.icon:Hide() end
                r.spellID = m.spellID
                r.name:SetText(T.hex(tal.optional and T.text2 or T.text, K.Cut(m.name, 4)))
                K.Place(r.name, tp, "talents.name" .. i, 40, py + 3, CW - 56 - countW - 8, 0, top)
                r.count:SetText(T.hex(T.text2, rowText(m)))
                K.Place(r.count, tp, "talents.count" .. i, CW - 16 - countW, py + 3, countW, 0, top)
                r:Show()
                py = py + QW_ROW_H + 2
            else
                r:Hide(); r.name:SetText(""); r.name:Hide(); r.count:SetText(""); r.count:Hide()
            end
        end
        if #missing > shown then
            tp.more:SetText(T.hex(T.text2, "and " .. (#missing - shown) .. " more"))
            py = py + K.Place(tp.more, tp, "talents.more", 40, py + 2, CW - 56, 0, top) + 4
        else
            tp.more:SetText(""); tp.more:Hide()
        end
        local ph = py + 8
        tp:SetSize(CW, ph)
        tp:Show()
        UI.coachLayout[#UI.coachLayout + 1] = { key = "talents", x = 0, y = top, w = CW, h = ph, box = true }
        top = top + ph + T.margin
    else
        tp:Hide()
        for _, r in ipairs(tp.rows) do r:Hide(); r.name:Hide(); r.count:Hide() end
        tp.more:Hide()
    end
    local et = extraText()
    if et then
        QW.extra:SetText(T.hex(T.text2, et))
        top = top + K.Place(QW.extra, box, "extra", 2, top, CW - 4) + T.margin
    else
        QW.extra:SetText(""); QW.extra:Hide()
    end

    -- one top player's build: the string is selected, the game can't copy
    local bp = QW.build
    if buildText then
        QW.buildHead:SetText(T.hex(T.muted, "ONE TOP PLAYER'S BUILD"))
        top = top + K.Place(QW.buildHead, box, "build.head", 2, top, CW - 4) + 6
        bp:ClearAllPoints()
        bp:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -top)
        local ebW = CW - 24
        -- the string has no spaces: it wraps by the letter
        local perLine = math.max(1, math.floor(ebW / (12 * 0.55)))
        local ebH = math.ceil(#buildText / perLine) * 16 + 4
        bp.eb:ClearAllPoints()
        bp.eb:SetPoint("TOPLEFT", bp, "TOPLEFT", 12, -10)
        bp.eb:SetSize(ebW, ebH)
        bp.eb.__locked = buildText
        bp.eb.__source = tal.loadoutSource
        bp.eb:SetText(buildText)
        bp.eb:Show()
        local py = 10 + ebH + 8
        bp.hint:SetText(T.hex(T.muted, hintText))
        py = py + K.Place(bp.hint, bp, "build.hint", 12, py, CW - 24, 0, top) + 10
        bp:SetSize(CW, py)
        bp:Show()
        UI.coachLayout[#UI.coachLayout + 1] = { key = "build", x = 0, y = top, w = CW, h = py, box = true }
        top = top + py
    else
        QW.buildHead:SetText(""); QW.buildHead:Hide()
        bp:Hide()
    end

    box:SetHeight(math.max(1, top))
    return y - top - T.margin
end

UI.focusDraws.EXECUTION = DrawQuickWins
UI.focusDraws.BUILD = DrawQuickWins
