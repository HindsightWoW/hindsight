-- fixture_pulls.lua - the pulls of fixture_counted_deaths.lua, as the
-- addon saves them (harness_mattered, harness_coach, harness_follow,
-- harness_summary).
--
--   local Pulls = dofile("fixture_pulls.lua")
--   local pulls = Pulls(F["3492-16"], NS.MM)
--
-- A spell death: cause = spellName = its name, causeID = its id. A melee
-- death (src = the attacker) is saved the way MM_Core's recorder saves a
-- swing: no causeID, spellName = the game's melee label (MM.MELEE_LABEL,
-- translated in game) and cause = "<label> (<attacker>)". The player's
-- own entry is in the group deaths 0.3 s after the death, as the group
-- watch writes it.
return function(boss, MM)
    local label = MM.MELEE_LABEL
    local out = {}
    for i, p in ipairs(boss.pulls) do
        local ds, gd = {}, {}
        for _, d in ipairs(p.deaths) do
            if d.cause == "Melee" and not d.id then
                ds[#ds + 1] = { t = d.t, spellName = label,
                    cause = d.src and (label .. " (" .. d.src .. ")") or label }
            else
                ds[#ds + 1] = { t = d.t, cause = d.cause, spellName = d.cause, causeID = d.id }
            end
            gd[#gd + 1] = { name = "Tester", t = d.t + 0.3 }
        end
        for j, t in ipairs(p.others) do gd[#gd + 1] = { name = "Raider" .. j, t = t } end
        table.sort(gd, function(a, c) return a.t < c.t end)
        out[i] = { duration = p.dur, success = p.kill, deaths = ds, groupDeaths = gd, ts = 1000 + i,
            date = string.format("2026-01-01 %02d:%02d", math.floor(i / 60) % 24, i % 60) }
    end
    return out
end
