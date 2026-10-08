-- npc-local.lua — Follower Utils (NPC local context)
--
-- Attached to every NPC (including the player character). Runs in a per-object
-- sandbox. Applies work orders on SELF only — item condition/uses, gold, spell
-- grants, level-up stats — because local-context modification is the safest
-- path. Also watches for the player activating this NPC (service triggers).
--
-- Work orders arrive as script events (object:sendEvent) in `eventHandlers`;
-- engine events (onActivated) live in `engineHandlers`.

local core = require('openmw.core')
local types = require('openmw.types')
local selfObj = require('openmw.self')
local autocalc = require('scripts.follower-utils.autocalc')
local repairApply = require('scripts.follower-utils.repair-apply')

-- Tolerant stat accessor lookup (keys may be ESM-case or lowercase depending on build).
local function statFn(tbl, id)
    local v = tbl[id] or tbl[id:lower()]
    if not v and id == id:lower() then
        v = tbl[id:sub(1, 1):upper() .. id:sub(2)]
    end
    return v
end

-- Engine handlers (scriptscontainer: engine events come from `engineHandlers`,
-- script-to-script events from `eventHandlers`).
local engineHandlers = {
    -- Shopping repair trigger: this NPC is activated and offers Repair. In
    -- practice only the player activates merchants, so no activator check.
    onActivated = function(activator)
        local rec = types.NPC.record(selfObj)
        local services = rec and rec.servicesOffered
        if services and services.Repair then
            core.sendGlobalEvent('FollowerUtilsMerchantRepair', {
                merchantId = tostring(selfObj.recordId):lower(),
            })
        end
    end,
}

local handlers = {

    -- Work orders:
    fuLearnSpell = function(e)
        types.Actor.spells(selfObj):add(e.spellId)
    end,

    -- Level Up: recompute stats on self via the autocalc ratio method (DESIGN.md).
    -- Ratio per stat = currentBase / autocalc(currentLevel); new base =
    -- roundAway(autocalc(newLevel) * ratio). Ratios are recomputed every time
    -- (non-persistent), so the result is self-healing.
    fuLevelUp = function()
        local rec = types.NPC.record(selfObj)
        if not rec then return end
        local raceRec = types.NPC.races.record(rec.race)
        local classRec = types.NPC.classes.record(rec.class)
        if not (raceRec and classRec) then return end

        -- Skill records: id -> {attribute, specialization} (same id convention
        -- throughout — serializeText, no case folding).
        local skillById = {}
        for _, s in pairs(core.stats.Skill.records) do
            skillById[tostring(s.id)] = s
        end
        local raceAttrs = {}
        for id, vals in pairs(raceRec.attributes) do
            raceAttrs[tostring(id)] = { male = vals.male or 0, female = vals.female or 0 }
        end
        local raceSkills = {}
        for id, bonus in pairs(raceRec.skills) do
            raceSkills[tostring(id)] = bonus
        end
        local function flat(arr)
            local out = {}
            for _, v in ipairs(arr or {}) do
                if tostring(v) ~= '' then out[#out + 1] = tostring(v) end
            end
            return out
        end
        local skills = {}
        for id, s in pairs(skillById) do
            skills[#skills + 1] = { id = id, attribute = tostring(s.attribute), specialization = s.specialization }
        end

        local level = types.Actor.stats.level(selfObj).current
        local data = {
            level = level,
            male = rec.isMale and true or false,
            race = { attributes = raceAttrs, skills = raceSkills },
            class = {
                attributes = flat(classRec.attributes),
                majorSkills = flat(classRec.majorSkills),
                minorSkills = flat(classRec.minorSkills),
                specialization = classRec.specialization,
            },
            skills = skills,
            magickaMult = core.getGMST('fNPCbaseMagickaMult') or autocalc.NPC_MAGICKA_MULT,
        }

        local oldBase = autocalc.compute(data)
        data.level = level + 1
        local newBase = autocalc.compute(data)

        for attrId in pairs(oldBase.attributes) do
            local fn = statFn(types.Actor.stats.attributes, attrId)
            if fn then
                local stat = fn(selfObj)
                stat.base = autocalc.ratioStat(stat.base, oldBase.attributes[attrId], newBase.attributes[attrId])
            end
        end

        for skillId in pairs(oldBase.skills) do
            local fn = statFn(types.NPC.stats.skills, skillId)
            if fn then
                local stat = fn(selfObj)
                stat.base = autocalc.ratioStat(stat.base, oldBase.skills[skillId], newBase.skills[skillId])
            end
        end

        -- Derived stats: set explicitly after the attribute changes (the engine
        -- already recalculated magicka/fatigue from attributes; the ratio values
        -- win per DESIGN). Current is kept proportional to the old base.
        for _, name in ipairs({ 'health', 'magicka', 'fatigue' }) do
            local dyn = types.Actor.stats.dynamic[name](selfObj)
            local curRatio = dyn.base > 0 and (dyn.current / dyn.base) or 1
            local newMax = autocalc.ratioStat(dyn.base, oldBase.derived[name], newBase.derived[name])
            dyn.base = newMax
            dyn.current = newMax * curRatio
        end

        types.Actor.stats.level(selfObj).current = level + 1
    end,

    -- Downtime repair: ops planned by the PLAYER script for items this NPC
    -- wears; applied on self (item condition + tool durability).
    fuRepairItems = function(e)
        repairApply.apply(e.ops)
    end,

    -- Downtime alchemy / shopping repair: pay from own barter gold.
    fuPay = function(e)
        local gold = types.Actor.getBarterGold(selfObj)
        types.Actor.setBarterGold(selfObj, math.max(0, gold - (e.amount or 0)))
    end,

    -- Shopping repair: merchant fully repairs listed items; pay from own barter gold.
    fuRepairFull = function(e)
        repairApply.applyFull(e.items)
        if e.pay and e.pay > 0 then
            local gold = types.Actor.getBarterGold(selfObj)
            types.Actor.setBarterGold(selfObj, math.max(0, gold - e.pay))
        end
    end,
}

return { engineHandlers = engineHandlers, eventHandlers = handlers }
