-- levelup.lua — Level Up (PLAYER context)
--
-- "Fund my training" topic on a companion that is lower level than the player.
-- Cost = 10x the average base training cost of the class's major+minor skills,
-- run through the normal barter formula (DESIGN.md). On confirm, gold is taken
-- from the player and global.lua forwards fuLevelUp to the companion's local
-- script, which recomputes stats on self (autocalc ratio method).

local core = require('openmw.core')
local types = require('openmw.types')
local ui = require('openmw.ui')
local util = require('openmw.util')
local async = require('openmw.async')
local selfObj = require('openmw.self')

local barter = require('scripts.follower-utils.barter')

local t = core.l10n('FollowerUtils', 'en')

local M = {}

local C_GOLD = util.color.rgb(0.76, 0.7, 0.5)
local C_WHITE = util.color.rgb(0.96, 0.96, 0.9)

-- Personality AI setting is not exposed to Lua; vanilla default for NPCs/PC.
local PERSONALITY_DEFAULT = 40

local function rid(x)
    return x and tostring(x):lower() or nil
end

-- Tolerant stat accessor lookup (keys may be ESM-case or lowercase depending on build).
local function statFn(tbl, id)
    local v = tbl[id] or tbl[id:lower()]
    if not v and id == id:lower() then
        v = tbl[id:sub(1, 1):upper() .. id:sub(2)]
    end
    return v
end

local function skillBase(actor, id)
    local fn = statFn(types.NPC.stats.skills, rid(id))
    return fn and fn(actor).base or 0
end

local function attrValue(actor, id)
    local fn = statFn(types.Actor.stats.attributes, id)
    return fn and fn(actor).current or 0
end

local function fatigueTerm(actor)
    local f = types.Actor.stats.dynamic.fatigue(actor)
    return barter.fatigueTerm(core.getGMST('fFatigueBase'), core.getGMST('fFatigueMult'), f.current, f.max)
end

--- Base training cost of one skill: skill base value * iTrainingMod (wiki:
-- Trainers; uses the base value, not modified — the "new implementation" note).
local function trainCost(npc, skillId)
    return skillBase(npc, skillId) * core.getGMST('iTrainingMod')
end

--- Total level-up price per DESIGN.md.
function M.price(npc)
    local rec = types.NPC.record(npc)
    local classRec = types.NPC.classes.record(rec.class)
    local total, n = 0, 0
    for _, sid in ipairs(classRec.majorSkills or {}) do
        if rid(sid) then
            total = total + trainCost(npc, sid)
            n = n + 1
        end
    end
    for _, sid in ipairs(classRec.minorSkills or {}) do
        if rid(sid) then
            total = total + trainCost(npc, sid)
            n = n + 1
        end
    end
    local baseCost = (n > 0) and (10 * total / n) or 0
    local pcSide = {
        disposition = types.NPC.getDisposition(npc, selfObj),
        mercantile = skillBase(selfObj, 'mercantile'),
        luck = attrValue(selfObj, 'luck'),
        personality = PERSONALITY_DEFAULT,
        fatigueTerm = fatigueTerm(selfObj),
    }
    local npcSide = {
        mercantile = skillBase(npc, 'mercantile'),
        luck = attrValue(npc, 'luck'),
        personality = PERSONALITY_DEFAULT,
        fatigueTerm = fatigueTerm(npc),
    }
    return barter.offer(pcSide, npcSide, baseCost, true)
end

-- ---------------------------------------------------------------------------
-- Confirm window (same plain ui.create pattern as teach.lua).
-- ---------------------------------------------------------------------------

local element
local npcId
local npcName
local price

local function v2(x, y)
    return util.vector2(x or 0, y or 0)
end

local function close()
    if element then
        element:destroy()
    end
    element = nil
end

local function fund()
    close()
    local gold = types.Actor.getBarterGold(selfObj)
    if gold < price then
        ui.showMessage(t('train_no_gold', { cost = price }))
        return
    end
    types.Actor.setBarterGold(selfObj, gold - price)
    core.sendGlobalEvent('FollowerUtilsLevelUp', { npcId = npcId })
    ui.showMessage(t('trained', { npc = npcName, cost = price }))
end

local function build()
    local W, H = 420, 180
    local children = {
        {
            type = ui.TYPE.Text,
            props = { position = v2(16, 16), size = v2(W - 32, 40), autoSize = false, text = t('train_confirm', { npc = npcName }), textSize = 18, textColor = C_GOLD, textShadow = true },
        },
        {
            type = ui.TYPE.Text,
            props = { position = v2(16, 56), size = v2(W - 32, 30), autoSize = false, text = t('train_cost', { cost = price }), textSize = 16, textColor = C_WHITE, textShadow = true },
        },
        {
            type = ui.TYPE.Text,
            props = { position = v2(W / 2 - 90, H - 48), size = v2(90, 28), autoSize = false, text = t('fund'), textSize = 16, textColor = C_GOLD, textShadow = true },
            events = { mouseClick = async:callback(function() fund() end) },
        },
        {
            type = ui.TYPE.Text,
            props = { position = v2(W / 2 + 0, H - 48), size = v2(90, 28), autoSize = false, text = t('cancel'), textSize = 16, textColor = C_GOLD, textShadow = true },
            events = { mouseClick = async:callback(function() close() end) },
        },
    }
    element = ui.create {
        layer = 'Windows',
        type = ui.TYPE.Container,
        props = { relativePosition = v2(0.5, 0.5), anchor = v2(0.5, 0.5), size = v2(W, H) },
        content = ui.content(children),
    }
end

--- Open the confirm dialog (from the topic's DialogueResponse).
function M.open(actor)
    close()
    local npcLevel = types.Actor.stats.level(actor).current
    local pcLevel = types.Actor.stats.level(selfObj).current
    if npcLevel >= pcLevel then
        ui.showMessage(t('train_too_high', { npc = actor.recordId }), { showInDialogue = true })
        return
    end
    local rec = types.NPC.record(actor)
    npcId = rid(actor.recordId)
    npcName = rec and rec.name or actor.recordId
    price = M.price(actor)
    build()
end

function M.close()
    close()
end

return M
