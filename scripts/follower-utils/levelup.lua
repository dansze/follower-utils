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
local selfObj = require('openmw.self')

local barter = require('scripts.follower-utils.barter')
local window = require('scripts.follower-utils.shared.window')

local t = core.l10n('FollowerUtils', 'en')

local M = {}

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
    return barter.fatigueTerm(core.getGMST('fFatigueBase'), core.getGMST('fFatigueMult'), f.current, barter.dynMax(f))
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
-- Confirm window: an OpenMW-UIToolkit window (themed title bar/background,
-- real buttons). Opens over the active conversation.
-- ---------------------------------------------------------------------------

local WND_ID = 'FollowerUtilsTrain'
local W, H = 420, 180

local npcId
local npcName
local price

local Handler = (window.WindowHandler and window.Class(window.WindowHandler)) or {}

local function fund()
    window.close(WND_ID)
    local gold = types.Actor.getBarterGold(selfObj)
    if gold < price then
        ui.showMessage(t('train_no_gold', { cost = price }))
        return
    end
    types.Actor.setBarterGold(selfObj, gold - price)
    core.sendGlobalEvent('FollowerUtilsLevelUp', { npcId = npcId })
    ui.showMessage(t('trained', { npc = npcName, cost = price }))
end

function Handler:onOpened(wnd, data)
    local TK = require('openmw.interfaces').UIToolkit
    local C = TK.Components
    local Colors = TK.getTheme().Colors
    local inner = wnd:getInnerSize()

    local function label(str, y, h, size, color)
        return ui.create {
            type = ui.TYPE.Text,
            props = {
                position = window.v2(16, y),
                size = window.v2(inner.x - 32, h),
                autoSize = false,
                text = str,
                textSize = size,
                textColor = color,
                textShadow = true,
            },
        }
    end

    local bFund = C.textButton {
        text = t('fund'), width = 90,
        onClick = function() fund() end,
    }
    local bCancel = C.textButton {
        text = t('cancel'), width = 90,
        onClick = function() window.close(WND_ID) end,
    }
    bFund:updateProps { position = window.v2(inner.x / 2 - 95, inner.y - 44) }
    bCancel:updateProps { position = window.v2(inner.x / 2 + 5, inner.y - 44) }

    wnd:setContent(ui.content {
        label(t('train_confirm', { npc = data.npc }), 12, 30, 17, Colors.HEADER),
        label(t('train_cost', { cost = data.price }), 46, 26, 15, Colors.DEFAULT),
        bFund.element,
        bCancel.element,
    })
end

--- Open the confirm dialog (from the topic's DialogueResponse).
function M.open(actor)
    local npcLevel = types.Actor.stats.level(actor).current
    local pcLevel = types.Actor.stats.level(selfObj).current
    -- DEBUG (remove once topic->window flow is verified):
    print('[FollowerUtils] train.open npc=' .. tostring(actor.recordId)
        .. ' npcLvl=' .. tostring(npcLevel) .. ' pcLvl=' .. tostring(pcLevel)
        .. ' toolkit=' .. tostring(window.available()))
    if npcLevel >= pcLevel then
        ui.showMessage(t('train_too_high', { npc = actor.recordId }), { showInDialogue = true })
        return
    end
    if not window.available() then
        ui.showMessage(t('no_toolkit'))
        return
    end
    local rec = types.NPC.record(actor)
    npcId = rid(actor.recordId)
    npcName = rec and rec.name or actor.recordId
    price = M.price(actor)
    window.register(WND_ID, t('train_window'), W, H, Handler)
    window.open(WND_ID, { npc = npcName, price = price })
end

function M.close()
    window.close(WND_ID)
end

return M
