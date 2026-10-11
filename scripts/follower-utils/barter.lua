-- barter.lua — Follower Utils
--
-- Pure-Lua port of the vanilla barter offer formula
-- (https://wiki.openmw.org/index.php?title=Research:Trading_and_Services#Barter_function).
-- No game API is touched here: GMST values and actor terms are passed in, so it
-- can be unit-tested standalone. In-game callers fetch GMSTs live via
-- core.getGMST (fFatigueBase / fFatigueMult) and build the side tables from
-- types.Actor.stats.

local M = {}

--- C-style int(): truncate toward zero (matches the engine's int()).
function M.int(x)
    return x >= 0 and math.floor(x) or -math.floor(-x)
end

--- Maximum of a dynamic stat, per build: the engine uses getModified()
-- (= base + modifier). Newer Lua APIs expose that as `max`; older ones only
-- expose {base, current, modifier}, so fall back to the sum.
function M.dynMax(stat)
    return stat.max or (stat.base + stat.modifier)
end

--- fatigueTerm per Research:Common Terms.
-- @param fatigueBase GMST fFatigueBase
-- @param fatigueMult GMST fFatigueMult
-- @param current current fatigue value
-- @param max maximum fatigue value (0 → treated as full)
-- Not capped above 1 when fortified, like the engine.
function M.fatigueTerm(fatigueBase, fatigueMult, current, max)
    local norm = (max == 0) and 1 or math.max(0, current / max)
    return fatigueBase - fatigueMult * (1 - norm)
end

--- Customer-side term: (clampedDisposition - 50 + a + b + c) * fatigueTerm
-- side = { disposition=40, mercantile=35, luck=40, personality=40, fatigueTerm=1.25 }
function M.pcTerm(side)
    local disp = math.max(0, math.min(100, M.int(side.disposition)))
    local a = math.min(side.mercantile, 100)
    local b = math.min(0.1 * side.luck, 10)
    local c = math.min(0.2 * side.personality, 10)
    return (disp - 50 + a + b + c) * side.fatigueTerm
end

--- NPC-side term: (d + e + f) * fatigueTerm (no disposition for the NPC side).
function M.npcTerm(side)
    local d = math.min(side.mercantile, 100)
    local e = math.min(0.1 * side.luck, 10)
    local f = math.min(0.2 * side.personality, 10)
    return (d + e + f) * side.fatigueTerm
end

--- barterOffer(npc, basePrice, buying) per the wiki formula.
-- @param pcSide customer terms {disposition, mercantile, luck, personality, fatigueTerm}
-- @param npcSide NPC terms {mercantile, luck, personality, fatigueTerm}
-- @return int offer price (>= 1)
function M.offer(pcSide, npcSide, basePrice, buying)
    local pc = M.pcTerm(pcSide)
    local npc = M.npcTerm(npcSide)
    local buyTerm = 0.01 * (100 - 0.5 * (pc - npc))
    local sellTerm = 0.01 * (50 - 0.5 * (npc - pc))
    local x = buying and buyTerm or math.min(buyTerm, sellTerm)
    local price = (x < 1) and M.int(x * basePrice) or basePrice + M.int((x - 1) * basePrice)
    return math.max(1, price)
end

return M
