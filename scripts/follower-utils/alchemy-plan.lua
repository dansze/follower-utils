-- alchemy-plan.lua — Follower Utils (pure logic, no game API)
--
-- Downtime alchemy per DESIGN.md / Research:Player_Craft_Skills:
--   x = (alchemy + 0.1*int + 0.1*luck) * mortarQuality * fPotionStrengthMult
--   magnitude = floor((x/fPotionT1MagMult)/baseCost + 0.5)
--   duration  = floor((x/fPotionT1DurMult)/baseCost + 0.5)
--   price     = int(iAlchemyMod * x)

local M = {}

function M.strength(alchemy, intelligence, luck, mortarQuality, fPotionStrengthMult)
    return (alchemy + 0.1 * intelligence + 0.1 * luck) * mortarQuality * fPotionStrengthMult
end

--- Vanilla single-effect magnitude/duration; (0,0) when the effect nullifies.
function M.magDur(x, baseCost, fPotionT1MagMult, fPotionT1DurMult)
    local mag = math.floor((x / fPotionT1MagMult) / baseCost + 0.5)
    local dur = math.floor((x / fPotionT1DurMult) / baseCost + 0.5)
    if mag <= 0 or dur <= 0 then return 0, 0 end
    return mag, dur
end

--- Cost for one physical potion: potionsCost * int(iAlchemyMod * x).
function M.cost(x, iAlchemyMod, potionsCost)
    return math.floor(potionsCost * math.floor(iAlchemyMod * x))
end

--- Tier + quantity by effective strength (DESIGN.md).
function M.tier(x)
    if x > 80 then return 'exclusive', 2 end
    if x >= 60 then return 'exclusive', 1 end
    if x >= 40 then return 'quality', 1 end
    if x >= 25 then return 'standard', 1 end
    return 'cheap', 1
end

--- Fill orders per DESIGN: effect types in order; for each, the eligible
-- member with the lowest stock below stockCap gets a potion (qty added to
-- their tracked stock); stop when budget (potion count) is spent.
-- @param opts { budget=, stockCap=, qty=, effects={id...},
--               eligible={ [effect]={[member]=true} }, stocks={ [effect]={[member]=n} } }
-- @return array of { effect=, member=, qty= }
function M.plan(opts)
    local stock = {}
    for e, tbl in pairs(opts.stocks or {}) do
        stock[e] = {}
        for m, n in pairs(tbl) do
            stock[e][m] = n
        end
    end

    local made = {}
    local spent = 0
    for _, effect in ipairs(opts.effects) do
        local elig = opts.eligible[effect]
        if elig then
            while spent < opts.budget do
                local best, bestStock
                for m in pairs(elig) do
                    local s = (stock[effect] and stock[effect][m]) or 0
                    if s < opts.stockCap and (not bestStock or s < bestStock) then
                        best, bestStock = m, s
                    end
                end
                if not best then break end
                stock[effect] = stock[effect] or {}
                stock[effect][best] = (stock[effect][best] or 0) + opts.qty
                spent = spent + 1
                made[#made + 1] = { effect = effect, member = best, qty = opts.qty }
            end
        end
    end
    return made
end

return M
