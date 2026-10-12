-- global.lua — Follower Utils (GLOBAL context)
--
-- Controller. Receives work orders from the PLAYER and NPC-local scripts via
-- core.sendGlobalEvent and executes them. Owns the only global-only APIs
-- (world.createRecord / world.createObject, item moveInto). Stat, gold and
-- item-condition mutations are forwarded to the affected actor's local script
-- (npc-local.lua), which applies them on self — local-context modification is
-- the safest path.
--
-- Player-visible messages: a local event sent to the player object; player.lua
-- renders it (openmw.ui is only available in PLAYER context).

local core = require('openmw.core')
local types = require('openmw.types')
local world = require('openmw.world')
local I = require('openmw.interfaces')

local barter = require('scripts.follower-utils.barter')
local repairApply = require('scripts.follower-utils.repair-apply')
local SETTINGS = require('scripts.follower-utils.shared.settings')
local fduList = require('scripts.follower-utils.shared.followers')

-- ---------------------------------------------------------------------------
-- Dialogue topic gate.
--
-- The ESP's mod topics are conditioned on global FUFollowerTarget Ge 1
-- (see tools/make_esp.py). OpenMW rebuilds each NPC's topic list from those
-- conditions every time a conversation opens or a response is given, so
-- toggling the global here controls topic visibility per conversation.
--
-- Timing: current builds dispatch player activation through the builtin
-- GLOBAL script scripts/omw/activationhandlers.lua, which defers the actual
-- action via world._runStandardActivationAction (LuaManager::addAction).
-- Queued actions are applied only after all onActivate engine handlers of
-- the frame have run (applyDelayedActions), so setting the global here
-- takes effect before the dialogue window builds its topic list.
-- ---------------------------------------------------------------------------

local GATE_GLOBAL = 'FUFollowerTarget'

local function setGate(on)
    local ok, err = pcall(function()
        world.mwscript.getGlobalVariables()[GATE_GLOBAL] = on and 1 or 0
    end)
    if not ok then
        print('FollowerUtils: failed to set ' .. GATE_GLOBAL .. ': ' .. tostring(err))
    end
end

--- Fallback detection primitive: the NPC's own `companion` MWScript local.
local function companionFollowers(obj)
    local ok, script = pcall(function() return world.mwscript.getLocalScript(obj) end)
    if ok and script then
        return (script.variables['companion'] or 0) >= 1
    end
    return false
end

--- True if FDU reports obj as following the player. Falls back to the NPC's
-- own `companion` local when Follower Detection Util is not installed.
local function isDetectedFollower(obj)
    local fdu = I.FollowerDetectionUtil
    if fdu then
        local st = fdu.getFollowerList()[obj.id]
        return (st ~= nil) and st.followsPlayer or false
    end
    return companionFollowers(obj)
end

--- All NPCs in the scene whose `companion` local marks them as followers.
-- Exposed as the 'FollowerUtils' interface so other contexts (PLAYER) can
-- fall back to it when FDU is absent — see shared/followers.lua. Must not
-- call shared/followers itself (that would recurse into this interface).
local function companionFollowersAll()
    local out = {}
    for _, obj in ipairs(world.activeActors) do
        if types.NPC.objectIsInstance(obj) and not types.Actor.isDead(obj)
            and companionFollowers(obj) then
            out[#out + 1] = obj
        end
    end
    return out
end

local engineHandlers = {
    onActivate = function(obj, actor)
        if not types.Player.objectIsInstance(actor) then return end
        local isTalkable = types.NPC.objectIsInstance(obj)
            or (types.Creature and types.Creature.objectIsInstance(obj) or false)
        if not isTalkable then return end
        setGate(isDetectedFollower(obj))
    end,
}

--- Resolve a live actor by RefId (serialized form, lowercase).
local function findActor(refId)
    for _, obj in pairs(world.getObjectsByRecordId(refId)) do
        if types.Actor.objectIsInstance(obj) and not types.Actor.isDead(obj) then
            return obj
        end
    end
    return nil
end

--- Work order to an actor's attached local script (npc-local.lua).
local function sendToActor(actor, event, data)
    actor:sendEvent(event, data)
end

local function getPlayer()
    for _, p in ipairs(world.players) do
        return p
    end
    return nil
end

--- Find-or-create the potion record. createRecordDraft has no id field (the
-- draft would keep a template's id and clobber it), so drafts are blank with
-- all fields set; world.createRecord assigns the id. Dedupe across sessions
-- by exact name — our names are deterministic.
local function getPotionRecord(p)
    for _, rec in ipairs(types.Potion.records) do
        if rec.name == p.name then
            return tostring(rec.id):lower()
        end
    end
    local draft = types.Potion.createRecordDraft({
        name = p.name,
        model = 'm/misc_potion_' .. p.visual:lower() .. '_01.nif',
        icon = 'm/tx_potion_' .. p.visual:lower() .. '_01.tga',
        weight = 0.2,
        value = p.value or 0,
        effects = {
            { id = p.effectId, range = 0, magnitudeMin = p.mag, magnitudeMax = p.mag, duration = p.dur },
        },
    })
    local rec = world.createRecord(draft)
    return tostring(rec.id):lower()
end

--- Player-visible message (rendered by player.lua via the 'FollowerUtilsMessage'
-- local event on the player object). msg = { text=, opts= } or
-- { key=l10nKey, args=table } — the PLAYER script owns l10n rendering.
local function notifyPlayer(msg)
    for _, player in ipairs(world.players) do
        player:sendEvent('FollowerUtilsMessage', msg)
    end
end

-- Tolerant stat accessor lookup (keys may be ESM-case or lowercase depending on build).
local function statFn(tbl, id)
    local v = tbl[id] or tbl[id:lower()]
    if not v and id == id:lower() then
        v = tbl[id:sub(1, 1):upper() .. id:sub(2)]
    end
    return v
end

local function skillVal(actor, id)
    local fn = statFn(types.NPC.stats.skills, id)
    return fn and fn(actor).modified or 0
end

local function attrVal(actor, id)
    local fn = statFn(types.Actor.stats.attributes, id)
    return fn and fn(actor).modified or 0
end

local handlers = {
    -- Teach Spells: PLAYER validated eligibility (spell known to player, not
    -- known to npc, cast chance >= 50); forward the grant to the npc's local
    -- script, which adds it on self.
    FollowerUtilsTeachSpell = function(data)
        local npc = findActor(data.npcId)
        if npc then
            sendToActor(npc, 'fuLearnSpell', { spellId = data.spellId })
        end
    end,

    -- Level Up: PLAYER checked the level gate and took the gold; forward the
    -- stat recomputation to the npc's local script.
    FollowerUtilsLevelUp = function(data)
        local npc = findActor(data.npcId)
        if npc then
            sendToActor(npc, 'fuLevelUp')
        end
    end,

    -- Downtime alchemy: PLAYER planned the orders (tier, mag/dur from the
    -- vanilla formula); here we do the global-only part: record creation,
    -- item spawn, delivery. Affordability is checked against the maker's
    -- barter gold (global may read it); payment goes to the maker's local
    -- script (self mutation).
    FollowerUtilsCraftPotions = function(data)
        local maker = findActor(data.makerId)
        if not maker then return end

        local cost = data.costPerPotion or 0
        if cost <= 0 then return end
        local affordable = math.floor(types.Actor.getBarterGold(maker) / cost)
        if affordable <= 0 then return end

        -- Take orders until the gold runs out (each physical potion costs `cost`).
        local picked, spent = {}, 0
        for _, p in ipairs(data.potions) do
            if spent + p.qty <= affordable then
                picked[#picked + 1] = p
                spent = spent + p.qty
            else
                break
            end
        end
        if #picked == 0 then return end

        local made = 0
        for _, p in ipairs(picked) do
            local recId = getPotionRecord(p)
            if recId then
                local dest = (p.memberId == 'player') and getPlayer() or findActor(p.memberId)
                if dest then
                    local item = world.createObject(recId, p.qty)
                    item:moveInto(types.Actor.inventory(dest))
                    made = made + p.qty
                end
            end
        end

        if made > 0 then
            sendToActor(maker, 'fuPay', { amount = made * cost })
        end
    end,

    -- Shopping repair: the merchant's own local script fired this on player
    -- activation. Price each party member's sub-threshold gear with the
    -- vanilla merchant-repair formula (player-side barter terms, merchant's
    -- real stats), then have each owner repair + pay from their own barter
    -- gold via their local script.
    FollowerUtilsMerchantRepair = function(data)
        local merchant = findActor(data.merchantId)
        if not merchant then return end
        local player = getPlayer()
        if not player then return end

        local fBase, fMult = core.getGMST('fFatigueBase'), core.getGMST('fFatigueMult')
        local fRepairMult = core.getGMST('fRepairMult')

        local function fatigueTermOf(o)
            local f = types.Actor.stats.dynamic.fatigue(o)
            return barter.fatigueTerm(fBase, fMult, f.current, barter.dynMax(f))
        end

        local pcSide = {
            disposition = types.NPC.getDisposition(merchant, player),
            mercantile = skillVal(player, 'mercantile'),
            luck = attrVal(player, 'luck'),
            personality = attrVal(player, 'personality'),
            fatigueTerm = fatigueTermOf(player),
        }
        local npcSide = {
            mercantile = skillVal(merchant, 'mercantile'),
            luck = attrVal(merchant, 'luck'),
            personality = attrVal(merchant, 'personality'),
            fatigueTerm = fatigueTermOf(merchant),
        }

        -- DESIGN: followers repair THEIR gear (the player uses the vanilla
        -- merchant window). Members = companions in the scene, detected the
        -- same way as the dialogue gate (FDU, companion-local fallback).
        local members = fduList.list()

        if #members == 0 then return end

        local repaired, skipped = 0, 0
        for _, m in ipairs(members) do
            for _, it in ipairs(repairApply.damagedItems(m, SETTINGS.get(SETTINGS.repairThreshold))) do
                -- Merchant repair cost (Research:Merchant repair).
                local p = math.max(1, repairApply.itemValue(it.id))
                local r = math.max(1, barter.int(it.max / p))
                local x = barter.int((it.max - it.cond) / r)
                x = barter.int(fRepairMult * x)
                local cost = barter.offer(pcSide, npcSide, x, true)
                if types.Actor.getBarterGold(m) >= cost then
                    m:sendEvent('fuRepairFull', { items = { { id = it.id, max = it.max } }, pay = cost })
                    repaired = repaired + 1
                else
                    skipped = skipped + 1
                end
            end
        end

        if repaired > 0 or skipped > 0 then
            local key = skipped > 0 and 'shopping_repair_skipped' or 'shopping_repair'
            notifyPlayer({ key = key, args = { n = repaired, skipped = skipped } })
        end
    end,
}

return {
    eventHandlers = handlers,
    engineHandlers = engineHandlers,
    interfaceName = 'FollowerUtils',
    interface = {
        getFollowers = companionFollowersAll,
    },
}
