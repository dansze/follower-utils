-- downtime.lua — Follower Utils (PLAYER context)
--
-- Automatic downtime behaviors (DESIGN.md). Triggered by player-events'
-- 'timePassed' (waiting / resting / fast travel). The PLAYER script does all
-- planning (reads only); execution stays in local contexts:
--   * player-owned items: applied here (self)
--   * follower-owned items: fuRepairItems event to the owner's npc-local.lua
--   * potion creation + delivery: FollowerUtilsCraftPotions global event
--
-- Per DESIGN a follower may do repair OR alchemy; if it qualifies for both,
-- the action with the larger skill - minSkill margin wins.

local core = require('openmw.core')
local types = require('openmw.types')
local ui = require('openmw.ui')
local nearby = require('openmw.nearby')
local selfObj = require('openmw.self')

local repairPlan = require('scripts.follower-utils.repair-plan')
local repairApply = require('scripts.follower-utils.repair-apply')
local alchemyPlan = require('scripts.follower-utils.alchemy-plan')
local SETTINGS = require('scripts.follower-utils.shared.settings')

local t = core.l10n('FollowerUtils', 'en')

-- User-tunable settings (repair threshold, ops/hour) live in shared/settings.lua,
-- registered in the engine's settings menu by global.lua; read live via SETTINGS.get.
local MIN_ARMORER = 30

local MIN_ALCHEMY = 30
local POTIONS_COST = 0.5 -- fraction of vanilla base cost
local POTION_STOCK = 10 -- stock maintained per member per effect type

local EFFECT_IDS = { 'restorehealth', 'restoremagicka', 'restorefatigue' }
local EFFECT_NAMES = { restorehealth = 'Health', restoremagicka = 'Magicka', restorefatigue = 'Fatigue' }
local TIER_WORDS = { cheap = 'Cheap', standard = 'Standard', quality = 'Quality', exclusive = 'Exclusive' }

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
    return fn and fn(actor).modified or 0
end

local function attrValue(actor, id)
    local fn = statFn(types.Actor.stats.attributes, id)
    return fn and fn(actor).modified or 0
end

--- Followers = NPCs in the scene who belong to the Companion faction (the
-- same gate the mod's dialogue topics use).
local function findFollowers()
    local out = {}
    for _, actor in ipairs(nearby.actors) do
        if types.NPC.objectIsInstance(actor) and not types.Actor.isDead(actor) then
            for _, f in ipairs(types.NPC.getFactions(actor)) do
                if tostring(f):lower() == 'companion' then
                    out[#out + 1] = actor
                    break
                end
            end
        end
    end
    return out
end

--- Party damaged items: { id=, owner=, cond=, max= }.
local function collectDamaged(followers)
    local actors = { selfObj }
    for _, f in ipairs(followers) do
        actors[#actors + 1] = f
    end
    local out = {}
    for _, actor in ipairs(actors) do
        local threshold = SETTINGS.get(SETTINGS.repairThreshold)
        for _, it in ipairs(repairApply.damagedItems(actor, threshold)) do
            out[#out + 1] = { id = it.id, owner = actor, cond = it.cond, max = it.max }
        end
    end
    return out
end

local function repairTools(actor)
    local tools = {}
    for _, item in ipairs(types.Actor.inventory(actor):getAll(types.Repair)) do
        local rec = types.Repair.record(item.recordId)
        local cond = item.itemData.condition or 0
        if cond > 0 then
            tools[#tools + 1] = { quality = rec and rec.quality or 1, uses = cond }
        end
    end
    return tools
end

--- Downtime repair (DESIGN.md "Automatic Downtime Behaviors / Repair").
local function doRepair(repairers, followers, hours)
    if #repairers == 0 then return end

    -- Party item list: player + all followers.
    local items = collectDamaged(followers)
    if #items == 0 then return end

    local entries = {}
    for _, f in ipairs(repairers) do
        local armorer = skillValue(f, 'armorer')
        local tools = repairTools(f)
        if #tools > 0 then
            entries[#entries + 1] = {
                owner = f,
                armorerEff = armorer + attrValue(f, 'luck') / 10 + attrValue(f, 'strength') / 10,
                tools = tools,
                budget = SETTINGS.get(SETTINGS.repairsPerHour) == 0
                    and math.huge or (SETTINGS.get(SETTINGS.repairsPerHour) * hours),
            }
        end
    end
    if #entries == 0 then return end
    table.sort(entries, function(a, b) return a.armorerEff > b.armorerEff end)

    local ops = repairPlan.plan(items, entries, core.getGMST('fRepairAmountMult'),
        SETTINGS.get(SETTINGS.repairThreshold))
    if #ops == 0 then return end

    -- Dispatch by owner: player's own items applied here (self context);
    -- follower items go to the owner's local script.
    local playerOps = {}
    local byFollower = {}
    for _, op in ipairs(ops) do
        if op.owner == selfObj then
            playerOps[#playerOps + 1] = { id = op.itemId, add = op.add }
        else
            local list = byFollower[op.owner]
            if not list then
                list = {}
                byFollower[op.owner] = list
            end
            list[#list + 1] = { id = op.itemId, add = op.add }
        end
    end
    if #playerOps > 0 then
        repairApply.apply(playerOps)
    end
    for actor, list in pairs(byFollower) do
        actor:sendEvent('fuRepairItems', { ops = list })
    end

    ui.showMessage(t('downtime_repair', { n = #ops }))
end

local function hasApparatus(actor)
    return #types.Actor.inventory(actor):getAll(types.Apparatus) > 0
end

local function apparatusQuality(actor)
    for _, item in ipairs(types.Actor.inventory(actor):getAll(types.Apparatus)) do
        local rec = types.Apparatus.record(item.recordId)
        if rec and rec.quality and rec.quality > 0 then
            return rec.quality
        end
    end
    return 1
end

--- Skill ids whose specialization is 'magic' (major-skill check for magicka potions).
local function magicSkillIds()
    local set = {}
    for _, s in pairs(core.stats.Skill.records) do
        if s.specialization == 'magic' then
            set[tostring(s.id):lower()] = true
        end
    end
    return set
end

local function hasMagicMajor(actor, magicSkills)
    local cls = types.NPC.classes.record(types.NPC.getClass(actor))
    if not cls then return false end
    for _, sid in pairs(cls.majorSkills or {}) do
        if magicSkills[tostring(sid):lower()] then
            return true
        end
    end
    return false
end

--- Count this member's potions carrying the given effect.
local function potionCount(member, effectId)
    local n = 0
    for _, item in ipairs(types.Actor.inventory(member):getAll(types.Potion)) do
        local rec = types.Potion.record(item.recordId)
        if rec then
            for _, e in pairs(rec.effects or {}) do
                if tostring(e.id):lower() == effectId then
                    n = n + 1
                    break
                end
            end
        end
    end
    return n
end

--- Downtime alchemy (DESIGN.md "Automatic Downtime Behaviors / Alchemy").
local function doAlchemy(brewers, followers, hours)
    if #brewers == 0 then return end

    local iAlch = core.getGMST('iAlchemyMod')
    local fStr = core.getGMST('fPotionStrengthMult')
    local fMag = core.getGMST('fPotionT1MagMult')
    local fDur = core.getGMST('fPotionT1DurMult')
    if not (iAlch and fStr and fMag and fDur) or fMag == 0 or fDur == 0 then return end

    local magicSkills = magicSkillIds()

    -- Party members for stock purposes: player + all followers.
    local members = { selfObj }
    for _, f in ipairs(followers) do
        members[#members + 1] = f
    end

    for _, npc in ipairs(brewers) do
        local x = alchemyPlan.strength(
            skillValue(npc, 'alchemy'), attrValue(npc, 'intelligence'), attrValue(npc, 'luck'),
            apparatusQuality(npc), fStr)
        local tier, qty = alchemyPlan.tier(x)

        local eligible, stocks = {}, {}
        for _, m in ipairs(members) do
            local magic = hasMagicMajor(m, magicSkills)
            for _, effId in ipairs(EFFECT_IDS) do
                if effId ~= 'restoremagicka' or magic then
                    eligible[effId] = eligible[effId] or {}
                    eligible[effId][m] = true
                    stocks[effId] = stocks[effId] or {}
                    stocks[effId][m] = potionCount(m, effId)
                end
            end
        end

        local orders = alchemyPlan.plan({
            budget = SETTINGS.get(SETTINGS.potionsPerHour) == 0
                and math.huge or (SETTINGS.get(SETTINGS.potionsPerHour) * hours),
            stockCap = POTION_STOCK,
            qty = qty,
            effects = EFFECT_IDS,
            eligible = eligible,
            stocks = stocks,
        })
        if #orders > 0 then
            -- Resolve magnitude/duration/value per effect via live records.
            local potions = {}
            for _, o in ipairs(orders) do
                local meff = core.magic.effects.record(o.effect)
                if meff and meff.baseCost and meff.baseCost > 0 then
                    local mag, dur = alchemyPlan.magDur(x, meff.baseCost, fMag, fDur)
                    if mag > 0 and dur > 0 then
                        potions[#potions + 1] = {
                            effectId = o.effect,
                            mag = mag,
                            dur = dur,
                            qty = o.qty,
                            name = 'FollowerUtils ' .. TIER_WORDS[tier] .. ' Potion of ' .. EFFECT_NAMES[o.effect],
                            visual = TIER_WORDS[tier],
                            value = math.floor(iAlch * x), -- vanilla price; mod pays POTIONS_COST of it
                            memberId = o.member == selfObj and 'player' or tostring(o.member.recordId):lower(),
                        }
                    end
                end
            end
            if #potions > 0 then
                core.sendGlobalEvent('FollowerUtilsCraftPotions', {
                    makerId = tostring(npc.recordId):lower(),
                    costPerPotion = alchemyPlan.cost(x, iAlch, POTIONS_COST),
                    potions = potions,
                })
            end
        end
    end
end

--- Entry point: called from player.lua on 'timePassed' (arg: hours).
function M_onTimePassed(hours)
    local followers = findFollowers()
    if #followers == 0 then return end

    -- DESIGN: a follower does repair OR alchemy; larger skill margin wins.
    local repairers, brewers = {}, {}
    for _, f in ipairs(followers) do
        local canRepair = skillValue(f, 'armorer') >= MIN_ARMORER and #repairTools(f) > 0
        local canBrew = skillValue(f, 'alchemy') >= MIN_ALCHEMY and hasApparatus(f)
        if canRepair and canBrew then
            if (skillValue(f, 'armorer') - MIN_ARMORER) >= (skillValue(f, 'alchemy') - MIN_ALCHEMY) then
                repairers[#repairers + 1] = f
            else
                brewers[#brewers + 1] = f
            end
        elseif canRepair then
            repairers[#repairers + 1] = f
        elseif canBrew then
            brewers[#brewers + 1] = f
        end
    end

    doRepair(repairers, followers, hours)
    doAlchemy(brewers, followers, hours)
end

return { onTimePassed = M_onTimePassed }
