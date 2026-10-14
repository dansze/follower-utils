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
local selfObj = require('openmw.self')

local repairPlan = require('scripts.follower-utils.repair-plan')
local repairApply = require('scripts.follower-utils.repair-apply')
local alchemyPlan = require('scripts.follower-utils.alchemy-plan')
local SETTINGS = require('scripts.follower-utils.shared.settings')
local fduList = require('scripts.follower-utils.shared.followers')

local t = core.l10n('FollowerUtils', 'en')

-- User-tunable settings (repair threshold, ops/hour, min skills) live in
-- shared/settings.lua, registered in the engine's settings menu by player.lua;
-- read live via SETTINGS.get.
local POTIONS_COST = 0.5 -- fraction of vanilla base cost
local POTION_STOCK = 10 -- stock maintained per member per effect type

local EFFECT_IDS = { 'restorehealth', 'restoremagicka', 'restorefatigue' }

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

--- Followers, detected the same way as the dialogue topics (FDU first,
-- companion-local fallback — see shared/followers.lua). The old Companion-
-- faction scan never matched: vanilla Morrowind followers are in no faction.
local function findFollowers()
    return fduList.list()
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
        local data = repairApply.getItemData(item)
        if data and data.condition and data.condition > 0 then
            local rec = types.Repair.record(item.recordId)
            tools[#tools + 1] = { quality = rec and rec.quality or 1, uses = data.condition }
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
    -- No NPC.getClass in current builds; the record carries the class id.
    local rec = types.NPC.record(actor)
    if not rec then return false end
    local cls = types.NPC.classes.record(rec.class)
    if not cls then return false end
    for _, sid in pairs(cls.majorSkills or {}) do
        if magicSkills[tostring(sid):lower()] then
            return true
        end
    end
    return false
end

-- Effect record lookup differs between builds: current builds expose a
-- string-keyed `core.magic.effects.records` map (no .record fn).
local function effectRecord(id)
    local fx = core.magic and core.magic.effects
    if not fx then return nil end
    if fx.record then
        local ok, r = pcall(fx.record, id)
        if ok then return r end
    end
    if fx.records then
        local r = fx.records[id]
        if r then return r end
        -- Keys may be enum values rather than raw ids on some builds.
        for _, rec in pairs(fx.records) do
            if rec.id == id then return rec end
        end
    end
    return nil
end

--- Pick the stock potion whose total effect (magnitude x duration of the
-- target effect) is closest to what a brewer of strength x would produce
-- (vanilla magDur formula). Total effect rather than magnitude alone: stock
-- potions usually run much shorter than the alchemy formula's balance point,
-- so a small-magnitude long-duration potion can match a big short one. Ties
-- prefer fewer total effects. Cost = POTIONS_COST of the record's value —
-- the price tracks the potion actually delivered.
local function resolveStockPotion(effectId, x, fMag, fDur, singleOnly)
    local meff = effectRecord(effectId)
    if not (meff and meff.baseCost and meff.baseCost > 0) then return nil end
    local expMag, expDur = alchemyPlan.magDur(x, meff.baseCost, fMag, fDur)
    if expMag <= 0 or expDur <= 0 then return nil end
    local expectedTotal = expMag * expDur

    local bestId, bestRec, bestDiff, bestN
    for _, rec in ipairs(types.Potion.records) do
        local effects = rec.effects or {}
        local n = 0
        for _ in pairs(effects) do n = n + 1 end
        if not (singleOnly and n > 1) then
            for _, e in pairs(effects) do
                if tostring(e.id):lower() == effectId then
                    local lo, hi = e.magnitudeMin or 0, e.magnitudeMax or 0
                    local mag = lo + (hi - lo) / 2
                    local total = mag * (e.duration or 0)
                    local diff = math.abs(total - expectedTotal)
                    if not bestId or diff < bestDiff or (diff == bestDiff and n < bestN) then
                        bestId, bestRec, bestDiff, bestN = tostring(rec.id):lower(), rec, diff, n
                    end
                end
            end
        end
    end
    if not bestId then return nil end
    local cost = math.floor((bestRec.value or 0) * POTIONS_COST)
    if cost <= 0 then return nil end
    return bestId, cost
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

    local fStr = core.getGMST('fPotionStrengthMult')
    local fMag = core.getGMST('fPotionT1MagMult')
    local fDur = core.getGMST('fPotionT1DurMult')
    if not (fStr and fMag and fDur) or fMag == 0 or fDur == 0 then return end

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
        local singleOnly = SETTINGS.get(SETTINGS.singleEffectPotions)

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

        -- DEBUG (remove once potion brewing is verified):
        print('[FollowerUtils] alchemy brewer=' .. tostring(npc.recordId)
            .. ' strength=' .. string.format('%.1f', x) .. ' tier=' .. tostring(tier)
            .. ' qty=' .. tostring(qty))

        local orders = alchemyPlan.plan({
            budget = SETTINGS.get(SETTINGS.potionsPerHour) == 0
                and math.huge or (SETTINGS.get(SETTINGS.potionsPerHour) * hours),
            stockCap = POTION_STOCK,
            qty = qty,
            effects = EFFECT_IDS,
            eligible = eligible,
            stocks = stocks,
        })
        -- DEBUG (remove once potion brewing is verified):
        print('[FollowerUtils] alchemy orders=' .. #orders)
        if #orders > 0 then
            -- Resolve each order to the stock potion matching this brewer's
            -- expected total effect; cost follows the delivered record's value.
            local potions = {}
            for _, o in ipairs(orders) do
                local recId, cost = resolveStockPotion(o.effect, x, fMag, fDur, singleOnly)
                if recId then
                    potions[#potions + 1] = {
                        effectId = o.effect,
                        recordId = recId,
                        qty = o.qty,
                        memberId = o.member == selfObj and 'player' or tostring(o.member.recordId):lower(),
                        cost = cost,
                    }
                end
            end
            if #potions == 0 then
                ui.showMessage(t('downtime_no_stock'))
            else
                -- Estimate what the maker can actually afford (same greedy rule
                -- the global handler applies) for the result message.
                local gold = types.Actor.getBarterGold(npc)
                local brewed, spent, cheapest = 0, 0, nil
                for _, p in ipairs(potions) do
                    if not cheapest or p.cost < cheapest then cheapest = p.cost end
                    local c = p.cost * p.qty
                    if spent + c <= gold then
                        brewed = brewed + p.qty
                        spent = spent + c
                    else
                        break
                    end
                end
                core.sendGlobalEvent('FollowerUtilsCraftPotions', {
                    makerId = tostring(npc.recordId):lower(),
                    potions = potions,
                })
                if brewed > 0 then
                    ui.showMessage(t('downtime_potions', { n = brewed }))
                else
                    local rec = types.NPC.record(npc)
                    ui.showMessage(t('downtime_no_gold', {
                        npc = rec and rec.name or tostring(npc.recordId),
                        cost = cheapest,
                    }))
                end
            end
        end
    end
end

--- Entry point: called from player.lua on 'timePassed' (arg: hours).
function M_onTimePassed(hours)
    local followers = findFollowers()
    -- DEBUG (remove once downtime triggering is verified):
    do
        local parts = {}
        for _, f in ipairs(followers) do
            parts[#parts + 1] = string.format('%s arm=%d alc=%d tools=%d app=%d',
                tostring(f.recordId), skillValue(f, 'armorer'), skillValue(f, 'alchemy'),
                #repairTools(f), hasApparatus(f) and 1 or 0)
        end
        print('[FollowerUtils] downtime hours=' .. string.format('%.2f', hours)
            .. ' followers=' .. #followers .. (next(parts) and (' | ' .. table.concat(parts, ' ; ')) or ''))
    end
    if #followers == 0 then return end

    -- DESIGN: a follower does repair OR alchemy; larger skill margin wins.
    local minArmorer = SETTINGS.get(SETTINGS.minRepairSkill)
    local minAlchemy = SETTINGS.get(SETTINGS.minAlchemySkill)
    local repairers, brewers = {}, {}
    for _, f in ipairs(followers) do
        local canRepair = skillValue(f, 'armorer') >= minArmorer and #repairTools(f) > 0
        local canBrew = skillValue(f, 'alchemy') >= minAlchemy and hasApparatus(f)
        if canRepair and canBrew then
            if (skillValue(f, 'armorer') - minArmorer) >= (skillValue(f, 'alchemy') - minAlchemy) then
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

    -- DEBUG (remove once downtime triggering is verified):
    print('[FollowerUtils] downtime repairers=' .. #repairers .. ' brewers=' .. #brewers)
    if #repairers == 0 and #brewers == 0 then
        ui.showMessage(t('downtime_none'))
        return
    end
    doRepair(repairers, followers, hours)
    doAlchemy(brewers, followers, hours)
end

return { onTimePassed = M_onTimePassed }
