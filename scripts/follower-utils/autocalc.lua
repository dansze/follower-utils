-- autocalc.lua — Follower Utils
--
-- Pure-Lua port of the NPC auto-calculated stats algorithm, matching what the
-- Morrowind Construction Set's "Autocalculate" checkbox produces and what
-- OpenMW itself applies at runtime (apps/openmw/mwclass/npc.cpp:
-- autoCalculateAttributes / autoCalculateSkills).
--
-- No game API is touched here, so it can be unit-tested standalone.

local M = {}

-- Fallback for GMST fNPCbaseMagickaMult (Morrowind.esm value = 2.0).
-- Pass data.magickaMult from core.getGMST('fNPCbaseMagickaMult') so modded
-- games match the engine (creaturestats.cpp recalculateMagicka).
M.NPC_MAGICKA_MULT = 2.0

-- Health growth multiplier per specialization (base 3), UESP / OpenMW
M.SPEC_HEALTH_BONUS = { combat = 2, stealth = 1, magic = 0 }

--- round half to even (IEEE 754), same as OpenMW's round_ieee_754
function M.round(x)
    local i = math.floor(x)
    local f = x - i
    if f < 0.5 then return i end
    if f > 0.5 then return i + 1 end
    return (i % 2 == 0) and i or i + 1
end

--- Compute auto-calculated stats for an NPC.
-- @param data table:
--   level        number, current level
--   male         boolean
--   race         { attributes = { [attrId] = {male=n, female=n} },
--                 skills     = { [skillId] = bonus } }
--   class        { attributes   = {id1, id2},
--                  majorSkills  = {ids}, minorSkills = {ids},
--                  specialization = 'combat'|'magic'|'stealth' }
--   skills       array of all skill records: { id=, attribute=, specialization= }
--   magickaMult  number (optional), GMST fNPCbaseMagickaMult; default M.NPC_MAGICKA_MULT
-- Ids may arrive in the build's record case (ESM-case or lowercase); they are
-- normalized to lowercase internally and in the result.
-- @return table { attributes = { [attrIdLower]=int },
--                derived    = { health=int, magicka=int, fatigue=int },
--                skills     = { [skillIdLower]=int } }
function M.compute(data)
    local level = data.level
    local growth = level - 1
    local race, class = data.race, data.class

    local major, minor, favored = {}, {}, {}
    for _, id in ipairs(class.majorSkills) do if id ~= '' then major[id:lower()] = true end end
    for _, id in ipairs(class.minorSkills) do if id ~= '' then minor[id:lower()] = true end end
    for _, id in ipairs(class.attributes) do if id ~= '' then favored[id:lower()] = true end end

    local raceSkills = {}
    for id, bonus in pairs(race.skills or {}) do raceSkills[id:lower()] = bonus end

    -- attributes: race base, +10 per class-favored attribute,
    -- +(level-1) * sum of governing-skill modifiers (major 1.0 / minor 0.5 / misc 0.2)
    local attrs = {}
    for attrId, vals in pairs(race.attributes) do
        local a = attrId:lower()
        local base = data.male and vals.male or vals.female
        if favored[a] then base = base + 10 end
        local modSum = 0
        for _, skill in ipairs(data.skills) do
            if skill.attribute:lower() == a then
                local sid = skill.id:lower()
                modSum = modSum + (major[sid] and 1.0 or minor[sid] and 0.5 or 0.2)
            end
        end
        attrs[a] = math.min(M.round(base + growth * modSum), 100)
    end

    -- derived stats (from final attribute values; unmodified, i.e. no magic effects)
    local mult = 3 + (M.SPEC_HEALTH_BONUS[class.specialization] or 0)
    if favored['endurance'] then mult = mult + 1 end
    local health = math.floor(0.5 * (attrs['strength'] + attrs['endurance'])) + mult * growth
    -- unrounded, like the engine: magicka base is a float (mult x INT)
    local magicka = (data.magickaMult or M.NPC_MAGICKA_MULT) * attrs['intelligence']
    local fatigue = math.max(0, attrs['strength'] + attrs['willpower'] + attrs['agility'] + attrs['endurance'])

    -- skills: 5 + race bonus + major 25 / minor 10 + specialization bonus 5,
    -- +(level-1) * (majority mult 1.0/0.1 + specialization mult 0.5/0)
    local skills = {}
    for _, skill in ipairs(data.skills) do
        local sid = skill.id:lower()
        local base = 5 + (raceSkills[sid] or 0)
        if minor[sid] then base = base + 10 end
        if major[sid] then base = base + 25 end
        local specMult, specBonus = 0, 0
        if skill.specialization == class.specialization then
            specMult, specBonus = 0.5, 5
        end
        local majMult = (major[sid] or minor[sid]) and 1.0 or 0.1
        skills[sid] = math.min(M.round(base + specBonus + growth * (majMult + specMult)), 100)
    end

    return { attributes = attrs, derived = { health = health, magicka = magicka, fatigue = fatigue }, skills = skills }
end

--- Round away from the autocalculated baseline (up if higher, down if lower).
function M.roundAway(x, base)
    if x >= base then return math.ceil(x) else return math.floor(x) end
end

--- Level Up ratio method for one stat: ratio = current / oldBaseline,
-- new value = roundAway(newBaseline * ratio). Self-healing (nothing stored).
function M.ratioStat(current, oldBaseline, newBaseline)
    local ratio = oldBaseline > 0 and (current / oldBaseline) or 1
    return M.roundAway(newBaseline * ratio, newBaseline)
end

return M
