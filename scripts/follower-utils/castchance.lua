-- castchance.lua — Follower Utils
--
-- Pure-Lua port of MWMechanics::SpellUtil::getSpellSuccessChance /
-- calcSpellBaseSuccessChance (apps/openmw/mwmechanics/spellutil.cpp, master).
-- No game API is touched here: spell data, actor stats and GMST values are
-- passed in, so it can be unit-tested standalone. In-game callers build the
-- tables from core.magic.spells.records / effect records / types.Actor.stats
-- and pass fEffectCostMult live from core.getGMST.

local M = {}

--- Base chance per calcSpellBaseSuccessChance (before fatigue/castBonus).
-- @param spell { effects = { { duration=, magnitudeMin=, magnitudeMax=, area=,
--   appliedOnce=bool, targetRange=bool, baseCost=, schoolSkill= } },
--   magickaCost=number }
-- @param actor { willpower=, luck= } (modified values)
-- @param fEffectCostMult GMST value
-- Note: the engine tracks min(2*skill - x) only to find the weakest effect's
-- school; the returned chance uses lowestSkill and the spell's magicka cost.
function M.baseChance(spell, actor, fEffectCostMult)
    local y, lowestSkill = math.huge, 0
    for _, e in ipairs(spell.effects) do
        local x = e.duration
        if not e.appliedOnce then
            x = math.max(1, x)
        end
        x = x * (0.1 * e.baseCost)
        x = x * (0.5 * (e.magnitudeMin + e.magnitudeMax))
        x = x + e.area * (0.05 * e.baseCost)
        if e.targetRange then
            x = x * 1.5
        end
        x = x * fEffectCostMult
        local s = 2 * e.schoolSkill
        if s - x < y then
            y, lowestSkill = s - x, s
        end
    end
    return lowestSkill - spell.magickaCost + 0.2 * actor.willpower + 0.1 * actor.luck
end

--- Full gate chain per getSpellSuccessChance (uncapped, floored at 0).
-- Caller must only pass spells of type 'spell' (powers/abilities are filtered
-- out before calling, matching the engine's earlier branches).
-- @param opts { silenced=bool, checkMagicka=bool, magickaCurrent=number,
--   castBonus=number (Sound effect magnitude, positive = penalty),
--   fatigueTerm=number }
function M.chance(spell, actor, fEffectCostMult, opts)
    opts = opts or {}
    if opts.silenced then
        return 0
    end
    if opts.checkMagicka and spell.magickaCost > 0
        and (opts.magickaCurrent or 0) < spell.magickaCost then
        return 0
    end
    if spell.alwaysSucceeds then
        return 100
    end
    local c = M.baseChance(spell, actor, fEffectCostMult) + (opts.castBonus or 0)
    c = c * opts.fatigueTerm
    return math.max(c, 0)
end

return M
