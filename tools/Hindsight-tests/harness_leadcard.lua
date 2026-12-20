-- harness_leadcard.lua
--
-- RULING 009 (1.10.3), B3: ONE LEAD CARD.
--
-- T.LeadCard is the only "Look at this first" card. Its label is in
-- secondary text, never gold (gold means "outside top players' range",
-- and a label is not a figure). It draws one sentence, optional rows, a
-- basis line and at most one link. Its height follows the wrapped
-- sentence, so a long ability name pushes what is under it down. It is
-- hidden by NS.RefreshInner, so nothing of it paints over another tab.
--
-- UPDATED task 10c (Deep dive took the look): the label is THE SHORT
-- VERSION, in a grey pill; the sentence is T.type.lead (26 px); the count
-- strip is one rounded blue bar, k of n of its width, at any n (it was
-- cells up to 30). The height check compares two cards with the same
-- basis: at 14 px the long basis wraps, and that line is not the
-- sentence's.

local P = dofile("b_prelude.lua")
local S, NS, T, check, plain = P.S, P.NS, P.T, P.check, P.plain

print("the component exists")
check("T.LeadCard", type(T.LeadCard) == "function")
if type(T.LeadCard) ~= "function" then P.done("harness_leadcard") end

local host = CreateFrame("Frame")
local SHORT = "No deaths in 4 pulls on this boss."
local card, h = T.LeadCard(host, { x = 0, y = -10, w = 700, area = "EXECUTION", template = "E1",
    sentence = SHORT,
    basis = "Counted over the whole pull, 5:12 \194\183 compared with 20 top players' cast logs on Mythic kills" })

print("the label")
check("tagged as the shared card", card and card.hsTag == "leadcard")
check("the label reads THE SHORT VERSION", card and T.LEAD_LABEL == "THE SHORT VERSION"
    and plain(card.label.__text) == "THE SHORT VERSION", card and card.label.__text)
check("in a grey pill", card and card.tag and card.tag.__shown and card.tag.round.fillColour == T.look.tileGrey)
check("the label is in secondary text", card and P.hasCode(card.label.__text, T.text2))
check("the label is not gold", card and not P.hasCode(card.label.__text, T.gold)
    and not P.same(card.label.__tc, T.gold))
check("nothing on the card is gold", (function()
    for _, w in ipairs(S.widgets) do
        if w.__kind == "FontString" and w.__shown and w.__parent == card
           and (P.hasCode(w.__text, T.gold) or P.same(w.__tc, T.gold)) then return false end
    end
    return true end)())

print("the sentence, the basis, the link")
check("the sentence is drawn as given", card and plain(card.sentence.__text) == SHORT)
check("the sentence is the 26 px line", card and T.type.lead == 26 and rawget(card.sentence, "__size") == 26,
    card and rawget(card.sentence, "__size"))
check("the basis line is drawn as given", card and plain(card.basis.__text):find("Counted over the whole pull, 5:12", 1, true) ~= nil)
check("no link unless one is asked for", card and not card.link.__shown)
check("it returns its height, and is that tall", type(h) == "number" and card.__h == h, h)
check("it records the template for /hind debug", NS.leads and NS.leads.EXECUTION
    and NS.leads.EXECUTION.template == "E1" and NS.leads.EXECUTION.text == SHORT)

print("the height follows the wrapped sentence")
local LONG = "Merithra's Blessing of the Emerald Dreamwardens: you cast it 3.4 times a minute. "
    .. "8 in 10 top players cast it 3.9 to 4.6 times."
local card2, h2 = T.LeadCard(host, { x = 0, y = -200, w = 700, sentence = LONG,
    basis = "Counted over the whole pull, 5:12 \194\183 compared with 20 top players' cast logs on Mythic kills" })
local oneLine = card.sentence:GetStringHeight()
local twoLine = card2.sentence:GetStringHeight()
check("the long sentence wraps to one line more", twoLine > oneLine + 20, twoLine)
check("the card grows by the extra line", math.abs((h2 - h) - (twoLine - oneLine)) < 1, h2 - h)
check("the basis line moves down by the same", math.abs((card.basis.__y - card2.basis.__y) - (twoLine - oneLine)) < 1,
    tostring(card.basis.__y) .. " / " .. tostring(card2.basis.__y))
check("the basis line starts under the sentence",
    -card2.basis.__y >= -card2.sentence.__y + twoLine, card2.basis.__y)
check("the card ends under the basis line",
    h2 >= -card2.basis.__y + card2.basis:GetStringHeight(), h2)
check("the sentence is as wide as the card allows", card2.sentence.__w > 0 and card2.sentence.__w <= 700 - 2 * 24,
    card2.sentence.__w)

print("rows, a bar, a link")
local clicked = 0
local card3, h3 = T.LeadCard(host, { x = 0, y = -400, w = 700,
    sentence = "2 talents most top players take, and you don't.",
    rows = { { name = "Rescue", k = 21, n = 25, text = "21 of 25 players take it" },
             { name = "Blast Furnace", k = 20, n = 25, text = "20 of 25 players take it" } },
    link = { text = "Open Build", onClick = function() clicked = clicked + 1 end } })
check("two rows", card3 and card3.rowsUsed == 2, card3 and card3.rowsUsed)
check("each row carries its own count", (function()
    local t = P.screen()
    return t:find("21 of 25 players take it", 1, true) and t:find("20 of 25 players take it", 1, true) end)() ~= nil)
check("rows sit under the sentence", card3 and -card3.rows[1].__y >= -card3.sentence.__y + card3.sentence:GetStringHeight())
check("the second row is under the first", card3 and card3.rows[2].__y < card3.rows[1].__y)
-- one rounded bar: blue, k of n of its width
local function stripOK(st, k, n)
    if not (st and st.__shown and st.hsTag == "countstrip" and st.bar and st.bar.__shown) then return false end
    local b = st.bar
    return st.k == k and st.n == n and b.fillF.__shown and b.fill.fillColour == T.reference
        and math.abs(b.fillW / b.__w - k / n) < 0.01 end
check("a count strip: one blue bar, k of n of its width", stripOK(card3.rows[1].strip, 21, 25))
check("the second row's bar is its own count", stripOK(card3.rows[2].strip, 20, 25))
-- UPDATED task 10c: the link is quiet, as the header's buttons: bright text
-- on a grey rounded button. Amber is the coach's one action.
check("the link is a Button, bright text on a grey rounded button", card3.link.__shown and card3.link.__kind == "Button"
    and P.hasCode(card3.link.txt.__text, T.text) and not P.hasCode(card3.link.txt.__text, T.action)
    and card3.link.round and card3.link.round.fillColour == T.look.tileGrey, card3.link.txt.__text)
check("the link says where it goes", plain(card3.link.txt.__text) == "Open Build")
card3.link.scripts.OnClick(card3.link)
check("a click runs the link", clicked == 1, clicked)
check("the card ends under its link", h3 >= -card3.link.__y + card3.link.__h, h3)
-- [A 1.10.3 fix2, D1] judge-plan section 13: the bar is gold only when the
-- caller counts the row outside (a whole cast past the band), so the lead's
-- bar carries `outside`; a lead row always is (1.4 condition 4)
local card4 = T.LeadCard(host, { x = 0, y = -600, w = 700, sentence = "Echo: you cast it 8.5 times a minute. 8 in 10 top players cast it 11.9 to 15.2 times.",
    -- UPDATED 1.10.4 (judge 14.4): the caller passes the row's unit (a
    -- per-minute row over a 5:00 window: 60 / 300) and the card forwards it
    bar = { lo = 11.9, hi = 15.2, typical = 13.6, you = 8.5, outside = true, unit = 60 / 300 } })
check("the bar inside the card is the shared bar", card4.bar and card4.bar.__shown and card4.bar.hsTag == "rangebar")
check("its marker is gold: the figure is outside the band", P.same(card4.bar.mark.__rgba, T.gold))
check("a card with a bar draws the legend", card4.legend and card4.legend.__shown)
-- 14.4: T.LeadCard forwards the unit; the bar is scaled in casts
check("14.4: the card's bar is scaled in the unit it was given",
    card4.bar and card4.bar.layout and card4.bar.layout.unit == 60 / 300, card4.bar and card4.bar.layout and card4.bar.layout.unit)
local card5 = T.LeadCard(host, { x = 0, y = -700, w = 700, sentence = "x",
    bar = { lo = 11.9, hi = 15.2, typical = 13.6, you = 8.5, outside = true } })
check("14.4: a lead bar without its unit draws no bar", not (card5.bar and card5.bar.__shown))
check("a card without one draws no bar", not (card.bar and card.bar.__shown))
local big = T.LeadCard(host, { x = 0, y = -800, w = 700, sentence = "x",
    rows = { { name = "A", k = 31, n = 40, text = "31 of 40 players take it" } } })
check("above 30 players: the same bar, 31 of 40 of it", stripOK(big.rows[1].strip, 31, 40))
local none = T.LeadCard(host, { x = 0, y = -900, w = 700, sentence = "x",
    rows = { { name = "B", k = 0, n = 25, text = "0 of 25 players take it" } } })
check("0 of 25: the bar is empty", none.rows[1].strip.bar.__shown and not none.rows[1].strip.bar.fillF.__shown)

print("nothing left painted")
T.HideShared(host)
check("hidden by the shared reset", not card.__shown and not card3.__shown)
local again = T.LeadCard(host, { x = 0, y = -10, w = 700, sentence = "No deaths in 4 pulls on this boss." })
check("a reused card drops the old rows, basis and link", again == card and again.rowsUsed == 0
    and plain(again.basis.__text) == "" and not again.link.__shown)
local content = NS.UI and NS.UI.content
local cc = T.LeadCard(content, { x = 0, y = -10, w = 700, sentence = SHORT, area = "EXECUTION", template = "E1" })
NS.activeTab = "SETTINGS"
pcall(NS.RefreshInner)
check("gone on another tab", cc and not cc.__shown)
check("and the recorded lead is cleared with it", NS.leads and NS.leads.EXECUTION == nil)
P.done("harness_leadcard")
