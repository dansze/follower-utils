-- follower-utils: "Follower Stats" dialogue topic (PLAYER context)
--
-- Adds a "Follower Stats" topic to every NPC conversation. When used on an
-- active companion, the NPC recites their auto-calculated stats (what the CS
-- "Autocalculate" checkbox would produce at their current level) and marks any
-- difference from their actual base stats.
--
-- The topics + gating live in a small ESP (see tools/make_esp.py):
--   * each mod topic's INFO is conditioned on global FUFollowerTarget Ge 1,
--     toggled by global.lua from Follower Detection Util state when the
--     player activates an NPC -> report/feature fires (this script)
--   * "Follower Stats" also has an unconditional fallback INFO -> short
--     refusal line, no Lua, for non-followers.

local core = require('openmw.core')
local types = require('openmw.types')
local ui = require('openmw.ui')
local I = require('openmw.interfaces')
local selfObj = require('openmw.self')
local autocalc = require('scripts.follower-utils.autocalc')
local playerEvents = require('scripts.follower-utils.player-events')
local teach = require('scripts.follower-utils.teach')
local levelup = require('scripts.follower-utils.levelup')
local downtime = require('scripts.follower-utils.downtime')
local SETTINGS = require('scripts.follower-utils.shared.settings')

-- Settings UI: page + group in the engine's settings menu. Registration must
-- happen in PLAYER context (the openmw.interfaces.Settings binding is not
-- available in GLOBAL). Values land in the permanent global storage section
-- named after the group key and are read live via SETTINGS.get (downtime
-- here, shopping repair in global.lua).
I.Settings.registerPage {
    key = 'FollowerUtils',
    l10n = 'FollowerUtils',
    name = 'Follower Utils',
    description = 'Companion quality-of-life: teach, train, and downtime repair/brewing.',
}

I.Settings.registerGroup {
    key = SETTINGS.group,
    l10n = 'FollowerUtils',
    page = 'FollowerUtils',
    name = 'Follower Utils',
    description = 'Downtime and shopping repair settings',
    permanentStorage = true,
    settings = SETTINGS.entries,
}

local TOPIC_ID = 'Follower Stats'
local REPORT_INFO_ID = 'FollowerStatsInfo'
local INSPECT_INFO_ID = 'FollowerUtilsInspect'
local TEACH_INFO_ID = 'FollowerUtilsTeach'
local TRAIN_INFO_ID = 'FollowerUtilsTrain'

-- DIAL record ids are the topic texts (see make_esp.py).
local TOPIC_IDS = {
    TOPIC_ID,
    'Tell me about yourself',
    'Teach me a spell',
    'Fund my training',
}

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

-- Register every mod topic in the engine's known-topics set. Current master
-- only lists topics the player "knows" (talked about once or added via
-- addTopic), so without this the feature topics could never appear.
local function ensureTopic()
    for _, id in ipairs(TOPIC_IDS) do
        pcall(function() types.Player.addTopic(selfObj, id) end)
    end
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
        autocalc = rec.isAutocalc and 'yes' or 'no',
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
        addLine(t('stat_name_' .. skill.id:lower()), actualSkill(actor, skill.id), calc.skills[skill.id:lower()])
    end

    table.insert(lines, t('report_summary', { matching = matching, total = total }))

    return table.concat(lines, '\n')
end

--- Coerce a record id (string or RefId userdata) to lowercase text.
local function rid(x)
    return x and tostring(x):lower() or nil
end

-- Power-type spell index for birthsign derivation: { [spellId] = name }.
-- NpcRecord has no birthsign field, so the sign is derived by matching the
-- NPC's spellbook against all Power spells. Vanilla has exactly 12 powers
-- (the 12 signs); if a mod adds non-sign powers, every match is listed.
local powerIndex
local function getPowerIndex()
    if not powerIndex then
        powerIndex = {}
        for _, spell in ipairs(core.magic.spells.records) do
            if spell.type == core.magic.SPELL_TYPE.Power then
                powerIndex[rid(spell.id)] = spell.name
            end
        end
    end
    return powerIndex
end

local function deriveBirthsign(actor)
    local powers = getPowerIndex()
    local names = {}
    for _, spell in ipairs(types.Actor.spells(actor)) do
        local name = powers[rid(spell.id)]
        if name then names[#names + 1] = name end
    end
    return #names > 0 and table.concat(names, ', ') or nil
end

local function factionLine(actor)
    local parts = {}
    for _, factionId in ipairs(types.NPC.getFactions(actor)) do
        local rank = types.NPC.getFactionRank(actor, factionId)
        local facRec = core.factions.record(factionId)
        local name = facRec and facRec.name or factionId
        if rank > 0 then
            local rankName = facRec and facRec.ranks[rank] and facRec.ranks[rank].name
            parts[#parts + 1] = rankName and (name .. ' (' .. rankName .. ')') or name
        else
            parts[#parts + 1] = name
        end
    end
    return #parts > 0 and table.concat(parts, ', ') or nil
end

-- Plain current-values report: level, class, birthsign, factions, attributes,
-- skills (the "tell me about yourself" topic).
local function buildInspect(actor)
    local rec = types.NPC.record(actor)
    if not rec then return nil end
    local data = buildData(actor)
    local classRec = types.NPC.classes.record(rec.class)

    local lines = { t('inspect_header', {
        name = rec.name or rec.id,
        level = data and data.level or '?',
        class = classRec and classRec.name or rec.class,
    }) }
    local sign = deriveBirthsign(actor)
    table.insert(lines, sign and t('inspect_birthsign', { sign = sign }) or t('inspect_no_birthsign'))
    local faction = factionLine(actor)
    table.insert(lines, faction and t('inspect_faction', { faction = faction }) or t('inspect_no_faction'))

    table.insert(lines, t('report_attributes'))
    for _, id in ipairs(ATTR_IDS) do
        local v = actualAttr(actor, id)
        if v then table.insert(lines, t('stat_line', { name = t('stat_name_' .. id), value = v })) end
    end
    table.insert(lines, t('report_skills'))
    for _, skill in ipairs(SKILLS) do
        local v = actualSkill(actor, skill.id)
        if v then table.insert(lines, t('stat_line', { name = t('stat_name_' .. skill.id:lower()), value = v })) end
    end
    return table.concat(lines, '\n')
end

-- Downtime behaviors run when out-of-play time passes (wait/rest/travel).
playerEvents.on('timePassed', function(hours)
    downtime.onTimePassed(hours)
end)

-- Merge the player-events handler (timePassed) into our engine table.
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
            -- DEBUG (remove once topic->window flow is verified):
            print('[FollowerUtils] DialogueResponse type=' .. tostring(e.type)
                .. ' info=' .. tostring(e.infoId) .. ' record=' .. tostring(e.recordId))
            if e.type ~= 'topic' then return end
            -- Build difference: which of infoId/recordId holds the DIAL id vs
            -- the INFO id varies between OpenMW versions, and RefIds serialize
            -- lowercase; match either field case-insensitively.
            local a = tostring(e.infoId):lower()
            local b = tostring(e.recordId):lower()
            local function has(id) return a == id:lower() or b == id:lower() end
            local report
            if has(REPORT_INFO_ID) then
                report = buildReport(e.actor)
            elseif has(INSPECT_INFO_ID) then
                report = buildInspect(e.actor)
            elseif has(TEACH_INFO_ID) then
                teach.open(e.actor)
                return
            elseif has(TRAIN_INFO_ID) then
                levelup.open(e.actor)
                return
            end
            if report then
                ui.showMessage(report, { showInDialogue = true })
            end
        end,
        -- Player-visible messages from global.lua (see notifyPlayer there):
        -- either preformatted text or an l10n key + args.
        FollowerUtilsMessage = function(e)
            if e.key then
                ui.showMessage(t(e.key, e.args), e.opts)
            else
                ui.showMessage(e.text, e.opts)
            end
        end,

    },
}
