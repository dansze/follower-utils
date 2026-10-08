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
local util = require('openmw.util')
local async = require('openmw.async')
local selfObj = require('openmw.self')

local barter = require('scripts.follower-utils.barter')
local castchance = require('scripts.follower-utils.castchance')

local t = core.l10n('FollowerUtils', 'en')

-- Morrowind palette (gold headers, warm white body, dim notes).
local C_GOLD = util.color.rgb(0.76, 0.7, 0.5)
local C_WHITE = util.color.rgb(0.96, 0.96, 0.9)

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
        core.getGMST('fFatigueBase'), core.getGMST('fFatigueMult'), fatigue.current, fatigue.max)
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
-- Window: one root element on the interactive 'Windows' layer. Rebuilt whole
-- on page change (rare user action; avoids in-place content-swap subtleties).
-- ---------------------------------------------------------------------------

local M = {}

local W, H = 460, 560
local PAD = 12
local TITLE_H = 36
local PAGE_BAR_H = 40
local ROW_H = 28

local element
local spells = {}
local npcId
local npcName
local offset = 0

local function v2(x, y)
    return util.vector2(x or 0, y or 0)
end

local function text(str, x, y, w, h, size, color)
    local props = {
        position = v2(x, y),
        size = v2(w, h),
        autoSize = false,
        text = str or '',
        textSize = size or 16,
        textColor = color or C_WHITE,
        textShadow = true,
    }
    return { type = ui.TYPE.Text, props = props }
end

local function close()
    if element then
        element:destroy()
    end
    element = nil
end

local function teach(spell)
    close()
    core.sendGlobalEvent('FollowerUtilsTeachSpell', { npcId = npcId, spellId = spell.id })
    ui.showMessage(t('taught', { name = spell.name, npc = npcName }))
end

local function build()
    local listH = H - TITLE_H - PAGE_BAR_H - 2 * PAD
    local rowsPerPage = math.max(1, math.floor(listH / ROW_H))
    if offset > #spells - rowsPerPage then
        offset = math.max(0, #spells - rowsPerPage)
    end

    local children = { text(t('teach_title', { npc = npcName }), PAD, 8, W - 2 * PAD, TITLE_H - 8, 18, C_GOLD) }
    for i = offset + 1, math.min(#spells, offset + rowsPerPage) do
        local s = spells[i]
        children[#children + 1] = {
            type = ui.TYPE.Text,
            props = {
                position = v2(PAD, TITLE_H + PAD + (i - 1 - offset) * ROW_H),
                size = v2(W - 2 * PAD, ROW_H),
                autoSize = false,
                text = s.name .. '   (' .. s.chance .. '%)',
                textSize = 16,
                textColor = C_WHITE,
                textShadow = true,
            },
            events = {
                mouseClick = async:callback(function() teach(s) end),
            },
        }
    end

    local pageY = H - PAGE_BAR_H + 8
    children[#children + 1] = {
        type = ui.TYPE.Text,
        props = { position = v2(PAD, pageY), size = v2(60, 24), autoSize = false, text = '<', textSize = 18, textColor = C_GOLD, textShadow = true },
        events = { mouseClick = async:callback(function()
            if offset > 0 then
                offset = math.max(0, offset - rowsPerPage)
                close()
                build()
            end
        end) },
    }
    children[#children + 1] = {
        type = ui.TYPE.Text,
        props = { position = v2(W - PAD - 60, pageY), size = v2(60, 24), autoSize = false, text = '>', textSize = 18, textColor = C_GOLD, textShadow = true },
        events = { mouseClick = async:callback(function()
            if offset + rowsPerPage < #spells then
                offset = math.min(#spells - rowsPerPage, offset + rowsPerPage)
                close()
                build()
            end
        end) },
    }
    children[#children + 1] = {
        type = ui.TYPE.Text,
        props = { position = v2(W / 2 - 50, pageY), size = v2(100, 24), autoSize = false, text = t('close'), textSize = 16, textColor = C_GOLD, textShadow = true },
        events = { mouseClick = async:callback(function() close() end) },
    }

    element = ui.create {
        layer = 'Windows',
        type = ui.TYPE.Container,
        props = {
            relativePosition = v2(0.5, 0.5),
            anchor = v2(0.5, 0.5),
            size = v2(W, H),
        },
        content = ui.content(children),
    }
end

--- Open the teach-spell list for a companion (from the topic's DialogueResponse).
function M.open(actor)
    close()
    npcId = rid(actor.recordId)
    local rec = types.NPC.record(actor)
    npcName = rec and rec.name or actor.recordId
    spells = eligibleSpells(actor)
    offset = 0
    if #spells == 0 then
        ui.showMessage(t('teach_none'), { showInDialogue = true })
        return
    end
    build()
end

function M.close()
    close()
end

return M
