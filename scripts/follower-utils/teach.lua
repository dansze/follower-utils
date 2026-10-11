-- teach.lua — Teach Spells (PLAYER context)
--
-- "Teach me a spell" topic on a companion: lists every SPELL-type spell the
-- player knows that the companion doesn't and has at least a 50% chance to
-- cast (DESIGN.md). Clicking a row sends a work order to global.lua, which
-- forwards it to the companion's local script (npc-local.lua) to add the
-- spell on self. The confirmation message is shown immediately here — the
-- grant itself is deterministic once validated.

local core = require('openmw.core')
local types = require('openmw.types')
local ui = require('openmw.ui')
local selfObj = require('openmw.self')

local barter = require('scripts.follower-utils.barter')
local castchance = require('scripts.follower-utils.castchance')
local window = require('scripts.follower-utils.shared.window')

-- Toolkit list-row provider (may be absent if OpenMW-UIToolkit is missing).
local okTi, TextItem = pcall(require, 'scripts.UIToolkit.components.list_items.text_item')

local t = core.l10n('FollowerUtils', 'en')

-- ESM school index -> skill id (fixed engine enum, not vanilla data).
local SCHOOL_SKILLS = { 'destruction', 'alteration', 'illusion', 'conjuration', 'restoration' }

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

local function skillValue(actor, id)
    local fn = statFn(types.NPC.stats.skills, id)
    return fn and fn(actor).current or 0
end

local function attrValue(actor, id)
    local fn = statFn(types.Actor.stats.attributes, id)
    return fn and fn(actor).current or 0
end

--- Convert a spell record to the shape castchance.lua expects.
local function spellData(spellRec, npc)
    local effects = {}
    for i, e in ipairs(spellRec.effects or {}) do
        local eff = e.effect
        effects[i] = {
            duration = e.duration or 0,
            magnitudeMin = e.magnitudeMin or 0,
            magnitudeMax = e.magnitudeMax or 0,
            area = e.area or 0,
            appliedOnce = eff and eff.isAppliedOnce or false,
            targetRange = e.range == core.magic.RANGE.Target,
            baseCost = eff and eff.baseCost or 0,
            schoolSkill = skillValue(npc, SCHOOL_SKILLS[eff and eff.school or 0] or 'destruction'),
        }
    end
    return {
        effects = effects,
        magickaCost = spellRec.cost or 0,
        alwaysSucceeds = spellRec.alwaysSucceedFlag and true or false,
    }
end

--- All spells the player knows that npc can learn (chance >= 50).
local function eligibleSpells(npc)
    local fatigue = types.Actor.stats.dynamic.fatigue(npc)
    local fterm = barter.fatigueTerm(
        core.getGMST('fFatigueBase'), core.getGMST('fFatigueMult'), fatigue.current, barter.dynMax(fatigue))
    local actor = { willpower = attrValue(npc, 'willpower'), luck = attrValue(npc, 'luck') }
    local known = types.Actor.spells(npc)
    local costMult = core.getGMST('fEffectCostMult')
    local out = {}
    for _, spell in ipairs(types.Actor.spells(selfObj)) do
        if spell.type == core.magic.SPELL_TYPE.Spell and not known[rid(spell.id)] then
            local chance = castchance.chance(spellData(spell, npc), actor, costMult, { fatigueTerm = fterm })
            if chance >= 50 then
                out[#out + 1] = { id = rid(spell.id), name = spell.name or rid(spell.id), chance = math.floor(chance) }
            end
        end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

-- ---------------------------------------------------------------------------
-- Window: an OpenMW-UIToolkit window (themed title bar/background, native
-- scrollable spell list). Opens over the active conversation; picking a
-- spell closes it and sends the work order.
-- ---------------------------------------------------------------------------

local M = {}

local WND_ID = 'FollowerUtilsTeach'
local W, H = 460, 560
local BTN_ROW_H = 44

local npcId
local npcName
local spellsById = {}
local refs = {}

local Handler = (window.WindowHandler and window.Class(window.WindowHandler)) or {}

local function teach(spell)
    window.close(WND_ID)
    core.sendGlobalEvent('FollowerUtilsTeachSpell', { npcId = npcId, spellId = spell.id })
    ui.showMessage(t('taught', { name = spell.name, npc = npcName }))
end

function Handler:onOpened(wnd, data)
    local C = require('openmw.interfaces').UIToolkit.Components
    local inner = wnd:getInnerSize()

    local list = C.itemList {
        size = window.v2(inner.x, inner.y - BTN_ROW_H),
        provider = TextItem:new(),
        onItemClicked = function(item)
            local spell = spellsById[item.id]
            if spell then teach(spell) end
        end,
    }
    list:setItems(data.items)
    refs.list = list

    local bClose = C.textButton {
        text = t('close'), width = 100,
        onClick = function() window.close(WND_ID) end,
    }
    bClose:updateProps { position = window.v2(inner.x - 108, inner.y - BTN_ROW_H + 8) }

    wnd:setContent(ui.content { list.element, bClose.element })
end

function Handler:onClosed()
    refs = {}
end

-- Controller scrolling target (right stick).
function Handler:getFocusedScrollable()
    return refs.list
end

--- Open the teach-spell list for a companion (from the topic's DialogueResponse).
function M.open(actor)
    npcId = rid(actor.recordId)
    local rec = types.NPC.record(actor)
    npcName = rec and rec.name or actor.recordId

    spellsById = {}
    local items = {}
    for _, s in ipairs(eligibleSpells(actor)) do
        spellsById[s.id] = s
        items[#items + 1] = { id = s.id, text = s.name .. ' (' .. s.chance .. '%)' }
    end

    -- DEBUG (remove once topic->window flow is verified):
    print('[FollowerUtils] teach.open npc=' .. tostring(npcName)
        .. ' items=' .. #items .. ' toolkit=' .. tostring(window.available() and TextItem ~= nil))
    if #items == 0 then
        ui.showMessage(t('teach_none'), { showInDialogue = true })
        return
    end
    if not (window.available() and TextItem) then
        ui.showMessage(t('no_toolkit'))
        return
    end
    window.register(WND_ID, t('teach_title', { npc = npcName }), W, H, Handler)
    window.open(WND_ID, { items = items })
end

function M.close()
    window.close(WND_ID)
end

return M
