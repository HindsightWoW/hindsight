-- harness_stubtext.lua
--
-- 1.10.3 T5: THE STUB MEASURES WRAPPED TEXT.
--
-- sweepstub's GetStringHeight answered 12 for any text, so a lead
-- sentence that wraps to two lines (ruling section 7: "a long ability
-- name will wrap the 22 px line to two lines") looked one line high, and
-- no harness could see the card run into the row under it. The stub now
-- measures: a FontString with a set width wraps by words at the stub's
-- 6 px a character, and its height is its lines times its font size.
--
-- A PREDICTION (rule 7): real glyph widths, kerning and UI scale are the
-- client's. This says "this text needs more than one line at this width",
-- not how many pixels it takes in game. The owner's screenshot decides.
dofile("sweepstub.lua")
local failed = 0
local function check(label, got, want)
    local ok = (got == want)
    if not ok then failed = failed + 1 end
    print(string.format("  %-4s %-58s got %-8s want %s", ok and "ok" or "FAIL", label, tostring(got), tostring(want)))
end
local parent = CreateFrame("Frame")
local function fs(width, text, size)
    local s = parent:CreateFontString()
    if size then s:SetFont("Fonts\\FRIZQT__.TTF", size, "") end
    if width then s:SetWidth(width) end
    s:SetText(text)
    return s
end
local W20 = ("abcd "):rep(4):sub(1, 19)          -- 19 characters, 114 px
local LONG = ("abcd "):rep(24):sub(1, 119)        -- 119 characters, 714 px

print("one line stays one line")
check("19 characters at width 300: height", fs(300, W20):GetStringHeight(), 12)
check("19 characters at width 300: lines", fs(300, W20):GetNumLines(), 1)
check("no width set: never wraps, however long", fs(nil, LONG):GetStringHeight(), 12)

print("a long sentence wraps at the set width")
check("714 px of words at width 300: lines", fs(300, LONG):GetNumLines(), 3)
check("714 px of words at width 300: height", fs(300, LONG):GetStringHeight(), 36)
check("the same at width 720: one line", fs(720, LONG):GetNumLines(), 1)
check("a line break is a line", fs(nil, "one\ntwo"):GetNumLines(), 2)
check("a word is never split: 'aaaaaa bbbbbb' at 40 px", fs(40, "aaaaaa bbbbbb"):GetNumLines(), 2)
check("a word wider than the line takes a line of its own", fs(30, "aaaaaaaaaa b"):GetNumLines(), 2)

print("the font size is the line height")
check("22 px font, one line", fs(600, W20, 22):GetStringHeight(), 22)
check("22 px font, two lines (the lead card's case)", fs(600, LONG, 22):GetStringHeight(), 44)
check("GetFont reads the size back", select(2, fs(600, W20, 22):GetFont()), 22)

print("colour codes and textures take no width")
local coloured = "|cffaabbcc" .. W20 .. "|r"
check("a coloured 19 characters at width 120: one line", fs(120, coloured):GetNumLines(), 1)
check("its width is the plain text's", fs(120, coloured):GetStringWidth(), 114)

print("a width set after the text is used (the addon sets width, then reads)")
local late = fs(nil, LONG); late:SetWidth(300)
check("late width: lines", late:GetNumLines(), 3)
late:SetSize(720, 20)
check("SetSize sets the wrap width too", late:GetNumLines(), 1)

print(failed == 0 and "harness_stubtext: all passed" or ("harness_stubtext: " .. failed .. " FAILED"))
os.exit(failed == 0 and 0 or 1)
