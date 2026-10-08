-- repair-plan.lua — Follower Utils (pure logic, no game API)
--
-- Downtime repair planning per DESIGN.md: a shared party item list (most
-- damaged first) worked through by qualifying followers in armorer order.
-- Each repair op consumes 1 durability from the repairer's worst (lowest
-- remaining uses) tool and adds
--     fRepairAmountMult * hammerQuality * effArmorer/100 * effArmorer/2
-- to the item, clamped at max. Items at/above threshold are evicted.

local M = {}

--- @param items array of { id=, owner=, cond=number, max=number }
--- @param repairers array of { owner=, armorerEff=number, tools=array of {quality=number, uses=number}, budget=number (math.huge = unlimited) }
--- @param fRepairAmountMult GMST value
--- @param threshold fraction of max below which items are repaired
--- @return array of ops { owner=, itemId=, add=number }
function M.plan(items, repairers, fRepairAmountMult, threshold)
    local list = {}
    for i, it in ipairs(items) do
        list[i] = { id = it.id, owner = it.owner, cond = it.cond, max = it.max }
    end
    table.sort(list, function(a, b) return a.cond / a.max < b.cond / b.max end)

    local ops = {}
    for _, r in ipairs(repairers) do
        local tools = {}
        for i, tl in ipairs(r.tools or {}) do
            tools[i] = { quality = tl.quality, uses = tl.uses }
        end
        local done, ptr = 0, 1
        while done < r.budget do
            -- advance past items already at/above threshold (evicted)
            while ptr <= #list and list[ptr].cond >= list[ptr].max * threshold do
                ptr = ptr + 1
            end
            if ptr > #list then break end

            -- worst tool with uses left
            local worst
            for _, tl in ipairs(tools) do
                if tl.uses > 0 and (not worst or tl.uses < worst.uses) then
                    worst = tl
                end
            end
            if not worst then break end

            local eff = r.armorerEff
            local amount = fRepairAmountMult * worst.quality * (eff / 100) * (eff / 2)
            local it = list[ptr]
            local add = math.min(amount, it.max - it.cond)
            it.cond = it.cond + add
            worst.uses = worst.uses - 1
            done = done + 1
            ops[#ops + 1] = { owner = r.owner, itemId = it.id, add = add }
        end
    end
    return ops
end

return M
