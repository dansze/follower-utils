-- follower-utils: "Follower Stats" dialogue topic (PLAYER context)
--
-- Adds a "Follower Stats" topic to every NPC conversation. When used on an
-- active companion, the NPC recites their auto-calculated stats (what the CS
-- "Autocalculate" checkbox would produce at their current level) and marks any
-- difference from their actual base stats.
--
-- The topic + gating live in a small ESP (see tools/make_esp.py):
--   * INFO with condition `Local companion >= 1` -> report fires (this script)
--   * unconditional fallback INFO -> NPC gives a short refusal line, no Lua
-- so non-companions need no handling here.

local core = require('openmw.core')
local types = require('openmw.types')
local ui = require('openmw.ui')
local selfObj = require('openmw.self')
local autocalc = require('scripts.follower-utils.autocalc')
local playerEvents = require('scripts.follower-utils.player-events')

local TOPIC_ID = 'Follower Stats'
local REPORT_INFO_ID = 'FollowerStatsInfo'

-- Vanilla's 27 skills: governing attribute + specialization (Morrowind.esm SKIL records).
-- Vanilla is fixed; mod-added skills simply won't be reported.
local SKILLS = {
    { id = 'Block',       attribute = 'agility',      spec = 'combat' },
    { id = 'Armorer',     attribute = 'strength',     spec = 'combat' },
    { id = 'MediumArmor', attribute = 'endurance',    spec = 'combat' },
    { id = 'HeavyArmor',  attribute = 'endurance',    spec = 'combat' },
    { id = 'BluntWeapon', attribute = 'strength',     spec = 'combat' },
    { id = 'LongBlade',   attribute = 'strength',     spec = 'combat' },
    { id = 'Axe',         attribute = 'strength',     spec = 'combat' },
    { id = 'Spear',       attribute = 'endurance',    spec = 'combat' },
    { id = 'Athletics',   attribute = 'speed',        spec = 'combat' },
    { id = 'Enchant',     attribute = 'intelligence', spec = 'magic' },
    { id = 'Destruction', attribute = 'willpower',    spec = 'magic' },
    { id = 'Alteration',  attribute = 'willpower',    spec = 'magic' },
    { id = 'Illusion',    attribute = 'personality',  spec = 'magic' },
    { id = 'Conjuration', attribute = 'intelligence', spec = 'magic' },
    { id = 'Mysticism',   attribute = 'willpower',    spec = 'magic' },
    { id = 'Restoration', attribute = 'willpower',    spec = 'magic' },
    { id = 'Alchemy',     attribute = 'intelligence', spec = 'magic' },
    { id = 'Unarmored',   attribute = 'speed',        spec = 'magic' },
    { id = 'Security',    attribute = 'intelligence', spec = 'stealth' },
    { id = 'Sneak',       attribute = 'agility',      spec = 'stealth' },
    { id = 'Acrobatics',  attribute = 'strength',     spec = 'stealth' },
    { id = 'LightArmor',  attribute = 'agility',      spec = 'stealth' },
    { id = 'ShortBlade',  attribute = 'speed',        spec = 'stealth' },
    { id = 'Marksman',    attribute = 'agility',      spec = 'stealth' },
    { id = 'Mercantile',  attribute = 'personality',  spec = 'stealth' },
    { id = 'Speechcraft', attribute = 'personality',  spec = 'stealth' },
    { id = 'HandToHand',  attribute = 'speed',        spec = 'stealth' },
}

local ATTR_IDS = { 'strength', 'intelligence', 'willpower', 'agility', 'speed', 'endurance', 'personality', 'luck' }

local t = core.l10n('FollowerUtils', 'en')

local function ensureTopic()
    pcall(function() types.Player.addTopic(selfObj, TOPIC_ID) end)
end

-- Tolerant lookup in a stat accessor table (keys may be ESM-case or lowercase depending on build).
local function statFn(tbl, id)
    local v = tbl[id] or tbl[id:lower()]
    if not v and id == id:lower() then
        v = tbl[id:sub(1, 1):upper() .. id:sub(2)]
    end
    return v
end

-- Actual BASE stats (what the character sheet maxes are derived from; auto-calc produces bases).
local function actualAttr(actor, id)
    local fn = statFn(types.Actor.stats.attributes, id)
    return fn and math.floor(fn(actor).base + 0.5) or nil
end

local function actualSkill(actor, id)
    local fn = statFn(types.NPC.stats.skills, id)
    return fn and math.floor(fn(actor).base + 0.5) or nil
end

local function actualDynamic(actor, key)
    local s = types.Actor.stats.dynamic[key](actor)
    return math.floor(s.base + 0.5)
end

-- Build the auto-calc input data from race/class records.
local function buildData(actor)
    local rec = types.NPC.record(actor)
    if not rec then return nil end
    local raceRec = types.NPC.races.record(rec.race)
    local classRec = types.NPC.classes.record(rec.class)
    if not raceRec or not classRec then return nil end

    local raceAttrs = {}
    for _, id in ipairs(ATTR_IDS) do
        local v = statFn(raceRec.attributes, id)
        if v then raceAttrs[id] = { male = v.male, female = v.female } end
    end

    local raceSkills = {}
    for skillId, bonus in pairs(raceRec.skills or {}) do
        raceSkills[skillId:lower()] = bonus
    end

    local function lowerList(list)
        local out = {}
        for i, id in ipairs(list or {}) do
            if id ~= '' then out[i] = id:lower() end
        end
        return out
    end

    return {
        level = types.Actor.stats.level(actor).current,
        male = rec.isMale and true or false,
        -- engine derives NPC magicka as fNPCbaseMagickaMult x INT (creaturestats.cpp);
        -- nil if the GMST is missing -> autocalc falls back to vanilla 2.0
        magickaMult = core.getGMST('fNPCbaseMagickaMult'),
        race = { attributes = raceAttrs, skills = raceSkills },
        class = {
            attributes = lowerList(classRec.attributes),
            majorSkills = lowerList(classRec.majorSkills),
            minorSkills = lowerList(classRec.minorSkills),
            specialization = classRec.specialization,
        },
        skills = SKILLS,
    }
end

-- Assemble the full report text.
local function buildReport(actor)
    local rec = types.NPC.record(actor)
    local data = buildData(actor)
    if not data then return nil end
    local calc = autocalc.compute(data)

    local raceRec = types.NPC.races.record(rec.race)
    local classRec = types.NPC.classes.record(rec.class)
    local lines = {}
    local total, matching = 0, 0

    local function addLine(name, actual, auto)
        total = total + 1
        if actual == auto then
            matching = matching + 1
            table.insert(lines, t('stat_line', { name = name, value = actual }))
        else
            table.insert(lines, t('stat_diff', { name = name, actual = actual, auto = auto }))
        end
    end

    table.insert(lines, t('report_header', {
        name = rec.name or rec.id,
        level = data.level,
        race = raceRec and raceRec.name or rec.race,
        class = classRec and classRec.name or rec.class,
        autocalc = rec.isAutocalc and 1 or 0,
    }))

    table.insert(lines, t('report_attributes'))
    for _, id in ipairs(ATTR_IDS) do
        local auto = calc.attributes[id]
        if auto then
            addLine(t('stat_name_' .. id), actualAttr(actor, id), auto)
        end
    end

    table.insert(lines, t('report_derived'))
    for _, key in ipairs({ 'health', 'magicka', 'fatigue' }) do
        -- engine stores magicka base unrounded (mult x INT); round both sides for the compare
        addLine(t('stat_name_' .. key), actualDynamic(actor, key), math.floor(calc.derived[key] + 0.5))
    end

    table.insert(lines, t('report_skills'))
    for _, skill in ipairs(SKILLS) do
        addLine(t('stat_name_' .. skill.id:lower()), actualSkill(actor, skill.id), calc.skills[skill.id])
    end

    table.insert(lines, t('report_summary', { matching = matching, total = total }))

    return table.concat(lines, '\n')
end

-- Merge the player-events handler (timePassed; subscribe via
-- playerEvents.on('timePassed', fn)) into our engine table.
local engineHandlers = { onLoad = ensureTopic }
for k, v in pairs(playerEvents.engineHandlers) do
    engineHandlers[k] = v
end

return {
    engineHandlers = engineHandlers,
    eventHandlers = {
        DialogueResponse = function(e)
            -- Re-add lazily: cheap + idempotent, covers a missed onLoad.
            ensureTopic()
            if e.type == 'topic' and e.recordId == TOPIC_ID and e.infoId == REPORT_INFO_ID then
                local report = buildReport(e.actor)
                if report then
                    ui.showMessage(report, { showInDialogue = true })
                end
            end
        end,
    },
}
