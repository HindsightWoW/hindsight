-- GameLists.lua (task 16; PLAN-2.0, docs/PATCH-DAY.md)
--
-- EVERY HAND-KEPT LIST OF GAME IDS, IN ONE PLACE: specs, defensives, group
-- tools, items, raid buffs, the tank mitigation lists, SITUATIONAL and the
-- utility list. The addon reads them as NS.GameLists (loaded first, in
-- Hindsight.toc); each file keeps its own name for its list. The tools read
-- this same file (tools/gamelists.py), so keep it ONE TABLE OF PLAIN VALUES:
-- numbers, strings, true, [key] = value, name = value, lists, comments.
--
-- On patch day, tools/list_check.py lists every entry top players never
-- cast and every id the offline data lacks. It removes nothing: only the
-- owner's in-game check says an id is gone.
local _, NS = ...
NS.GameLists = {
    -- the game's spec id -> SpecData's "Class:Spec" key (Rotation.lua's SPEC_KEY_BY_ID, NS.SPEC_KEY_BY_ID)
    specs = {
        [250] = "Death Knight:Blood",   [251] = "Death Knight:Frost",
        [252] = "Death Knight:Unholy",
        [577] = "Demon Hunter:Havoc",   [581] = "Demon Hunter:Vengeance",
        -- 1480 confirmed from a live client, which reported "spec id 1480
        -- (DEMONHUNTER) client names: Demon Hunter:Devourer [id not in
        -- table]". Until it was listed here Devourer resolved only through
        -- the English-only fallback (Rotation.lua), which matches a LOCALISED spec
        -- name against the data's own spec field: the spec worked on an
        -- English client and silently found no reference on any other.
        [1480] = "Demon Hunter:Devourer",
        [102] = "Druid:Balance",        [103] = "Druid:Feral",
        [104] = "Druid:Guardian",       [105] = "Druid:Restoration",
        [1467] = "Evoker:Devastation",  [1468] = "Evoker:Preservation",
        [1473] = "Evoker:Augmentation",
        [253] = "Hunter:Beast Mastery", [254] = "Hunter:Marksmanship",
        [255] = "Hunter:Survival",
        [62]  = "Mage:Arcane",          [63]  = "Mage:Fire",
        [64]  = "Mage:Frost",
        [268] = "Monk:Brewmaster",      [270] = "Monk:Mistweaver",
        [269] = "Monk:Windwalker",
        [65]  = "Paladin:Holy",         [66]  = "Paladin:Protection",
        [70]  = "Paladin:Retribution",
        [256] = "Priest:Discipline",    [257] = "Priest:Holy",
        [258] = "Priest:Shadow",
        [259] = "Rogue:Assassination",  [260] = "Rogue:Outlaw",
        [261] = "Rogue:Subtlety",
        [262] = "Shaman:Elemental",     [263] = "Shaman:Enhancement",
        [264] = "Shaman:Restoration",
        [265] = "Warlock:Affliction",   [266] = "Warlock:Demonology",
        [267] = "Warlock:Destruction",
        [71]  = "Warrior:Arms",         [72]  = "Warrior:Fury",
        [73]  = "Warrior:Protection",
    },
    -- the class token -> SpecData's class name (Rotation.lua's CLASS_BY_TOKEN)
    classes = {
        DEATHKNIGHT = "Death Knight", DEMONHUNTER = "Demon Hunter",
        DRUID = "Druid", EVOKER = "Evoker", HUNTER = "Hunter", MAGE = "Mage",
        MONK = "Monk", PALADIN = "Paladin", PRIEST = "Priest", ROGUE = "Rogue",
        SHAMAN = "Shaman", WARLOCK = "Warlock", WARRIOR = "Warrior",
    },
    -- each class's major defensives (MM_Core.lua's CLASS_DEFENSIVES): gated in game by
    -- IsPlayerSpell, so a wrong id is skipped silently. REVIEW EACH SEASON
    defensives = {
        WARRIOR = { 871, 12975, 118038, 23920, 97462, 190456, 184364, 3411 },
        PALADIN = { 642, 498, 403876, 86659, 1022, 31850, 6940, 1044, 210256 },
        HUNTER = { 186265, 109304, 264735, 109298, 53480, 272679 },
        ROGUE = { 31224, 5277, 1966, 185311, 1856, 45182 },
        PRIEST = { 19236, 47585, 47788, 33206, 62618, 271466, 586, 15286 },
        DEATHKNIGHT = { 48792, 48707, 55233, 49039, 194679, 48743, 51052, 219809 },
        SHAMAN = { 108271, 198103, 98008, 207399, 8004, 546, 5394 },
        MAGE = { 45438, 110959, 342245, 55342, 11426, 235313, 235450, 414658 },
        WARLOCK = { 104773, 108416, 6789, 111400, 20707, 234153 },
        MONK = { 115203, 122783, 122278, 116849, 115176, 122470, 243435 },
        DRUID = { 22812, 61336, 108238, 102342, 33891, 740, 29166 },
        DEMONHUNTER = { 198589, 196555, 196718, 187827, 209258, 206804 },
        EVOKER = { 363916, 374348, 363534, 370960, 357170, 374227 },
    },
    -- racials with a real defensive effect, added to every class (MM_Core.lua's RACIAL_DEFENSIVES)
    racials = {
        20594,   -- Stoneform (Dwarf)
        59545,   -- Gift of the Naaru (Draenei)
        58984,   -- Shadowmeld (Night Elf)
        65116,   -- Stoneform variants / Dark Iron
        68992,   -- Darkflight (Worgen)
        7744,    -- Will of the Forsaken
        20549,   -- War Stomp (Tauren)
        26297,   -- Berserking (Troll)
        255654,  -- Bull Rush (Highmountain)
        291944,  -- Regeneratin' (Mag'har)
    },
    -- group tools on the defensive lists, by kind: "raid" covers the group, "ally" one
    -- player (MM_Core.lua's EXTERNAL_DEFENSIVES)
    externals = {
        [33206]  = "ally",  -- Pain Suppression
        [62618]  = "raid",  -- Power Word: Barrier
        [47788]  = "ally",  -- Guardian Spirit
        [271466] = "raid",  -- Luminous Barrier
        [15286]  = "raid",  -- Vampiric Embrace
        [1022]   = "ally",  -- Blessing of Protection
        [6940]   = "ally",  -- Blessing of Sacrifice
        [97462]  = "raid",  -- Rallying Cry
        [3411]   = "ally",  -- Intervene
        [98008]  = "raid",  -- Spirit Link Totem
        [207399] = "raid",  -- Ancestral Protection Totem
        [51052]  = "raid",  -- Anti-Magic Zone
        [116849] = "ally",  -- Life Cocoon
        [102342] = "ally",  -- Ironbark
        [740]    = "raid",  -- Tranquility
        [357170] = "ally",  -- Time Dilation
        [363534] = "raid",  -- Rewind
        [374227] = "raid",  -- Zephyr
        [53480]  = "ally",  -- Roar of Sacrifice
    },
    -- fallback item names, for a cache miss on the first lookup (MM_Core.lua's KNOWN_ITEMS)
    items = {
        [5512] = "Healthstone"
    },
    -- raid buffs: never part of an opener (Rotation.lua's RAID_BUFFS)
    raidBuffs = {
        [21562]   = true,   -- Power Word: Fortitude
        [1459]    = true,   -- Arcane Intellect
        [6673]    = true,   -- Battle Shout
        [1126]    = true,   -- Mark of the Wild
        [462854]  = true,   -- Skyfury
        [364342]  = true,   -- Blessing of the Bronze
        [381748]  = true,   -- Blessing of the Bronze (Evoker)
    },
    -- shown, never scored: interrupts, taunts and movement (Rotation.lua's NS.SITUATIONAL;
    -- tools/evaluate_holdout.py keeps the same ids, test_holdout_rules checks)
    situational = {
        -- interrupts (trait data, except Counterspell: validation report)
        [47528] = "interrupt", [57994] = "interrupt", [96231] = "interrupt",
        [106839] = "interrupt", [78675] = "interrupt", [116705] = "interrupt",
        [147362] = "interrupt", [187707] = "interrupt", [351338] = "interrupt",
        [2139] = "interrupt",
        -- taunts (validation report)
        [115546] = "taunt",
        -- movement (trait data)
        [115008] = "movement", [121536] = "movement", [212653] = "movement",
        [6544] = "movement", [198793] = "movement", [102401] = "movement",
        [252216] = "movement", [106898] = "movement", [190784] = "movement",
        [212552] = "movement", [79206] = "movement", [111400] = "movement",
        [73325] = "movement", [370665] = "movement", [374968] = "movement",
        [406732] = "movement", [116841] = "movement", [1044] = "movement",
        [108199] = "movement",
        -- Heroic Leap: 6544 is the button, 52174 the id the logs use (list check, Dec 25)
        [52174] = "movement",
        -- movement (validation reports)
        [109132] = "movement", [2983] = "movement", [36554] = "movement",
        [195457] = "movement", [358733] = "movement", [358267] = "movement",
    },
    -- each tank spec's mitigation the sampler misses: buttons (block 1), cooldowns (block 2's
    -- windows), notPressed (casts the player doesn't press) (Coach.lua's TANK_MITIGATION)
    tankMitigation = {
        ["Monk:Brewmaster"] = { buttons = { 119582, 322507, 1241059, 322101 },
            cooldowns = { 115399, 115203 }, notPressed = { 124503, 124506 } },
        ["Death Knight:Blood"] = { buttons = { 49998, 195182, 194679 },
            cooldowns = { 55233, 48707, 48792, 51052, 49039 } },
        ["Demon Hunter:Vengeance"] = { buttons = { 203720 }, cooldowns = { 204021, 187827, 263648 } },
        ["Druid:Guardian"] = { buttons = { 192081, 22842 }, cooldowns = { 22812, 61336, 155835 } },
        ["Paladin:Protection"] = { buttons = { 53600, 85673 }, cooldowns = { 31850, 86659, 642, 389539, 432459 } },
        ["Warrior:Protection"] = { buttons = { 2565, 190456, 202168 }, cooldowns = { 871, 12975, 23920, 97462, 386208, 1160 } },
    },
    -- entries on the lists above that can't be pressed: procs, passives and buffs
    -- (owner, Dec 25). They stay on their lists, but no screen says they were ready
    -- or that you didn't press them (MM_Core's NS.CanPress). tools/list_check.py
    -- lists them apart: never cast, by design
    cantPress = {
        -- a proc and passives: Cheat Death's proc; Narrow Escape fires from
        -- Disengage, Last Resort on a killing blow
        [45182]  = "proc",      -- Cheating Death (Rogue)
        [109298] = "passive",   -- Narrow Escape (Hunter)
        [209258] = "passive",   -- Last Resort (Demon Hunter)
        -- buffs and a pet's: the button is another id (364342, 20594, Command
        -- Pet). Stoneform's and the pet's are read from game knowledge
        [381748] = "buff",      -- Blessing of the Bronze (Evoker)
        [65116]  = "buff",      -- Stoneform
        [272679] = "pet",       -- Fortitude of the Bear (Hunter)
    },
    -- two ids, one button (task 12d follow-up 3, owner, Dec 26): the id the
    -- logs also give it -> the button's id. The cooldown timeline draws one
    -- row for the button and counts a press of either id on it
    -- (Rotation.lua's TimelinePresses); tools/cdrows.py ships the one row.
    -- Shield Charge's second id is probably its damage or stun part: top
    -- players' logs have 385952 in every log, 385954 in 4 in 10. A tank
    -- tester's pull will show which id the game records for the press
    sameButton = {
        [385954] = 385952,      -- Shield Charge (Protection Warrior)
    },
    -- A STORED PRESS, LET OUT LATER UNDER ANOTHER ID (screenshot fix 3,
    -- Dec 26): the id the logs give the let-out spell -> the spell that
    -- lets it out. Not a press: the press was logged when it went in, so it
    -- is never a timeline row (tools/cdrows.py) and never counted as a
    -- cast; Casting lists it as recorded with the spell that let it out.
    -- Stasis lets out each Dream Breath stored in it as 355941: top
    -- players' 3,520 casts of it all come with Stasis's release (370564)
    -- or within 36 s of a Stasis, and none from any other spec
    storedRelease = {
        [355941] = 370564,      -- Dream Breath, let out by Stasis (Preservation Evoker)
    },
    -- A SECOND ID LOGGED WITH EVERY PRESS OF ANOTHER SPELL (the Deep dive
    -- cleanup, addition B, Dec 26): the id -> the spell whose press logs it.
    -- Not a press and never its own row; Casting lists it as logged with
    -- that spell, as storedRelease. The build's castLinks catch most of
    -- these and this holds the ones they miss. 361195 is Verdant Embrace's
    -- heal: top players' count of it equals their Verdant Embrace (360995)
    -- casts in all 20 Ula'tek logs, 91 of 101 within 0.02 s of it and the
    -- rest within 0.6 s (under the build's 95% same-millisecond bar)
    sameCast = {
        [361195] = 360995,      -- Verdant Embrace's heal (Evoker)
        -- Odyn's Fury's two damage ids (owner, Dec 27, after 804b4f4): in
        -- top players' logs every one of 1,272 presses of 385059 has both
        -- within 0.5 s, so one press was counted three times
        [385060] = 385059,      -- Odyn's Fury (Fury Warrior)
        [385062] = 385059,      -- Odyn's Fury (Fury Warrior)
        -- Exterminate's second strike (owner, Dec 29, set B's drawn sample:
        -- two "Exterminate" rows): in top players' Mythic logs all 20,693
        -- casts of 441426 come after a 441424, 20,672 within 0.6 s (half by
        -- 0.52 s), and 441426 is never cast alone
        [441426] = 441424,      -- Exterminate (Deathbringer Death Knight)
    },
    -- A SECOND PRESS OF ONE USE (owner, Dec 27, after 804b4f4: one button,
    -- one row): the id -> the press it follows, as Stasis's release. The
    -- timeline draws it as that press, a window never judges it, and it
    -- never counts as a use (Rotation.lua's TIMING_RELEASES, the build's
    -- cdrows.py and cdwindows.py). From top players' logs: Alter Time's
    -- return comes a median 3.6 s after it (Fire, Frost); Unity Within 0.8 s
    -- after Celestial Conduit in every Windwalker and Mistweaver log that
    -- has both; Frostwyrm's Fury's 1265384 2 to 5 s after 279302 in all 200
    -- Frost logs
    releases = {
        [370564]  = 370537,     -- Stasis's release (Preservation Evoker)
        [342247]  = 342245,     -- Alter Time's return (Mage)
        [443591]  = 443028,     -- Unity Within, after Celestial Conduit (Monk)
        [1265384] = 279302,     -- Frostwyrm's Fury's second id (Frost Death Knight)
    },
    -- NOT A COOLDOWN TO TIME (owner, Dec 27, after 804b4f4 and 3b19d02):
    -- never a row on the cooldown timeline or Quick Wins' card 2, never a
    -- window, for any spec (Rotation.lua's NS.NotTimed; the build's
    -- cdrows.py and cdwindows.py). The reason: "form", "dot" (a damage over
    -- time), "channel" and "cast" (a spell cast, not a cooldown) go back to
    -- the cast rates; "movement" (short, personal) is the fight deciding;
    -- "raid" is the raid's call ("the raid decides" under Not compared).
    -- Some sit on the class defensive lists (Stay Alive keeps them there).
    -- Raid utility and movement cooldowns are byWindow's, below
    notTimed = {
        [768]     = "form",      -- Cat Form
        [5487]    = "form",      -- Bear Form
        [24858]   = "form",      -- Moonkin Form
        [783]     = "form",      -- Travel Form
        [386208]  = "form",      -- Defensive Stance (Warrior)
        [386164]  = "form",      -- Battle Stance (Warrior)
        [386196]  = "form",      -- Berserker Stance (Warrior)
        [1822]    = "dot",       -- Rake
        [77575]   = "dot",       -- Outbreak
        [445468]  = "dot",       -- Wither
        [234153]  = "channel",   -- Drain Life
        [8004]    = "cast",      -- Healing Surge
        [5394]    = "cast",      -- Healing Stream Totem
        [546]     = "movement",  -- Water Walking
        [48018]   = "movement",  -- Demonic Circle
        [48020]   = "movement",  -- Demonic Circle: Teleport
        [101643]  = "movement",  -- Transcendence
        [119996]  = "movement",  -- Transcendence: Transfer
        [3411]    = "movement",  -- Intervene
        [80353]   = "raid",      -- Time Warp
        [2825]    = "raid",      -- Bloodlust
        [32182]   = "raid",      -- Heroism
        [390386]  = "raid",      -- Fury of the Aspects
        [264667]  = "raid",      -- Primal Rage
        [466904]  = "raid",      -- Harrier's Cry (id from game knowledge, needs checking)
        [20707]   = "raid",      -- Soulstone
    },
    -- NOT A COOLDOWN TO TIME ON ONE SPEC (owner, Dec 27, after 3b19d02): a
    -- spell and spec pair, as notTimed. Innervate is a healer's mana: on a
    -- damage dealer or a tank druid the raid decides when it goes out;
    -- Restoration keeps its row
    notTimedFor = {
        ["Druid:Balance"]  = { [29166] = "raid" },   -- Innervate
        ["Druid:Feral"]    = { [29166] = "raid" },   -- Innervate
        ["Druid:Guardian"] = { [29166] = "raid" },   -- Innervate
    },
    -- RAID UTILITY AND MOVEMENT COOLDOWNS (owner, Dec 27, after 3b19d02):
    -- no row by default; where top players' 9 in 10 window passes on a boss
    -- (task 12's windows, cdwindows.py), the row, its verdict and its plan
    -- line come back. Without one: "movement" is the fight deciding,
    -- "utility" is the raid deciding (Not compared). Some are also on the
    -- situational list (the cast rates' "the fight decides")
    byWindow = {
        [374968]  = "movement",  -- Time Spiral
        [106898]  = "movement",  -- Stampeding Roar
        [77761]   = "movement",  -- Stampeding Roar (Guardian)
        [77764]   = "movement",  -- Stampeding Roar (Feral)
        [192077]  = "movement",  -- Wind Rush Totem
        [111771]  = "movement",  -- Demonic Gateway
        [73325]   = "movement",  -- Leap of Faith
        [370665]  = "movement",  -- Rescue
        [1044]    = "movement",  -- Blessing of Freedom
        [116841]  = "movement",  -- Tiger's Lust
        [79206]   = "movement",  -- Spiritwalker's Grace
        [406732]  = "movement",  -- Spatial Paradox
        [108199]  = "utility",   -- Gorefiend's Grasp
        [119381]  = "utility",   -- Leg Sweep
        [116844]  = "utility",   -- Ring of Peace
        [202138]  = "utility",   -- Sigil of Chains
        [384110]  = "utility",   -- Wrecking Throw
        [6789]    = "utility",   -- Mortal Coil
        [586]     = "utility",   -- Fade
    },
    -- RAID-WIDE COOLDOWNS (owner, Dec 27, after 3b19d02): on a damage
    -- dealer or a tank, the window's box stays but reads "Top players'
    -- raids use it at 1:43", and is never counted (not judged: the raid
    -- calls it). A healer's are judged as any other. With these, every
    -- row the build ships as "raid"
    raidWide = {
        [97462]  = true,   -- Rallying Cry
        [51052]  = true,   -- Anti-Magic Zone
        [196718] = true,   -- Darkness
        [374227] = true,   -- Zephyr
        [15286]  = true,   -- Vampiric Embrace
        [98008]  = true,   -- Spirit Link Totem
        [31821]  = true,   -- Aura Mastery
        [363534] = true,   -- Rewind
    },
    -- A TANK'S DAMAGE COOLDOWNS (owner, Dec 27, after 804b4f4). TOOLS ONLY:
    -- tools/cdrows.py ships these rows as "burst", so a potion or trinket
    -- can be judged against them (tools/itemburst.py). A row the spec's
    -- logs don't have is skipped
    tankBurst = {
        ["Death Knight:Blood"] = { 49028, 46585, 439843, 383269 },   -- Dancing Rune Weapon, Raise Dead, Reaper's Mark, Abomination Limb
        ["Demon Hunter:Vengeance"] = { 187827, 390163, 370965 },     -- Metamorphosis, Sigil of Spite, The Hunt
        ["Druid:Guardian"] = { 102558, 50334, 1269658, 391528 },    -- Incarnation, Berserk, Wild Guardian, Convoke the Spirits
        ["Monk:Brewmaster"] = { 132578, 325153, 322109, 1263438, 387184 },  -- Invoke Niuzao, Exploding Keg, Touch of Death, Empty the Cellar, Weapons of Order
        ["Paladin:Protection"] = { 31884, 375576, 432472 },         -- Avenging Wrath, Divine Toll, Sacred Weapon
        ["Warrior:Protection"] = { 107574, 385952, 376079, 384318, 228920 },  -- Avatar, Shield Charge, Champion's Spear, Thunderous Roar, Ravager
    },
    -- A TRINKET'S SECOND ID, FIRING BY ITSELF (owner, Dec 26, after
    -- 5b0e1b9): in game 1291894 is Soulcoiler Ritual Vessel, a second id of
    -- the trinket whose proc the client already sets aside as "fires by
    -- itself". Not a press: never its own row or a timeline press, and left
    -- out of "Not compared" as the proc is. Of the 40 specs' data only the
    -- six healers' carry the trinket (Restoration Druid and Shaman,
    -- Preservation, Mistweaver, Holy Paladin and Priest), always as 1291894.
    -- UNDONE (owner, Dec 27): its tooltip says "Use:", and GetItemSpell gives
    -- 1291894 as its on-use spell, so it is a press, the trinket's own:
    -- judged as any worn trinket (its row, verdict and pairing). Empty: the
    -- list stays for an id that really does fire by itself
    firesByItself = {
    },
    -- CONSUMABLES ANYONE CAN USE (screenshot fix 13, Dec 26): a potion is
    -- never "not available to you". tools/ratecheck.py ships useFair per
    -- raid profile where 8 in 10 top players use it and holding each one out
    -- tells 2 in 10 or fewer wrongly; there Casting says "Top players use
    -- {name}. You didn't." (Rotation.lua marks the otherTree entry).
    -- Elsewhere they stay where they were. 1236648's name is read from the
    -- screenshot and its neighbour id: only classes with a healing spec use
    -- it; needs checking in game
    consumables = {
        [1236616] = "potion",   -- Light's Potential
        [1236648] = "potion",   -- Lightfused Mana Potion
        -- owner, Dec 27, after 804b4f4: top players press it more than
        -- Light's Potential (17,233 presses in the November cache)
        [1236994] = "potion",   -- Potion of Recklessness
    },
    -- taunts and movement the SITUATIONAL list doesn't have. TOOLS ONLY: the
    -- spec research reads it (tools/spec_research.py, was EXTRA_UTILITY); the addon
    -- doesn't, so it changes nothing in game. Game knowledge, needs checking
    utility = {
        [6795] = "taunt", [355] = "taunt", [62124] = "taunt", [56222] = "taunt", [185245] = "taunt",
        [49576] = "movement", [48265] = "movement",
    },
}
